import Foundation

public actor Library {
    let db: Database

    public init(path: String = ":memory:") throws {
        db = try Database(path)
    }

    func encode(_ model: Model) throws -> String {
        String(decoding: try JSONEncoder().encode(model), as: UTF8.self)
    }

    func decode(_ text: String) throws -> Model {
        try JSONDecoder().decode(Model.self, from: Data(text.utf8))
    }

    func cleaned(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains("\0") else {
            throw LockeError.invalid("Enter some text to continue.")
        }
        return value
    }

    public func projects() throws -> [Project] {
        try db.query("SELECT id,name,model,instructions FROM projects ORDER BY rowid").map {
            Project(id: $0[0]!, name: $0[1]!, model: try decode($0[2]!), instructions: $0[3]!)
        }
    }

    @discardableResult
    public func createProject(_ name: String, model: Model) throws -> String {
        let id = UUID().uuidString
        let coordinator = UUID().uuidString
        try db.transaction {
            try db.query("INSERT INTO projects(id,name,model,coordinator) VALUES(?,?,?,?)",
                         [id, try cleaned(name), try encode(model), coordinator])
            try db.query("INSERT INTO threads(id,project,title) VALUES(?,?,'Coordinator')", [coordinator,id])
        }
        return id
    }

    public func workspace(_ id: String) throws -> Workspace {
        guard let project = try projects().first(where: { $0.id == id }) else {
            throw LockeError.invalid("Project not found.")
        }
        let all = try db.query("""
            SELECT t.id,t.title,t.id=p.coordinator,t.settled,t.locked,t.model,t.summary
            FROM threads t JOIN projects p ON t.project=p.id WHERE p.id=? ORDER BY t.updated DESC
            """, [id]).map {
            Conversation(id: $0[0]!, projectID: id, title: $0[1]!, isCoordinator: $0[2] == "1",
                         settled: $0[3] == "1", locked: $0[4] == "1",
                         model: try $0[5].map(decode), summary: $0[6]!)
        }
        guard let coordinator = all.first(where: \.isCoordinator) else {
            throw LockeError.invalid("This project has no coordinator.")
        }
        let memories = try db.query("""
            SELECT m.id,m.text,m.thread,m.source,t.title FROM memories m
            JOIN threads t ON t.id=m.thread AND t.project=m.project
            WHERE m.project=? ORDER BY m.rowid DESC
            """, [id]).map {
            MemoryItem(id: $0[0]!, text: $0[1]!, threadID: $0[2]!, sourceID: $0[3], sourceTitle: $0[4]!)
        }
        return Workspace(project: project, coordinator: coordinator,
                         threads: all.filter { !$0.isCoordinator }, memories: memories)
    }

    public func configure(project: String, model: Model, instructions: String) throws {
        try db.query("UPDATE projects SET model=?,instructions=? WHERE id=?",
                     [try encode(model), instructions, project])
    }

    public func setModel(project: String, thread: String, model: Model?) throws {
        try db.query("""
            UPDATE threads SET model=? WHERE project=? AND id=?
            AND id<>(SELECT coordinator FROM projects WHERE id=?)
            """, [try model.map(encode),project,thread,project])
    }

    @discardableResult
    public func createThread(_ title: String, in project: String) throws -> String {
        let id = UUID().uuidString
        try db.query("INSERT INTO threads(id,project,title) VALUES(?,?,?)", [id,project,try cleaned(title)])
        return id
    }

    public func setStatus(project: String, thread: String, settled: Bool, locked: Bool = false,
                          automatic: Bool = false, reason: String? = nil) throws {
        guard let current = try workspace(project).conversation(thread), !current.isCoordinator,
              !(current.locked && automatic) else {
            throw LockeError.invalid("This conversation can’t be changed automatically.")
        }
        try db.transaction {
            try db.query("UPDATE threads SET settled=?,locked=?,updated=unixepoch('subsec') WHERE project=? AND id=?",
                         [settled ? "1" : "0", settled && locked ? "1" : "0",project,thread])
            if current.settled != settled || current.locked != locked {
                let action = settled ? (locked ? "Kept settled" : "Settled") : "Reopened"
                try append(project: project, thread: thread, role: .event,
                           text: action + (reason.map { " · " + $0 } ?? " by you"))
            }
        }
    }

    public func messages(project: String, thread: String, limit: Int = 80) throws -> [Message] {
        try db.query("""
            SELECT id,role,body,link,created FROM messages WHERE project=? AND thread=? ORDER BY seq DESC LIMIT ?
            """, [project,thread,String(max(limit, 1))]).reversed().map {
            let role = Message.Role(rawValue: $0[1]!)!
            let body = $0[2]!
            return Message(id: $0[0]!, role: role,
                           body: role == .assistant && body.contains("[") ? AssistantOutput.readable(body) : body,
                           link: $0[3], time: Date(timeIntervalSince1970: Double($0[4]!) ?? 0))
        }
    }

    @discardableResult
    public func append(project: String, thread: String, role: Message.Role,
                       text: String, link: String? = nil) throws -> String {
        let id = UUID().uuidString
        try db.query("""
            INSERT INTO messages(id,project,thread,role,body,link) VALUES(?,?,?,?,?,?)
            """, [id,project,thread,role.rawValue,try cleaned(text),link])
        try db.query("UPDATE threads SET updated=unixepoch('subsec') WHERE project=? AND id=?", [project,thread])
        return id
    }

    public func remember(_ text: String, in project: String, thread: String, source: String? = nil) throws {
        try db.query("""
            INSERT INTO memories(id,project,thread,source,text) VALUES(?,?,?,?,?)
            ON CONFLICT(project,text) DO NOTHING
            """, [UUID().uuidString,project,thread,source,try cleaned(text)])
    }

    public func changeMemory(_ id: String, in project: String, text: String?) throws {
        try db.transaction {
            if let text {
                try db.query("UPDATE memories SET text=?,source=NULL WHERE project=? AND id=?",
                             [try cleaned(text),project,id])
            } else {
                try db.query("DELETE FROM memories WHERE project=? AND id=?", [project,id])
            }
            try db.query("UPDATE threads SET summary='' WHERE project=?", [project])
        }
    }
}
