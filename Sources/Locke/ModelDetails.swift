import SwiftUI
import LockeCore
import LockeRuntime

struct ModelDetails: View {
    enum Action {
        case select((Model, String) -> Void)
        case current(change: () -> Void)
    }

    let choice: ModelCatalog.Choice
    let catalog: ModelCatalog
    let runtime: Runtime
    let action: Action

    @Environment(\.dismiss) private var dismiss
    @State private var usingGateway = false
    @State private var pending: (Model, String)?
    @State private var saved: CatalogModel.Sampling?
    @State private var advanced = false
    @State private var hovering = false
    @State private var measurement: ModelBenchmark?
    @State private var test: Task<Void, Never>?
    @State private var testStatus = ""
    @State private var testError: String?

    private var entry: CatalogModel { choice.entry }
    private var estimate: ModelEstimate { ModelEstimate(choice: choice, capacity: catalog.capacity) }
    private var canMeasure: Bool { choice.installed && choice.fit.usable }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if advanced, let saved {
                SamplingEditor(entry: entry, preferences: runtime.preferences, saved: saved) { updated in
                    if updated != saved { measurement = nil; testError = nil }
                    self.saved = updated
                    advanced = false
                }
            } else {
                overview
            }
        }
        .padding(24).frame(width: 548)
        .foregroundStyle(Color.text).tint(Color.spice).background(Color.paper)
        .task(id: entry.id) { saved = await runtime.preferences.settings(for: entry) }
        .task(id: saved) {
            if saved != nil, canMeasure { measurement = await runtime.lastBenchmark(for: choice) }
        }
        .onDisappear { test?.cancel() }
        .sheet(isPresented: $usingGateway, onDismiss: {
            if case .select(let choose) = action, let (model, key) = pending { choose(model, key) }
        }) {
            GatewayEditor(existing: nil, pendingKey: "", suggestedID: entry.upstream ?? "") { model, key in
                pending = (model, key)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 15) {
            ProviderLogo(provider: Provider.logo(for: choice.model, catalog: catalog), size: 40)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(entry.name).font(.custom("Georgia", size: 25)).lineLimit(1).minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                    ModelLabel.indicator(local: true)
                }
                Text("\(entry.provider)  ·  \(entry.formatName)  ·  \(entry.size) \(choice.installed ? "installed" : "download")")
                    .foregroundStyle(Color.soft).font(.system(size: 12))
            }
            Spacer(minLength: 0)
            if !advanced {
                Button { dismiss() } label: {
                    Glyph("xmark", size: 14).foregroundStyle(Color.soft)
                        .frame(width: 28, height: 28).contentShape(Circle())
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close model details")
            }
        }.padding(.bottom, 19)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entry.summary).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 18)
            HStack(spacing: 22) {
                metric("Expected quality", symbol: "sparkles", value: estimate.quality)
                    .help("An estimate for everyday work based on Locke’s catalog ranking.")
                Divider().frame(height: 38)
                if canMeasure {
                    measuredSpeed
                } else {
                    metric("Estimated speed", symbol: "speedometer", value: speed)
                        .help("Estimated for short chats using this Mac’s chip, memory and the model’s size. Longer chats can be slower.")
                }
            }
            .padding(.vertical, 15).padding(.horizontal, 18)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 13))
            if let testError {
                Text(testError).foregroundStyle(Color.spice).font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            hardware.padding(.vertical, 19)
            Divider()
            HStack(spacing: 14) {
                if let rank = entry.rank {
                    Text("Locke rank  \(rank.position) of \(CatalogModel.rankedCount)")
                        .help("Locke weighs benchmark results, everyday usefulness and download size.")
                    if let url = rank.reference {
                        source(rank.basis == .intelligence ? "Intelligence Index" : "Progress Index", url)
                            .help("Open this model on Artificial Analysis")
                    } else {
                        Text("Locke estimate").foregroundStyle(Color.soft)
                    }
                }
                Spacer()
                source("Hugging Face", entry.source)
            }.font(.system(size: 12)).frame(height: 42)
            Divider()
            Button { advanced = true } label: {
                HStack(spacing: 10) {
                    Glyph("slider.horizontal.3", size: 15)
                    Text("Advanced").fontWeight(.medium)
                    Spacer()
                    Text(saved == nil || saved == entry.sampling ? "Recommended settings" : "Custom settings")
                        .font(.system(size: 12)).foregroundStyle(Color.soft)
                    Glyph("chevron.right", size: 11).foregroundStyle(Color.soft)
                }
                .frame(height: 46).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(saved == nil || test != nil)
                .foregroundStyle(hovering ? Color.spice : Color.text)
                .onHover { hovering = $0 }
            Divider()
            footer.disabled(test != nil).padding(.top, 17)
        }
    }

    private var measuredSpeed: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Glyph("speedometer", size: 13).foregroundStyle(Color.spice)
                Text(measurement == nil || test != nil ? "Reply speed" : "Measured speed")
                    .foregroundStyle(Color.soft).font(.system(size: 12))
            }
            HStack(spacing: 8) {
                if let test {
                    ProgressView().controlSize(.small)
                    Text(testStatus).monospacedDigit()
                    Spacer(minLength: 0)
                    Button { test.cancel() } label: {
                        Glyph("xmark", size: 12).frame(width: 24, height: 24).contentShape(Circle())
                    }.buttonStyle(.plain).help("Stop speed test").accessibilityLabel("Stop speed test")
                } else if let measurement {
                    let speed = measurement.tokensPerSecond.formatted(.number.precision(.fractionLength(1)))
                    Text(speed).font(.system(size: 18, weight: .medium)).monospacedDigit()
                        .accessibilityLabel("\(speed) tokens per second")
                    Text("tokens/s").font(.system(size: 13)).foregroundStyle(Color.soft).accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Button(action: runTest) {
                        Glyph("arrow.clockwise", size: 14).foregroundStyle(Color.soft)
                            .frame(width: 24, height: 24).contentShape(Circle())
                    }.buttonStyle(.plain).help("Run speed test again").accessibilityLabel("Run speed test again")
                } else {
                    Button(action: runTest) {
                        HStack(spacing: 6) {
                            Text("Run speed test").font(.system(size: 14, weight: .medium))
                            Glyph("arrow.right", size: 12)
                        }.foregroundStyle(Color.spice).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(saved == nil)
                }
            }.frame(height: 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Measures how fast this Mac generates tokens across three short replies, excluding model loading and prompt processing.")
    }

    private func runTest() {
        guard test == nil else { return }
        testError = nil
        testStatus = "Loading model…"
        test = Task {
            defer { test = nil }
            do {
                measurement = try await runtime.benchmark(choice) { pass in
                    await MainActor.run { testStatus = pass == 0 ? "Warming up…" : "Testing \(pass) of 3…" }
                }
            } catch is CancellationError {
                // A previous successful result stays visible after cancelling a retest.
            } catch {
                testError = (error as? LockeError)?.localizedDescription ?? "Couldn’t finish the speed test. Please try again."
            }
        }
    }

    private func metric(_ label: String, symbol: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Glyph(symbol, size: 13).foregroundStyle(Color.spice)
                Text(label).foregroundStyle(Color.soft).font(.system(size: 12))
            }
            Text(value).font(.system(size: 18, weight: .medium))
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private var speed: String {
        switch estimate.speed {
        case .fast: "Fast"
        case .steady: "Steady"
        case .slower: "Slow"
        case .constrained: "May slow down"
        case .unavailable: "Unavailable"
        case .unknown: "Not estimated"
        }
    }

    private var hardware: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Glyph("laptopcomputer", size: 16)
                Text(estimate.chip).fontWeight(.semibold)
                Spacer()
                Text("\(catalog.capacity.memoryGB) GB memory").foregroundStyle(Color.soft)
            }
            GeometryReader { proxy in
                Capsule().fill(Color.line)
                    .overlay(alignment: .leading) {
                        Capsule().fill(choice.fit == .comfortable && estimate.speed != .constrained
                            ? Color.ink(0x478266, 0x9DCDB2) : Color.spice)
                            .frame(width: proxy.size.width * estimate.memoryFraction)
                    }
            }.frame(height: 5).accessibilityHidden(true)
            HStack {
                Text("\(entry.minimumGB) GB minimum")
                Spacer()
                Text("\(entry.comfortableGB) GB preferred")
            }.font(.system(size: 12)).foregroundStyle(Color.soft)
            Text(explanation).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(choice.fit.usable ? Color.soft : Color.spice)
        }
    }

    private var explanation: String {
        if canMeasure {
            if test != nil { return "Using a sample prompt on this Mac. Your chats aren’t part of the test." }
            if let measurement {
                let date = measurement.measuredAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
                let warning = estimate.speed == .constrained ? " Memory may be tight for long chats." : ""
                return "Tested \(date) · \(measurement.tokens) tokens across three runs." + warning
            }
            if estimate.speed != .constrained {
                return "Test this model on your Mac with a sample prompt. Your chats aren’t used."
            }
        }
        switch choice.fit {
        case .comfortable where estimate.speed != .constrained:
            return "This model should fit comfortably. Speed is an estimate for short chats."
        case .comfortable, .limited:
            return "Memory may be tight. Longer chats or other open apps could slow replies."
        case .insufficientMemory:
            return "This Mac has too little memory. The model may fail to load or slow down other apps."
        case .insufficientStorage:
            let size = CatalogModel.format(entry.requiredSpace - choice.partialBytes)
            let warning = catalog.capacity.memoryGB < entry.minimumGB ? " This Mac also has too little memory." : ""
            return "You need \(size) free to finish the download." + warning
        case .unsupported:
            return "This model requires a Mac with Apple silicon."
        }
    }

    private func source(_ label: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 4) { Text(label); Glyph("arrow.up.right", size: 10) }
        }.foregroundStyle(Color.spice)
    }

    private var footer: some View {
        HStack {
            switch action {
            case .select(let choose):
                Button("Use a gateway") { usingGateway = true }.buttonStyle(.plain).foregroundStyle(Color.spice)
                Spacer()
                if choice.fit.usable || choice.fit == .insufficientMemory {
                    Button(choice.fit.usable ? "Choose model" : "Choose anyway") { choose(choice.model, "") }
                        .buttonStyle(SetupAction(compact: true))
                } else {
                    Button("Back") { dismiss() }.buttonStyle(QuietAction())
                }
            case .current(let change):
                Button("Change model", action: change).buttonStyle(.plain).foregroundStyle(Color.spice)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SetupAction(compact: true)).keyboardShortcut(.defaultAction)
            }
        }
    }
}
