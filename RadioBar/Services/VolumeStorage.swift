import Foundation

/// Where the player's volume is remembered between launches.
protocol VolumeStorage {
    var volume: Float { get nonmutating set }
}

/// Keeps the volume in `UserDefaults`, at full volume until one has been saved.
struct UserDefaultsVolumeStorage: VolumeStorage {
    private static let key = "volume"
    private static let defaultVolume: Float = 1

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var volume: Float {
        get { defaults.object(forKey: Self.key) as? Float ?? Self.defaultVolume }
        nonmutating set { defaults.set(newValue, forKey: Self.key) }
    }
}
