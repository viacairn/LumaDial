import Foundation
import CoreGraphics
import AppKit
import Darwin
import LumaDialDDC

/// Controls the MacBook built-in Liquid Retina display brightness using Apple's `DisplayServices.framework`.
@MainActor
@Observable
public final class BuiltInDisplayController {
    private final class Symbols: @unchecked Sendable {
        static let shared = Symbols()
        typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

        let getBrightness: GetBrightnessFn?
        let setBrightness: SetBrightnessFn?

        private init() {
            let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
            if let handle, let sym = dlsym(handle, "DisplayServicesGetBrightness") {
                self.getBrightness = unsafeBitCast(sym, to: GetBrightnessFn.self)
            } else {
                self.getBrightness = nil
            }
            if let handle, let sym = dlsym(handle, "DisplayServicesSetBrightness") {
                self.setBrightness = unsafeBitCast(sym, to: SetBrightnessFn.self)
            } else {
                self.setBrightness = nil
            }
        }
    }

    public private(set) var displayID: CGDirectDisplayID?
    public private(set) var displayName: String = L10n.tr("内置视网膜显示器", en: "Built-in Retina Display")
    public private(set) var resolutionText: String = "Liquid Retina"
    public var brightness: Int = 50
    public var isAvailable: Bool { displayID != nil && Symbols.shared.getBrightness != nil }

    public init() {
        refresh()
    }

    public func refresh() {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        guard count > 0 else {
            displayID = nil
            return
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)

        guard let builtinID = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) else {
            displayID = nil
            return
        }
        displayID = builtinID

        if let screen = HDRController.screen(for: builtinID) {
            displayName = screen.localizedName
            let w = Int(screen.frame.width)
            let h = Int(screen.frame.height)
            resolutionText = "\(w) × \(h)"
        }

        var raw: Float = 0.5
        if let getFn = Symbols.shared.getBrightness, getFn(builtinID, &raw) == 0 {
            brightness = min(max(Int((raw * 100.0).rounded()), 0), 100)
        }
    }

    public func setBrightness(_ percent: Int) {
        let clamped = min(max(0, percent), 100)
        brightness = clamped
        guard let id = displayID, let setFn = Symbols.shared.setBrightness else { return }
        _ = setFn(id, Float(clamped) / 100.0)
    }
}
