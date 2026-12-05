import Foundation
import SQLite3

/// One local database for all articles. Each change touches only the affected conversation or message.
final class ChatHistoryStore {
    private let directory: URL
    private let now: () -> Date
    private var database: OpaquePointer?
    private var lastCleanup: Date?
    private var lastReadVersion: Int64?

    /// Also accounts for edits made by a second running copy of the app.
    func needsRefresh() throws -> Bool {
        guard database != nil, let lastCleanup,
              Calendar.current.isDate(lastCleanup, inSameDayAs: now()) else { return true }
        return try dataVersion() != lastReadVersion
    }

    private func dataVersion() throws -> Int64 {
        var version: Int64 = 0
        try run("PRAGMA data_version") { version = sqlite3_column_int64($0, 0) }
        return version
    }

    private static let retention: TimeInterval = 365 * 24 * 60 * 60

    init(
        directory: URL = URL.applicationSupportDirectory.appending(path: "Paopei/ChatHistory", directoryHint: .isDirectory),
        now: @escaping () -> Date = Date.init
    ) {
        self.directory = directory
        self.now = now
    }

    deinit { sqlite3_close(database) }

    func cleanUpIfPresent() throws {
        if FileManager.default.fileExists(atPath: databaseURL.path) { try prepare() }
    }

    func load(for article: URL) throws -> (sessions: [ChatSession], selectedID: UUID) {
        try prepare()
        return try transaction { try read(article) }
    }

    private func read(_ article: URL) throws -> (sessions: [ChatSession], selectedID: UUID) {
        let path = key(article)
        var sessions: [ChatSession] = []
        var selectedID: UUID?
        var indices: [String: Int] = [:]
        try run("SELECT id, selected FROM sessions WHERE article = ? ORDER BY rowid", [path]) { row in
            let rawID = String(cString: sqlite3_column_text(row, 0))
            guard let id = UUID(uuidString: rawID) else { throw CocoaError(.fileReadCorruptFile) }
            indices[rawID] = sessions.count
            sessions.append(ChatSession(id: id))
            if sqlite3_column_int(row, 1) != 0 { selectedID = id }
        }
        try run("""
            SELECT m.session, m.payload FROM messages m JOIN sessions s ON s.id = m.session
            WHERE s.article = ? ORDER BY m.rowid
            """, [path]) { row in
            let sessionID = String(cString: sqlite3_column_text(row, 0))
            guard let index = indices[sessionID], let bytes = sqlite3_column_blob(row, 1) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let payload = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 1)))
            let message = try PropertyListDecoder().decode(ChatMessage.self, from: payload)
            sessions[index].messages.append(message)
            if message.role == .user, sessions[index].title == ChatSession.defaultTitle {
                sessions[index].setTitle(from: message.text)
            }
        }
        if sessions.isEmpty {
            let session = ChatSession()
            try insert(session.id, article: article)
            sessions.append(session)
        }
        lastReadVersion = try dataVersion()
        return (sessions, selectedID ?? sessions[0].id)
    }

    func create(_ id: UUID, for article: URL) throws {
        try prepare()
        try transaction {
            try insert(id, article: article)
            try markSelected(id, article: article)
        }
    }

    func select(_ id: UUID, for article: URL) throws {
        try prepare()
        try markSelected(id, article: article)
    }

    func save(_ message: ChatMessage, in session: UUID) throws {
        try prepare()
        let payload = try PropertyListEncoder().encode(message)
        try run("""
            INSERT INTO messages (id, session, created, payload) VALUES (?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET payload = excluded.payload
            """, [.text(message.id.uuidString), .text(session.uuidString), .number(now().timeIntervalSince1970), .blob(payload)])
    }

    func removeMessage(_ id: UUID) throws {
        try prepare()
        try run("DELETE FROM messages WHERE id = ?", [.text(id.uuidString)])
    }

    func delete(_ id: UUID, selecting replacement: UUID?, for article: URL) throws -> (sessions: [ChatSession], selectedID: UUID) {
        try prepare()
        // Loading the replacement in the same transaction also sees conversations created by another window.
        return try transaction {
            try run("DELETE FROM sessions WHERE id = ? AND article = ?", [.text(id.uuidString), key(article)])
            if let replacement { try markSelected(replacement, article: article) }
            return try read(article)
        }
    }

    func deleteHistory(for article: URL) throws {
        try prepare()
        try run("DELETE FROM sessions WHERE article = ?", [key(article)])
    }

    private func insert(_ id: UUID, article: URL) throws {
        try run("INSERT INTO sessions (id, article, created, selected) VALUES (?, ?, ?, 0)",
                [.text(id.uuidString), key(article), .number(now().timeIntervalSince1970)])
    }

    private func markSelected(_ id: UUID, article: URL) throws {
        try run("UPDATE sessions SET selected = (id = ?) WHERE article = ?", [.text(id.uuidString), key(article)])
    }

    private func key(_ article: URL) -> Value { .text(article.standardizedFileURL.path) }
    private var databaseURL: URL { directory.appending(path: "history.sqlite3") }

    private func prepare() throws {
        if database == nil {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                   attributes: [.posixPermissions: 0o700])
            guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
                let failure = error()
                sqlite3_close(database)
                database = nil
                throw failure
            }
            do {
                sqlite3_busy_timeout(database, 2_000)
                try run("PRAGMA foreign_keys = ON")
                try run("CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, article TEXT NOT NULL, created REAL NOT NULL, selected INTEGER NOT NULL)")
                try run("CREATE INDEX IF NOT EXISTS session_article ON sessions(article)")
                try run("""
                    CREATE TABLE IF NOT EXISTS messages (
                        id TEXT PRIMARY KEY, session TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                        created REAL NOT NULL, payload BLOB NOT NULL)
                    """)
                try run("CREATE INDEX IF NOT EXISTS message_session ON messages(session)")
                try run("CREATE INDEX IF NOT EXISTS message_created ON messages(created)")
            } catch {
                sqlite3_close(database)
                database = nil
                throw error
            }
        }
        let date = now()
        guard lastCleanup.map({ !Calendar.current.isDate($0, inSameDayAs: date) }) ?? true else { return }
        let cutoff = Value.number(date.timeIntervalSince1970 - Self.retention)
        try transaction {
            try run("DELETE FROM messages WHERE created < ?", [cutoff])
            try run("DELETE FROM sessions WHERE created < ? AND NOT EXISTS (SELECT 1 FROM messages WHERE session = sessions.id)", [cutoff])
        }
        lastCleanup = date
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private enum Value { case text(String), number(Double), blob(Data) }

    private func run(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let text): result = sqlite3_bind_text(statement, index, text, -1, copy)
            case .number(let number): result = sqlite3_bind_double(statement, index, number)
            case .blob(let data):
                result = data.withUnsafeBytes { sqlite3_bind_blob64(statement, index, $0.baseAddress, UInt64($0.count), copy) }
            }
            guard result == SQLITE_OK else { throw error() }
        }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            try row(statement)
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw error() }
    }

    private func error() -> NSError {
        let detail = String(cString: sqlite3_errmsg(database))
        return NSError(domain: "Paopei.ChatHistory", code: Int(sqlite3_errcode(database)),
                       userInfo: [NSLocalizedDescriptionKey: detail])
    }
}
