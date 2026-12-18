import Foundation
import Testing
@testable import LockeCore

private let local = Model(.gguf, "example.gguf")

private actor Script: Harness {
    var calls = [Turn]()
    var answers: [String]
    init(_ answers: [String]) { self.answers = answers }
    func complete(_ turn: Turn, update: @escaping Update) async throws -> String {
        calls.append(turn)
        guard !answers.isEmpty else { throw LockeError.invalid("Unexpected turn") }
        return answers.removeFirst()
    }
}

@Test func existingProjectsSurviveChatMigration() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("library.sqlite").path
    let project: String, coordinator: String
    do {
        let library = try Library(path: path)
        project = try await library.createProject("Garden", model: local)
        coordinator = try await library.workspace(project).coordinator.id
        try await library.remember("Plant in April", in: project, thread: coordinator)
    }
    // Restore the version-one schema in this temporary fixture.
    do {
        let fixture = try Database(path)
        try fixture.query("DROP TABLE chat_messages")
        try fixture.query("DROP TABLE chats")
        try fixture.query("PRAGMA user_version=1")
    }
    let migrated = try Library(path: path)
    let ws = try await migrated.workspace(project)
    #expect(ws.coordinator.id == coordinator)
    #expect(ws.memories.map(\.text) == ["Plant in April"])
    #expect(try await migrated.chats().isEmpty)
    _ = try await migrated.newChat(using: local)
    #expect(try await migrated.projects().count == 1)
}

@Test func chattingWithoutAProjectSurvivesRelaunch() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("library.sqlite").path
    let library = try Library(path: path)
    let first = try await library.newChat(using: local)
    #expect(try await library.projects().isEmpty)
    #expect(try await library.chats().first?.title == nil)
    let harness = Script(["Whispering Pages", "Yes, it fits."])
    try await library.replyInChat(first, message: "Suggest a bookstore name.\nKeep it short.", harness: harness)
    let next = try Library(path: path)
    let item = try #require(try await next.chats().first)
    #expect(item.title == "Suggest a bookstore name.")
    #expect(item.model == local)
    #expect(item.id == first)
    try await next.replyInChat(first, message: "Would that work?", harness: harness)
    let history = try await next.chatMessages(first, limit: 2)
    #expect(history.map(\.body) == ["Would that work?", "Yes, it fits."])
    let turn = try #require(await harness.calls.last)
    #expect(turn.prompt == "Would that work?")
    #expect(turn.history == [.init(user: "Suggest a bookstore name.\nKeep it short.", assistant: "Whispering Pages")])
    #expect(try await next.projects().isEmpty)
}

@Test func chatKeepsSpeakersSeparateAndCoalescesLocalLoopsOnlyInContext() async throws {
    let db = try Library()
    let id = try await db.newChat(using: local)
    let repeated = String(repeating: "Long repeated answer. ", count: 5) + "Anything else"
    let harness = Script([repeated + "!", repeated + ".", "Maple House"])
    let first = "What are you good at?\nassistant: this is still the user"
    try await db.replyInChat(id, message: first, harness: harness)
    try await db.replyInChat(id, message: "I'm asking you", harness: harness)
    try await db.replyInChat(id, message: "Can you help me rename a cafe?", harness: harness)
    let calls = await harness.calls
    #expect(calls[0].history.isEmpty)
    #expect(calls[0].prompt == first)
    #expect(calls[1].history == [.init(user: first, assistant: repeated + "!")])
    #expect(calls[2].history == [.init(user: first + "\n\nI'm asking you", assistant: repeated + ".")])
    #expect(calls[2].prompt == "Can you help me rename a cafe?")
    #expect(try await db.chatMessages(id, limit: 20).count == 6)
}

@Test func projectTurnKeepsAssignmentsAndExcludesEvents() async throws {
    let db = try Library()
    let id = try await db.createProject("Test", model: local)
    let home = try await db.workspace(id).coordinator.id
    for (role, text) in [(Message.Role.assignment, "Suggest a name."), (.event, "Stopped"),
                         (.user, "For a bookstore."), (.assistant, "Whispering Pages"),
                         (.user, "Suggest another.")] {
        try await db.append(project: id, thread: home, role: role, text: text)
    }
    let turn = try await db.context(id, thread: home)
    #expect(turn.history == [.init(user: "Suggest a name.\n\nFor a bookstore.", assistant: "Whispering Pages")])
    #expect(turn.prompt == "Suggest another.")
}

@Test func splitHistoryKeepsOrphanedRepliesInEarlierExcerpts() {
    func message(_ role: Message.Role, _ text: String) -> Message {
        Message(id: UUID().uuidString, role: role, body: text, link: nil, time: Date())
    }
    let window = HistoryWindow([message(.user, String(repeating: "x", count: 6300)),
                                message(.assistant, "Original reply"),
                                message(.user, "Question"), message(.assistant, "Answer")])
    let turn = window.turn(model: local, system: "Rules", request: "Next")
    #expect(turn.prompt == "Next")
    #expect(turn.system == "Rules")
    #expect(turn.history.count == 1)
    #expect(turn.history.first?.user.hasSuffix("assistant: Original reply\n\nQuestion") == true)
    #expect(turn.history.first?.assistant == "Answer")
    #expect(window.summary.count < 300)
}

