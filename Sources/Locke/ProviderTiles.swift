import SwiftUI
import LockeCore
import LockeRuntime

enum Provider: String, CaseIterable {
    case local, catalog, openai, claude, antigravity, venice, gateway, qwen, microsoft, mistral
    case google, deepseek, meta, nvidia, zai, minimax, huggingface, thinkingmachines, alibaba, deepmind

    init(model: Model?) {
        switch model?.engine {
        case .codex: self = .openai
        case .claude: self = .claude
        case .antigravity: self = .antigravity
        case .venice: self = .venice
        case .gateway: self = .gateway
        case .gguf, .mlx: self = .catalog
        case nil: self = .local
        }
    }

    static func maker(_ name: String) -> Provider {
        switch name {
        case "Z.ai": .zai
        case "Hugging Face": .huggingface
        case "Thinking Machines Lab": .thinkingmachines
        case "Google DeepMind": .deepmind
        case "Mistral AI": .mistral
        default: Provider(rawValue: name.lowercased()) ?? .local
        }
    }

    static func logo(for model: Model, catalog: ModelCatalog) -> Provider {
        guard model.engine.local else { return Provider(model: model) }
        if let known = catalog.choice(for: model) {
            // Keep the model's familiar mark separate from its lab in the sidebar.
            if known.entry.name.hasPrefix("Qwen") { return .qwen }
            if known.entry.name.hasPrefix("Gemma") { return .google }
            return maker(known.entry.provider)
        }
        let name = URL(fileURLWithPath: model.identifier).lastPathComponent.lowercased()
        if name.contains("qwen") { return .qwen }
        if name.contains("gemma") { return .google }
        if name.contains("deepseek") { return .deepseek }
        if name.contains("inkling") { return .thinkingmachines }
        if name.contains("llama") { return .meta }
        if name.contains("gpt-oss") { return .openai }
        if name.contains("phi-4") { return .microsoft }
        if name.contains("ministral") || name.contains("mistral") { return .mistral }
        return .local
    }

    var title: String {
        switch self {
        case .local: "Recommended"
        case .catalog: "Browse models"
        case .openai: "ChatGPT"
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        case .venice: "Venice"
        case .gateway: "Custom Gateway"
        case .qwen: "Qwen"
        case .alibaba: "Alibaba"
        case .deepmind: "Google DeepMind"
        case .microsoft: "Microsoft"
        case .mistral: "Mistral AI"
        case .google: "Google"
        case .deepseek: "DeepSeek"
        case .meta: "Meta"
        case .nvidia: "NVIDIA"
        case .zai: "Z.ai"
        case .minimax: "MiniMax"
        case .huggingface: "Hugging Face"
        case .thinkingmachines: "Thinking Machines Lab"
        }
    }

    var subtitle: String {
        switch self {
        case .local: "On this Mac"
        case .catalog: "Pick from a list"
        case .openai: "OpenAI"
        case .claude: "Anthropic"
        case .antigravity: "Google"
        case .venice: "API key"
        case .gateway: "Your server"
        default: "Local"
        }
    }

    @MainActor static let images: [Provider: NSImage] = {
        var logos = [Provider: NSImage]()
        for item in allCases where ![.local, .catalog, .gateway].contains(item) {
            let ext = item == .thinkingmachines ? "png" : "svg"
            if let url = Bundle.main.url(forResource: item.rawValue, withExtension: ext, subdirectory: "Providers"),
               let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 {
                let scale = 48 / max(image.size.width, image.size.height)
                image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                logos[item] = image
            }
        }
        return logos
    }()
}

