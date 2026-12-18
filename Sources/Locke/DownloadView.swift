import SwiftUI
import LockeRuntime

struct DownloadView: View {
    let download: DownloadState
    let catalog: ModelCatalog
    let canCloseWindow: Bool
    @State private var confirming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var progress: DownloadProgress { download.progress }
    private var active: Bool { download.status == .active }
    private var complete: Bool { download.status == .ready }
    private var checking: Bool { progress.phase == .verifying }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                BookPages(moving: active && !reduceMotion && progress.phase != .retrying)
                if complete {
                    Glyph("checkmark.circle.fill", size: 50).foregroundStyle(Color.spice).offset(y: -17)
                } else {
                    ProviderLogo(provider: Provider.logo(for: download.choice.model, catalog: catalog), size: 52)
                        .offset(y: -17)
                }
            }.frame(width: 340, height: 116).accessibilityHidden(true)
            Text(download.choice.entry.name)
                .font(.custom("Georgia", size: 33)).tracking(-0.7)
                .accessibilityAddTraits(.isHeader).padding(.top, 21)
            if confirming && download.status != .pausing {
                confirmation
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let now = ProcessInfo.processInfo.systemUptime
                    VStack(spacing: 0) {
                        Text(status(at: now)).font(.system(size: 15)).foregroundStyle(Color.soft)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        meter(at: now).padding(.top, 26)
                    }
                }.padding(.top, 10)
                Text(hint).foregroundStyle(Color.soft).font(.system(size: 13))
                    .lineSpacing(3).frame(minHeight: 34).padding(.top, 23)
            }
        }
        .frame(width: 480)
        .multilineTextAlignment(.center)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: complete)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: confirming)
    }

    private func status(at time: TimeInterval) -> String {
        switch download.status {
        case .ready: return "Ready to use on this Mac"
        case .pausing: return "Saving your progress…"
        case .paused: return "Download paused"
        case .failed(let reason): return reason
        case .active: break
        }
        switch progress.phase {
        case .connecting: return progress.bytes > 0 ? "Resuming your download…" : "Connecting to Hugging Face…"
        case .retrying: return "Connection interrupted. Trying again…"
        case .verifying: return "Checking your download…"
        case .installing: return "Finishing setup…"
        case .downloading:
            if download.rate.stalled(at: time) { return "Waiting for the connection…" }
            guard let seconds = download.rate.secondsRemaining(total: progress.total, at: time) else {
                return "Downloading to this Mac…"
            }
            if seconds < 10 { return "A few seconds left" }
            if seconds < 55 { return "Downloading · About \(Int(ceil(seconds / 5)) * 5) seconds left" }
            let minutes = Int((seconds / 60).rounded())
            if minutes == 1 { return "Downloading · About a minute left" }
            if minutes < 60 { return "Downloading · About \(minutes) minutes left" }
            let hours = minutes / 60
            let rest = minutes % 60
            let detail = rest == 0 ? "" : " \(rest) min"
            return "Downloading · About \(hours) hr\(detail) left"
        }
    }

    private var hint: String {
        switch download.status {
        case .ready: return "Your chats with this model stay on your Mac."
        case .paused, .failed:
            return progress.bytes > 0 ? "Your progress is saved. You can pick up here later." : "You can try again or choose another model."
        case .pausing: return ""
        case .active:
            if checking || progress.phase == .installing {
                return "Locke checks every file before the model is ready."
            }
            return canCloseWindow
                ? "You can close this window and check progress in the menu bar."
                : "If you quit Locke, you can resume this download later."
        }
    }

    private func meter(at time: TimeInterval) -> some View {
        HStack(spacing: 13) {
            VStack(spacing: 9) {
                DownloadBar(fraction: progress.fraction, paused: !active && !complete, checking: checking)
                    .id(checking)
                    .accessibilityElement()
                    .accessibilityLabel(checking ? "Checking files" : "Download progress")
                    .accessibilityValue(download.percentage)
                HStack(spacing: 4) {
                    Text(Self.transferSize.string(fromByteCount: progress.bytes))
                        .frame(width: 70, alignment: .trailing)
                    Text("of " + download.choice.entry.size + (checking ? " checked" : ""))
                    Spacer(minLength: 0)
                    if active, progress.phase == .downloading, let speed = download.rate.bytesPerSecond(at: time) {
                        Text(Self.transferSize.string(fromByteCount: Int64(speed)) + "/s")
                            .frame(width: 86, alignment: .trailing)
                        Spacer(minLength: 0)
                    }
                    Text(download.percentage).foregroundStyle(Color.text).fontWeight(.medium)
                        .frame(width: 52, alignment: .trailing)
                }
                .font(.system(size: 13)).monospacedDigit().lineLimit(1).foregroundStyle(Color.soft)
                .accessibilityElement(children: .combine)
            }
            if download.canPause || !active && !complete {
                HStack(spacing: 7) {
                    if download.canPause || download.status == .pausing {
                        TransferButton(symbol: "pause.fill", title: "Pause download", action: download.pause)
                    } else if case .failed = download.status {
                        TransferButton(symbol: "arrow.clockwise", title: "Try again", action: download.start)
                    } else {
                        TransferButton(symbol: "play.fill", title: "Resume download", action: download.start)
                    }
                    TransferButton(symbol: "xmark", title: "Cancel download") {
                        download.pause()
                        confirming = true
                    }.keyboardShortcut(.cancelAction)
                }.disabled(download.status == .pausing)
            }
        }.frame(width: 448)
    }

    // Keep trailing zeros so the decimal point doesn't shift between samples.
    private static let transferSize: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        formatter.zeroPadsFractionDigits = true
        return formatter
    }()

    private var confirmation: some View {
        VStack(spacing: 16) {
            let hasProgress = progress.bytes > 0
            Text(hasProgress ? "Keep \(CatalogModel.format(progress.bytes)) for later?" : "Cancel this download?")
                .font(.system(size: 15)).foregroundStyle(Color.soft)
            HStack(spacing: 10) {
                Button(hasProgress ? "Delete partial download" : "Cancel download") {
                    download.leave(discard: true)
                }.buttonStyle(QuietAction())
                if hasProgress {
                    Button("Keep for later") { download.leave(discard: false) }
                        .buttonStyle(SetupAction(compact: true))
                }
            }
            Button("Back to download") { confirming = false }
                .buttonStyle(.plain).foregroundStyle(Color.soft).keyboardShortcut(.cancelAction)
        }.padding(.top, 16)
    }
}

private struct DownloadBar: View {
    let fraction: Double
    let paused: Bool
    let checking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { bounds in
            ZStack(alignment: .leading) {
                Capsule().fill(checking ? Color.spice.opacity(0.25) : Color.line)
                Capsule().fill(LinearGradient(colors: [Color.spice.opacity(0.75), Color.spice],
                                               startPoint: .leading, endPoint: .trailing))
                    .frame(width: bounds.size.width * fraction)
                    .opacity(paused ? 0.6 : 1)
                    .animation(reduceMotion ? nil : .linear(duration: 0.2), value: fraction)
            }
        }.frame(height: 8)
    }
}

private struct TransferButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Glyph(symbol, size: 13)
                .foregroundStyle(hovered ? Color.text : Color.soft)
                .frame(width: 34, height: 34)
                .background(hovered ? Color.line : Color.surface, in: Circle())
                .overlay(Circle().strokeBorder(Color.line))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .onHover { hovered = $0 }
    }
}