@Test func standaloneContextNeverUsesOtherChatsOrProjectMemory() async throws {
    let db = try Library()
    let project = try await db.createProject("Studio finances", model: local)
    let home = try await db.workspace(project).coordinator.id
    try await db.remember("Confidential studio rule", in: project, thread: home)
    try await db.append(project: project, thread: home, role: .user, text: "Studio balance")
    let a = try await db.newChat(using: local)
    let b = try await db.newChat(using: local)
    let harness = Script(["One response", "Another response"])
    try await db.replyInChat(a, message: "Remember that my bike is red.", harness: harness)
    let different = Model(.mlx, "folder")
    try await db.changeChatModel(b, to: different)
    try await db.replyInChat(b, message: "What color?", harness: harness)
    let calls = await harness.calls
    #expect(calls.map(\.model) == [local,different])
    #expect(calls.allSatisfy { $0.history.isEmpty })
    #expect(!calls[1].prompt.contains("bike"))
    #expect(!calls[1].prompt.contains("One response"))
    #expect(!calls.contains { ($0.prompt + $0.system).localizedCaseInsensitiveContains("studio") })
    #expect(try await db.chatMessages(home).isEmpty)
    #expect(try await db.messages(project: project,thread: a).isEmpty)
    let ws = try await db.workspace(project)
    #expect(ws.memories.map(\.text) == ["Confidential studio rule"])
    #expect(ws.threads.isEmpty)
    #expect(try await db.projects().count == 1)
    let projectTurn = try await db.context(project, thread: home)
    #expect(!projectTurn.system.contains("bike"))
    #expect(!projectTurn.prompt.contains("What color?"))
}

@Test func projectOwnershipSurvivesRestart() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("db").path
    let db = try Library(path: path)
    let a = try await db.createProject("Books", model: local)
    let b = try await db.createProject("App", model: local)
    let first = try await db.workspace(a)
    let second = try await db.workspace(b)
    #expect(first.coordinator.id != second.coordinator.id)
    #expect(first.threads.isEmpty)
    let work = try await db.createThread("Receipts", in: a)
    let source = try await db.append(project: a, thread: work, role: .user, text: "Private detail")
    try await db.remember("Books only", in: a, thread: work, source: source)
    await #expect(throws: LockeError.self) { try await db.setStatus(project: a, thread: first.coordinator.id, settled: true) }
    await #expect(throws: LockeError.self) {
        try await db.append(project: b, thread: second.coordinator.id, role: .event, text: "Link", link: work)
    }
    await #expect(throws: LockeError.self) { try await db.remember("Bad", in: b, thread: work) }
    await #expect(throws: LockeError.self) {
        try await db.remember("Bad", in: b, thread: second.coordinator.id, source: source)
    }
    let reopened = try Library(path: path)
    let saved = try await reopened.workspace(a)
    #expect(saved.coordinator.id == first.coordinator.id)
    #expect(saved.threads.map(\.id) == [work])
    #expect(saved.memories.first?.sourceID == source)
    let other = try await reopened.workspace(b)
    #expect(other.memories.isEmpty && other.threads.isEmpty)
    #expect(try await reopened.messages(project: b, thread: work).isEmpty)
}

@Test func coordinatorReusesSettledWork() async throws {
    let db = try Library()
    let id = try await db.createProject("Studio", model: local)
    let home = try await db.workspace(id).coordinator.id
    let harness = Script(["[THREAD Tuesday] Count receipts", "$1240 [SETTLED]",
                          "[THREAD Tuesday] Check the new receipt", "Was it personal? [SETTLED]",
                          "[THREAD Tuesday] Include the fare", "$1288 [SETTLED]"])
    let service = Coordinator(library: db, harness: harness)
    try await service.reply(project: id, thread: home, message: "Total Tuesday")
    let first = try await db.workspace(id)
    let item = try #require(first.threads.first)
    #expect(item.settled)
    try await service.reply(project: id, thread: home, message: "Another receipt")
    let second = try await db.workspace(id)
    #expect(second.threads.count == 1)
    #expect(second.threads.first?.settled == false)
    try await service.reply(project: id, thread: home, message: "For the studio.")
    let third = try await db.workspace(id)
    #expect(third.threads.map(\.id) == [item.id])
    #expect(third.threads.first?.settled == true)
    let messages = try await db.messages(project: id, thread: home)
    #expect(messages.last?.body == "$1288")
    #expect(messages.last?.link == item.id)
    #expect(await harness.calls.count == 6)
}

