import Foundation

/// The model can suggest project-local work. The library owns every transition.
public struct Coordinator: Sendable {
    public let library: Library
    public let harness: any Harness

    public init(library: Library, harness: any Harness) {
        self.library = library
        self.harness = harness
    }

    public func reply(project: String, thread: String, message: String,
                      update: @escaping Update = { _ in }) async throws {
        let workspace = try await library.workspace(project)
        guard let chat = workspace.conversation(thread) else {
            throw LockeError.invalid("Open this conversation from its project.")
        }
        if chat.settled {
            try await library.setStatus(project: project, thread: thread, settled: false)
        }
        let source = try await library.append(project: project, thread: thread, role: .user, text: message)
        if let item = Self.explicitMemory(message) {
            try await library.remember(item, in: project, thread: thread, source: source)
            try await library.append(project: project, thread: thread, role: .event, text: "Saved to project memory")
            return
        }
        do {
            let initial = try await generate(workspace, chat, update)
            try Task.checkCancellation()
            if chat.isCoordinator, let assignment = Self.assignment(initial) {
                try await delegate(assignment, in: workspace, origin: source, update: update)
            } else {
                try await library.finish(project, chat, answer: initial)
            }
        } catch {
            if Task.isCancelled {
                try? await library.recordStop(project, thread: thread)
                throw CancellationError()
            }
            throw error
        }
    }

    private func generate(_ ws: Workspace, _ chat: Conversation, _ update: @escaping Update) async throws -> String {
        let turn = try await library.context(ws.project.id, thread: chat.id)
        try Task.checkCancellation()
        return try await harness.complete(turn) { text in
            let reply = AssistantOutput.readable(text, streaming: true)
            if !reply.isEmpty { await update(reply) }
        }
    }

    private func delegate(_ assignment: (title: String, task: String), in ws: Workspace,
                          origin: String, update: @escaping Update) async throws {
        let target = try await library.assign(ws.project.id, title: assignment.title,
                                              task: assignment.task, origin: origin)
        await update("Working in “" + target.title + "”…")
        let result = try await generate(ws, target, update)
        try Task.checkCancellation()
        try await library.finish(ws.project.id, target, answer: result, reportTo: ws.coordinator.id)
    }

    static func explicitMemory(_ text: String) -> String? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["please remember that ", "remember that ", "remember: ", "/remember "] {
            if input.lowercased().hasPrefix(prefix) {
                let fact = String(input.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !fact.isEmpty && fact.count <= 600 { return fact }
            }
        }
        return nil
    }

    // A bounded single delegation, never a recursive agent loop or an executable command.
    static func assignment(_ output: String) -> (title: String, task: String)? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.uppercased().hasPrefix("[THREAD "), let end = text.firstIndex(of: "]") else { return nil }
        let title = String(text[text.index(text.startIndex, offsetBy: 8)..<end])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let task = String(text[text.index(after: end)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...70).contains(title.count), !title.contains("\n"), !task.isEmpty,
              title.lowercased() != "coordinator" else { return nil }
        return (title, String(task.prefix(4000)))
    }
}

extension Library {
    func recordStop(_ project: String, thread: String) throws {
        try append(project: project, thread: thread, role: .event, text: "Stopped")
    }

    func assign(_ project: String, title: String, task: String, origin: String) throws -> Conversation {
        try Task.checkCancellation()
        let ws = try workspace(project)
        let existing = ws.threads.first { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }
        if let existing {
            guard !existing.locked else {
                throw LockeError.invalid("“\(title)” was kept settled. Reopen it to continue.")
            }
            if let override = existing.model, !override.sharesDestination(with: ws.project.model) {
                throw LockeError.invalid("This thread uses another provider. Open it directly to choose what to share.")
            }
        }
        let target = try existing?.id ?? createThread(title, in: project)
        if existing?.settled == true {
            try setStatus(project: project, thread: target, settled: false, automatic: true, reason: "New information")
        }
        guard let chat = try workspace(project).conversation(target) else {
            throw LockeError.invalid("The assigned conversation isn’t available.")
        }
        let text = try db.query("SELECT body FROM messages WHERE id=? AND project=? AND thread=?",
                                [origin,project,ws.coordinator.id]).first?[0] ?? ""
        try db.transaction {
            try append(project: project, thread: target, role: .assignment,
                       text: task + "\n\nOriginal request\n" + text, link: ws.coordinator.id)
            try append(project: project, thread: ws.coordinator.id, role: .event,
                       text: (existing?.settled == true ? "Reopened " : "Handed off to ") + chat.title, link: target)
        }
        return chat
    }

    func finish(_ project: String, _ chat: Conversation, answer: String, reportTo: String? = nil) throws {
        try Task.checkCancellation()
        guard let latest = try workspace(project).conversation(chat.id), !latest.settled else {
            throw LockeError.invalid("The thread was settled while this reply was in progress.")
        }
        let raw = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let completed = AssistantOutput.requestsSettlement(raw) && !chat.isCoordinator
        let result = AssistantOutput.readable(raw)
        guard !result.isEmpty else { throw LockeError.invalid("I couldn’t finish that reply. Please try again.") }
        let settle = completed && !result.contains("?")
        try db.transaction {
            try append(project: project, thread: chat.id, role: .assistant, text: result)
            if settle {
                try db.query("UPDATE threads SET settled=1 WHERE project=? AND id=?", [project,chat.id])
                try append(project: project, thread: chat.id, role: .event, text: "Settled · Work complete")
            }
            if let reportTo {
                try append(project: project, thread: reportTo, role: .assistant, text: result, link: chat.id)
            }
        }
    }
}
