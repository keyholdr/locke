import SwiftUI
import LockeCore

struct MemoryView: View {
    @Bindable var session: Session
    let workspace: Workspace
    @State private var editing: String?
    @State private var text = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("What Locke remembers").font(.custom("Georgia", size: 30)).tracking(-0.6)
                Text("Only shared inside “\(workspace.project.name)”. Say “Remember that…” or right-click a message and choose “Remember in project”.")
                    .foregroundStyle(Color.soft).font(.system(size: 14)).lineSpacing(4)
                Divider()
                if workspace.memories.isEmpty {
                    Text("Nothing saved yet.").foregroundStyle(Color.soft)
                }
                ForEach(workspace.memories) { memory in
                    VStack(alignment: .leading, spacing: 9) {
                        if editing == memory.id {
                            TextField("Memory", text: $text, axis: .vertical).lockeField()
                            HStack {
                                Button("Cancel") { editing = nil }.buttonStyle(QuietAction())
                                Button("Save") {
                                    let value = text, id = workspace.project.id
                                    session.perform { try await $0.changeMemory(memory.id, in: id, text: value) }
                                    editing = nil
                                }.buttonStyle(SetupAction(compact: true)).keyboardShortcut(.defaultAction)
                            }
                        } else {
                            HStack(alignment: .top) {
                                Text(memory.text).font(.custom("Georgia", size: 17)).textSelection(.enabled)
                                Spacer()
                                MoreActions(title: "Memory actions") {
                                    ActionRow("Edit", "pencil") { editing = memory.id; text = memory.text }
                                    ActionRow("Forget", "trash") {
                                        let id = workspace.project.id
                                        session.perform { try await $0.changeMemory(memory.id, in: id, text: nil) }
                                    }
                                }
                            }
                            if let source = memory.sourceID {
                                Button {
                                    Task { await session.open(workspace.project.id, thread: memory.threadID, source: source) }
                                } label: { Label(memory.sourceTitle, systemImage: "arrow.up.right") }
                                    .buttonStyle(.plain).font(.caption).foregroundStyle(Color.soft)
                            } else { Text("Added by you").font(.caption).foregroundStyle(Color.soft) }
                        }
                    }
                    Divider()
                }
                if !workspace.memories.isEmpty {
                    Text("Forgetting a saved item leaves the original conversation intact.")
                        .font(.caption).foregroundStyle(Color.soft)
                }
            }.frame(maxWidth: 630, alignment: .leading).padding(42).frame(maxWidth: .infinity)
        }
    }
}
