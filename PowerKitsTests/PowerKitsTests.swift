import XCTest
@testable import PowerKits

final class SysdiagnoseArchiveTests: XCTestCase {
    func testExtractsPowerLogsFromRealTarGz() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sysdiagnose_fixture", withExtension: "tar.gz"))
        XCTAssertEqual(SysdiagnoseArchive.kind(of: url), .gzip)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: out) }

        var lastProgress = 0.0
        let found = try SysdiagnoseArchive.extract(from: url, to: out, wanted: SysdiagnoseImporter.isPowerLog) { lastProgress = $0 }
        XCTAssertEqual(lastProgress, 1)
        // Both the current log (long pax path) and the gzipped rotated one, nothing else.
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(found.keys.allSatisfy { $0.contains("/powerlogs/") })

        var markers: [String] = []
        for file in found.values {
            XCTAssertEqual(SysdiagnoseArchive.kind(of: file), .sqlite)
            let db = try SQLiteDB(readOnly: file)
            markers += try db.rows("SELECT v FROM marker").compactMap { $0.string(0) }
        }
        XCTAssertEqual(Set(markers), ["current", "rotated"])
    }
}

final class PowerLogParserTests: XCTestCase {
    private func fixture() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "powerlog_fixture", withExtension: "PLSQL"))
    }

    func testParsesHourlyEnergyPerApp() throws {
        let d = try SysdiagnoseImporter.parse(fixture())
        XCTAssertEqual(d.sourceName, "powerlog_fixture.PLSQL")
        // Clock offset applied; timestamps mark the end of each hour.
        XCTAssertEqual(d.firstHourUTC, 500_000)
        XCTAssertEqual(d.hourCount, 3)
        XCTAssertEqual(d.collectedAt, Date(timeIntervalSince1970: 500_003 * 3600))
        // Sorted by energy; root "CPU" becomes unattributed hardware; tiny consumers folded into Other.
        XCTAssertEqual(d.bundleIDs, ["com.apple.Maps", "com.example.Foo",
                                     PowerLogParser.hardwareBundle, PowerLogParser.otherBundle])
        // µWh -> mWh, daily (86400 s) rows ignored.
        XCTAssertEqual(d.totalEnergy, 2600.01, accuracy: 0.001)

        let n = d.appCount
        func fg(_ h: Int, _ a: Int) -> Float { d.foreground[h * n + a] }
        func bg(_ h: Int, _ a: Int) -> Float { d.background[h * n + a] }
        // Hour 0, Maps: display energy is foreground (on screen), CPU splits 75/25 by run time.
        XCTAssertEqual(fg(0, 0), 900, accuracy: 0.01)
        XCTAssertEqual(bg(0, 0), 100, accuracy: 0.01)
        XCTAssertEqual(d.appScreenMinutes[0 * n + 0], 30, accuracy: 0.01)
        // Foo with no run time is background; hour 1 it ran only in background.
        XCTAssertEqual(bg(0, 1), 200, accuracy: 0.01)
        XCTAssertEqual(fg(1, 1), 0)
        XCTAssertEqual(bg(1, 1), 1000, accuracy: 0.01)
        // Hour 2: Maps with no hourly run time -> background.
        XCTAssertEqual(bg(2, 0), 300, accuracy: 0.01)
        XCTAssertEqual(d.screenMinutes, [30, 0, 0])
        XCTAssertEqual(d.coveredMinutes, [60, 60, 60])
    }

    func testRejectsArchiveWithoutEnergyTables() throws {
        // The archive fixture's databases only contain a `marker` table.
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sysdiagnose_fixture", withExtension: "tar.gz"))
        XCTAssertThrowsError(try SysdiagnoseImporter.parse(url))
    }

    func testFriendlyNames() {
        XCTAssertEqual(AppNames.name(for: "com.ss.iphone.ugc.Aweme"), "Douyin")
        XCTAssertEqual(AppNames.name(for: "io.tailscale.ipn.ios.network-extension"), "Tailscale")
        XCTAssertEqual(AppNames.name(for: "com.example.cool.network-extension"), "Cool")
        XCTAssertEqual(AppNames.name(for: "kernel_task"), "Kernel")
        XCTAssertEqual(AppNames.name(for: PowerLogParser.otherBundle), "Other processes")
    }
}

