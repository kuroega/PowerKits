import Foundation

/// Per-app hourly energy parsed from one or more iPhone power logs.
struct ImportedDataset: Codable, Sendable, Equatable {
    static let currentVersion = 1

    var version = Self.currentVersion
    /// When the newest sysdiagnose was taken (the newest power-log timestamp).
    var collectedAt: Date
    var importedAt: Date
    var sourceName: String
    /// First row as an absolute UTC hour index (seconds since 1970 / 3600).
    var firstHourUTC: Int
    var hourCount: Int
    var bundleIDs: [String]
    /// `[hour * apps + app]`, mWh.
    var foreground: [Float]
    var background: [Float]
    /// `[hour * apps + app]`, minutes on screen.
    var appScreenMinutes: [Float]
    /// Per hour: minutes the screen was on, minutes covered by the log.
    var screenMinutes: [Float]
    var coveredMinutes: [Float]
    /// Human-readable caveats from the parser.
    var notes: [String] = []

    var appCount: Int { bundleIDs.count }
    var range: DateInterval {
        DateInterval(start: Date(timeIntervalSince1970: TimeInterval(firstHourUTC) * 3600),
                     duration: TimeInterval(hourCount) * 3600)
    }
    var totalEnergy: Double { zip(foreground, background).reduce(0) { $0 + Double($1.0 + $1.1) } }

    func hourStart(_ h: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(firstHourUTC + h) * 3600) }

    // MARK: Merging

    /// Combines this (older) data with `newer`, so the timeline keeps growing past the
    /// ~2 weeks iOS retains. Where both cover an hour, `newer` wins.
    func merged(with newer: ImportedDataset) -> ImportedDataset {
        let first = min(firstHourUTC, newer.firstHourUTC)
        let end = max(firstHourUTC + hourCount, newer.firstHourUTC + newer.hourCount)
        let hours = end - first

        // Union of consumers, biggest first, "Other processes" last.
        var totals: [String: Double] = [:]
        for d in [self, newer] {
            for (a, id) in d.bundleIDs.enumerated() {
                for h in 0..<d.hourCount {
                    totals[id, default: 0] += Double(d.foreground[h * d.appCount + a] + d.background[h * d.appCount + a])
                }
            }
        }
        let other = PowerLogParser.otherBundle
        let ids = totals.keys.filter { $0 != other }.sorted { (totals[$0]!, $1) > (totals[$1]!, $0) }
            + (totals[other] != nil ? [other] : [])
        let index = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
        let n = ids.count

        var out = ImportedDataset(
            collectedAt: max(collectedAt, newer.collectedAt), importedAt: newer.importedAt,
            sourceName: newer.sourceName, firstHourUTC: first, hourCount: hours, bundleIDs: ids,
            foreground: .init(repeating: 0, count: hours * n), background: .init(repeating: 0, count: hours * n),
            appScreenMinutes: .init(repeating: 0, count: hours * n),
            screenMinutes: .init(repeating: 0, count: hours), coveredMinutes: .init(repeating: 0, count: hours))

        // Older first, then newer overwrites every hour it actually covers.
        for d in [self, newer] {
            let map = d.bundleIDs.map { index[$0]! }
            for h in 0..<d.hourCount where d.coveredMinutes[h] > 0 {
                let dst = d.firstHourUTC + h - first
                for a in 0..<n {
                    out.foreground[dst * n + a] = 0
                    out.background[dst * n + a] = 0
                    out.appScreenMinutes[dst * n + a] = 0
                }
                for (a, to) in map.enumerated() {
                    out.foreground[dst * n + to] += d.foreground[h * d.appCount + a]
                    out.background[dst * n + to] += d.background[h * d.appCount + a]
                    out.appScreenMinutes[dst * n + to] += d.appScreenMinutes[h * d.appCount + a]
                }
                out.screenMinutes[dst] = d.screenMinutes[h]
                out.coveredMinutes[dst] = d.coveredMinutes[h]
            }
        }

        let missing = out.coveredMinutes.filter { $0 == 0 }.count
        out.notes = newer.notes.filter { !$0.contains("hour(s) have no records") }
        if missing > 0 { out.notes.insert("\(missing) hour(s) have no records (iPhone off, or a gap between collections).", at: 0) }
        return out
    }

    // MARK: Persistence

    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PowerKits", isDirectory: true)
            .appendingPathComponent("iphone-powerlog.json")
    }

    func save(to url: URL = Self.defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static func load(from url: URL = Self.defaultURL) -> ImportedDataset? {
        guard let data = try? Data(contentsOf: url),
              let d = try? JSONDecoder().decode(ImportedDataset.self, from: data),
              d.version == currentVersion else { return nil }
        return d
    }

    static func delete(at url: URL = Self.defaultURL) { try? FileManager.default.removeItem(at: url) }
}
