import Foundation

/// Turns iOS power-log databases (`*.PLSQL` from a sysdiagnose) into an hourly per-app dataset.
///
/// Verified against an iOS 27 sysdiagnose:
/// - `PLAccountingOperator_Aggregate_RootNodeEnergy` holds energy per (consumer node, hardware
///   root node) in **µWh**, one row per hour (`timeInterval` 3600). Its `timestamp` marks the
///   *end* of the hour. Daily rows (`timeInterval` 86400) overlap the hourly ones and are skipped.
/// - `PLAccountingOperator_EventNone_Nodes` maps node IDs to bundle IDs / process names.
/// - `PLAppTimeService_Aggregate_AppRunTime` gives per-app on-screen and background seconds per hour.
/// - Timestamps are seconds on the power log's own clock; add `system` from
///   `PLStorageOperator_EventForward_TimeOffset` to get Unix time.
enum PowerLogParser {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let energyTable = "PLAccountingOperator_Aggregate_RootNodeEnergy"
    static let nodesTable = "PLAccountingOperator_EventNone_Nodes"
    static let runTimeTable = "PLAppTimeService_Aggregate_AppRunTime"
    static let offsetTable = "PLStorageOperator_EventForward_TimeOffset"

    /// Hardware root nodes whose energy is the screen itself.
    static let displayRoots: Set<String> = ["DisplayDynamic", "SOCDisplay", "Display", "DisplayStatic"]
    /// Consumers below this share of total energy are folded into "Other processes".
    static let minShare = 0.001

    static let otherBundle = "powerkits.other-processes"
    static let hardwareBundle = "powerkits.unattributed-hardware"

    private struct Cell { var display = 0.0; var other = 0.0 }

