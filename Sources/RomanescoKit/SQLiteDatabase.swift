import Foundation
import SQLite3

/// Actor-confined SQLite connection used by the durable repository.
///
/// This type intentionally has no `Sendable` conformance. Its owner is
/// responsible for keeping the connection and every prepared statement on one
/// actor. SQL text, bound values, and SQLite's diagnostic strings are never
/// included in surfaced errors because they can contain user-authored data.
final class SQLiteDatabase {
    private var connection: OpaquePointer?

    init(url: URL, configureForApplicationStorage: Bool = true) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(url.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            if let opened { sqlite3_close_v2(opened) }
            throw Self.failure(code: result, operation: "open")
        }
        connection = opened
        sqlite3_extended_result_codes(opened, 1)

        do {
            let timeoutResult = sqlite3_busy_timeout(opened, 5_000)
            guard timeoutResult == SQLITE_OK else {
                throw Self.failure(code: timeoutResult, operation: "configure")
            }
            try execute("PRAGMA foreign_keys = ON")
            guard try scalarInt64("PRAGMA foreign_keys") == 1 else {
                throw Self.failure(code: SQLITE_ERROR, operation: "configure")
            }

            if configureForApplicationStorage {
                let mode = try scalarText("PRAGMA journal_mode = WAL")?.lowercased()
                guard mode == "wal" else {
                    throw Self.failure(code: SQLITE_ERROR, operation: "configure")
                }
                try execute("PRAGMA synchronous = FULL")
            }
        } catch {
            sqlite3_close_v2(opened)
            connection = nil
            throw error
        }
    }

    deinit {
        close()
    }

    func close() {
        guard let connection else { return }
        sqlite3_close_v2(connection)
        self.connection = nil
    }

    func execute(_ sql: String) throws {
        let connection = try requiredConnection()
        var message: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(connection, sql, nil, nil, &message)
        if let message { sqlite3_free(message) }
        guard result == SQLITE_OK else {
            throw Self.failure(code: result, operation: "execute")
        }
    }

    func execute(
        _ sql: String,
        bind: (SQLiteStatement) throws -> Void
    ) throws {
        let statement = try prepare(sql)
        try bind(statement)
        guard try !statement.step() else {
            throw Self.failure(code: SQLITE_MISUSE, operation: "execute")
        }
    }

    func prepare(_ sql: String) throws -> SQLiteStatement {
        try SQLiteStatement(connection: requiredConnection(), sql: sql)
    }

    func query(
        _ sql: String,
        bind: ((SQLiteStatement) throws -> Void)? = nil,
        row: (SQLiteStatement) throws -> Void
    ) throws {
        let statement = try prepare(sql)
        try bind?(statement)
        while try statement.step() {
            try row(statement)
        }
    }

    func transaction<T>(readOnly: Bool = false, _ body: () throws -> T) throws -> T {
        try execute(readOnly ? "BEGIN DEFERRED" : "BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            // Preserve the original error. A failed rollback leaves the
            // connection unusable for subsequent work, which will surface on
            // the next operation rather than hiding the initiating failure.
            try? execute("ROLLBACK")
            throw error
        }
    }

    var userVersion: Int {
        get throws {
            Int(try scalarInt64("PRAGMA user_version") ?? 0)
        }
    }

    func setUserVersion(_ value: Int) throws {
        guard value >= 0 else {
            throw Self.failure(code: SQLITE_RANGE, operation: "configure")
        }
        try execute("PRAGMA user_version = \(value)")
    }

    /// Returns `true` only when SQLite reports that every checked page is OK.
    func quickCheck() throws -> Bool {
        var results: [String] = []
        try query("PRAGMA quick_check") { statement in
            if let value = statement.text(at: 0) { results.append(value) }
        }
        return results.count == 1 && results[0].lowercased() == "ok"
    }

    /// Returns `true` when no declared foreign-key relationship is violated.
    func foreignKeyCheck() throws -> Bool {
        var hasViolation = false
        try query("PRAGMA foreign_key_check") { _ in hasViolation = true }
        return !hasViolation
    }

    /// Checkpoints all committed WAL frames and truncates the sidecar.
    func checkpoint() throws {
        let connection = try requiredConnection()
        var logFrames: Int32 = 0
        var checkpointedFrames: Int32 = 0
        let result = sqlite3_wal_checkpoint_v2(
            connection,
            nil,
            SQLITE_CHECKPOINT_TRUNCATE,
            &logFrames,
            &checkpointedFrames
        )
        guard result == SQLITE_OK else {
            throw Self.failure(code: result, operation: "checkpoint")
        }
    }

    func scalarInt64(_ sql: String) throws -> Int64? {
        let statement = try prepare(sql)
        guard try statement.step() else { return nil }
        return statement.isNull(at: 0) ? nil : statement.int64(at: 0)
    }

    func scalarText(_ sql: String) throws -> String? {
        let statement = try prepare(sql)
        guard try statement.step() else { return nil }
        return statement.text(at: 0)
    }

    private func requiredConnection() throws -> OpaquePointer {
        guard let connection else {
            throw Self.failure(code: SQLITE_MISUSE, operation: "access")
        }
        return connection
    }

    fileprivate static func failure(code: Int32, operation: String) -> DomainError {
        DomainError.storage("The local database could not complete the \(operation) operation (SQLite code \(code)).")
    }
}

