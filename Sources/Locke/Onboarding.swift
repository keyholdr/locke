import SwiftUI
import LockeCore

struct Onboarding: View {
    private enum Step { case welcome, provider, project }
    @Bindable var session: Session
    private let firstRun: Bool
    @State private var step: Step
    @State private var prepared: Model?
    @State private var selection: Model?
    @State private var name = ""
    @State private var key = ""
    @FocusState private var editingName: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: Session, initialModel: Model? = nil) {
        self.session = session
        firstRun = initialModel == nil
        _step = State(initialValue: firstRun ? .welcome : .project)
        _prepared = State(initialValue: initialModel)
        _selection = State(initialValue: initialModel)
    }

    var body: some View {
        GeometryReader { size in
            ScrollView {
                VStack(spacing: 0) {
                    switch step {
                    case .welcome: welcome
                    case .provider:
                        if let download = session.download {
                            DownloadView(download: download, catalog: session.catalog, canCloseWindow: firstRun)
                        } else {
                            providers
                        }
                    case .project: project
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: max(0, size.size.height - 86))
                .padding(.top, 54).padding(.bottom, 32)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: step)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: session.download != nil)
            }
            .scrollBounceBehavior(.basedOnSize)
            .overlay(alignment: .topLeading) {
                if step != .welcome && session.download == nil {
                    HStack(spacing: 14) {
                        if firstRun || step == .provider {
                            Button { move(to: step == .project ? .provider : firstRun ? .welcome : .project) } label: {
                                Label("Back", systemImage: "chevron.left")
                            }.buttonStyle(.plain).keyboardShortcut(.leftArrow, modifiers: .command)
                        }
                        if !firstRun {
                            Button("Cancel") { session.showProject = false }
                                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                        }
                    }
                    .foregroundStyle(Color.soft).disabled(session.preparing)
                    .padding(.leading, 22).padding(.top, firstRun ? 35 : 20)
                }
            }
        }
        .foregroundStyle(Color.text).tint(Color.spice)
        .onAppear { session.setupError = nil }
    }

    private func move(to next: Step) {
        session.setupError = nil
        step = next
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            WelcomeMark().padding(.bottom, 23)
            heading("Welcome to Locke", size: 43)
            Text("Your ideas belong to you. Locke is open-source AI built to put you in control. Run it on your Mac, decide what you share, and make it your own.")
                .font(.system(size: 16)).foregroundStyle(Color.soft).lineSpacing(5)
                .multilineTextAlignment(.center).frame(maxWidth: 430).padding(.top, 15)
            primary("Get started", arrow: true) { move(to: .provider) }
                .padding(.top, 32)
        }.padding(.bottom, 36)
    }

    private var providers: some View {
        VStack(spacing: 0) {
            heading("Choose your AI")
            Text("You can change your choice at any time.")
                .font(.system(size: 15)).foregroundStyle(Color.soft).padding(.top, 9)
            ProviderTiles(selection: $selection, key: $key, catalog: session.catalog, runtime: session.runtime)
                .disabled(session.preparing)
                .onAppear { session.catalog = session.installer.catalog() }
                .onChange(of: selection) { session.setupError = nil }
                .padding(.top, 23)
            setupError
            let choice = session.catalog.choice(for: selection)
            let action = choice?.partialBytes ?? 0 > 0 ? "Resume download" : "Download and continue"
            primary(choice?.installed == false ? action : "Continue", arrow: true) {
                session.prepare(selection, key: key) { model in
                    prepared = model
                    key = ""
                    move(to: .project)
                }
            }.disabled(session.preparing || (selection == nil && session.catalog.recommended == nil)).padding(.top, 15)
            GatewayLink(selection: $selection, key: $key)
                .disabled(session.preparing).padding(.top, 14)
        }.frame(width: 562)
    }

    private var project: some View {
        VStack(spacing: 0) {
            Image(systemName: "folder")
                .font(.system(size: 32,weight: .light)).foregroundStyle(Color.spice).accessibilityHidden(true)
                .padding(.bottom, 17)
            heading("Start a project")
            Text("Give related chats a shared memory and a coordinator to keep track of the work.")
                .font(.system(size: 15)).lineSpacing(4).foregroundStyle(Color.soft)
                .multilineTextAlignment(.center).frame(width: 390).padding(.top, 10)
            TextField("Project name, like Personal finances", text: $name)
                .textFieldStyle(.plain).font(.system(size: 16))
                .padding(.horizontal, 16).frame(width: 398, height: 48)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(editingName ? Color.spice.opacity(0.6) : Color.line))
                .focused($editingName).padding(.top, 25)
                .accessibilityLabel("Project name")
                .onAppear { editingName = true }
            setupError
            primary("Create project") {
                if let prepared { session.start(model: prepared, projectName: name) }
            }
            .disabled(session.preparing || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .padding(.top, 19)
            if firstRun {
                Button("Chat without a project") {
                    if let prepared { session.start(model: prepared, projectName: nil) }
                }
                .buttonStyle(QuietAction()).padding(.top, 12).disabled(session.preparing)
            } else if let prepared {
                Button { move(to: .provider) } label: {
                    HStack(spacing: 10) {
                        ModelLabel(model: prepared, catalog: session.catalog)
                        Text("Change").foregroundStyle(Color.spice)
                    }
                }.buttonStyle(QuietAction()).frame(maxWidth: 398).padding(.top, 12)
            }
        }
    }

    @ViewBuilder private var setupError: some View {
        if let error = session.setupError {
            Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                .frame(maxWidth: 465).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        }
    }

    private func heading(_ text: String, size: CGFloat = 34) -> some View {
        Text(text).font(.custom("Georgia", size: size)).tracking(-0.9).accessibilityAddTraits(.isHeader)
    }

    private func primary(_ text: String, arrow: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Text(text)
                if arrow { Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold)) }
            }
        }.buttonStyle(SetupAction()).keyboardShortcut(.defaultAction)
    }
}

