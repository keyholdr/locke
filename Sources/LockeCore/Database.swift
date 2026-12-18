import Foundation
import SQLite3

// The store actor is the only owner of the connection and its statements.
final class Database {
    private var handle: OpaquePointer?
    typealias Row = [String?]

    init(_ path: String) throws {
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            let error = failure
            sqlite3_close(handle)
            throw error
        }
        sqlite3_busy_timeout(handle, 3000)
        try exec("PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
        let version = try query("PRAGMA user_version").first?[0]
        guard version == "0" || version == "1" || version == "2" else {
            throw LockeError.invalid("This library was created by a newer version of Locke.")
        }
        if version == "0" { try exec(Self.schema) }
        if version != "2" { try exec(Self.standaloneChats) }
    }

    deinit { sqlite3_close(handle) }

    private var failure: LockeError {
        .invalid("Couldn’t update the library. " + String(cString: sqlite3_errmsg(handle)))
    }

    func transaction<T>(_ changes: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let result = try changes()
            try exec("COMMIT")
            return result
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    @discardableResult
    func query(_ sql: String, _ params: [String?] = []) throws -> [Row] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK,
              sqlite3_bind_parameter_count(stmt) == params.count else { throw failure }
        for (i, value) in params.enumerated() {
            let index = Int32(i + 1)
            let status = value.map {
                sqlite3_bind_text(stmt, index, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            } ?? sqlite3_bind_null(stmt, index)
            guard status == SQLITE_OK else { throw failure }
        }
        var rows: [Row] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                rows.append((0..<sqlite3_column_count(stmt)).map { index in
                    sqlite3_column_text(stmt, index).map { String(cString: $0) }
                })
            case SQLITE_DONE: return rows
            default: throw failure
            }
        }
    }

    private static let schema = """
    BEGIN IMMEDIATE;
    CREATE TABLE projects (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, model TEXT NOT NULL,
        instructions TEXT NOT NULL DEFAULT '', coordinator TEXT NOT NULL,
        FOREIGN KEY(id,coordinator) REFERENCES threads(project,id) DEFERRABLE INITIALLY DEFERRED
    );
    CREATE TABLE threads (
        id TEXT PRIMARY KEY, project TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
        title TEXT NOT NULL, model TEXT, settled INTEGER NOT NULL DEFAULT 0,
        locked INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL DEFAULT '',
        updated REAL NOT NULL DEFAULT (unixepoch('subsec')), UNIQUE(project,id),
        CHECK (locked=0 OR settled=1)
    );
    CREATE INDEX by_project ON threads(project,updated DESC);
    CREATE TABLE messages (
        seq INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, project TEXT NOT NULL,
        thread TEXT NOT NULL, role TEXT NOT NULL, body TEXT NOT NULL, link TEXT,
        created REAL NOT NULL DEFAULT (unixepoch('subsec')), UNIQUE(project,thread,id),
        FOREIGN KEY(project,thread) REFERENCES threads(project,id) ON DELETE CASCADE,
        FOREIGN KEY(project,link) REFERENCES threads(project,id)
    );
    CREATE INDEX by_thread ON messages(project,thread,seq DESC);
    CREATE TABLE memories (
        id TEXT PRIMARY KEY, project TEXT NOT NULL, thread TEXT NOT NULL,
        source TEXT, text TEXT NOT NULL COLLATE NOCASE, UNIQUE(project,text),
        FOREIGN KEY(project,thread) REFERENCES threads(project,id),
        FOREIGN KEY(project,thread,source) REFERENCES messages(project,thread,id)
    );
    PRAGMA user_version=1;
    COMMIT;
    """

    // Keep project foreign keys mandatory. Standalone chat has no project, routing or memory.
    private static let standaloneChats = """
    BEGIN IMMEDIATE;
    CREATE TABLE chats (
        id TEXT PRIMARY KEY, title TEXT, model TEXT NOT NULL,
        updated REAL NOT NULL DEFAULT (unixepoch('subsec'))
    );
    CREATE TABLE chat_messages (
        seq INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE,
        chat TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
        role TEXT NOT NULL, body TEXT NOT NULL, created REAL NOT NULL DEFAULT (unixepoch('subsec'))
    );
    CREATE INDEX by_chat ON chat_messages(chat,seq DESC);
    PRAGMA user_version=2;
    COMMIT;
    """
}
