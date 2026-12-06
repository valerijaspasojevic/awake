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
    private var nags = 0            // reminders since the last real break; the koi gets pushier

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
        if idle >= Self.breakLength { activeSince = nil; nextNag = nil; nags = 0; return }
        if activeSince == nil { activeSince = now.addingTimeInterval(-idle) }
        let used = now.timeIntervalSince(activeSince!)
        guard used >= Double(minutes) * 60, nextNag.map({ now >= $0 }) ?? true else { return }
        nextNag = now.addingTimeInterval(Self.snooze)
        let m = Self.message(nag: nags, used: formatDuration(used))
        nags += 1
        Notifier.post(m.0, m.1)
    }

    /// Playful, a little cheeky, and pushier each time you ignore it (every 10 minutes).
    static func message(nag: Int, used: String) -> (String, String) {
        let first = [
            ("Psst. It's the koi 🐟", "\(used) without a break. Even fish stop swimming sometimes. Stand up for 5 minutes?"),
            ("Break time! 🐟", "You've earned it: \(used) of focus. Go stretch, I'll keep your agents company."),
            ("Your spine called 📞", "It says \(used) is a lot. Stand up, roll your shoulders, look out a window."),
            ("Hydration check 💧", "\(used) in. Go get some water. The code will still be here, I promise."),
            ("Quick favour?", "Look at something 6 metres away for 20 seconds. Your eyes did \(used) of work."),
        ]
        let again = [
            ("Still here? 👀", "That break isn't going to take itself. 5 minutes. You can do it."),
            ("I'm not mad, just disappointed 🐟", "\(used) and counting. One small stretch?"),
            ("Hello? Anyone? 🐟", "The koi is circling. Stand up and it stops."),
        ]
        let stern = [
            ("Okay, this is getting serious 😤", "\(used) without a break. The koi will keep asking. Forever. Just stand up."),
            ("These reminders don't work… 🐟", "…unless you actually take the break. \(used) is a long time. Go!"),
        ]
        let pool = nag == 0 ? first : nag == 1 ? again : stern
        return pool.randomElement()!
    }
}
