import AppKit
import CoreGraphics

/// Click-through, screenshot-excluded per-display software dimming overlay.
/// Automatically tracks macOS display resolution changes and multi-display rearrangements.
@MainActor
public final class SoftwareDimmingOverlay {
    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    private var screenObserver: NSObjectProtocol?

    public static let shared = SoftwareDimmingOverlay()

    private init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncFramesToCurrentScreens()
            }
        }
    }

    /// Sets perceived brightness in `0...100` for a specific display.
    /// `100` completely removes the overlay; lower values smoothly dim up to 82% darkness so the screen remains visible.
    public func setBrightness(_ percent: Int, for displayID: CGDirectDisplayID) {
        let clamped = min(max(0, percent), 100)
        if clamped >= 100 {
            clear(for: displayID)
            return
        }

        guard let screen = HDRController.screen(for: displayID) else { return }

        let darkness = Double(100 - clamped) / 100.0
        let alpha = CGFloat(pow(darkness, 1.15) * 0.82)

        let window = ensureWindow(for: displayID, frame: screen.frame)
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: false)
        }
        window.backgroundColor = NSColor.black.withAlphaComponent(alpha)
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    public func clear(for displayID: CGDirectDisplayID) {
        if let window = windows.removeValue(forKey: displayID) {
            window.orderOut(nil)
        }
    }

    public func clearAll() {
        for (_, window) in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
    }

    private func syncFramesToCurrentScreens() {
        guard !windows.isEmpty else { return }
        let activeIDs = Array(windows.keys)
        for displayID in activeIDs {
            guard let window = windows[displayID] else { continue }
            if let screen = HDRController.screen(for: displayID) {
                if window.frame != screen.frame {
                    window.setFrame(screen.frame, display: false)
                }
            } else {
                clear(for: displayID)
            }
        }
    }

    private func ensureWindow(for displayID: CGDirectDisplayID, frame: NSRect) -> NSWindow {
        if let existing = windows[displayID] {
            return existing
        }
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.sharingType = .none // Keep screenshots and screen recordings clean
        window.isReleasedWhenClosed = false
        windows[displayID] = window
        return window
    }
}