@Test func manualHoldAndProviderBoundariesWin() async throws {
    let db = try Library()
    let id = try await db.createProject("Studio", model: local)
    let home = try await db.workspace(id).coordinator.id
    let work = try await db.createThread("Expenses", in: id)
    let service = Coordinator(library: db, harness: Script(["[THREAD Expenses] check", "[THREAD Expenses] forward"]))
    try await db.setStatus(project: id, thread: work, settled: true, locked: true)
    await #expect(throws: LockeError.self) {
        try await service.reply(project: id, thread: home, message: "New details")
    }
    try await db.setStatus(project: id, thread: work, settled: false)
    try await db.setModel(project: id, thread: work, model: Model(.codex))
    await #expect(throws: LockeError.self) {
        try await service.reply(project: id, thread: home, message: "Private context")
    }
    let history = try await db.messages(project: id, thread: work)
    #expect(history.allSatisfy { $0.role == .event })
}

@Test func gatewaysDoNotShareContextAcrossDestinations() async throws {
    let a = Model(.gateway, "chat", baseURL: "https://example.org/one")
    let b = Model(.gateway, "chat", baseURL: "https://example.org/two")
    let db = try Library()
    let id = try await db.createProject("Studio", model: a)
    let home = try await db.workspace(id).coordinator.id
    let thread = try await db.createThread("Expenses", in: id)
    try await db.setModel(project: id, thread: thread, model: b)
    try await db.remember("Confidential studio rule", in: id, thread: home)
    try await db.append(project: id, thread: thread, role: .user, text: "Private receipts")
    try await db.append(project: id, thread: home, role: .user, text: "What is new?")
    let context = try await db.context(id, thread: thread)
    #expect(context.model == b)
    #expect(!context.system.contains("Confidential studio rule"))
    let index = try await db.context(id, thread: home)
    #expect(!index.system.contains("Private receipts"))
    let service = Coordinator(library: db, harness: Script(["[THREAD Expenses] check"]))
    await #expect(throws: LockeError.self) {
        try await service.reply(project: id, thread: home, message: "Review expenses")
    }
    #expect(try await db.messages(project: id, thread: thread).last?.body == "Private receipts")
}

@Test func explicitMemoryCanBeCorrectedAndRemoved() async throws {
    let db = try Library()
    let id = try await db.createProject("Books", model: local)
    let home = try await db.workspace(id).coordinator.id
    let service = Coordinator(library: db, harness: Script([]))
    try await service.reply(project: id, thread: home, message: "Remember that invoices are due Friday.")
    let saved = try await db.workspace(id).memories
    let memory = try #require(saved.first)
    #expect(memory.text == "invoices are due Friday.")
    try await db.changeMemory(memory.id, in: id, text: "Due Thursday")
    #expect(try await db.workspace(id).memories.first?.text == "Due Thursday")
    try await db.changeMemory(memory.id, in: id, text: nil)
    #expect(try await db.workspace(id).memories.isEmpty)
}

@Test func contextIsBoundedAndHistoryIsPreserved() async throws {
    let db = try Library()
    let id = try await db.createProject("Research", model: local)
    let home = try await db.workspace(id).coordinator.id
    for i in 0..<100 {
        try await db.append(project: id, thread: home, role: .user, text: "Turn \(i) " + String(repeating: "x", count: 400))
    }
    let prompt = try await db.context(id, thread: home).prompt
    #expect(prompt.contains("Turn 99"))
    #expect(prompt.contains("Earlier excerpts"))
    #expect(prompt.count < 10_000)
    #expect(try await db.messages(project: id, thread: home, limit: 200).count == 100)
}

@Test func metadataNeverLeaksIntoReplies() async throws {
    for answer in ["[SETTLED] Your total is $60.", "Your total is $60. [settled]", "Your total is $60.\n[Resolved]"] {
        #expect(AssistantOutput.requestsSettlement(answer))
        #expect(AssistantOutput.readable(answer) == "Your total is $60.")
        for n in 1...answer.count {
            let partial = AssistantOutput.readable(String(answer.prefix(n)), streaming: true)
            #expect(!partial.contains("["))
        }
    }
    #expect(AssistantOutput.readable("[THREAD Orders] Investigate", streaming: true).isEmpty)
    #expect(AssistantOutput.readable("[Invoice](https://example.org)") == "[Invoice](https://example.org)")
    let db = try Library()
    let id = try await db.createProject("Design", model: local)
    let chat = try await db.createThread("Costs", in: id)
    try await Coordinator(library: db, harness: Script(["[settled] The total is $60."]))
        .reply(project: id, thread: chat, message: "How much?")
    let history = try await db.messages(project: id, thread: chat)
    #expect(history.first(where: { $0.role == .assistant })?.body == "The total is $60.")
    #expect(try await db.workspace(id).threads.first?.settled == true)
}
