// Posts macOS notifications from the menu bar app (the CLI asks the app to do it).
import Foundation
import UserNotifications

enum Notifier {
    static func post(_ title: String, _ body: String) {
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
