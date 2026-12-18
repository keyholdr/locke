import SwiftUI
import LockeCore
import LockeRuntime

/// A model's identity and its execution location are separate. A gateway can
/// route a request anywhere, even if its endpoint is on localhost.
struct ModelLabel: View {
    let model: Model
    let catalog: ModelCatalog
    var heading: String?
    var summary: String?

    private var location: String {
        switch model.engine {
        case .gguf, .mlx:
            if let choice = catalog.choice(for: model), !choice.fit.usable {
                return "Local model · " + choice.guidance
            }
            return "Runs on this Mac"
        case .gateway: return "Via gateway at " + model.destinationName
        case .venice: return "Via Venice"
        case .codex, .claude, .antigravity:
            return model.identifier.isEmpty ? "Default model chosen by " + model.destinationName : "Via " + model.destinationName
        }
    }

    var helpText: String { catalog.displayName(for: model) + " · " + location }

    static func indicator(local: Bool) -> some View {
        Glyph(local ? "laptopcomputer" : "cloud", size: 14)
            .foregroundStyle(Color.soft.opacity(0.8))
    }

    private var markSize: CGFloat { heading != nil ? 30 : summary != nil ? 25 : 17 }

    var body: some View {
        let name = catalog.displayName(for: model)
        let brand = Provider.logo(for: model, catalog: catalog)
        HStack(spacing: heading != nil ? 15 : summary != nil ? 12 : 7) {
            if brand == .local {
                Glyph("cube", size: markSize).foregroundStyle(Color.soft)
            } else {
                ProviderLogo(provider: brand, size: markSize)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let heading {
                    Text(heading).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.text)
                }
                HStack(spacing: 6) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                        .font(.system(size: summary == nil ? 13 : 14, weight: summary == nil ? .medium : .semibold))
                        .foregroundStyle(summary == nil ? Color.soft : Color.text)
                    Self.indicator(local: model.engine.local)
                }
                if let summary {
                    Text(summary).font(.system(size: 12)).foregroundStyle(Color.soft)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([heading, name, location, summary].compactMap { $0 }.joined(separator: ", "))
        .help(helpText)
    }
}
