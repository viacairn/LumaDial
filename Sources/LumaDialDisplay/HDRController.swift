import Foundation
import AppKit
import CoreGraphics
import ObjectiveC
import Darwin

/// Runtime bridge to Apple's `MonitorPanel.framework` for reading and toggling external display HDR state.
/// Guards every KVC selector with `responds(to:)` so private API changes on future macOS builds gracefully
/// fall back to `NSScreen` EDR headroom detection instead of throwing `NSUndefinedKeyException`.
public enum HDRController {
    private static let loaded: Bool = {
        dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY) != nil
    }()

    @MainActor
    private static var cachedDisplayMgr: NSObject?

    public struct HDRStatus: Sendable, Equatable {
        public let supportsHDR: Bool
        public let isHDREnabled: Bool

        public init(supportsHDR: Bool, isHDREnabled: Bool) {
            self.supportsHDR = supportsHDR
            self.isHDREnabled = isHDREnabled
        }
    }

    @MainActor
    public static func invalidateCache() {
        cachedDisplayMgr = nil
    }

    @MainActor
    public static func status(for displayID: CGDirectDisplayID) -> HDRStatus {
        if let mpDisplay = findMPDisplay(displayID: displayID) {
            let hasHDR = safeBoolValue(on: mpDisplay, key: "hasHDRModes")
            let preferHDR = safeBoolValue(on: mpDisplay, key: "preferHDRModes")
            return HDRStatus(supportsHDR: hasHDR, isHDREnabled: preferHDR)
        }

        // Safe fallback via public AppKit NSScreen EDR headroom detection
        if let screen = screen(for: displayID) {
            let supports = screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.05
            let active = screen.maximumExtendedDynamicRangeColorComponentValue > 1.05
            return HDRStatus(supportsHDR: supports, isHDREnabled: active)
        }
        return HDRStatus(supportsHDR: false, isHDREnabled: false)
    }

    @MainActor
    @discardableResult
    public static func setHDREnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool {
        guard let mpDisplay = findMPDisplay(displayID: displayID) else {
            return false
        }
        let selector = Selector(("setPreferHDRModes:"))
        guard mpDisplay.responds(to: selector) else { return false }

        typealias SetBoolIMP = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
        guard let method = class_getInstanceMethod(type(of: mpDisplay), selector),
              method_getNumberOfArguments(method) == 3 else {
            return false
        }
        let imp = unsafeBitCast(method_getImplementation(method), to: SetBoolIMP.self)
        imp(mpDisplay, selector, ObjCBool(enabled))
        return true
    }

    @MainActor
    private static func findMPDisplay(displayID: CGDirectDisplayID) -> NSObject? {
        guard loaded else { return nil }
        let mgr: NSObject
        if let existing = cachedDisplayMgr {
            mgr = existing
        } else {
            guard let mgrClass = NSClassFromString("MPDisplayMgr") as? NSObject.Type else {
                return nil
            }
            let created = mgrClass.init()
            cachedDisplayMgr = created
            mgr = created
        }

        let displaysSel = Selector(("displays"))
        guard mgr.responds(to: displaysSel),
              let displays = mgr.value(forKey: "displays") as? [NSObject] else {
            return nil
        }

        let idSel = Selector(("displayID"))
        for display in displays {
            guard display.responds(to: idSel),
                  let num = display.value(forKey: "displayID") as? NSNumber else {
                continue
            }
            if num.uint32Value == displayID {
                return display
            }
        }
        return nil
    }

    @MainActor
    private static func safeBoolValue(on object: NSObject, key: String) -> Bool {
        let selector = Selector((key))
        guard object.responds(to: selector),
              let method = class_getInstanceMethod(type(of: object), selector),
              method_getNumberOfArguments(method) == 2 else {
            return false
        }
        typealias GetBoolIMP = @convention(c) (AnyObject, Selector) -> ObjCBool
        let imp = unsafeBitCast(method_getImplementation(method), to: GetBoolIMP.self)
        return imp(object, selector).boolValue
    }

    @MainActor
    public static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }
}
