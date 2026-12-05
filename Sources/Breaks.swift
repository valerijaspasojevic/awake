// Break reminder: after a stretch of continuous use, a gentle notification to stand up.
// "Use" means typing, clicking or scrolling (Jiggle Mouse only moves the pointer, so it doesn't count).
// Five minutes without any of those counts as a break and starts the count again. No permission needed.
import Cocoa

final class BreakReminder {
    static let choices = [30, 45, 60, 90]
    static let breakLength: TimeInterval = 5 * 60
    static let snooze: TimeInterval = 10 * 60

    private let d = UserDefaults.standard
    private var timer: Timer?
    private var activeSince: Date?
    private var nextNag: Date?

    /// Minutes of use before a reminder; 0 = off.
    var minutes: Int {
        get { d.integer(forKey: "breakMinutes") }
        set { d.set(newValue, forKey: "breakMinutes"); activeSince = nil; nextNag = nil; start() }
    }

    func start() {
        timer?.invalidate(); timer = nil
        guard minutes > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.check() }
        check()
    }

    /// "Next break in 18 min", or nil when off.
    var status: String? {
        guard minutes > 0 else { return nil }
        guard let since = activeSince else { return "On a break" }
        let left = Double(minutes) * 60 - Date().timeIntervalSince(since)
        return left > 0 ? "Next break in \(formatDuration(left))" : "Time for a break"
    }

    private func idleSeconds() -> TimeInterval {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    private func check() {
        let now = Date(), idle = idleSeconds()
        if idle >= Self.breakLength { activeSince = nil; nextNag = nil; return }
        if activeSince == nil { activeSince = now.addingTimeInterval(-idle) }
        let used = now.timeIntervalSince(activeSince!)
        guard used >= Double(minutes) * 60, nextNag.map({ now >= $0 }) ?? true else { return }
        nextNag = now.addingTimeInterval(Self.snooze)
        Notifier.post("Time for a break ☕", "You've been at it for \(formatDuration(used)). Stand up, stretch, and look at something far away.")
    }
}