struct ProviderLogo: View {
    let provider: Provider
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let image = Provider.images[provider] {
                let tintQwen = provider == .qwen && scheme == .dark
                let monochrome = provider == .openai || provider == .venice || provider == .zai
                Image(nsImage: image)
                    .renderingMode(monochrome || tintQwen ? .template : .original)
                    .resizable().scaledToFit()
                    .foregroundStyle(tintQwen ? Color(red: 0.62, green: 0.65, blue: 1) : Color.text)
            } else {
                Image(systemName: provider == .catalog ? "square.grid.2x2" : provider == .gateway ? "globe" : "laptopcomputer")
                    .resizable().scaledToFit().fontWeight(.regular).foregroundStyle(Color.text)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct ProviderTiles: View {
    @Binding var selection: Model?
    @Binding var key: String
    let catalog: ModelCatalog
    let runtime: Runtime
    @State private var inspected: ModelCatalog.Choice?
    @State private var veniceModel = "venice-uncensored"
    @State private var hover: Provider?
    @State private var browsing = false

    private var chosen: Provider {
        if selection == catalog.recommended?.model { return .local }
        return Provider(model: selection)
    }

    var body: some View {
        VStack(spacing: 0) {
            groupTitle("Free", hint: "Runs on this Mac · No account needed")
            HStack(spacing: 12) {
                tile(.local, horizontal: true)
                    .disabled(catalog.recommended == nil)
                tile(.catalog, horizontal: true)
            }
            groupTitle("Paid", hint: "Use your account").padding(.top, 21)
            HStack(spacing: 12) {
                ForEach([Provider.openai, .claude, .antigravity, .venice], id: \.self) { item in
                    tile(item, horizontal: false)
                }
            }
            if chosen == .venice {
                HStack(spacing: 10) {
                    SecureField("Venice API key", text: $key)
                        .accessibilityLabel("Venice API key").lockeField()
                    HStack(spacing: 7) {
                        ProviderLogo(provider: .venice, size: 17)
                        TextField("Model name", text: $veniceModel)
                            .accessibilityLabel("Venice model name")
                            .onChange(of: veniceModel) { _, value in selection = Model(.venice, value) }
                        ModelLabel.indicator(local: false)
                    }.lockeField()
                }.padding(.top, 12)
            }
            if let selection, !selection.engine.local && chosen != .venice {
                ModelLabel(model: selection, catalog: catalog)
                    .padding(.top, 14).frame(maxWidth: 490)
            }
            Text(details).multilineTextAlignment(.center)
                .font(.system(size: 13)).foregroundStyle(Color.soft)
                .lineSpacing(3).frame(maxWidth: 490, minHeight: 38)
                .fixedSize(horizontal: false,vertical: true).padding(.top, selection?.engine.local == false ? 4 : 12)
        }
        .onAppear { if selection?.engine == .venice { veniceModel = selection?.identifier ?? "" } }
        .sheet(isPresented: $browsing) {
            ModelBrowser(catalog: catalog, selected: selection ?? catalog.recommended?.model, runtime: runtime) { model, secret in
                key = secret
                selection = model
            }
        }
        .sheet(item: $inspected) { choice in
            ModelDetails(choice: choice, catalog: catalog, runtime: runtime, action: .select { model, secret in
                key = secret
                selection = model
                inspected = nil
            })
        }
    }

    private func groupTitle(_ title: String, hint: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 15,weight: .semibold)).accessibilityAddTraits(.isHeader)
            Rectangle().fill(Color.line).frame(height: 1)
            Text(hint).font(.system(size: 12)).foregroundStyle(Color.soft)
        }.padding(.bottom, 10)
    }

    private func tile(_ item: Provider, horizontal: Bool) -> some View {
        let selected = chosen == item && (item != .local || catalog.recommended != nil)
        let model = item == .local ? catalog.recommended?.model : item == .catalog && selected ? selection : nil
        let subtitle = item == .local ? "No suitable model" : item.subtitle
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 15)) : AnyLayout(VStackLayout(spacing: 8))
        return Button { choose(item) } label: {
            Group {
                if let model {
                    ModelLabel(model: model, catalog: catalog, heading: item.title)
                } else {
                    layout {
                        ProviderLogo(provider: item,size: 30)
                        VStack(alignment: horizontal ? .leading : .center, spacing: 4) {
                            Text(item.title).font(.system(size: 14,weight: .semibold)).foregroundStyle(Color.text)
                            Text(subtitle).lineLimit(1).font(.system(size: 12)).foregroundStyle(Color.soft)
                        }
                    }.accessibilityElement(children: .combine)
                }
            }
            .padding(.leading, horizontal ? 20 : 0)
            .padding(.trailing, horizontal ? 38 : 0)
            .frame(maxWidth: .infinity, minHeight: horizontal ? 78 : 104,
                   alignment: horizontal ? .leading : .center)
            .background(Color.surface, in: shape)
            .overlay(shape.fill(Color.spice.opacity(selected ? 0.045 : 0)))
            .overlay(shape.strokeBorder(selected ? Color.spice : hover == item ? Color.soft.opacity(0.7) : Color.line,
                                         lineWidth: selected ? 1.5 : 1))
            .overlay(alignment: horizontal ? .trailing : .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.spice)
                        .font(.system(size: 15)).padding(horizontal ? 15 : 9).accessibilityHidden(true)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in hover = inside ? item : nil }
    }

    private var details: String {
        switch chosen {
        case .local, .catalog:
            if let choice = catalog.choice(for: selection) {
                if choice.fit == .insufficientMemory {
                    return choice.entry.size + " · This model may not load on this Mac. " + choice.guidance + "."
                }
                if !choice.fit.usable { return choice.guidance + ". Browse models to find another option." }
                if choice.partialBytes > 0 {
                    if choice.remainingBytes == 0 { return "Download saved. Resume to finish checking the model." }
                    return CatalogModel.format(choice.partialBytes) + " saved. " + CatalogModel.format(choice.remainingBytes) + " left to download."
                }
                let status = choice.installed ? "Ready to use offline." : "One " + choice.entry.size + " download."
                let hint = choice.fit == .limited ? choice.guidance + "." : "Your chats stay on this Mac."
                return status + " " + hint
            }
            if selection != nil { return "Your chats will run on this Mac with your own model." }
            return "Browse models to check memory and storage requirements or open your own model."
        case .openai: return "Uses your existing Codex sign-in. OpenAI receives your chats and your account’s usage limits apply."
        case .claude: return "Uses your existing Claude Code sign-in. Anthropic receives your chats and your account’s usage limits apply."
        case .antigravity: return "Uses your Antigravity CLI sign-in and permissions. Google receives your chats and your account’s usage limits apply."
        case .venice: return "Venice receives your chats and uses your API credits. Leave the key blank to use a saved key."
        case .gateway: return "Your messages and context go to " + (selection?.baseURL ?? "your gateway")
        default: return ""
        }
    }

    private func choose(_ item: Provider) {
        if item != chosen && item != .catalog && item != .local { key = "" }
        switch item {
        case .local: inspected = catalog.recommended
        case .openai: selection = Model(.codex)
        case .claude: selection = Model(.claude)
        case .antigravity: selection = Model(.antigravity)
        case .venice: selection = Model(.venice, veniceModel)
        case .catalog: browsing = true
        default: break
        }
    }
}
