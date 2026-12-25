import Foundation

#if os(Linux)
    import CSQLite
#else
    import SQLite3
#endif

/// A short-lived connection is owned by one catalog operation. No SQLite pointers cross actors.
final class SQLiteConnection {
    enum Value {
        case text(String)
        case integer(Int64)
        case real(Double)
        case blob(Data)
        case null

        static func uuid(_ id: UUID?) -> Self { id.map { .text($0.uuidString) } ?? .null }
        static func number(_ number: Int?) -> Self { number.map { .integer(Int64($0)) } ?? .null }
        static func decimal(_ number: Double?) -> Self { number.map(Self.real) ?? .null }
        static func string(_ value: String?) -> Self { value.map(Self.text) ?? .null }
        static func encoded<T: Encodable>(_ value: T?) throws -> Self {
            guard let value else { return .null }
            return .blob(try JSONEncoder().encode(value))
        }
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func text(_ index: Int32) throws -> String {
            guard sqlite3_column_type(statement, index) == SQLITE_TEXT,
                let pointer = sqlite3_column_text(statement, index),
                let text = String(
                    bytes: UnsafeBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(statement, index))),
                    encoding: .utf8)
            else { throw CatalogError.invalidIndex }
            return text
        }

        func optionalText(_ index: Int32) throws -> String? {
            sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : try text(index)
        }

        func uuid(_ index: Int32) throws -> UUID {
            let value = try text(index)
            guard let id = UUID(uuidString: value), id.uuidString == value else { throw CatalogError.invalidIndex }
            return id
        }

        func optionalUUID(_ index: Int32) throws -> UUID? {
            sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : try uuid(index)
        }

        func integer(_ index: Int32) throws -> Int64 {
            guard sqlite3_column_type(statement, index) == SQLITE_INTEGER else { throw CatalogError.invalidIndex }
            return sqlite3_column_int64(statement, index)
        }

        func int(_ index: Int32) throws -> Int {
            guard let number = Int(exactly: try integer(index)) else { throw CatalogError.invalidIndex }
            return number
        }

        func optionalInt(_ index: Int32) throws -> Int? {
            sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : try int(index)
        }

        func real(_ index: Int32) throws -> Double {
            let kind = sqlite3_column_type(statement, index)
            guard kind == SQLITE_FLOAT || kind == SQLITE_INTEGER else { throw CatalogError.invalidIndex }
            let value = sqlite3_column_double(statement, index)
            guard value.isFinite else { throw CatalogError.invalidIndex }
            return value
        }

        func optionalReal(_ index: Int32) throws -> Double? {
            sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : try real(index)
        }

        func decode<T: Decodable>(_ type: T.Type, _ index: Int32) throws -> T {
            guard sqlite3_column_type(statement, index) == SQLITE_BLOB,
                let pointer = sqlite3_column_blob(statement, index)
            else { throw CatalogError.invalidIndex }
            let bytes = Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, index)))
            do { return try JSONDecoder().decode(type, from: bytes) } catch { throw CatalogError.invalidIndex }
        }

        func optionalDecode<T: Decodable>(_ type: T.Type, _ index: Int32) throws -> T? {
            sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : try decode(type, index)
        }
    }

    private let handle: OpaquePointer

    enum OpenMode {
        case existing, creating, readOnly

        var flags: Int32 {
            switch self {
            case .existing: SQLITE_OPEN_READWRITE
            case .creating: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
            case .readOnly: SQLITE_OPEN_READONLY
            }
        }
    }

    init(at url: URL, mode: OpenMode = .existing) throws {
        let flags = mode.flags | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
        var connection: OpaquePointer?
        let status = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return SQLITE_CANTOPEN }
            return sqlite3_open_v2(path, &connection, flags, nil)
        }
        guard status == SQLITE_OK, let connection else {
            if let connection { sqlite3_close(connection) }
            throw Self.error(status)
        }
        sqlite3_limit(connection, SQLITE_LIMIT_LENGTH, 16 * 1024 * 1024)
        let busy = sqlite3_busy_timeout(connection, 250)
        let setup = sqlite3_exec(
            connection, "PRAGMA foreign_keys = ON; PRAGMA trusted_schema = OFF; PRAGMA synchronous = FULL;", nil, nil,
            nil)
        guard busy == SQLITE_OK, setup == SQLITE_OK else {
            sqlite3_close(connection)
            throw Self.error(busy != SQLITE_OK ? busy : setup)
        }
        handle = connection
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String, _ values: [Value] = []) throws {
        try withStatement(sql, values) { statement in
            let status = sqlite3_step(statement)
            guard status == SQLITE_DONE else { throw Self.error(status) }
        }
    }

    func query<T>(_ sql: String, _ values: [Value] = [], read: (Row) throws -> T) throws -> [T] {
        try withStatement(sql, values) { statement in
            var rows: [T] = []
            while true {
                let status = sqlite3_step(statement)
                if status == SQLITE_DONE { return rows }
                guard status == SQLITE_ROW else { throw Self.error(status) }
                rows.append(try read(Row(statement: statement)))
            }
        }
    }

    func transaction<T>(writing: Bool = true, _ work: () throws -> T) throws -> T {
        try execute(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try work()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func withStatement<T>(_ sql: String, _ values: [Value], work: (OpaquePointer) throws -> T) throws -> T {
        var prepared: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &prepared, nil))
        guard let statement = prepared else { throw CatalogError.invalidIndex }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_parameter_count(statement) == values.count else { throw CatalogError.invalidIndex }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let text):
                guard let bytes = Int32(exactly: text.utf8.count) else { throw CatalogError.invalidIndex }
                result = text.withCString { sqlite3_bind_text(statement, index, $0, bytes, transient) }
            case .integer(let number): result = sqlite3_bind_int64(statement, index, number)
            case .real(let number): result = sqlite3_bind_double(statement, index, number)
            case .blob(let data):
                guard let bytes = Int32(exactly: data.count) else { throw CatalogError.invalidIndex }
                result = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, bytes, transient) }
            case .null: result = sqlite3_bind_null(statement, index)
            }
            try check(result)
        }
        return try work(statement)
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else { throw Self.error(code) }
    }

    /// Do not expose SQLite diagnostics containing paths or catalog contents.
    private static func error(_ code: Int32) -> CatalogError {
        switch code & 0xFF {
        case SQLITE_BUSY, SQLITE_LOCKED: .storageBusy
        case SQLITE_FULL, SQLITE_IOERR, SQLITE_CANTOPEN, SQLITE_READONLY, SQLITE_NOMEM, SQLITE_PERM: .storageUnavailable
        default: .invalidIndex
        }
    }
}
