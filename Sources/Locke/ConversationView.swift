import SwiftUI
import LockeCore
import LockeRuntime

struct ConversationView: View {
    @Bindable var session: Session
    @FocusState private var focused: Bool
    @State private var inspected: ModelCatalog.Choice?
    @State private var changingModel = false

    private var empty: Bool { session.messages.isEmpty && !session.here }
    var body: some View {
        VStack(spacing: 0) {
            if empty {
                Spacer()
                VStack(spacing: 14) {
                    Mark(size: 36)
                    Text(session.chat?.isCoordinator == false ? session.chat?.title ?? "" : "What’s on your mind?")
                        .font(.custom("Georgia", size: 34)).tracking(-0.9).multilineTextAlignment(.center)
                        .lineLimit(3)
                }.padding(.bottom, 30)
            } else {
                transcript.clipped()
            }
            composer.padding(.horizontal, 42).padding(.top, 8)
                .frame(maxWidth: .infinity)
                .background(Color.paper)
            if empty { Spacer() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { focused = true }
        .sheet(item: $inspected, onDismiss: {
            if changingModel {
                changingModel = false
                openModelChooser()
            }
        }) { choice in
            ModelDetails(choice: choice, catalog: session.catalog, runtime: session.runtime,
                         action: .current { changingModel = true; inspected = nil })
        }
    }

    private func openModelChooser() {
        session.sheet = session.chat?.isCoordinator == true ? .settings : .model
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 23) {
                    if session.messages.count >= session.limit {
                        Button("Earlier messages") {
                            Task { await session.earlier() }
                        }.buttonStyle(.plain).foregroundStyle(Color.soft)
                    }
                    ForEach(session.messages.filter { $0.role != .event || ($0.link == nil &&
                        !$0.body.contains("Settled") && !$0.body.hasPrefix("Reopened") && !$0.body.hasPrefix("Kept settled")) }) { message in
                        messageView(message).id(message.id)
                    }
                    if session.here {
                        HStack(alignment: .top, spacing: 12) {
                            Mark()
                            if session.stream.isEmpty { ProgressView().controlSize(.small).padding(.top, 4) }
                            else { answer(session.stream) }
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.vertical, 28).frame(maxWidth: 660).padding(.horizontal, 42)
                .frame(maxWidth: .infinity)
            }
            .onAppear { proxy.scrollTo(session.anchor ?? "bottom", anchor: session.anchor == nil ? .bottom : .center) }
            .onChange(of: session.messages.last?.id) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: session.stream.count / 80) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    @ViewBuilder private func messageView(_ message: Message) -> some View {
        let target = message.link.flatMap { session.workspace?.conversation($0) }
        VStack(alignment: .leading, spacing: 8) {
            switch message.role {
            case .user:
                HStack {
                    Spacer(minLength: 48)
                    let parts = message.body.components(separatedBy: "\n\nAttached · ")
                    VStack(alignment: .leading, spacing: 8) {
                        Text(parts.first ?? message.body).font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
                        if parts.count > 1 {
                            let body = parts.dropFirst().joined(separator: "\n\nAttached · ")
                            let file = body.split(separator: "\n", maxSplits: 1)
                            DocumentPreview(name: String(file.first ?? "Document"),
                                            text: file.count > 1 ? String(file[1]) : "")
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Color.rail, in: RoundedRectangle(cornerRadius: 17))
                }
            case .assistant:
                HStack(alignment: .top, spacing: 12) {
                    Mark()
                    answer(message.body)
                }
            case .assignment:
                Text(message.body.components(separatedBy: "\n\nOriginal request\n").last ?? message.body)
                    .font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
            case .event:
                Text(message.body).font(.system(size: 13)).foregroundStyle(Color.soft)
            }
            if let target {
                Button {
                    Task { await session.open(target.projectID, thread: target.id) }
                } label: {
                    HStack(spacing: 5) {
                        Text(message.role == .event ? message.body : target.title)
                        Image(systemName: "arrow.up.right").font(.caption2)
                    }.font(.system(size: 12)).foregroundStyle(Color.soft)
                }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .overlay {
            if message.role != .event {
                MessageActions {
                    if let project = session.workspace?.project.id {
                        ActionRow("Remember in project", "book") {
                            let thread = session.selected
                            session.perform { try await $0.remember(message.body, in: project, thread: thread, source: message.id) }
                        }
                    }
                    ActionRow("Save as text", "arrow.down.to.line") {
                        session.exportText = message.body
                        session.browsing = .export
                    }
                }
            }
        }
    }

    private func answer(_ text: String) -> some View {
        Text((try? AttributedString(markdown: text,
             options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
            .font(.custom("Georgia", size: 17)).lineSpacing(6).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var composer: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 12) {
                if let file = session.attachment {
                    HStack {
                        Glyph("doc")
                        Text(file.name).lineLimit(1)
                        Button { session.attachment = nil } label: { Glyph("xmark", size: 12) }
                            .buttonStyle(.plain).accessibilityLabel("Remove attachment")
                    }.font(.callout).foregroundStyle(Color.soft)
                }
                TextField(session.chat?.settled == true ? "Reply to reopen this thread…" : "Message Locke…",
                          text: $session.draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 16)).lineLimit(2...7)
                    .focused($focused).onKeyPress(.return, phases: .down) { press in
                        guard !press.modifiers.contains(.shift) else { return .ignored }
                        session.send()
                        return .handled
                    }
                HStack(spacing: 12) {
                    QuietMenu {
                        ActionRow("Attach a document", "doc") { session.browsing = .document }
                        ActionRow("Search the web", "globe") { session.sheet = .search }.disabled(session.webBusy)
                        if session.workspace != nil {
                            Divider()
                            ActionRow("Choose project folder", "folder") { session.browsing = .folder }
                            if let folder = session.folder {
                                ActionRow("Disconnect “" + folder.lastPathComponent + "”", "folder.badge.minus") { session.forgetFolder() }
                            }
                        }
                    } label: { Glyph("paperclip",size: 17).foregroundStyle(Color.soft).frame(width: 25,height: 28) }
                    .help("Add a document or web sources")
                    .accessibilityLabel("Add a document or web sources")
                    if session.webBusy { ProgressView().controlSize(.small) }
                    Spacer()
                    if let model = session.currentModel {
                        let label = ModelLabel(model: model, catalog: session.catalog)
                        let choice = session.catalog.choice(for: model)
                        Button {
                            if let choice { inspected = choice }
                            else { openModelChooser() }
                        } label: {
                            label.padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain).help((choice == nil ? "Change AI · " : "Model details · ") + label.helpText)
                    }
                    Button {
                        if session.working { session.stop() } else { session.send() }
                    } label: {
                        Image(systemName: session.working ? "stop.fill" : "arrow.up")
                            .font(.system(size: 14, weight: .semibold)).frame(width: 31,height: 31)
                            .foregroundStyle(Color.paper).background(Color.text, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(session.working ? !session.here : session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help(session.working ? "Stop generation" : "Send")
                    .accessibilityLabel(session.working ? "Stop generation" : "Send")
                }
            }
            .padding(16).background(Color.surface, in: RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).stroke(Color.line))
            if let footer { Text(footer).font(.system(size: 12)).foregroundStyle(Color.soft) }
        }
        .frame(maxWidth: 660).padding(.bottom, 20)
    }

    private var footer: String? {
        if session.working && !session.here { return "Working in another conversation" }
        if let model = session.currentModel, !model.engine.local { return "Context is shared with " + model.destinationName }
        if session.attachment?.name.hasPrefix("Web sources") == true { return "Search results from Exa · Reply runs on this Mac" }
        return nil
    }
}

private struct MessageActions<Actions: View>: View {
    @ViewBuilder let actions: () -> Actions
    @State private var anchor: UnitPoint?

    var body: some View {
        SecondaryClick { anchor = $0 }
            .popover(isPresented: Binding(get: { anchor != nil }, set: { if !$0 { anchor = nil } }),
                     attachmentAnchor: .point(anchor ?? .center)) {
                VStack(spacing: 2) { actions() }
                    .padding(7).frame(width: 236)
                    .foregroundStyle(Color.text).presentationBackground(Color.surface)
            }
    }

    // Selectable Text consumes SwiftUI context menus. Intercept only secondary
    // clicks, leaving text selection, links and scrolling with the row below.
    private struct SecondaryClick: NSViewRepresentable {
        let open: (UnitPoint) -> Void

        func makeNSView(context: Context) -> Target { Target() }
        func updateNSView(_ view: Target, context: Context) { view.open = open }

        final class Target: NSView {
            var open: ((UnitPoint) -> Void)?
            override var isFlipped: Bool { true }

            override func hitTest(_ point: NSPoint) -> NSView? {
                guard let event = NSApp.currentEvent, event.type == .rightMouseDown ||
                    (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
                return super.hitTest(point)
            }

            override func mouseDown(with event: NSEvent) { rightMouseDown(with: event) }
            override func rightMouseDown(with event: NSEvent) {
                let point = convert(event.locationInWindow, from: nil)
                open?(UnitPoint(x: point.x / bounds.width, y: point.y / bounds.height))
            }
        }
    }
}

private struct DocumentPreview: View {
    let name: String
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Glyph("doc", size: 14)
                    Text(name).lineLimit(1)
                    Glyph(expanded ? "chevron.up" : "chevron.down", size: 10)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded { Text(text).textSelection(.enabled) }
        }.font(.callout).foregroundStyle(Color.soft)
    }
}
