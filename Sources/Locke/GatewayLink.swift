import SwiftUI
import LockeCore
import LockeRuntime

struct GatewayLink: View {
    @Binding var selection: Model?
    @Binding var key: String
    @State private var editing = false

    var body: some View {
        Button { editing = true } label: {
            HStack(spacing: 6) {
                Text(selection?.engine == .gateway ? "Edit Custom Gateway" : "Custom Gateway")
                Glyph("arrow.right", size: 11)
            }.font(.system(size: 13, weight: .medium)).foregroundStyle(Color.soft)
                .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $editing) {
            GatewayEditor(existing: selection?.engine == .gateway ? selection : nil,
                          pendingKey: selection?.engine == .gateway ? key : "") { model, secret in
                selection = model
                key = secret
            }
        }
    }
}

struct GatewayEditor: View {
    let existing: Model?
    let pendingKey: String
    var suggestedID: String = ""
    let save: (Model, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var identifier = ""
    @State private var secret = ""
    @State private var error: String?
    @State private var removed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Custom Gateway").font(.custom("Georgia", size: 25)).accessibilityAddTraits(.isHeader)
            Text("Connect an OpenAI-compatible server you trust. It will receive your messages and conversation context. Usage fees may apply.")
                .lineSpacing(3).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Base URL").fontWeight(.medium)
                TextField("https://example.com/v1", text: $address)
                    .accessibilityLabel("Base URL").lockeField()
                    .onChange(of: address) { old, _ in
                        if !old.isEmpty { secret = "" }
                        error = nil
                    }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Model ID").fontWeight(.medium)
                TextField("Model name from your gateway", text: $identifier)
                    .accessibilityLabel("Model ID").lockeField()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("API key").fontWeight(.medium)
                SecureField("Optional · Leave blank to use a saved key", text: $secret)
                    .accessibilityLabel("API key").lockeField()
                Text("Keys are saved in Keychain for this address.").foregroundStyle(Color.soft).font(.caption)
                if let existing, existing.baseURL == address, !removed {
                    Button("Remove saved key") {
                        do {
                            let gateway = try Gateway(address: address, identifier: existing.identifier)
                            try Keychain.remove(gateway.account)
                            secret = ""
                            removed = true
                        } catch { self.error = error.localizedDescription }
                    }.buttonStyle(.plain).foregroundStyle(Color.spice)
                }
            }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(QuietAction()).keyboardShortcut(.cancelAction)
                Button("Use gateway") {
                    do {
                        let gateway = try Gateway(address: address, identifier: identifier)
                        save(gateway.model, secret.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(SetupAction(compact: true)).keyboardShortcut(.defaultAction)
                    .disabled(address.isEmpty || identifier.isEmpty)
            }
        }
        .padding(26).frame(width: 470).foregroundStyle(Color.text).tint(Color.spice).background(Color.paper)
        .onAppear {
            address = existing?.baseURL ?? ""
            identifier = existing?.identifier ?? suggestedID
            secret = pendingKey
        }
    }
}
