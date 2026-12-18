import AppKit
import SwiftUI
import LockeCore
import LockeRuntime
import PDFKit

@MainActor @Observable
final class Session {
    let library: Library
    let runtime: Runtime
    let installer: ModelDownload
    var catalog: ModelCatalog
    var projects: [Project] = []
    enum Space {
        case project(Workspace)
        case standalone(StandaloneChat)
    }
    private(set) var space: Space?
    var workspace: Workspace? {
        if case .project(let ws) = space { return ws }
        return nil
    }
    var standalone: StandaloneChat? {
        if case .standalone(let chat) = space { return chat }
        return nil
    }
    var chats: [StandaloneChat] = []
    var selected = ""
    var messages: [Message] = []
    var memoryOpen = false
    var sidebar = true
    var showProject = false
    var sheet: Panel?
    var browsing: FileBrowser.Purpose?
    var exportText = ""
    var confirmShare = false
    var draft = ""
    var attachment: Attachment?
    var error: String?
    var working = false
    var stream = ""
    var loading = true
    var limit = 80
    var anchor: String?
    private(set) var download: DownloadState?
    var preparing = false
    var setupError: String?
    var webBusy = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var setupTask: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var runningID: String?
    @ObservationIgnored private var drafts: [String: String] = [:]
    @ObservationIgnored private var attachments: [String: Attachment] = [:]
    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private var operation: UUID?

    enum Panel: String, Identifiable {
        case settings, thread, model, memory, search
        var id: String { rawValue }
    }

    struct Attachment: Sendable {
        let name: String
        let content: String
    }

    var chat: Conversation? { workspace?.conversation(selected) }
    var currentModel: Model? { chat?.model ?? workspace?.project.model ?? standalone?.model }
    var here: Bool { working && selected == runningID }

