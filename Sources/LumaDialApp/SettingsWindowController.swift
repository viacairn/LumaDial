import AppKit
import SwiftUI
import LumaDialDDC
import LumaDialDisplay

/// Manages the standalone macOS Split-View Settings Window (`Cmd+,`, default 860 x 600pt).
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    private let displayManager: DisplayManager
    private let presetStore: ScenePresetStore
    private let preferences: AppPreferences
    private let uiState: PanelUIState
    private let mediaKeyInterceptor: MediaKeyInterceptor
    private let brightnessSync: BrightnessSyncController
    private let sceneAutomation: SceneAutomationController
    private let onPreviewHUD: () -> Void
    private let onLanguageChanged: () -> Void
    private let onQuit: () -> Void

    init(
        displayManager: DisplayManager,
        presetStore: ScenePresetStore,
        preferences: AppPreferences,
        uiState: PanelUIState,
        mediaKeyInterceptor: MediaKeyInterceptor,
        brightnessSync: BrightnessSyncController,
        sceneAutomation: SceneAutomationController,
        onPreviewHUD: @escaping () -> Void,
        onLanguageChanged: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.displayManager = displayManager
        self.presetStore = presetStore
        self.preferences = preferences
        self.uiState = uiState
        self.mediaKeyInterceptor = mediaKeyInterceptor
        self.brightnessSync = brightnessSync
        self.sceneAutomation = sceneAutomation
        self.onPreviewHUD = onPreviewHUD
        self.onLanguageChanged = onLanguageChanged
        self.onQuit = onQuit
        super.init()
    }

    func updateLocalizedTitle() {
        window?.title = L10n.ui("LumaDial 设置", en: "LumaDial Settings")
    }

    func showWindow(destination: SidebarDestination? = nil) {
        if let destination {
            uiState.selectedDestination = destination
        } else if let ext = displayManager.selectedDisplay {
            uiState.selectedDestination = .externalDisplay(ext.id)
        } else if displayManager.builtInDisplay.isAvailable {
            uiState.selectedDestination = .builtInDisplay
        } else {
            uiState.selectedDestination = .general
        }

        if window == nil {
            let rootView = SettingsWindowView(
                displayManager: displayManager,
                presetStore: presetStore,
                preferences: preferences,
                uiState: uiState,
                mediaKeyInterceptor: mediaKeyInterceptor,
                brightnessSync: brightnessSync,
                sceneAutomation: sceneAutomation,
                onPreviewHUD: onPreviewHUD,
                onLanguageChanged: onLanguageChanged,
                onQuit: onQuit
            )
            let hostingController = NSHostingController(rootView: rootView)

            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = L10n.ui("LumaDial 设置", en: "LumaDial Settings")
            win.toolbarStyle = .unified
            win.isReleasedWhenClosed = false
            win.minSize = NSSize(width: 760, height: 520)
            win.contentViewController = hostingController
            win.setContentSize(NSSize(width: 860, height: 600))
            win.delegate = self
            win.center()
            self.window = win
        } else {
            updateLocalizedTitle()
        }

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        mediaKeyInterceptor.endWatchingTrust()
    }
}
