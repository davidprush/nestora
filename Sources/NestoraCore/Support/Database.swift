// A thin SQLite wrapper. Every value is bound, never spliced into the statement.
import Foundation
import CSystem

public final class Database {
    public enum Value { case int(Int), real(Double), text(String), null
        public var string: String? { switch self { case .text(let s): return s; case .int(let i): return String(i); case .real(let d): return String(d); case .null: return nil } }
        public var int: Int { switch self { case .int(let i): return i; case .real(let d): return Int(d); case .text(let s): return Int(s) ?? 0; case .null: return 0 } }
    }
    private var db: OpaquePointer?
    private let lock = NSLock()
    public init(_ path: String) throws {
        try FS.mkdirs(path.parentRel)
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw NestoraError(.invalid, "Cannot open the index \(path.baseName).") }
        sqlite3_busy_timeout(db, 30000)
        try? run("PRAGMA journal_mode = WAL")
    }
    deinit { sqlite3_close(db) }
    @discardableResult
    public func run(_ sql: String, _ args: [Value] = []) throws -> [[Value]] {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw fail() }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(st, n, Int64(v))
            case .real(let v): sqlite3_bind_double(st, n, v)
            case .text(let v): _ = ns_bind_text(st, n, v)
            case .null: sqlite3_bind_null(st, n)
            }
        }
        var rows: [[Value]] = []
        while true {
            let r = sqlite3_step(st)
            if r == SQLITE_DONE { return rows }
            guard r == SQLITE_ROW else { throw fail() }
            rows.append((0..<sqlite3_column_count(st)).map { c in
                switch sqlite3_column_type(st, c) {
                case SQLITE_INTEGER: return .int(Int(sqlite3_column_int64(st, c)))
                case SQLITE_FLOAT: return .real(sqlite3_column_double(st, c))
                case SQLITE_NULL: return .null
                default: return .text(String(cString: sqlite3_column_text(st, c)))
                }
            })
        }
    }
    public func transaction(_ f: () throws -> Void) throws {
        try run("BEGIN")
        do { try f(); try run("COMMIT") } catch { try? run("ROLLBACK"); throw error }
    }
    private func fail() -> NestoraError { NestoraError(.invalid, "Index error: \(String(cString: sqlite3_errmsg(db))).") }
}