    static func parse(databases: [URL]) throws -> ImportedDataset {
        // (endHourUTC, nodeName) -> energy split; (endHourUTC, bundle) -> (screen s, background s)
        var energy: [Int: [String: Cell]] = [:]
        var runTime: [Int: [String: (Double, Double)]] = [:]
        var notes: [String] = []
        var parsedAny = false

        // Newest database first, so an hour present in several logs is taken from the newest only.
        let ordered = databases.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for url in ordered {
            let db = try SQLiteDB(readOnly: url)
            let tables = db.tables
            guard tables.contains(energyTable), tables.contains(nodesTable) else { continue }
            parsedAny = true
            let offset = try timeOffset(db, tables: tables)

            var names: [Int: String] = [:]
            var roots: [Int: String] = [:]
            try db.forEach("SELECT ID, Name FROM \(nodesTable)") { r in
                if let id = r.int(0), let n = r.string(1) { names[id] = n; roots[id] = n }
            }

            var seenHere = Set<Int>()
            let known = Set(energy.keys)
            try db.forEach("""
                SELECT timestamp, NodeID, RootNodeID, Energy FROM \(energyTable)
                WHERE timeInterval = 3600 AND Energy > 0
                """) { r in
                guard let ts = r.double(0), let node = r.int(1), let e = r.double(3) else { return }
                let endHour = Int(((ts + offset) / 3600).rounded())
                guard !known.contains(endHour) else { return }
                seenHere.insert(endHour)
                let name = names[node] ?? "node-\(node)"
                let isDisplay = r.int(2).flatMap { roots[$0] }.map(displayRoots.contains) ?? false
                var cell = energy[endHour, default: [:]][name] ?? Cell()
                if isDisplay { cell.display += e / 1000 } else { cell.other += e / 1000 }   // µWh -> mWh
                energy[endHour, default: [:]][name] = cell
            }

            if tables.contains(runTimeTable) {
                try db.forEach("""
                    SELECT timestamp, BundleID, ScreenOnTime, BackgroundTime FROM \(runTimeTable)
                    WHERE timeInterval = 3600
                    """) { r in
                    guard let ts = r.double(0), let bundle = r.string(1) else { return }
                    let endHour = Int(((ts + offset) / 3600).rounded())
                    guard seenHere.contains(endHour) else { return }
                    let prev = runTime[endHour, default: [:]][bundle] ?? (0, 0)
                    runTime[endHour, default: [:]][bundle] = (prev.0 + (r.double(2) ?? 0), prev.1 + (r.double(3) ?? 0))
                }
            } else {
                notes.append("No app run-time table: foreground/background split unavailable.")
            }
        }

        guard parsedAny else {
            throw Failure(message: "This power log doesn't contain the per-app energy tables PowerKits reads. It may come from an unsupported iOS version.")
        }
        guard let firstEnd = energy.keys.min(), let lastEnd = energy.keys.max() else {
            throw Failure(message: "The power log has no hourly energy records yet.")
        }

        // Rows are keyed by hour *start*.
        let firstHour = firstEnd - 1
        let hourCount = lastEnd - firstEnd + 1

        // Choose consumers: anything ≥ minShare of the total, the rest folded together.
        var totals: [String: Double] = [:]
        for hour in energy.values { for (n, c) in hour { totals[bucketName(n), default: 0] += c.display + c.other } }
        let grand = totals.values.reduce(0, +)
        var kept = totals.filter { $0.value >= grand * minShare && $0.key != otherBundle }
            .sorted { $0.value > $1.value }.map(\.key)
        let needsOther = totals.contains { !kept.contains($0.key) }
        if needsOther { kept.append(otherBundle) }
        let index = Dictionary(uniqueKeysWithValues: kept.enumerated().map { ($0.element, $0.offset) })
        let n = kept.count

        var fg = [Float](repeating: 0, count: hourCount * n)
        var bg = [Float](repeating: 0, count: hourCount * n)
        var appScreen = [Float](repeating: 0, count: hourCount * n)
        var screen = [Float](repeating: 0, count: hourCount)
        var covered = [Float](repeating: 0, count: hourCount)

        for (endHour, nodes) in energy {
            let h = endHour - 1 - firstHour
            covered[h] = 60
            let times = runTime[endHour] ?? [:]
            screen[h] = Float(min(60, times.values.reduce(0) { $0 + $1.0 } / 60))
            for (name, cell) in nodes {
                let bucket = bucketName(name)
                let a = index[bucket] ?? index[otherBundle]!
                // On-screen / background seconds for this consumer (prefix match covers
                // e.g. com.apple.springboard -> com.apple.springboard.home-screen).
                var on = 0.0, off = 0.0
                for (bundle, t) in times where bundle == name || bundle.hasPrefix(name + ".") {
                    on += t.0; off += t.1
                }
                let share = on + off > 0 ? on / (on + off) : 0
                // Screen energy is foreground while the app was on screen; the rest splits by time.
                let f = (on > 0 ? cell.display : 0) + cell.other * share
                let b = (cell.display + cell.other) - f
                fg[h * n + a] += Float(f)
                bg[h * n + a] += Float(b)
                appScreen[h * n + a] += Float(min(60, on / 60))
            }
        }

        let missing = covered.filter { $0 == 0 }.count
        if missing > 0 { notes.append("\(missing) hour(s) have no records (device off or log gap).") }
        notes.append("Energy is iOS's own per-app accounting (µWh, hourly). Foreground/background is estimated from on-screen vs background run time.")
        notes.append("Older daily-only records are skipped; the timeline starts at the first hourly record.")

        return ImportedDataset(
            collectedAt: Date(timeIntervalSince1970: TimeInterval(lastEnd) * 3600),
            importedAt: .now, sourceName: "",
            firstHourUTC: firstHour, hourCount: hourCount, bundleIDs: kept,
            foreground: fg, background: bg, appScreenMinutes: appScreen,
            screenMinutes: screen, coveredMinutes: covered, notes: notes)
    }

    /// Groups raw node names: hardware root nodes with no owner become one "unattributed" bucket.
    static func bucketName(_ name: String) -> String {
        let hardware: Set<String> = ["CPU", "GPU", "DRAM", "BB", "BB-Standard", "BB-Pssi", "WiFi-Data", "WiFi-Idle",
                                     "APSOCBaseIOReport", "RestOfSOC", "Bluetooth", "BTIT", "SOCDisplay", "DisplayDynamic",
                                     "AudioSpeaker", "AudioCodec", "GPS", "ISP", "ANE", "VENC", "VDEC", "Torch", "Nfc"]
        return hardware.contains(name) ? hardwareBundle : name
    }

    /// Latest offset from the power log's clock to Unix time.
    private static func timeOffset(_ db: SQLiteDB, tables: Set<String>) throws -> Double {
        guard tables.contains(offsetTable),
              let row = try db.rows("SELECT system FROM \(offsetTable) ORDER BY ID DESC LIMIT 1").first,
              let off = row.double(0) else {
            throw Failure(message: "The power log has no clock offset table, so its times can't be decoded.")
        }
        return off
    }
}