final class DatasetTests: XCTestCase {
    private let h0 = 1_790_000_000 / 3600

    private func dataset(first: Int, ids: [String], fg: [Float], source: String = "t") -> ImportedDataset {
        let hours = fg.count / ids.count
        return ImportedDataset(collectedAt: Date(timeIntervalSince1970: TimeInterval(first + hours) * 3600), importedAt: .now,
                               sourceName: source, firstHourUTC: first, hourCount: hours, bundleIDs: ids,
                               foreground: fg, background: .init(repeating: 0, count: fg.count),
                               appScreenMinutes: .init(repeating: 0, count: fg.count),
                               screenMinutes: .init(repeating: 0, count: hours), coveredMinutes: .init(repeating: 60, count: hours))
    }

    func testMergeExtendsTimelineAndNewerWins() {
        // Older: hours 0-2, apps A, B.  Newer: hours 2-4, apps B, C.  Hour 2 overlaps.
        let older = dataset(first: h0, ids: ["A", "B"], fg: [1, 2, 1, 2, 1, 2], source: "old")
        let newer = dataset(first: h0 + 2, ids: ["B", "C"], fg: [10, 10, 10, 10, 10, 10], source: "new")
        let m = older.merged(with: newer)
        XCTAssertEqual(m.firstHourUTC, h0)
        XCTAssertEqual(m.hourCount, 5)
        XCTAssertEqual(Set(m.bundleIDs), ["A", "B", "C"])
        XCTAssertEqual(m.sourceName, "new")
        XCTAssertEqual(m.collectedAt, newer.collectedAt)
        // 3 per hour for the older-only hours 0-1, then 20 per hour for hours 2-4 (newer replaces hour 2).
        XCTAssertEqual(m.totalEnergy, 3 * 2 + 20 * 3, accuracy: 1e-6)
        let a = m.bundleIDs.firstIndex(of: "A")!
        XCTAssertEqual(m.foreground[2 * m.appCount + a], 0)
        // Re-importing the same data changes nothing.
        XCTAssertEqual(older.merged(with: older).totalEnergy, older.totalEnergy, accuracy: 1e-6)
    }

    func testMergeLeavesGapUncovered() {
        let m = dataset(first: h0, ids: ["A"], fg: [1]).merged(with: dataset(first: h0 + 3, ids: ["A"], fg: [1]))
        XCTAssertEqual(m.hourCount, 4)
        XCTAssertEqual(m.coveredMinutes, [60, 0, 0, 60])
        XCTAssertTrue(m.notes.first?.contains("2 hour(s)") ?? false)
    }

    func testSaveAndLoadRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/d.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let d = dataset(first: h0, ids: ["A", "B"], fg: [1, 2, 3, 4])
        try d.save(to: url)
        XCTAssertEqual(ImportedDataset.load(from: url), d)
    }

    func testQueryTotalsSeriesAndSpan() {
        // 48 hours, A uses 1 mWh/h, B 3 mWh/h; hour 47 is uncovered (the span ends at hour 46).
        var d = dataset(first: h0, ids: ["A", "B"], fg: Array(repeating: [1, 3], count: 48).flatMap { $0 })
        d.coveredMinutes[47] = 0
        d.foreground[47 * 2] = 0; d.foreground[47 * 2 + 1] = 0
        var q = EnergyQuery(dataset: d)
        q.calendar.timeZone = TimeZone(identifier: "UTC")!

        let day = q.hours(in: .day)
        XCTAssertEqual(day, 23..<47)
        XCTAssertEqual(q.hours(in: .all), 0..<47)

        let totals = q.appTotals(day)
        XCTAssertEqual(totals.map(\.id), ["B", "A"])
        XCTAssertEqual(totals.map(\.total), [72, 24])

        let hourly = q.series(day, bucket: .hour, top: ["B"])
        XCTAssertEqual(hourly.count, 48)   // 24 hours × (B, Other)
        XCTAssertEqual(Set(hourly.map(\.series)), ["B", "Other"])
        XCTAssertEqual(hourly.reduce(0) { $0 + $1.energy }, 96, accuracy: 1e-6)

        let daily = q.series(q.hours(in: .all), bucket: .day, top: ["A", "B"])
        XCTAssertEqual(daily.reduce(0) { $0 + $1.energy }, 47 * 4, accuracy: 1e-6)
        XCTAssertTrue(Set(daily.map(\.start)).count <= 3)
    }
}

