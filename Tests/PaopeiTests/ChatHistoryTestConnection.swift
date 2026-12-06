import Foundation
import SQLite3

/// A second SQLite connection for deterministic writer contention and old/damaged archive fixtures.
final class ChatHistoryTestConnection {
    private let connection: OpaquePointer

    init(directory: URL) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(directory.appending(path: "history.sqlite3").path, &handle, SQLITE_OPEN_READWRITE, nil)
        guard result == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw NSError(domain: "SQLiteTests", code: Int(result))
        }
        connection = handle
    }

    deinit { sqlite3_close(connection) }

    func execute(_ sql: String) throws {
        let result = sqlite3_exec(connection, sql, nil, nil, nil)
        if result != SQLITE_OK {
            throw NSError(domain: "SQLiteTests", code: Int(result),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(connection))])
        }
    }
}
