import Foundation

/// A small, offline focus timer. Timing is absolute (`endDate`), so sleeping the
/// Mac, changing displays or a slow timer tick never drifts the countdown; `tick`
/// catches up when the app is next run.
final class FocusSession {

    enum State: String {
        case idle
        case focus
        case shortBreak
        case longBreak
        case paused
    }

    enum Event: Equatable {
        case focusEnded
        case breakEnded
    }

    private(set) var state: State = .idle
    /// Completed focus sessions since the last explicit stop, for the long break.
    private(set) var completedFocusSessions = 0

    /// Lengths for the next session, in seconds.
    private var focusDuration: TimeInterval = 25 * 60
    private var shortBreakDuration: TimeInterval = 5 * 60
    private var longBreakDuration: TimeInterval = 15 * 60
    private var longBreakEvery = 4

    /// The length of the session that is actually running. Changing a setting
    /// mid-session must not stretch or shrink it.
    private var currentDuration: TimeInterval = 25 * 60

    private var endDate: Date?
    private var pausedRemaining: TimeInterval = 0
    private var pausedState: State = .focus
    private var pausedScale: CGFloat = 1
    private var pausedBoost: CGFloat = 0

    func configure(focusMinutes: Int, shortBreakMinutes: Int, longBreakMinutes: Int, longBreakEvery: Int = 4) {
        focusDuration = TimeInterval(max(1, focusMinutes) * 60)
        shortBreakDuration = TimeInterval(max(1, shortBreakMinutes) * 60)
        longBreakDuration = TimeInterval(max(1, longBreakMinutes) * 60)
        self.longBreakEvery = max(1, longBreakEvery)
    }

    var isActive: Bool { state != .idle }
    var isBreak: Bool { state == .shortBreak || state == .longBreak }
    var isPaused: Bool { state == .paused }
    var canPauseOrResume: Bool { state == .focus || isBreak || state == .paused }
    var canSkipBreak: Bool {
        isBreak || (state == .paused && (pausedState == .shortBreak || pausedState == .longBreak))
    }

    func remaining(now: Date = Date()) -> TimeInterval {
        if state == .paused { return max(0, pausedRemaining) }
        guard let endDate else { return 0 }
        return max(0, endDate.timeIntervalSince(now))
    }

    func progress(now: Date = Date()) -> CGFloat {
        guard state != .idle, currentDuration > 0 else { return 0 }
        let done = 1 - remaining(now: now) / currentDuration
        return CGFloat(min(1, max(0, done)))
    }

    /// Multiplier applied to the user's chosen snowfall amount.
    func amountScale(now: Date = Date()) -> CGFloat {
        switch state {
        case .focus: return 1 + 0.8 * progress(now: now)
        case .shortBreak, .longBreak: return 0.45
        case .paused: return pausedScale
        case .idle: return 1
        }
    }

    /// 0…1, raises the pile height cap toward `SnowPile.focusMaximumHeight`.
    func pileBoost(now: Date = Date()) -> CGFloat {
        switch state {
        case .focus: return progress(now: now)
        case .shortBreak, .longBreak, .idle: return 0
        case .paused: return pausedBoost
        }
    }

    /// "18m" while a session exists, nil when idle.
    func menuTitle(now: Date = Date()) -> String? {
        guard state != .idle else { return nil }
        let minutes = max(0, Int(ceil(remaining(now: now) / 60)))
        return "\(minutes)m"
    }

    func startFocus(now: Date = Date()) {
        state = .focus
        currentDuration = focusDuration
        endDate = now.addingTimeInterval(focusDuration)
        pausedRemaining = 0
        pausedScale = 1
        pausedBoost = 0
    }

    @discardableResult
    func pause(now: Date = Date()) -> Bool {
        guard state == .focus || isBreak else { return false }
        pausedRemaining = remaining(now: now)
        pausedState = state
        pausedScale = amountScale(now: now)
        pausedBoost = pileBoost(now: now)
        state = .paused
        endDate = nil
        return true
    }

    @discardableResult
    func resume(now: Date = Date()) -> Bool {
        guard state == .paused else { return false }
        state = pausedState
        endDate = now.addingTimeInterval(pausedRemaining)
        return true
    }

    func skipBreak(now: Date = Date()) {
        guard canSkipBreak else { return }
        startFocus(now: now)
    }

    func stop() {
        state = .idle
        endDate = nil
        pausedRemaining = 0
        completedFocusSessions = 0
        pausedScale = 1
        pausedBoost = 0
        currentDuration = focusDuration
    }

    /// Advances absolute time and returns every transition that just happened, in
    /// order. A long sleep can produce both a focus end and a break end.
    func tick(now: Date = Date()) -> [Event] {
        var events: [Event] = []
        var steps = 0
        while steps < 4, let end = endDate, end <= now {
            steps += 1
            switch state {
            case .focus:
                completedFocusSessions += 1
                let isLong = completedFocusSessions % longBreakEvery == 0
                state = isLong ? .longBreak : .shortBreak
                currentDuration = isLong ? longBreakDuration : shortBreakDuration
                endDate = end.addingTimeInterval(currentDuration)
                events.append(.focusEnded)
            case .shortBreak, .longBreak:
                state = .idle
                endDate = nil
                events.append(.breakEnded)
            default:
                endDate = nil
            }
        }
        if state == .idle { endDate = nil }
        return events
    }
}
