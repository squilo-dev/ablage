import Foundation
import Observation

/// Pause durations (SPEC §4).
public enum PauseDuration: String, Sendable, Hashable, CaseIterable {
    case fifteenMinutes
    case oneHour
    case eightHours
    /// Until the start of the next day (00:00).
    case untilTomorrow
    /// Until "Fortsetzen".
    case untilResumed

    public var displayName: String {
        switch self {
        case .fifteenMinutes: "15 Minuten"
        case .oneHour: "1 Stunde"
        case .eightHours: "8 Stunden"
        case .untilTomorrow: "Bis morgen"
        case .untilResumed: "Bis zur Fortsetzung"
        }
    }

    /// End of the pause. `Date.distantFuture` for `.untilResumed`.
    public func endDate(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .fifteenMinutes: now.addingTimeInterval(15 * 60)
        case .oneHour: now.addingTimeInterval(60 * 60)
        case .eightHours: now.addingTimeInterval(8 * 60 * 60)
        case .untilTomorrow:
            calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        case .untilResumed: .distantFuture
        }
    }
}

/// Pauses capturing. Persists "paused until" in the given defaults and resumes automatically.
@MainActor
@Observable
public final class PauseController {
    /// End of the current pause, `Date.distantFuture` for an open-ended pause, nil when not paused.
    public private(set) var pausedUntil: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    /// Clock, replaceable in tests.
    @ObservationIgnored var now: () -> Date = { Date() }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.object(forKey: Preferences.Key.pausedUntil) as? Date, stored > Date() {
            pausedUntil = stored
        } else {
            defaults.removeObject(forKey: Preferences.Key.pausedUntil)
        }
        scheduleResume()
    }

    /// True while capturing is paused.
    public var isPaused: Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > now()
    }

    public func pause(for duration: PauseDuration) {
        pausedUntil = duration.endDate(from: now())
        defaults.set(pausedUntil, forKey: Preferences.Key.pausedUntil)
        scheduleResume()
    }

    public func resume() {
        pausedUntil = nil
        defaults.removeObject(forKey: Preferences.Key.pausedUntil)
        resumeTask?.cancel()
        resumeTask = nil
    }

    /// German status text: "Pausiert bis 14:30", "Pausiert bis morgen, 00:00", "Pausiert". Nil when not paused.
    public func statusText(calendar: Calendar = .current, locale: Locale = Locale(identifier: "de_DE")) -> String? {
        guard isPaused, let until = pausedUntil else { return nil }
        if until == .distantFuture { return "Pausiert" }
        let time = until.formatted(Date.FormatStyle(locale: locale, calendar: calendar).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        let today = now()
        if calendar.isDate(until, inSameDayAs: today) { return "Pausiert bis \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), calendar.isDate(until, inSameDayAs: tomorrow) {
            return "Pausiert bis morgen, \(time)"
        }
        let day = until.formatted(Date.FormatStyle(locale: locale, calendar: calendar).day(.twoDigits).month(.twoDigits))
        return "Pausiert bis \(day), \(time)"
    }

    private func scheduleResume() {
        resumeTask?.cancel()
        guard let until = pausedUntil, until != .distantFuture else { return }
        let delay = max(until.timeIntervalSince(now()), 0)
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let current = self.pausedUntil, current <= self.now() else { return }
            self.resume()
        }
    }
}
