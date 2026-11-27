import Foundation
import SQLite3

/// Tiny read-only wrapper over the system SQLite library.
final class SQLiteDB {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private var db: OpaquePointer?

    /// Opens `url` read-only and immutable, so SQLite never creates -wal/-shm files beside it.
    init(readOnly url: URL) throws {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        comps.scheme = "file"
        comps.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        let uri = comps.string ?? "file:\(url.path)?immutable=1"
        let rc = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard rc == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            sqlite3_close(db)
            throw Failure(message: "Couldn't open database: \(msg)")
        }
    }

    deinit { sqlite3_close(db) }

    var tables: Set<String> {
        (try? rows("SELECT name FROM sqlite_master WHERE type IN ('table','view')").compactMap { $0.string(0) })
            .map(Set.init) ?? []
    }

    func columns(of table: String) -> Set<String> {
        (try? rows("PRAGMA table_info(\"\(table)\")").compactMap { $0.string(1) }).map(Set.init) ?? []
    }

    /// Runs `sql` and calls `body` for every row.
    func forEach(_ sql: String, _ body: (Row) throws -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw Failure(message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw Failure(message: String(cString: sqlite3_errmsg(db))) }
            try body(Row(stmt: stmt))
        }
    }

    func rows(_ sql: String) throws -> [MaterializedRow] {
        var out: [MaterializedRow] = []
        try forEach(sql) { r in out.append(MaterializedRow(values: (0..<r.count).map { r.value($0) })) }
        return out
    }

    struct Row {
        let stmt: OpaquePointer?
        var count: Int { Int(sqlite3_column_count(stmt)) }
        func isNull(_ i: Int) -> Bool { sqlite3_column_type(stmt, Int32(i)) == SQLITE_NULL }
        func double(_ i: Int) -> Double? { isNull(i) ? nil : sqlite3_column_double(stmt, Int32(i)) }
        func int(_ i: Int) -> Int? { isNull(i) ? nil : Int(sqlite3_column_int64(stmt, Int32(i))) }
        func string(_ i: Int) -> String? {
            guard !isNull(i), let c = sqlite3_column_text(stmt, Int32(i)) else { return nil }
            return String(cString: c)
        }
        func value(_ i: Int) -> Value {
            switch sqlite3_column_type(stmt, Int32(i)) {
            case SQLITE_INTEGER: .int(Int(sqlite3_column_int64(stmt, Int32(i))))
            case SQLITE_FLOAT: .double(sqlite3_column_double(stmt, Int32(i)))
            case SQLITE_TEXT: .text(string(i) ?? "")
            default: .null
            }
        }
    }

    enum Value: Sendable {
        case int(Int), double(Double), text(String), null
    }

    struct MaterializedRow: Sendable {
        let values: [Value]
        func string(_ i: Int) -> String? { if case .text(let s) = values[i] { return s }; return nil }
        func double(_ i: Int) -> Double? {
            switch values[i] {
            case .int(let v): Double(v)
            case .double(let v): v
            default: nil
            }
        }
    }
}