final class DeviceCollectorTests: XCTestCase {
    func testParsesDeviceListAndSkipsSimulatorsAndTVs() throws {
        let json = """
        {"result":{"devices":[
          {"identifier":"SIM","deviceProperties":{"name":"iPhone 17 Pro","osVersionNumber":"27.2"},
           "hardwareProperties":{"platform":"iOS","deviceType":"iPhone"},
           "connectionProperties":{"tunnelState":"connected","transportType":"sameMachine","pairingState":"paired"}},
          {"identifier":"TV","deviceProperties":{"name":"Living room"},
           "hardwareProperties":{"platform":"tvOS","deviceType":"appleTV"},
           "connectionProperties":{"tunnelState":"disconnected","transportType":"localNetwork","pairingState":"paired"}},
          {"identifier":"PAD","deviceProperties":{"name":"An iPad","osVersionNumber":"17.7"},
           "hardwareProperties":{"platform":"iOS","deviceType":"iPad"},
           "connectionProperties":{"tunnelState":"disconnected","transportType":"localNetwork","pairingState":"paired"}},
          {"identifier":"PHONE","deviceProperties":{"name":"My iPhone","osVersionNumber":"27.2.1"},
           "hardwareProperties":{"platform":"iOS","deviceType":"iPhone"},
           "connectionProperties":{"tunnelState":"connected","transportType":"localNetwork","pairingState":"paired"}}
        ]}}
        """
        let devices = try DeviceCollector.parseDeviceList(Data(json.utf8))
        XCTAssertEqual(devices.map(\.id), ["PHONE", "PAD"])   // connected first
        XCTAssertTrue(devices[0].connected && devices[0].overWiFi)
        XCTAssertEqual(devices[1].model, "iPad")
    }
}

final class PasswordResponderTests: XCTestCase {
    func testAnswersPasswordPromptOnceAfterNotice() {
        let r = DeviceCollector.PasswordResponder(password: "pw")
        XCTAssertEqual(r.feed("This tool generates files that allow Apple to investigate issues\r\n"), .none)
        XCTAssertEqual(r.feed("contents of these files to improve Apple products.\r\n\r\nPass"), .none)
        XCTAssertEqual(r.feed("word:"), .write("pw\n"))
        XCTAssertEqual(r.feed("\r\nGathering sysdiagnose…\r\n"), .none)
        XCTAssertNil(r.failure)
        // A second prompt means the answer didn't work: stop instead of looping.
        XCTAssertEqual(r.feed("Password:"), .stop)
        XCTAssertNotNil(r.failure)
    }

    func testStopsOnWrongPassword() {
        let r = DeviceCollector.PasswordResponder(password: "bad")
        XCTAssertEqual(r.feed("Password:"), .write("bad\n"))
        XCTAssertEqual(r.feed("\r\nSorry, try again.\r\n"), .stop)
        XCTAssertEqual(r.failure?.message, "Your Mac password wasn't accepted. Try Collect again.")
    }
}

final class PromptEndToEndTests: XCTestCase {
    /// A stand-in for devicectl: prints a notice, reads a password with echo off, reports the result.
    func testPasswordReachesTerminalPromptUnderScript() async throws {
        let fake = """
        printf 'This tool generates files...\\n\\nPassword:'; stty -echo; read pw; stty echo; echo
        if [ "$pw" = "s3cret" ]; then echo "OK-COLLECTING"; else echo "Sorry, try again."; fi
        """
        let responder = DeviceCollector.PasswordResponder(password: "s3cret")
        final class Box: @unchecked Sendable { var text = "" }
        let box = Box()
        let status = try await DeviceCollector.runProcess("/usr/bin/script", ["-q", "/dev/null", "/bin/sh", "-c", fake],
                                                          respond: responder.feed) { box.text += responder.redact($0) }
        XCTAssertEqual(status, 0)
        XCTAssertNil(responder.failure)
        XCTAssertTrue(box.text.contains("OK-COLLECTING"), box.text)
        XCTAssertFalse(box.text.contains("s3cret"), "password must not be echoed into the log")
    }
}
