import Foundation
import ObjectiveC
import Darwin

/// Defensive runtime bridge to Apple's `CoreBrightness.framework` for True Tone and Night Shift controls.
/// Guards every private ObjC selector and argument count so future macOS changes fail gracefully without crashing.
@MainActor
public enum CoreBrightnessBridge {
    private static let loaded: Bool = {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil
    }()

    private static var cachedTrueToneClient: NSObject?
    private static var cachedBlueLightClient: NSObject?

    public struct NightShiftStatus: Sendable, Equatable {
        public let isActive: Bool
        public let isEnabled: Bool
        public let strengthPercent: Int

        public init(isActive: Bool, isEnabled: Bool, strengthPercent: Int) {
            self.isActive = isActive
            self.isEnabled = isEnabled
            self.strengthPercent = strengthPercent
        }
    }

    // MARK: - True Tone (`CBTrueToneClient`)

    private static func trueToneClient() -> NSObject? {
        guard loaded else { return nil }
        if let existing = cachedTrueToneClient { return existing }
        guard let cls = NSClassFromString("CBTrueToneClient") as? NSObject.Type else { return nil }
        let client = cls.init()
        cachedTrueToneClient = client
        return client
    }

    private static func invokeBoolGetter(_ selectorName: String, on client: NSObject) -> Bool? {
        let sel = Selector((selectorName))
        guard client.responds(to: sel),
              let method = class_getInstanceMethod(type(of: client), sel),
              method_getNumberOfArguments(method) == 2 else {
            return nil
        }
        typealias GetBoolFn = @convention(c) (AnyObject, Selector) -> ObjCBool
        let imp = unsafeBitCast(method_getImplementation(method), to: GetBoolFn.self)
        return imp(client, sel).boolValue
    }

    public static func isTrueToneSupported() -> Bool {
        guard let client = trueToneClient() else { return false }
        return invokeBoolGetter("supported", on: client) ?? false
    }

    public static func isTrueToneEnabled() -> Bool? {
        guard let client = trueToneClient() else { return nil }
        return invokeBoolGetter("enabled", on: client)
    }

    @discardableResult
    public static func setTrueToneEnabled(_ enabled: Bool) -> Bool {
        guard let client = trueToneClient() else { return false }
        let sel = Selector(("setEnabled:"))
        guard client.responds(to: sel),
              let method = class_getInstanceMethod(type(of: client), sel),
              method_getNumberOfArguments(method) == 3 else {
            return false
        }
        typealias SetBoolFn = @convention(c) (AnyObject, Selector, ObjCBool) -> ObjCBool
        let imp = unsafeBitCast(method_getImplementation(method), to: SetBoolFn.self)
        return imp(client, sel, ObjCBool(enabled)).boolValue
    }

    // MARK: - Night Shift (`CBBlueLightClient`)

    private static func blueLightClient() -> NSObject? {
        guard loaded else { return nil }
        if let existing = cachedBlueLightClient { return existing }
        guard let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return nil }
        let client = cls.init()
        cachedBlueLightClient = client
        return client
    }

    public static func isNightShiftSupported() -> Bool {
        guard let client = blueLightClient() else { return false }
        return invokeBoolGetter("supported", on: client) == true
            && client.responds(to: Selector(("setEnabled:")))
            && client.responds(to: Selector(("getBlueLightStatus:")))
            && client.responds(to: Selector(("getStrength:")))
            && client.responds(to: Selector(("setStrength:commit:")))
    }

    public static func nightShiftStatus() -> NightShiftStatus? {
        guard let client = blueLightClient() else { return nil }
        let statusSel = Selector(("getBlueLightStatus:"))
        let strengthSel = Selector(("getStrength:"))

        guard client.responds(to: statusSel),
              let statusMethod = class_getInstanceMethod(type(of: client), statusSel),
              method_getNumberOfArguments(statusMethod) == 3 else {
            return nil
        }

        // Oversized zero-initialized buffer protects against struct tail growth across macOS versions.
        // Verified layout: byte 0 = active (Bool), byte 1 = enabled (Bool).
        var buffer = [UInt8](repeating: 0, count: 64)
        typealias GetStatusFn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> ObjCBool
        let statusIMP = unsafeBitCast(method_getImplementation(statusMethod), to: GetStatusFn.self)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            return statusIMP(client, statusSel, base).boolValue
        }
        guard ok else { return nil }

        let strengthPercent: Int
        if client.responds(to: strengthSel),
           let strengthMethod = class_getInstanceMethod(type(of: client), strengthSel),
           method_getNumberOfArguments(strengthMethod) == 3 {
            var rawStrength: Float = 0.5
            typealias GetStrengthFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> ObjCBool
            let strengthIMP = unsafeBitCast(method_getImplementation(strengthMethod), to: GetStrengthFn.self)
            guard strengthIMP(client, strengthSel, &rawStrength).boolValue, rawStrength.isFinite else { return nil }
            strengthPercent = Int((min(max(rawStrength, 0), 1) * 100).rounded())
        } else {
            return nil
        }

        return NightShiftStatus(
            isActive: buffer[0] != 0,
            isEnabled: buffer[1] != 0,
            strengthPercent: strengthPercent
        )
    }

    @discardableResult
    public static func setNightShiftEnabled(_ enabled: Bool) -> Bool {
        guard let client = blueLightClient() else { return false }
        let sel = Selector(("setEnabled:"))
        guard client.responds(to: sel),
              let method = class_getInstanceMethod(type(of: client), sel),
              method_getNumberOfArguments(method) == 3 else {
            return false
        }
        typealias SetBoolFn = @convention(c) (AnyObject, Selector, ObjCBool) -> ObjCBool
        let imp = unsafeBitCast(method_getImplementation(method), to: SetBoolFn.self)
        return imp(client, sel, ObjCBool(enabled)).boolValue
    }

    @discardableResult
    public static func setNightShiftStrength(_ percent: Int, commit: Bool = true) -> Bool {
        guard let client = blueLightClient() else { return false }
        let sel = Selector(("setStrength:commit:"))
        guard client.responds(to: sel),
              let method = class_getInstanceMethod(type(of: client), sel),
              method_getNumberOfArguments(method) == 4 else {
            return false
        }
        let clamped = min(max(0, percent), 100)
        typealias SetStrengthFn = @convention(c) (AnyObject, Selector, Float, ObjCBool) -> ObjCBool
        let imp = unsafeBitCast(method_getImplementation(method), to: SetStrengthFn.self)
        return imp(client, sel, Float(clamped) / 100.0, ObjCBool(commit)).boolValue
    }
}
