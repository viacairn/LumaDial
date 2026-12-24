import AppKit
import SwiftUI
import LumaDialDDC
import LumaDialDisplay

/// Shared application state container owning core services (avoids `@State` macro on CLT Swift 6.4).
@MainActor
final class LumaDialAppModel {
    static let shared = LumaDialAppModel()

    let displayManager = DisplayManager()
    let presetStore = ScenePresetStore()
    let preferences = AppPreferences()
    let uiState = PanelUIState()

    // Independent optional feature controllers (Features 1, 2, 3)
    let mediaKeyInterceptor = MediaKeyInterceptor()
    let brightnessSync = BrightnessSyncController()
    let sceneAutomation = SceneAutomationController()

    private init() {
        displayManager.forceConservativeTiming = preferences.useConservativeDDCTiming
    }

    func startServices() {
        displayManager.onDisplaysChanged = { [weak self] _ in
            self?.brightnessSync.syncState()
            self?.sceneAutomation.syncState(applyImmediately: false)
        }
        displayManager.onExternalDisplaysReady = { [weak self] in
            self?.sceneAutomation.handleDisplaysConnected()
        }
        displayManager.startMonitoring()

        mediaKeyInterceptor.configure(
            displayManager: displayManager,
            preferences: preferences
        ) { event in
            LiquidGlassHUDController.shared.show(event: event)
        }

        brightnessSync.configure(
            displayManager: displayManager,
            preferences: preferences
        )

        sceneAutomation.configure(
            displayManager: displayManager,
            presetStore: presetStore,
            preferences: preferences
        )
    }

    func stopServices() {
        mediaKeyInterceptor.stopTap()
        brightnessSync.stop()
        sceneAutomation.stop()
        displayManager.stopMonitoring()
        SoftwareDimmingOverlay.shared.clearAll()
    }
}

@MainActor
final class MenuBarAppDelegate: NSObject, NSApplicationDelegate {
    private var settingsController: SettingsWindowController?
    private var hasInitialized = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        ensureInitialized()
        setupMainMenu()
        LumaDialAppModel.shared.startServices()
    }

    func applicationWillTerminate(_ notification: Notification) {
        LumaDialAppModel.shared.stopServices()
    }

    func openSettings(destination: SidebarDestination? = nil) {
        ensureInitialized()
        LumaDialAppModel.shared.mediaKeyInterceptor.refreshTrustStatus()
        settingsController?.showWindow(destination: destination)
    }

    func refreshLocalization() {
        setupMainMenu()
        settingsController?.updateLocalizedTitle()
    }

    private func ensureInitialized() {
        guard !hasInitialized else { return }
        hasInitialized = true
        let model = LumaDialAppModel.shared
        settingsController = SettingsWindowController(
            displayManager: model.displayManager,
            presetStore: model.presetStore,
            preferences: model.preferences,
            uiState: model.uiState,
            mediaKeyInterceptor: model.mediaKeyInterceptor,
            brightnessSync: model.brightnessSync,
            sceneAutomation: model.sceneAutomation,
            onPreviewHUD: {
                let targetID = model.displayManager.selectedDisplay?.id
                    ?? model.displayManager.builtInDisplay.displayID
                    ?? CGMainDisplayID()
                let name = model.displayManager.selectedDisplay?.displayName
                    ?? model.displayManager.builtInDisplay.displayName
                let pct = model.displayManager.selectedDisplay?.brightnessPercent
                    ?? model.displayManager.builtInDisplay.brightness
                LiquidGlassHUDController.shared.show(event: MediaKeyHUDEvent(
                    displayID: targetID,
                    displayName: name,
                    kind: .brightness(percent: pct, isSoftware: false)
                ))
            },
            onLanguageChanged: { [weak self] in
                self?.refreshLocalization()
            },
            onQuit: {
                model.stopServices()
                NSApp.terminate(nil)
            }
        )
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(
            title: L10n.ui("设置…", en: "Settings…"),
            action: #selector(openSettingsShortcut(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: L10n.ui("退出 LumaDial", en: "Quit LumaDial"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L10n.ui("编辑", en: "Edit"))
        editMenu.addItem(withTitle: L10n.ui("撤销", en: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L10n.ui("重做", en: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.ui("剪切", en: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.ui("拷贝", en: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.ui("粘贴", en: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.ui("全选", en: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: L10n.ui("窗口", en: "Window"))
        windowMenu.addItem(
            withTitle: L10n.ui("关闭窗口", en: "Close Window"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettingsShortcut(_ sender: Any?) {
        openSettings()
    }
}

/// Native macOS 26/27 `MenuBarExtra(.window)` host — arrowless Control Center-style Liquid Glass panel.
@main
struct LumaDialApp: App {
    @NSApplicationDelegateAdaptor(MenuBarAppDelegate.self) private var appDelegate
    private let model = LumaDialAppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView(
                displayManager: model.displayManager,
                presetStore: model.presetStore,
                preferences: model.preferences,
                onOpenSettings: {
                    appDelegate.openSettings()
                },
                onQuit: {
                    model.stopServices()
                    NSApp.terminate(nil)
                }
            )
            .onAppear {
                model.displayManager.builtInDisplay.refresh()
                if let ext = model.displayManager.selectedDisplay {
                    Task {
                        await ext.refreshIfStale(minInterval: 10.0)
                    }
                }
            }
        } label: {
            Image(systemName: "dial.medium")
                .accessibilityLabel(L10n.ui("LumaDial 显示器控制", en: "LumaDial Display Control"))
        }
        .menuBarExtraStyle(.window)
    }
}