    init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        library = try Library(path: folder.appendingPathComponent("Library.sqlite").path)
        installer = ModelDownload(folder: folder.appendingPathComponent("Models"))
        catalog = installer.catalog()
        runtime = Runtime(directory: Bundle.main.resourceURL!.appendingPathComponent("Runtime"), profile: folder)
    }

    func load() async {
        defer { loading = false }
        do {
            projects = try await library.projects()
            chats = try await library.chats()
            let previous = UserDefaults.standard.string(forKey: "lastProject")
            if let chat = chats.first(where: { $0.id == UserDefaults.standard.string(forKey: "lastChat") }),
               previous == nil || projects.isEmpty {
                await openChat(chat.id)
            } else if let first = projects.first {
                await open(projects.first(where: { $0.id == previous })?.id ?? first.id)
            } else if let first = chats.first {
                await openChat(first.id)
            }
        } catch { self.error = error.localizedDescription }
    }

    func open(_ project: String, thread: String? = nil, source: String? = nil, more: Bool = false) async {
        let request = UUID()
        token = request
        do {
            let ws = try await library.workspace(project)
            let next = thread.flatMap { ws.conversation($0) } ?? ws.coordinator
            let count = source != nil ? 2000 : (more ? limit + 80 : 80)
            let history = try await library.messages(project: project, thread: next.id, limit: count)
            guard token == request else { return }
            display(.project(ws), id: next.id, history: history, count: count, source: source)
            UserDefaults.standard.set(project, forKey: "lastProject")
        } catch { self.error = error.localizedDescription }
    }

    private func display(_ next: Space, id: String, history: [Message], count: Int, source: String? = nil) {
        if selected != id {
            drafts[selected] = draft
            attachments[selected] = attachment
            draft = drafts[id] ?? ""
            attachment = attachments[id]
        }
        space = next
        selected = id
        memoryOpen = false
        messages = history
        limit = count
        anchor = source
    }

    func openChat(_ id: String, more: Bool = false) async {
        let request = UUID()
        token = request
        let count = more ? limit + 80 : 80
        do {
            let list = try await library.chats()
            guard let next = list.first(where: { $0.id == id }) else {
                throw LockeError.invalid("Chat not found.")
            }
            let history = try await library.chatMessages(id, limit: count)
            guard token == request else { return }
            chats = list
            display(.standalone(next), id: id, history: history, count: count)
            UserDefaults.standard.set(id, forKey: "lastChat")
            UserDefaults.standard.removeObject(forKey: "lastProject")
        } catch { self.error = error.localizedDescription }
    }

    func openChats() {
        let last = UserDefaults.standard.string(forKey: "lastChat")
        if let previous = chats.first(where: { $0.id == last }) ?? chats.first {
            Task { await openChat(previous.id) }
        } else { newChat() }
    }

    func newChat() {
        guard let model = standalone?.model ?? workspace?.project.model else { return }
        if let blank = chats.first(where: { $0.title == nil && $0.model == model }) {
            Task { await openChat(blank.id) }
        } else {
            Task {
                do { await openChat(try await library.newChat(using: model)) }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    func earlier() async {
        if let ws = workspace { await open(ws.project.id, thread: selected, more: true) }
        else if standalone != nil { await openChat(selected, more: true) }
    }

    func refresh() async {
        let current = selected, request = token
        do {
            if let id = workspace?.project.id {
                let updated = try await library.workspace(id)
                let history = try await library.messages(project: id, thread: current, limit: limit)
                guard request == token else { return }
                space = .project(updated)
                messages = history
            } else if standalone != nil {
                let list = try await library.chats()
                let history = try await library.chatMessages(current, limit: limit)
                guard request == token, let chat = list.first(where: { $0.id == current }) else { return }
                chats = list
                space = .standalone(chat)
                messages = history
            }
        } catch { self.error = error.localizedDescription }
    }

    func perform(_ action: @escaping @Sendable (Library) async throws -> Void) {
        Task {
            do { try await action(library); await refresh() }
            catch { self.error = error.localizedDescription }
        }
    }

    func prepare(_ choice: Model?, key: String, ready: @escaping @MainActor (Model) -> Void) {
        guard !preparing else { return }
        setupError = nil
        preparing = true
        let local = catalog.choice(for: choice)
        if let local, !local.installed {
            let state = DownloadState(choice: local, installer: installer) { [weak self] model in
                guard let self else { return }
                catalog = installer.catalog()
                preparing = false
                download = nil
                if let model { ready(model) }
            }
            download = state
            state.start()
            return
        }
        setupTask = Task {
            defer {
                setupTask = nil
                preparing = false
                if local != nil { catalog = installer.catalog() }
            }
            do {
                let model: Model
                if let local {
                    guard local.fit.usable || (choice != nil && local.fit == .insufficientMemory) else {
                        throw LockeError.invalid(local.guidance + ". Choose another model.")
                    }
                    model = local.model
                } else if let choice {
                    model = choice
                } else {
                    throw LockeError.invalid("No local recommendation is available. Browse models to see what fits.")
                }
                try Task.checkCancellation()
                if model.engine == .venice && !key.isEmpty { try Keychain.save("Venice", secret: key) }
                try Runtime.validate(model)
                if model.engine == .gateway && !key.isEmpty {
                    let gateway = try Gateway(address: model.baseURL ?? "", identifier: model.identifier)
                    try Keychain.save(gateway.account, secret: key)
                }
                ready(model)
            } catch {
                if !Task.isCancelled { setupError = error.localizedDescription }
            }
        }
    }

    func cancelSetup() { setupTask?.cancel() }

    func start(model: Model, projectName: String?) {
        guard !preparing else { return }
        preparing = true
        setupError = nil
        Task {
            defer { preparing = false }
            do {
                if let projectName {
                    let id = try await library.createProject(projectName, model: model)
                    projects = try await library.projects()
                    await open(id)
                } else {
                    let id = try await library.newChat(using: model)
                    await openChat(id)
                }
                showProject = false
            } catch { setupError = error.localizedDescription }
        }
    }

    func send(approved: Bool = false) {
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space, !input.isEmpty, !working else { return }
        guard input.count + (attachment?.content.count ?? 0) < 7950 else {
            error = "This turn is too long for the current context. Please use a shorter excerpt."
            return
        }
        if attachment != nil && currentModel?.engine.local == false && !approved {
            confirmShare = true
            return
        }
        let thread = selected
        let message = input + (attachment.map { "\n\nAttached · \($0.name)\n\($0.content)" } ?? "")
        draft = ""
        attachment = nil
        drafts[thread] = nil
        attachments[thread] = nil
        anchor = nil
        working = true
        stream = ""
        runningID = thread
        let run = UUID()
        operation = run
        let update: Update = { [weak self] text in await self?.receive(text, id: run) }
        task = Task {
            let refreshTask = Task {
                try? await Task.sleep(for: .milliseconds(70))
                if !Task.isCancelled { await refresh() }
            }
            do {
                switch space {
                case .project(let ws):
                    let coordinator = Coordinator(library: library, harness: runtime)
                    try await coordinator.reply(project: ws.project.id, thread: thread, message: message, update: update)
                case .standalone(let chat):
                    try await library.replyInChat(chat.id, message: message, harness: runtime, update: update)
                }
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                }
            }
            refreshTask.cancel()
            await refresh()
            stream = ""
            runningID = nil
            operation = nil
            working = false
            task = nil
        }
    }

    private func receive(_ text: String, id: UUID) {
        guard operation == id else { return }
        stream = text
    }

    func stop() { task?.cancel() }

    func shutdown() async {
        setupTask?.cancel()
        searchTask?.cancel()
        task?.cancel()
        await download?.shutdown()
        await runtime.shutdown()
    }

    func changeStatus(_ item: Conversation, settled: Bool, lock: Bool = false) {
        if runningID == item.id { stop() }
        perform { db in
            try await db.setStatus(project: item.projectID, thread: item.id, settled: settled, locked: lock)
        }
    }

    func newThread(_ title: String) {
        guard let id = workspace?.project.id else { return }
        Task {
            do {
                let target = try await library.createThread(title, in: id)
                await open(id, thread: target)
            } catch { self.error = error.localizedDescription }
        }
    }

    func configure(model: Model?, instructions: String?) {
        guard let space else { return }
        let thread = selected
        Task {
            do {
                switch space {
                case .project(let ws):
                    if let instructions, let model {
                        try await library.configure(project: ws.project.id, model: model, instructions: instructions)
                        projects = try await library.projects()
                    } else {
                        try await library.setModel(project: ws.project.id, thread: thread, model: model)
                    }
                case .standalone(let chat):
                    if let model { try await library.changeChatModel(chat.id, to: model) }
                }
                await refresh()
            } catch { self.error = error.localizedDescription }
        }
    }

    func applyFile(_ url: URL, purpose: FileBrowser.Purpose) {
        switch purpose {
        case .document: attach(url)
        case .folder:
            guard let project = workspace?.project.id else { return }
            UserDefaults.standard.set(url, forKey: "projectFolder." + project)
        case .export:
            do { try Data(exportText.utf8).write(to: url, options: .withoutOverwriting) }
            catch { self.error = "This file couldn’t be saved. Choose another name or folder." }
        case .model: break
        }
    }

    private func attach(_ file: URL) {
        let origin = selected
        Task {
            do {
                let item = try await Task.detached(priority: .userInitiated) {
                    try Self.read(file)
                }.value
                if origin == selected { attachment = item }
                else { attachments[origin] = item }
            } catch { self.error = error.localizedDescription }
        }
    }

    var folder: URL? {
        guard let project = workspace?.project.id else { return nil }
        return UserDefaults.standard.url(forKey: "projectFolder." + project)
    }

    func forgetFolder() {
        guard let project = workspace?.project.id else { return }
        UserDefaults.standard.removeObject(forKey: "projectFolder." + project)
    }

    func search(_ query: String, key: String) {
        guard !webBusy else { return }
        let origin = selected
        webBusy = true
        searchTask = Task {
            defer { webBusy = false; searchTask = nil }
            do {
                if !key.isEmpty { try Keychain.save("Exa", secret: key) }
                let token = try Keychain.read("Exa") ?? ""
                let snippets = try await WebSearch().search(query, key: token)
                try Task.checkCancellation()
                let item = Attachment(name: "Web sources · " + String(query.prefix(60)), content: snippets)
                if selected == origin {
                    attachment = item
                    if draft.isEmpty { draft = query }
                } else { attachments[origin] = item }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    nonisolated static func read(_ url: URL) throws -> Attachment {
        var text = ""
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
                throw LockeError.invalid("Unlock this PDF first.")
            }
            for index in 0..<pdf.pageCount {
                guard let page = pdf.page(at: index)?.string,
                      !page.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw LockeError.invalid("Page \(index + 1) has no readable text. Use a searchable PDF.")
                }
                text += "\n[Page \(index + 1)]\n" + page
                if text.count > 6000 { break }
            }
        } else {
            guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 24000 else {
                throw LockeError.invalid("Please attach a shorter excerpt.")
            }
            text = try String(contentsOf: url, encoding: .utf8)
        }
        guard !text.isEmpty, text.count <= 6000 else {
            throw LockeError.invalid("Choose a document or excerpt with 1–6,000 characters.")
        }
        return Attachment(name: url.lastPathComponent, content: text)
    }
}