struct SetupAction: ButtonStyle {
    var compact = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14,weight: .semibold))
            .foregroundStyle(Color.paper)
            .padding(.horizontal, compact ? 17 : 24).frame(minWidth: compact ? 76 : 168, minHeight: compact ? 34 : 42)
            .background(Color.text, in: RoundedRectangle(cornerRadius: compact ? 9 : 12))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.38 : configuration.isPressed ? 0.73 : 1)
    }
}

struct QuietAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .medium))
            .foregroundStyle(configuration.isPressed ? Color.spice : Color.soft)
            .padding(.horizontal, 12).padding(.vertical, 7).contentShape(Rectangle())
    }
}

private struct WelcomeMark: View {
    var body: some View {
        ZStack {
            BookPages(moving: false)
            Mark(size: 59).offset(y: -18)
        }.frame(width: 340,height: 116).accessibilityHidden(true)
    }
}

struct BookPages: View {
    let moving: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !moving)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) / 3
            Canvas { context, _ in
                // A fan of page edges underneath the same folded mark used in the app.
                for side in [-1.0, 1.0] {
                    for page in 0..<8 {
                        let t = Double(page) / 7
                        var path = Path()
                        path.move(to: CGPoint(x: 170, y: 98 + t * 13))
                        path.addCurve(to: CGPoint(x: 170 + side * (109 + 42 * t), y: 40 + 44 * t),
                                      control1: CGPoint(x: 170 + side * 35, y: 67 + 28 * t),
                                      control2: CGPoint(x: 170 + side * 61, y: 82 + 13 * t))
                        context.stroke(path, with: .color(Color.spice.opacity(0.53 - t * 0.4)), lineWidth: 1.05)
                        if moving {
                            // A soft highlight travels inward along each page.
                            let end = (1 - phase) * 1.65 - t * 0.3
                            let start = end - 0.35
                            if start < 1 && end > 0 {
                                let arc = path.trimmedPath(from: max(0, start), to: min(1, end))
                                context.stroke(arc, with: .color(Color.spice.opacity(0.52 - t * 0.25)), lineWidth: 1.2)
                            }
                        }
                    }
                }
            }
        }
    }
}
