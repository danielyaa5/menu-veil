import Foundation
import MenuVeilCore

final class VeilPreferences {
    static let shared = VeilPreferences()

    private let defaults: UserDefaults

    private enum Key {
        static let coverScope = "coverScope"
        static let triggerZone = "triggerZone"
        static let isPaused = "isPaused"
        static let fallbackWidth = "fallbackWidth"
        static let hasPromptedForAccessibility = "hasPromptedForAccessibility"
        static let expandNativeOverflow = "expandNativeOverflow"
        static let hideOwnStatusIcon = "hideOwnStatusIcon"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var coverScope: CoverScope {
        get {
            guard let raw = defaults.string(forKey: Key.coverScope),
                  let scope = CoverScope(rawValue: raw) else {
                return .appMenusOnly
            }
            return scope
        }
        set { defaults.set(newValue.rawValue, forKey: Key.coverScope) }
    }

    var triggerZone: HoverTriggerZone {
        get {
            guard let raw = defaults.string(forKey: Key.triggerZone),
                  let zone = HoverTriggerZone(rawValue: raw) else {
                return .leftMenuStrip
            }
            return zone
        }
        set { defaults.set(newValue.rawValue, forKey: Key.triggerZone) }
    }

    var isPaused: Bool {
        get { defaults.bool(forKey: Key.isPaused) }
        set { defaults.set(newValue, forKey: Key.isPaused) }
    }

    var fallbackWidth: CGFloat {
        get {
            let value = defaults.double(forKey: Key.fallbackWidth)
            return value >= 100 ? CGFloat(value) : CGFloat(FallbackWidthPreset.compact.rawValue)
        }
        set { defaults.set(Double(newValue), forKey: Key.fallbackWidth) }
    }

    var hasPromptedForAccessibility: Bool {
        get { defaults.bool(forKey: Key.hasPromptedForAccessibility) }
        set { defaults.set(newValue, forKey: Key.hasPromptedForAccessibility) }
    }

    /// Whether MenuVeil automatically expands macOS 27's native `«` overflow chevron while veiled
    /// so real right-side status icons expand natively into the reclaimed app-menu space. Defaults to `true`.
    var expandNativeOverflow: Bool {
        get {
            if defaults.object(forKey: Key.expandNativeOverflow) == nil {
                return true
            }
            return defaults.bool(forKey: Key.expandNativeOverflow)
        }
        set { defaults.set(newValue, forKey: Key.expandNativeOverflow) }
    }

    /// Whether MenuVeil hides its own status bar icon (reopen MenuVeil.app anytime to access settings).
    var hideOwnStatusIcon: Bool {
        get { defaults.bool(forKey: Key.hideOwnStatusIcon) }
        set { defaults.set(newValue, forKey: Key.hideOwnStatusIcon) }
    }
}
