import SwiftUI
import LockeCore
import LockeRuntime

struct Editor: View {
    @Bindable var session: Session
    let panel: Session.Panel
    @State private var value: String
    @State private var key = ""
    @State private var model: Model?
    @State private var inherit: Bool
    @Environment(\.dismiss) private var dismiss

    init(session: Session, panel: Session.Panel) {
        self.session = session
        self.panel = panel
        let project = session.workspace?.project
        let active = panel == .settings ? project?.model : session.currentModel
        _model = State(initialValue: active)
        _inherit = State(initialValue: panel == .model && project != nil && session.chat?.model == nil)
        _value = State(initialValue: panel == .settings ? project?.instructions ?? "" : "")
    }

    private var title: String {
        switch panel {
        case .thread: "New thread"
        case .memory: "Remember for this project"
        case .model: session.standalone == nil ? "AI for this thread" : "AI for this chat"
        case .settings: "Project settings"
        case .search: "Search the web"
        }
    }

    private var choosesAI: Bool { panel == .settings || panel == .model }

    var body: some View {
        Group {
            if let download = session.download, choosesAI {
                DownloadView(download: download, catalog: session.catalog, canCloseWindow: false)
                    .frame(minHeight: 410)
            } else {
                form
            }
        }
        .padding(26).frame(width: choosesAI ? 614 : 418)
        .foregroundStyle(Color.text).tint(Color.spice).background(Color.paper)
        .onAppear {
            session.setupError = nil
            if choosesAI { session.catalog = session.installer.catalog() }
        }
        .onChange(of: model) { session.setupError = nil }
        .interactiveDismissDisabled(session.preparing)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.custom("Georgia", size: 24)).accessibilityAddTraits(.isHeader)
            Group {
                if choosesAI {
                    providerSettings
                } else if panel == .search {
                    TextField("Search terms", text: $value).lockeField()
                    SecureField("Exa API key · leave empty to use saved key", text: $key).lockeField()
                    Text("Only your search terms go to Exa. Results are added to your draft. Your Exa account may be charged.")
                        .foregroundStyle(Color.soft)
                    removeKey("Exa")
                } else {
                    TextField(panel == .thread ? "Thread title" : "What should Locke remember?", text: $value, axis: .vertical)
                        .lineLimit(1...5).lockeField()
                }
            }.disabled(session.preparing)
            if let error = session.setupError {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel") {
                    if session.preparing { session.cancelSetup() }
                    else { dismiss() }
                }.buttonStyle(QuietAction()).keyboardShortcut(.cancelAction)
                Button(actionTitle, action: save)
                    .buttonStyle(SetupAction(compact: true)).keyboardShortcut(.defaultAction)
                    .disabled(session.preparing || (!choosesAI && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }
    }

    private var actionTitle: String {
        if panel == .thread { return "Create" }
        if panel == .search { return "Search" }
        if choosesAI && !inherit, let choice = session.catalog.choice(for: model), !choice.installed {
            return choice.partialBytes > 0 ? "Resume download" : "Download and save"
        }
        return "Save"
    }

    @ViewBuilder private var providerSettings: some View {
        if panel == .model, let project = session.workspace?.project {
            Button {
                inherit.toggle()
                session.setupError = nil
            } label: {
                HStack(spacing: 9) {
                    Glyph(inherit ? "checkmark.square.fill" : "square").foregroundStyle(Color.spice)
                    Text("Use project default")
                    ModelLabel(model: project.model, catalog: session.catalog)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(inherit ? .isSelected : [])
        }
        if !inherit {
            ProviderTiles(selection: $model, key: $key, catalog: session.catalog, runtime: session.runtime)
            GatewayLink(selection: $model, key: $key)
            if model?.engine == .venice { removeKey("Venice") }
        }
        if panel == .settings {
            TextField("Project instructions", text: $value, axis: .vertical).lineLimit(2...4).lockeField()
        }
        if (inherit ? session.workspace?.project.model : model)?.engine.local == false {
            Text("Your next message will share conversation history with this provider.")
                .font(.system(size: 12)).foregroundStyle(Color.soft)
        }
    }

    private func removeKey(_ service: String) -> some View {
        Button("Remove saved \(service) key") {
            do {
                try Keychain.remove(service)
                key = ""
            } catch { session.setupError = error.localizedDescription }
        }.buttonStyle(.plain).foregroundStyle(Color.spice)
    }

    private func save() {
        let text = value
        switch panel {
        case .thread: session.newThread(text)
        case .memory:
            guard let ws = session.workspace else { return }
            session.perform { try await $0.remember(text, in: ws.project.id, thread: ws.coordinator.id) }
        case .model, .settings:
            if !inherit {
                session.prepare(model, key: key) { ready in
                    session.configure(model: ready, instructions: panel == .settings ? text : nil)
                    dismiss()
                }
                return
            }
            session.configure(model: nil, instructions: nil)
        case .search: session.search(text, key: key)
        }
        dismiss()
    }
}
