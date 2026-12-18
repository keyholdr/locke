import SwiftUI
import LockeCore
import LockeRuntime

struct ModelBrowser: View {
    let catalog: ModelCatalog
    let selected: Model?
    let runtime: Runtime
    let choose: (Model, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var section: ModelCatalog.Section = .all
    @State private var query = ""
    @State private var includeUnavailable = false
    @State private var inspected: ModelCatalog.Choice?
    @State private var browsingFiles = false
    @State private var pending: (Model, String)?
    @State private var hover: String?

    private var capacity: String {
        let memory = "\(catalog.capacity.memoryGB) GB memory"
        guard let space = catalog.capacity.storageBytes else { return memory }
        return memory + " · " + CatalogModel.format(space) + " free"
    }

    var body: some View {
        let sections = catalog.sections(query: query, includeUnavailable: includeUnavailable)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Choose a local model").font(.custom("Georgia", size: 26)).accessibilityAddTraits(.isHeader)
                Spacer()
                HStack(spacing: 7) {
                    Glyph("magnifyingglass", size: 14).foregroundStyle(Color.soft)
                    TextField("Search models", text: $query).accessibilityLabel("Search models")
                    if !query.isEmpty {
                        Button { query = "" } label: { Glyph("xmark.circle.fill", size: 14) }
                            .buttonStyle(.plain).foregroundStyle(Color.soft).accessibilityLabel("Clear search")
                    }
                }.lockeField().frame(width: 236)
                Button { dismiss() } label: {
                    Glyph("xmark", size: 14).foregroundStyle(Color.soft)
                        .frame(width: 28, height: 28)
                        .background(hover == "close" ? Color.rail : Color.clear, in: Circle())
                        .contentShape(Circle())
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close model catalog").help("Close model catalog (Esc)")
                    .onHover { hover = $0 ? "close" : nil }
            }
            HStack(spacing: 8) {
                Glyph("laptopcomputer", size: 16)
                Text("This Mac · " + capacity)
                Spacer()
                Toggle("Show models that may not run on this Mac", isOn: $includeUnavailable)
                    .toggleStyle(CatalogFilterStyle())
                    .help("Include models that need more memory, more free space or a different Mac.")
            }.foregroundStyle(Color.soft).padding(.top, 10).padding(.bottom, 14)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 2) {
                        filter(.all, count: sections[.all]?.count ?? 0)
                        if let installed = sections[.installed] {
                            filter(.installed, count: installed.count)
                        }
                        Divider().padding(.vertical, 5)
                        ForEach(catalog.providers, id: \.self) { lab in
                            filter(.lab(lab), count: sections[.lab(lab)]?.count ?? 0)
                        }
                    }.padding(.trailing, 12).padding(.vertical, 10)
                }.frame(width: 228)
                Divider()
                results(sections[section] ?? [])
            }.frame(height: sections[.installed] == nil ? 420 : 450)
            Divider()
            HStack(spacing: 12) {
                Button { browsingFiles = true } label: {
                    HStack(spacing: 7) {
                        Glyph("folder")
                        Text("Open your own model")
                    }.foregroundStyle(Color.spice).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Choose a GGUF file or an MLX folder")
                Spacer()
                Text("Fit is an estimate. You’ll review the download first.")
                    .font(.system(size: 12)).foregroundStyle(Color.soft)
            }.padding(.top, 13)
        }
        .padding(22).frame(width: 830).foregroundStyle(Color.text).tint(Color.spice).background(Color.paper)
        .sheet(isPresented: $browsingFiles, onDismiss: finish) {
            FileBrowser(purpose: .model) { url in
                pending = (Model(url.hasDirectoryPath ? .mlx : .gguf, url.path), "")
            }
        }
        .sheet(item: $inspected, onDismiss: finish) { choice in
            ModelDetails(choice: choice, catalog: catalog, runtime: runtime, action: .select { model, secret in
                pending = (model, secret)
                inspected = nil
            })
        }
    }

    private func finish() {
        if let (model, secret) = pending {
            choose(model, secret)
            dismiss()
        }
    }

    private func filter(_ item: ModelCatalog.Section, count: Int) -> some View {
        let active = section == item
        return Button { section = item } label: {
            HStack(spacing: 9) {
                switch item {
                case .all: ProviderLogo(provider: .catalog, size: 16)
                case .installed: Glyph("internaldrive", size: 16)
                case .lab(let lab): ProviderLogo(provider: .maker(lab), size: 16)
                }
                Text(item.title).fontWeight(active ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 2)
                Text("\(count)").font(.system(size: 12)).foregroundStyle(Color.soft)
            }
            .padding(.horizontal, 9).frame(height: 28)
            .background(active ? Color.spice.opacity(0.11) : hover == item.title ? Color.rail : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hover = $0 ? item.title : nil }
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func results(_ matches: [ModelCatalog.Choice]) -> some View {
        if matches.isEmpty {
            VStack(spacing: 10) {
                if !includeUnavailable && catalog.sections(query: query, includeUnavailable: true)[section]?.isEmpty == false {
                    Text("These models may not run on this Mac.").foregroundStyle(Color.soft)
                    Button("Show them anyway") { includeUnavailable = true }
                        .buttonStyle(.plain).foregroundStyle(Color.spice)
                } else {
                    Text("No matches in \(section.title)").foregroundStyle(Color.soft)
                    Button("Clear filters") { section = .all; query = "" }
                        .buttonStyle(.plain).foregroundStyle(Color.spice)
                }
            }.frame(maxWidth: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(matches) { choice in row(choice) }
                }.padding(.vertical, 6).padding(.horizontal, 8)
            }.id([section.title, query, String(includeUnavailable)])
        }
    }

    private func row(_ choice: ModelCatalog.Choice) -> some View {
        let current = choice.model == selected
        let fit = choice.fit
        let label = choice.id == catalog.recommended?.id ? "Recommended" : choice.guidance
        let state = choice.installed ? "Installed · " : choice.partialBytes > 0 ? "Resume · " : ""
        let info = state + choice.entry.size + " · " + choice.entry.formatName
        let accent = fit == .comfortable ? Color.ink(0x356B54, 0x9DCDB2) : fit == .limited ? Color.spice : Color.soft
        return Button { inspected = choice } label: {
            HStack(spacing: 9) {
                if let rank = choice.entry.rank {
                    Text("#\(rank.position)").monospacedDigit()
                        .frame(width: 26, alignment: .trailing).foregroundStyle(Color.soft)
                        .accessibilityLabel("Locke rank \(rank.position)")
                }
                ModelLabel(model: choice.model, catalog: catalog, summary: choice.entry.summary)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 5) {
                        if current { Glyph("checkmark", size: 11) }
                        Text(label)
                    }.foregroundStyle(accent).fontWeight(.medium)
                    Text(info).foregroundStyle(Color.soft)
                }.fixedSize()
                Glyph("chevron.right", size: 11).foregroundStyle(Color.soft)
            }
            .font(.system(size: 12)).padding(10)
            .frame(maxWidth: .infinity, minHeight: 64).contentShape(Rectangle())
        }
        .accessibilityAddTraits(current ? .isSelected : [])
        .help("View model details and settings")
        .buttonStyle(.plain)
        .background(current ? Color.spice.opacity(0.08) : hover == choice.id ? Color.rail : .clear,
                    in: RoundedRectangle(cornerRadius: 10))
        .onHover { hover = $0 ? choice.id : nil }
    }
}

private extension ModelCatalog.Section {
    var title: String {
        switch self {
        case .all: "All models"
        case .installed: "Installed models"
        case .lab(let name): name
        }
    }
}

private struct CatalogFilterStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                Circle()
                    .strokeBorder(configuration.isOn ? Color.spice : Color.soft, lineWidth: 1.3)
                    .frame(width: 14, height: 14)
                    .overlay {
                        if configuration.isOn { Circle().fill(Color.spice).padding(3) }
                    }
                configuration.label
            }.frame(minHeight: 24).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

extension CatalogModel {
    var formatName: String { engine == .mlx ? "MLX" : "GGUF" }
}
