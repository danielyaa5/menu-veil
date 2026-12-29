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
        static let showOverflowIcons = "showOverflowIcons"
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

    /// Whether overflowed right-side menu bar status icons are rendered inside the reclaimed veiled space.
    /// Defaults to `true`.
    var showOverflowIcons: Bool {
        get {
            if defaults.object(forKey: Key.showOverflowIcons) == nil {
                return true
            }
            return defaults.bool(forKey: Key.showOverflowIcons)
        }
        set { defaults.set(newValue, forKey: Key.showOverflowIcons) }
    }
}
