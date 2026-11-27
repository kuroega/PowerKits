import Compression
import Foundation

/// Streams files out of a sysdiagnose `.tar.gz` (or plain `.tar`) without
/// unpacking the whole archive, which is typically several hundred MB.
enum SysdiagnoseArchive {
    enum Failure: LocalizedError {
        case unreadable
        case notGzip
        case corrupt(String)
        case nothingFound

        var errorDescription: String? {
            switch self {
            case .unreadable: "The file couldn't be read."
            case .notGzip: "This isn't a gzip archive."
            case .corrupt(let why): "The archive looks damaged (\(why))."
            case .nothingFound: "No power log was found in this archive. Make sure it's an iPhone sysdiagnose (sysdiagnose_….tar.gz)."
            }
        }
    }

    enum Kind { case gzip, tar, sqlite, unknown }

    /// Identifies a file by its magic bytes.
    static func kind(of url: URL) -> Kind {
        guard let h = try? FileHandle(forReadingFrom: url) else { return .unknown }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 512)) ?? Data()
        if head.count >= 2, head[0] == 0x1F, head[1] == 0x8B { return .gzip }
        if head.starts(with: Data("SQLite format 3\u{0}".utf8)) { return .sqlite }
        if head.count >= 262, String(data: head[257..<262], encoding: .ascii) == "ustar" { return .tar }
        return .unknown
    }

    /// Extracts every archive entry whose path satisfies `wanted` into `directory`.
    /// Gzipped entries (e.g. rotated `*.PLSQL.gz` logs) are decompressed too.
    /// - Returns: The extracted files, keyed by their path inside the archive.
    static func extract(from url: URL, to directory: URL,
                        wanted: (String) -> Bool,
                        progress: ((Double) -> Void)? = nil) throws -> [String: URL] {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw Failure.unreadable }
        defer { try? handle.close() }

        var read = 0
        let source: (Int) throws -> Data?
        switch kind(of: url) {
        case .gzip:
            let header = try gzipHeaderLength(handle)
            try handle.seek(toOffset: UInt64(header))
            read = header
            let filter = try InputFilter<Data>(.decompress, using: .zlib, bufferCapacity: 1 << 20) { n in
                let d = try handle.read(upToCount: n)
                read += d?.count ?? 0
                if size > 0 { progress?(min(1, Double(read) / Double(size))) }
                return d
            }
            source = { try filter.readData(ofLength: $0) }
        case .tar:
            source = { n in
                let d = try handle.read(upToCount: n)
                read += d?.count ?? 0
                if size > 0 { progress?(min(1, Double(read) / Double(size))) }
                return d
            }
        default:
            throw Failure.notGzip
        }

        var tar = TarReader(source: source)
        var out: [String: URL] = [:]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        while let entry = try tar.next() {
            guard entry.isFile, wanted(entry.path) else { try tar.skip(entry); continue }
            let name = (entry.path as NSString).lastPathComponent
            var dest = directory.appendingPathComponent(name)
            try tar.write(entry, to: dest)
            if name.hasSuffix(".gz") {
                let unpacked = directory.appendingPathComponent(String(name.dropLast(3)))
                try gunzip(dest, to: unpacked)
                try? FileManager.default.removeItem(at: dest)
                dest = unpacked
            }
            out[entry.path] = dest
        }
        progress?(1)
        return out
    }

    /// Decompresses a single-member `.gz` file.
    static func gunzip(_ src: URL, to dst: URL) throws {
        let h = try FileHandle(forReadingFrom: src)
        defer { try? h.close() }
        try h.seek(toOffset: UInt64(try gzipHeaderLength(h)))
        let filter = try InputFilter<Data>(.decompress, using: .zlib, bufferCapacity: 1 << 20) { try h.read(upToCount: $0) }
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let w = try FileHandle(forWritingTo: dst)
        defer { try? w.close() }
        while let chunk = try filter.readData(ofLength: 1 << 20), !chunk.isEmpty { try w.write(contentsOf: chunk) }
    }

    /// Length of the gzip member header (RFC 1952), after which raw DEFLATE data starts.
    static func gzipHeaderLength(_ h: FileHandle) throws -> Int {
        try h.seek(toOffset: 0)
        guard let head = try h.read(upToCount: 64 * 1024), head.count >= 10,
              head[0] == 0x1F, head[1] == 0x8B, head[2] == 8 else { throw Failure.notGzip }
        let flags = head[3]
        var i = 10
        if flags & 0x04 != 0 {                     // FEXTRA
            guard head.count >= i + 2 else { throw Failure.corrupt("header") }
            i += 2 + Int(head[i]) + Int(head[i + 1]) << 8
        }
        for bit: UInt8 in [0x08, 0x10] where flags & bit != 0 {   // FNAME, FCOMMENT (zero-terminated)
            while i < head.count, head[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 0x02 != 0 { i += 2 }            // FHCRC
        guard i < head.count else { throw Failure.corrupt("header") }
        return i
    }
}

/// Minimal streaming reader for POSIX ustar archives, with pax and GNU long-name support.
struct TarReader {
    struct Entry {
        let path: String
        let size: Int
        let isFile: Bool
    }

    private let source: (Int) throws -> Data?
    private var buffer = Data()
    private var eof = false

    init(source: @escaping (Int) throws -> Data?) { self.source = source }

    /// Returns the next entry header, or nil at the end of the archive.
    mutating func next() throws -> Entry? {
        var longName: String?
        while true {
            guard let block = try take(512) else { return nil }
            if block.allSatisfy({ $0 == 0 }) { return nil }       // end-of-archive marker
            let type = block[156]
            let size = Self.octal(block[124..<136])
            var name = Self.string(block[0..<100])
            let prefix = Self.string(block[345..<500])
            if !prefix.isEmpty, block[257..<262].elementsEqual("ustar".utf8) { name = prefix + "/" + name }

            switch type {
            case UInt8(ascii: "L"):                                // GNU long name: data is the name
                guard let data = try take(Self.padded(size)) else { return nil }
                longName = Self.string(data.prefix(size))
            case UInt8(ascii: "x"):                                // pax extended header for next entry
                guard let data = try take(Self.padded(size)) else { return nil }
                if let path = Self.paxPath(data.prefix(size)) { longName = path }
            case UInt8(ascii: "g"):                                // pax global header: ignore
                _ = try take(Self.padded(size))
            default:
                let isFile = type == 0 || type == UInt8(ascii: "0") || type == UInt8(ascii: "7")
                return Entry(path: longName ?? name, size: isFile ? size : 0, isFile: isFile)
            }
        }
    }

    mutating func skip(_ e: Entry) throws {
        var remaining = Self.padded(e.size)
        while remaining > 0 {
            let n = min(remaining, 1 << 20)
            guard try take(n) != nil else { throw SysdiagnoseArchive.Failure.corrupt("truncated entry") }
            remaining -= n
        }
    }

    mutating func write(_ e: Entry, to url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let w = try FileHandle(forWritingTo: url)
        defer { try? w.close() }
        var remaining = e.size
        while remaining > 0 {
            let n = min(remaining, 1 << 20)
            guard let chunk = try take(n) else { throw SysdiagnoseArchive.Failure.corrupt("truncated \(e.path)") }
            try w.write(contentsOf: chunk)
            remaining -= n
        }
        let pad = Self.padded(e.size) - e.size
        if pad > 0 { _ = try take(pad) }
    }

    // MARK: Buffering

    private var offset = 0

    /// Returns exactly `n` bytes, or nil if the stream ends first.
    /// Uses a read offset instead of `removeFirst` so headers don't copy the whole buffer.
    private mutating func take(_ n: Int) throws -> Data? {
        while buffer.count - offset < n, !eof {
            if offset > 0 {                                   // compact before growing
                buffer = Data(buffer[(buffer.startIndex + offset)...])
                offset = 0
            }
            if let chunk = try source(max(n - buffer.count, 1 << 20)), !chunk.isEmpty {
                buffer.append(chunk)
            } else {
                eof = true
            }
        }
        guard buffer.count - offset >= n else { return nil }
        let start = buffer.startIndex + offset
        let out = Data(buffer[start..<(start + n)])
        offset += n
        return out
    }

    // MARK: Field parsing

    static func padded(_ n: Int) -> Int { (n + 511) / 512 * 512 }

    static func string(_ d: Data) -> String {
        let bytes = d.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func octal(_ d: Data) -> Int {
        // GNU base-256 encoding for very large files.
        if let first = d.first, first & 0x80 != 0 {
            return d.dropFirst().reduce(Int(first & 0x7F)) { $0 << 8 | Int($1) }
        }
        let s = string(d).trimmingCharacters(in: .whitespaces)
        return Int(s, radix: 8) ?? 0
    }

    /// Reads `path=` from pax records of the form "<len> <key>=<value>\n".
    static func paxPath(_ d: Data) -> String? {
        let text = String(decoding: d, as: UTF8.self)
        for line in text.split(separator: "\n") {
            guard let space = line.firstIndex(of: " ") else { continue }
            let record = line[line.index(after: space)...]
            if record.hasPrefix("path=") { return String(record.dropFirst(5)) }
        }
        return nil
    }
}