final class SQLiteStatement {
    private var statement: OpaquePointer?

    fileprivate init(connection: OpaquePointer, sql: String) throws {
        var prepared: OpaquePointer?
        let result = sqlite3_prepare_v2(connection, sql, -1, &prepared, nil)
        guard result == SQLITE_OK, let prepared else {
            if let prepared { sqlite3_finalize(prepared) }
            throw SQLiteDatabase.failure(code: result, operation: "prepare")
        }
        statement = prepared
    }

    deinit {
        if let statement { sqlite3_finalize(statement) }
    }

    func reset() throws {
        let statement = try requiredStatement()
        let resetResult = sqlite3_reset(statement)
        guard resetResult == SQLITE_OK else {
            throw SQLiteDatabase.failure(code: resetResult, operation: "reset")
        }
        let clearResult = sqlite3_clear_bindings(statement)
        guard clearResult == SQLITE_OK else {
            throw SQLiteDatabase.failure(code: clearResult, operation: "reset")
        }
    }

    func bindNull(at index: Int32) throws {
        try check(sqlite3_bind_null(try requiredStatement(), index), operation: "bind")
    }

    func bind(_ value: String, at index: Int32) throws {
        let result = value.withCString { pointer in
            sqlite3_bind_text(statement, index, pointer, -1, sqliteTransient)
        }
        try check(result, operation: "bind")
    }

    func bind(_ value: Int64, at index: Int32) throws {
        try check(sqlite3_bind_int64(try requiredStatement(), index, value), operation: "bind")
    }

    func bind(_ value: Double, at index: Int32) throws {
        try check(sqlite3_bind_double(try requiredStatement(), index, value), operation: "bind")
    }

    func bind(_ value: Data, at index: Int32) throws {
        let statement = try requiredStatement()
        let result: Int32
        if value.isEmpty {
            result = sqlite3_bind_zeroblob(statement, index, 0)
        } else {
            result = value.withUnsafeBytes { bytes in
                sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(bytes.count), sqliteTransient)
            }
        }
        try check(result, operation: "bind")
    }

    /// Advances the statement. Returns `true` for a row and `false` at end.
    func step() throws -> Bool {
        let result = sqlite3_step(try requiredStatement())
        switch result {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw SQLiteDatabase.failure(code: result, operation: "step")
        }
    }

    var columnCount: Int32 {
        guard let statement else { return 0 }
        return sqlite3_column_count(statement)
    }

    func columnName(at index: Int32) -> String? {
        guard let statement, let value = sqlite3_column_name(statement, index) else { return nil }
        return String(cString: value)
    }

    func isNull(at index: Int32) -> Bool {
        guard let statement else { return true }
        return sqlite3_column_type(statement, index) == SQLITE_NULL
    }

    func text(at index: Int32) -> String? {
        guard let statement, sqlite3_column_type(statement, index) != SQLITE_NULL,
              let value = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: value)
    }

    func int64(at index: Int32) -> Int64 {
        guard let statement else { return 0 }
        return sqlite3_column_int64(statement, index)
    }

    func double(at index: Int32) -> Double {
        guard let statement else { return 0 }
        return sqlite3_column_double(statement, index)
    }

    func data(at index: Int32) -> Data? {
        guard let statement, sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        let count = Int(sqlite3_column_bytes(statement, index))
        guard count > 0 else { return Data() }
        guard let bytes = sqlite3_column_blob(statement, index) else { return nil }
        return Data(bytes: bytes, count: count)
    }

    private func requiredStatement() throws -> OpaquePointer {
        guard let statement else {
            throw SQLiteDatabase.failure(code: SQLITE_MISUSE, operation: "statement access")
        }
        return statement
    }

    private func check(_ result: Int32, operation: String) throws {
        guard result == SQLITE_OK else {
            throw SQLiteDatabase.failure(code: result, operation: operation)
        }
    }
}

private var sqliteTransient: sqlite3_destructor_type {
    unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}
