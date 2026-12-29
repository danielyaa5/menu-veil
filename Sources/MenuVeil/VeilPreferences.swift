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
            return value > 50 ? CGFloat(value) : 460
        }
        set { defaults.set(Double(newValue), forKey: Key.fallbackWidth) }
    }
}
