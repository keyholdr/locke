import SwiftUI

/// Shared, explicit file selection. Only the visible directory is listed.
struct FileBrowser: View {
    enum Purpose: String, Identifiable {
        case model, document, folder, export
        var id: String { rawValue }
        var label: String {
            switch self {
            case .model: "Choose a model"
            case .document: "Attach a document"
            case .folder: "Choose a project folder"
            case .export: "Save as text"
            }
        }
        var hint: String {
            switch self {
            case .model: "Choose a trusted GGUF file or open a folder with an MLX model."
            case .document: "Choose a searchable PDF, text file, CSV, Markdown or JSON document."
            case .folder: "Start here when opening and saving files. You choose which files Locke reads."
            case .export: "Choose a folder and a name for the text file."
            }
        }
        var extensions: Set<String> {
            switch self {
            case .document: ["pdf", "txt", "text", "csv", "tsv", "json", "md", "markdown"]
            case .model: ["gguf"]
            default: []
            }
        }
    }

    let purpose: Purpose
    let choose: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var directory: URL
    @State private var entries: [URL] = []
    @State private var picked: URL?
    @State private var loading = true
    @State private var error: String?
    @State private var filename = "Locke.txt"
    @State private var filter = ""
    @State private var hover: URL?
    @State private var dropping = false

    init(purpose: Purpose, start: URL? = nil, choose: @escaping (URL) -> Void) {
        self.purpose = purpose
        self.choose = choose
        _directory = State(initialValue: start ?? FileManager.default.homeDirectoryForCurrentUser)
    }

    private var target: URL? {
        switch purpose {
        case .model: return picked ?? directory
        case .document: return picked
        case .folder: return directory
        case .export:
            let name = filename.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
            return directory.appendingPathComponent(name.lowercased().hasSuffix(".txt") ? name : name + ".txt")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(purpose.label).font(.custom("Georgia",size: 24))
            Text(purpose.hint).font(.callout).foregroundStyle(Color.soft)
            HStack(spacing: 10) {
                Button { navigate(FileManager.default.homeDirectoryForCurrentUser) } label: { Glyph("house") }
                    .accessibilityLabel("Home")
                Button { navigate(directory.deletingLastPathComponent()) } label: { Glyph("arrow.up") }
                    .disabled(directory.path == "/").accessibilityLabel("Enclosing folder")
                Text(directory.path).lineLimit(1).truncationMode(.head).font(.callout)
                Spacer()
                TextField("Filter files", text: $filter).lockeField().frame(width: 155)
            }.buttonStyle(.plain)
            ScrollView {
                LazyVStack(spacing: 2) {
                    let listed = entries.filter { filter.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(filter) }
                    if loading { ProgressView().controlSize(.small).padding(.top, 60) }
                    else if listed.isEmpty { Text("No matching items").foregroundStyle(Color.soft).padding(.top, 60) }
                    ForEach(listed, id: \.self) { file in
                        Button { navigate(file) } label: {
                            HStack(spacing: 10) {
                                Glyph(file.hasDirectoryPath ? "folder" : "doc")
                                Text(file.lastPathComponent).lineLimit(1)
                                Spacer()
                                if file.hasDirectoryPath { Glyph("chevron.right",size: 10) }
                                else if picked == file { Glyph("checkmark",size: 13) }
                            }
                            .padding(.horizontal,10).frame(height: 33)
                            .background(picked == file ? Color.spice.opacity(0.13) :
                                        hover == file ? Color.rail : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).onHover { inside in hover = inside ? file : nil }
                    }
                }.padding(6)
            }
            .frame(height: 218).background(Color.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(dropping ? Color.spice : Color.line))
            .dropDestination(for: URL.self) { urls, _ in
                guard let file = urls.first, file.isFileURL else { return false }
                navigate(file)
                return true
            } isTargeted: { dropping = $0 }
            if purpose == .export { TextField("File name", text: $filename).lockeField() }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Text(picked?.lastPathComponent ?? "You can also drop an item here.")
                    .foregroundStyle(Color.soft).font(.callout).lineLimit(1)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(QuietAction()).keyboardShortcut(.cancelAction)
                Button(actionTitle) { confirm() }.buttonStyle(SetupAction(compact: true))
                    .disabled(target == nil || loading).keyboardShortcut(.defaultAction)
            }
        }
        .padding(25).frame(width: 550).background(Color.paper).foregroundStyle(Color.text).tint(Color.spice)
        .task(id: directory) { await load(directory) }
    }

    private var actionTitle: String {
        switch purpose {
        case .document: "Attach"
        case .export: "Save"
        case .folder: "Use this folder"
        case .model: picked == nil ? "Use this folder" : "Use this model"
        }
    }

    private func navigate(_ url: URL) {
        error = nil
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            picked = nil
            filter = ""
            directory = URL(fileURLWithPath: url.path, isDirectory: true)
        } else if purpose.extensions.contains(url.pathExtension.lowercased()) {
            picked = url
        } else { error = purpose.hint }
    }

    private func confirm() {
        guard let target else { return }
        if purpose == .model && target.hasDirectoryPath &&
            !FileManager.default.isReadableFile(atPath: target.appendingPathComponent("config.json").path) {
            error = "This folder doesn’t contain an MLX model. Try another folder."
            return
        }
        if purpose == .export && FileManager.default.fileExists(atPath: target.path) {
            error = "That name is already in use. Choose a different name to keep both files."
            return
        }
        choose(target)
        dismiss()
    }

    private func load(_ location: URL) async {
        let allowed = purpose.extensions
        loading = true
        entries = []
        do {
            let files = try await Task.detached(priority: .userInitiated) {
                try FileManager.default.contentsOfDirectory(at: location,
                    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey], options: [.skipsHiddenFiles])
                    .compactMap { item -> URL? in
                        guard let info = try? item.resourceValues(forKeys: [.isDirectoryKey,.isRegularFileKey]) else { return nil }
                        if info.isDirectory == true { return URL(fileURLWithPath: item.path, isDirectory: true) }
                        return info.isRegularFile == true && allowed.contains(item.pathExtension.lowercased()) ? item : nil
                    }.sorted { a, b in
                        if a.hasDirectoryPath != b.hasDirectoryPath { return a.hasDirectoryPath }
                        return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
                    }
            }.value
            guard !Task.isCancelled else { return }
            entries = files
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "Couldn’t open this folder. Try another location."
        }
        loading = false
    }
}
