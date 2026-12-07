import AblageCore
import AppKit

/// "Toneffekte" (SPEC §8): macOS system sounds on capture and paste (no sounds from other apps).
@MainActor
public final class SoundEffects {
    public enum Event: Sendable, CaseIterable {
        /// Something was copied and stored.
        case copy
        /// Items were pasted or copied from the panel.
        case paste
    }

    public let preferences: Preferences
    /// Volume relative to the system alert volume.
    public var volume: Float = 0.6
    private var sounds: [Event: NSSound] = [:]

    public init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// Plays the sound for `event` when "Toneffekte" is on. A sound that is still playing restarts.
    public func play(_ event: Event) {
        guard preferences.soundEffects, let sound = sound(for: event) else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    /// System sound names from /System/Library/Sounds.
    public func soundName(for event: Event) -> String {
        switch event {
        case .copy: "Pop"
        case .paste: "Tink"
        }
    }

    private func sound(for event: Event) -> NSSound? {
        if let sound = sounds[event] { return sound }
        // A copy: `NSSound(named:)` returns a shared instance that other code may stop or change.
        guard let sound = NSSound(named: soundName(for: event))?.copy() as? NSSound else { return nil }
        sound.volume = volume
        sounds[event] = sound
        return sound
    }
}
