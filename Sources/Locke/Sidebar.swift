import SwiftUI
import LockeCore

struct Sidebar: View {
    @Bindable var session: Session
    @State private var showSettled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Mark(size: 24)
                Text("Locke").font(.custom("Georgia-Bold", size: 23)).tracking(-0.7)
            }.padding(.leading, 9).padding(.bottom, 19)
            switcher
            if let workspace = session.workspace {
                projectNavigation(workspace)
            } else {
                navigation("New chat", "square.and.pencil") { session.newChat() }
                navigation("New project", "folder.badge.plus") { session.showProject = true }
                sectionTitle("Recent")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(session.chats.filter { $0.title != nil }) { item in
                            navigation(item.displayName, "bubble.left", selected: session.selected == item.id) {
                                Task { await session.openChat(item.id) }
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if session.workspace != nil {
                navigation("Project settings", "slider.horizontal.3") { session.sheet = .settings }
            }
        }
        .padding(.horizontal, 13).padding(.top, 56).padding(.bottom, 11)
    }

    private var switcher: some View {
        QuietMenu {
            ActionRow("Chats outside projects", "bubble.left", selected: session.workspace == nil) { session.openChats() }
            if !session.projects.isEmpty {
                Divider().padding(.vertical, 3)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(session.projects) { project in
                            ActionRow(project.name, "folder", selected: session.workspace?.project.id == project.id) {
                                Task { await session.open(project.id) }
                            }
                        }
                    }
                }.frame(height: min(252, CGFloat(session.projects.count) * 36)).scrollBounceBehavior(.basedOnSize)
            }
            Divider().padding(.vertical, 3)
            ActionRow("New project", "folder.badge.plus") { session.showProject = true }
        } label: {
            HStack(spacing: 9) {
                Glyph(session.workspace == nil ? "bubble.left.and.bubble.right" : "folder")
                Text(session.workspace?.project.name ?? "Chats").font(.system(size: 14,weight: .semibold)).lineLimit(1)
                Spacer()
                Glyph("chevron.down", size: 11).foregroundStyle(Color.soft)
            }.padding(10)
        }.help("Switch projects or chats")
    }

    private func sectionTitle(_ title: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12,weight: .medium))
            Spacer()
            if session.workspace != nil {
                Button { session.sheet = .thread } label: { Glyph("plus",size: 13).frame(width: 22,height: 22) }
                    .buttonStyle(.plain).accessibilityLabel("New thread").help("New thread (⌘N)")
            }
        }.foregroundStyle(Color.soft).padding(.horizontal, 10).padding(.top, 21).padding(.bottom, 5)
    }

    @ViewBuilder private func projectNavigation(_ workspace: Workspace) -> some View {
        navigation("Coordinator", "bubble.left", selected: !session.memoryOpen && session.chat?.isCoordinator == true) {
            Task { await session.open(workspace.project.id) }
        }
        navigation("Project memory", "book", selected: session.memoryOpen) { session.memoryOpen = true }
        sectionTitle("Threads")
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                let active = workspace.threads.filter { !$0.settled }
                let settled = workspace.threads.filter(\.settled)
                ForEach(active) { conversationRow($0) }
                if workspace.threads.isEmpty {
                    Text("Your coordinator will start threads as work comes up.")
                        .font(.system(size: 12)).foregroundStyle(Color.soft)
                        .lineSpacing(3).padding(10).fixedSize(horizontal: false,vertical: true)
                }
                if !settled.isEmpty {
                    Button { showSettled.toggle() } label: {
                        HStack(spacing: 8) {
                            Glyph(showSettled ? "chevron.down" : "chevron.right", size: 10)
                            Text("Settled · \(settled.count)").font(.callout)
                            Spacer()
                        }.padding(10).foregroundStyle(Color.soft).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if showSettled { ForEach(settled) { conversationRow($0) } }
                }
            }
        }
    }

    private func conversationRow(_ chat: Conversation) -> some View {
        HStack(spacing: 0) {
            navigation(chat.title, chat.locked ? "lock" : chat.settled ? "checkmark.circle" : "text.bubble",
                       selected: !session.memoryOpen && session.selected == chat.id) {
                Task { await session.open(chat.projectID, thread: chat.id) }
            }
            MoreActions(title: "Thread actions") { ThreadActions(session: session, chat: chat) }
        }
    }

    private func navigation(_ title: String, _ icon: String, selected: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Glyph(icon)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13,weight: selected ? .medium : .regular))
            .padding(.horizontal, 10).padding(.vertical, 9).foregroundStyle(Color.text)
            .background(selected ? Color.text.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ThreadActions: View {
    let session: Session
    let chat: Conversation
    var body: some View {
        ActionRow(chat.settled ? "Reopen" : "Settle", chat.settled ? "arrow.uturn.backward" : "checkmark.circle") {
            session.changeStatus(chat, settled: !chat.settled)
        }
        if chat.settled {
            ActionRow(chat.locked ? "Allow reopening" : "Keep settled",chat.locked ? "lock.open" : "lock") {
                session.changeStatus(chat, settled: true, lock: !chat.locked)
            }
        }
    }
}

struct TopBar: View {
    @Bindable var session: Session
    var body: some View {
        HStack(spacing: 12) {
            Text(session.memoryOpen ? "Project memory" : session.chat?.title ?? session.standalone?.displayName ?? "Chats")
                .font(.system(size: 14,weight: .medium)).lineLimit(1)
            if !session.memoryOpen && session.chat?.settled == true {
                Text("Settled").font(.caption).foregroundStyle(Color.soft)
            }
            Spacer()
            if session.memoryOpen {
                Button { session.sheet = .memory } label: { Glyph("plus") }
                    .buttonStyle(.plain).help("Add a memory").accessibilityLabel("Add a memory")
            } else {
                MoreActions(title: "Conversation actions") {
                    if let chat = session.chat {
                        if !chat.isCoordinator {
                            ThreadActions(session: session, chat: chat)
                            ActionRow("Change AI", "sparkles") { session.sheet = .model }
                            Divider()
                        }
                        ActionRow("Project settings", "slider.horizontal.3") { session.sheet = .settings }
                        ActionRow("Chats outside projects", "bubble.left") { session.openChats() }
                    } else {
                        ActionRow("New chat", "square.and.pencil") { session.newChat() }
                        ActionRow("Change AI", "sparkles") { session.sheet = .model }
                    }
                    ActionRow("New project", "folder.badge.plus") { session.showProject = true }
                }
            }
        }
        .padding(.horizontal, 23).padding(.leading, session.sidebar ? 0 : 73)
        .frame(height: 53).background(Color.paper)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
}
