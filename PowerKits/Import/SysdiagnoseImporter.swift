import Foundation

/// Turns a sysdiagnose archive (or a bare `.PLSQL` power log) into an `ImportedDataset`.
enum SysdiagnoseImporter {
    /// Parses `url`. Runs synchronously; call it off the main thread.
    static func parse(_ url: URL, progress: ((Double) -> Void)? = nil) throws -> ImportedDataset {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("powerkits-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let databases: [URL]
        switch SysdiagnoseArchive.kind(of: url) {
        case .sqlite:
            databases = [url]
        case .gzip, .tar:
            databases = Array(try SysdiagnoseArchive.extract(from: url, to: work, wanted: isPowerLog, progress: progress).values)
        case .unknown:
            throw SysdiagnoseArchive.Failure.notGzip
        }
        guard !databases.isEmpty else { throw SysdiagnoseArchive.Failure.nothingFound }
        var dataset = try PowerLogParser.parse(databases: databases)
        dataset.sourceName = url.lastPathComponent
        return dataset
    }

    /// Power-log databases inside a sysdiagnose, e.g. `logs/powerlogs/powerlog_2026-11-27_….PLSQL`
    /// (older rotated logs may be gzipped).
    static func isPowerLog(_ path: String) -> Bool {
        let p = path.lowercased()
        return p.contains("powerlog") && (p.hasSuffix(".plsql") || p.hasSuffix(".plsql.gz"))
    }
}
