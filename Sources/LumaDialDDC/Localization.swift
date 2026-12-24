import Foundation
import os

/// User-selectable application language preference.
public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .system:
            return L10n.tr("跟随系统", en: "Follow System")
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }
}

/// Concrete resolved display language.
public enum ResolvedLanguage: String, Sendable, Equatable {
    case zhHans = "zh-Hans"
    case en = "en"
}

/// MainActor observable state so SwiftUI views refresh immediately when the user switches languages in Settings.
@MainActor
@Observable
public final class LocalizationState {
    public static let shared = LocalizationState()

    public private(set) var preference: AppLanguage = .system
    public private(set) var resolved: ResolvedLanguage = L10n.detectSystemLanguage()

    private init() {
        L10n.syncLockedLanguage(resolved)
    }

    public func update(preference: AppLanguage) {
        self.preference = preference
        let next = L10n.resolve(preference: preference)
        self.resolved = next
        L10n.syncLockedLanguage(next)
    }
}

/// Lightweight, zero-dependency localization helper shared across `LumaDialDDC`, `LumaDialDisplay`, `LumaDialApp`, and `LumaDialCLI`.
public enum L10n {
    private static let lock = OSAllocatedUnfairLock<ResolvedLanguage>(initialState: detectSystemLanguage())

    public static func detectSystemLanguage(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .en
        }
        return first.hasPrefix("zh") ? .zhHans : .en
    }

    public static func resolve(
        preference: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        switch preference {
        case .system:
            return detectSystemLanguage(preferredLanguages: preferredLanguages)
        case .zhHans:
            return .zhHans
        case .en:
            return .en
        }
    }

    fileprivate static func syncLockedLanguage(_ lang: ResolvedLanguage) {
        lock.withLock { $0 = lang }
    }

    /// Current resolved language safe to read from any actor or background thread.
    public static var current: ResolvedLanguage {
        lock.withLock { $0 }
    }

    /// Updates both the observable MainActor state and the thread-safe backing store.
    @MainActor
    public static func setLanguage(_ preference: AppLanguage) {
        LocalizationState.shared.update(preference: preference)
    }

    /// Reactive MainActor translation for SwiftUI views (automatically establishes Observation tracking).
    @MainActor
    public static func ui(_ zh: String, en: String) -> String {
        LocalizationState.shared.resolved == .zhHans ? zh : en
    }

    /// Thread-safe translation usable from both MainActor and nonisolated / CLI contexts.
    public static func tr(_ zh: String, en: String) -> String {
        current == .zhHans ? zh : en
    }
}
