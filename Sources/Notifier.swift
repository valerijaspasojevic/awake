// Posts macOS notifications from the menu bar app (the CLI asks the app to do it).
import Cocoa
import UserNotifications

enum Notifier {
    /// While paused (during box breathing), notifications wait and are shown afterwards (the last few).
    static var paused = false {
        didSet { if !paused { let q = queued; queued = []; q.forEach { post($0.0, $0.1) } } }
    }
    private static var queued: [(String, String)] = []

    /// Whether macOS lets Awake show notifications (false when turned off in System Settings → Notifications).
    static private(set) var allowed = true

    /// Refreshes `allowed`; macOS answers asynchronously.
    static func refresh(_ done: (() -> Void)? = nil) {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async {
                allowed = s.authorizationStatus != .denied && s.alertSetting != .disabled
                done?()
            }
        }
    }

    /// Asks macOS for permission now (it shows its prompt the first time), then reports whether notifications can show.
    static func ask(_ done: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            refresh { done(granted && allowed) }
        }
    }

    /// Opens Awake's page in System Settings → Notifications.
    static func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? "io.github.valerijaspasojevic.awake"
        if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(u)
        }
    }

    static func post(_ title: String, _ body: String) {
        if paused { queued.append((title, body)); if queued.count > 3 { queued.removeFirst() }; return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let n = UNMutableNotificationContent()
            n.title = title; n.body = body; n.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil))
        }
    }
}

/// "42 s", "12 min", "2 h 5 min"
func formatDuration(_ t: TimeInterval) -> String {
    let s = Int(t.rounded())
    if s < 60 { return "\(s) s" }
    let m = s / 60
    if m < 60 { return "\(m) min" }
    return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
}
