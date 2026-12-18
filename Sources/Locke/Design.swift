import SwiftUI

extension Color {
    static func ink(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let code = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(code >> 16) / 255, green: CGFloat((code >> 8) & 255) / 255,
                           blue: CGFloat(code & 255) / 255, alpha: 1)
        })
    }
    static let paper = ink(0xFCFBF8, 0x242422)
    static let rail = ink(0xF3F1EB, 0x1D1D1C)
    static let surface = ink(0xFFFFFF, 0x302F2C)
    static let text = ink(0x292923, 0xF2F0E9)
    static let soft = ink(0x6C6B61, 0xBCB9AE)
    static let spice = ink(0xA34C2D, 0xEBA282)
    static let line = ink(0xE5E2D9, 0x403F3B)
}

struct Mark: View {
    var size: CGFloat = 24
    var body: some View {
        Canvas { context, area in
            let scale = area.width / 24
            var path = Path()
            for points: [CGPoint] in [
                [.init(x: 3,y: 5), .init(x: 9,y: 2.5), .init(x: 9,y: 17), .init(x: 3,y: 19.5), .init(x: 3,y: 5)],
                [.init(x: 9,y: 17), .init(x: 15,y: 14.5), .init(x: 15,y: 4)],
                [.init(x: 5,y: 22), .init(x: 21,y: 15.5), .init(x: 21,y: 8)]
            ] { path.addLines(points) }
            context.stroke(path.applying(.init(scaleX: scale, y: scale)), with: .color(.spice),
                           style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round))
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct Glyph: View {
    let name: String
    let size: CGFloat
    init(_ name: String, size: CGFloat = 16) { self.name = name; self.size = size }
    var body: some View {
        Image(systemName: name).resizable().scaledToFit().fontWeight(.regular)
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

extension View {
    func lockeField() -> some View {
        textFieldStyle(.plain).font(.system(size: 14))
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
    }
}

struct QuietMenu<Content: View, Label: View>: View {
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: () -> Label
    @State private var visible = false
    var body: some View {
        Button { visible.toggle() } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .popover(isPresented: $visible) {
                VStack(alignment: .leading, spacing: 2) { content() }
                    .padding(7).frame(width: 236)
                    .background(Color.surface).foregroundStyle(Color.text)
                    .presentationBackground(Color.surface)
            }
    }
}

struct ActionRow: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    init(_ title: String, _ icon: String, selected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button {
            dismiss()
            action()
        } label: {
            HStack(spacing: 10) {
                Glyph(icon, size: 15).foregroundStyle(Color.soft)
                Text(title).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 2)
                if selected { Glyph("checkmark", size: 13).foregroundStyle(Color.spice) }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(hovered || selected ? Color.text.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .opacity(enabled ? 1 : 0.45).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MoreActions<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        QuietMenu { content() } label: {
            Glyph("ellipsis").foregroundStyle(Color.soft).frame(width: 26,height: 26)
        }.accessibilityLabel(title).help(title)
    }
}

struct RootView: View {
    @Bindable var session: Session

    var body: some View {
        Group {
            if session.loading { ProgressView().controlSize(.small) }
            else if session.space != nil {
                HStack(spacing: 0) {
                    if session.sidebar {
                        Sidebar(session: session)
                            .frame(width: 238).background(Color.rail)
                        Rectangle().fill(Color.line).frame(width: 1)
                    }
                    VStack(spacing: 0) {
                        TopBar(session: session)
                        if session.memoryOpen, let ws = session.workspace {
                            MemoryView(session: session, workspace: ws)
                        } else {
                            ConversationView(session: session).id(session.selected)
                        }
                    }
                }
            } else { Onboarding(session: session) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.text).background(Color.paper).tint(Color.spice).ignoresSafeArea()
        .sheet(isPresented: $session.showProject) {
            Onboarding(session: session, initialModel: session.currentModel)
                .frame(width: 650, height: 520).background(Color.paper)
                .interactiveDismissDisabled(session.preparing)
        }
        .sheet(item: $session.sheet) { panel in
            Editor(session: session, panel: panel)
        }
        .sheet(item: $session.browsing, onDismiss: { session.exportText = "" }) { purpose in
            FileBrowser(purpose: purpose, start: session.folder) { url in session.applyFile(url, purpose: purpose) }
        }
        .sheet(isPresented: $session.confirmShare) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Share this document?").font(.custom("Georgia",size: 24))
                Text("The text of “" + (session.attachment?.name ?? "this attachment") + "” will be sent to " +
                     (session.currentModel?.destinationName ?? "your provider") + " and saved in this chat.")
                    .foregroundStyle(Color.soft).lineSpacing(3)
                HStack {
                    Spacer()
                    Button("Cancel") { session.confirmShare = false }.buttonStyle(QuietAction()).keyboardShortcut(.cancelAction)
                    Button("Share and send") { session.confirmShare = false; session.send(approved: true) }
                        .buttonStyle(SetupAction(compact: true))
                }
            }.padding(26).frame(width: 412).background(Color.paper)
        }
        .sheet(isPresented: Binding(get: { session.error != nil }, set: { _ in session.error = nil })) {
            VStack(alignment: .leading, spacing: 18) {
                Mark()
                Text(session.error ?? "").lineSpacing(3).textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("OK") { session.error = nil }.buttonStyle(SetupAction(compact: true)).keyboardShortcut(.defaultAction)
                }
            }.padding(26).frame(width: 400).background(Color.paper)
        }
    }
}
