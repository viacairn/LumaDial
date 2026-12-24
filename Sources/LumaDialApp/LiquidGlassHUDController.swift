import AppKit
import SwiftUI
import CoreGraphics
import LumaDialDDC
import LumaDialDisplay

@MainActor
@Observable
private final class HUDState {
    var event: MediaKeyHUDEvent?
}

/// Native macOS 26/27 Liquid Glass floating OSD HUD displayed near the lower-center of the target display
/// when adjusting external monitor brightness or volume via F1/F2 / F10–F12 media keys.
/// Reuses a single persistent `NSHostingController` + `@Observable` state and guards fade-out with a
/// monotonic generation token so rapid keypresses never flicker or race against an in-flight fade.
@MainActor
final class LiquidGlassHUDController {
    static let shared = LiquidGlassHUDController()

    private let state = HUDState()
    private var panel: NSPanel?
    private var hostingController: NSHostingController<LiquidGlassHUDView>?
    private var dismissTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    private init() {}

    func show(event: MediaKeyHUDEvent) {
        let targetScreen = HDRController.screen(for: event.displayID) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        generation &+= 1
        let currentGeneration = generation
        state.event = event

        let win = ensurePanel()

        hostingController?.view.layoutSubtreeIfNeeded()
        let size = hostingController?.view.fittingSize ?? NSSize(width: 284, height: 84)
        let width = max(260, size.width)
        let height = max(72, size.height)

        let visible = screen.visibleFrame
        let x = visible.midX - (width / 2.0)
        let y = visible.minY + 86.0
        win.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)

        // Cancel any active fade-out animation immediately without animating back to 1.0.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            win.animator().alphaValue = 1.0
        }
        win.alphaValue = 1.0
        win.orderFrontRegardless()

        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1250))
            guard !Task.isCancelled else { return }
            self?.fadeOut(expectedGeneration: currentGeneration)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }
        let hosting = NSHostingController(rootView: LiquidGlassHUDView(state: state))
        hosting.sizingOptions = [.preferredContentSize]

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 284, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentViewController = hosting

        self.hostingController = hosting
        self.panel = p
        return p
    }

    private func fadeOut(expectedGeneration: UInt64) {
        guard let panel, generation == expectedGeneration else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            panel.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == expectedGeneration else { return }
                self.panel?.orderOut(nil)
            }
        }
    }
}

private struct LiquidGlassHUDView: View {
    @Bindable var state: HUDState

    var body: some View {
        if let event = state.event {
            content(for: event)
        } else {
            Color.clear
                .frame(width: 268, height: 68)
        }
    }

    @ViewBuilder
    private func content(for event: MediaKeyHUDEvent) -> some View {
        let symbolName = symbol(for: event.kind)
        let pct = percent(for: event.kind)
        let sub = subtitle(for: event.kind)
        let warning = isWarning(for: event.kind)

        HStack(spacing: 12) {
            Image(systemName: symbolName)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(warning ? Color(nsColor: .systemRed) : Color.primary)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(event.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 10)
                    Text(sub)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(warning ? Color(nsColor: .systemRed) : .secondary)
                }

                ProgressView(value: Double(pct), total: 100.0)
                    .progressViewStyle(.linear)
                    .controlSize(.regular)
                    .tint(warning ? Color(nsColor: .systemRed) : Color.accentColor)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 268)
        .glassEffect(.regular, in: .rect(cornerRadius: 20, style: .continuous))
        .padding(8)
    }

    private func symbol(for kind: MediaKeyHUDKind) -> String {
        switch kind {
        case .brightness:
            return "sun.max.fill"
        case .volume(_, let isMuted):
            return isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        }
    }

    private func percent(for kind: MediaKeyHUDKind) -> Int {
        switch kind {
        case .brightness(let p, _):
            return min(max(0, p), 100)
        case .volume(let p, let isMuted):
            return isMuted ? 0 : min(max(0, p), 100)
        }
    }

    private func subtitle(for kind: MediaKeyHUDKind) -> String {
        switch kind {
        case .brightness(let p, let isSoftware):
            return isSoftware
                ? L10n.ui("软件调光 · \(p)%", en: "Software · \(p)%")
                : "\(p)%"
        case .volume(let p, let isMuted):
            return isMuted ? L10n.ui("已静音", en: "Muted") : "\(p)%"
        }
    }

    private func isWarning(for kind: MediaKeyHUDKind) -> Bool {
        if case .volume(_, let muted) = kind {
            return muted
        }
        return false
    }
}
