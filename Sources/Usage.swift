// Claude usage limits. Claude Code passes its subscription limits (5-hour and weekly) to its status line command;
// `awake statusline` is that command: it saves the numbers for the menu, then prints a status line
// (yours, if you had one, or a short usage summary). Each Claude account (see Accounts) has its own numbers,
// kept in its own file.
import Foundation

struct UsageWindow: Codable { var usedPercent: Double; var resetsAt: Date }
struct StatuslineSeen: Codable { var at: Date; var hadLimits: Bool; var claudeVersion: String? }
struct UsageSnapshot: Codable {
    var updated: Date
    var fiveHour: UsageWindow?
    var sevenDay: UsageWindow?
    var spend: UsageWindow?
    var plan: String?   // Codex: "team", "plus"…
    var isEmpty: Bool { fiveHour == nil && sevenDay == nil && spend == nil }
}

enum Usage {
    static func url(_ a: ClaudeAccount) -> URL {
        Awake.supportDir.appendingPathComponent(a.isMain ? "claude-usage.json" : "claude-usage-\(a.key).json")
    }
    /// The status line command you had before Awake's, which `awake statusline` still runs and shows.
    static func wrappedURL(_ a: ClaudeAccount) -> URL {
        Awake.supportDir.appendingPathComponent(a.isMain ? "statusline-command.txt" : "statusline-command-\(a.key).txt")
    }

    static func seenURL(_ a: ClaudeAccount) -> URL {
        Awake.supportDir.appendingPathComponent(a.isMain ? "statusline-seen.json" : "statusline-seen-\(a.key).json")
    }
    /// When Claude Code last ran Awake's status line for this account.
    static func seen(_ a: ClaudeAccount) -> StatuslineSeen? {
        (try? Data(contentsOf: seenURL(a))).flatMap { try? Awake.decoder.decode(StatuslineSeen.self, from: $0) }
    }

    /// The command in the account's settings, if it is Awake's.
    static func configuredCommand(_ account: ClaudeAccount) -> String? {
        guard let data = try? Data(contentsOf: account.settings),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmd = (obj["statusLine"] as? [String: Any])?["command"] as? String,
              cmd.hasSuffix(" statusline"), cmd.lowercased().contains("awake") else { return nil }
        return cmd
    }

    /// The program Claude Code should run: Awake where it's installed for good, never the temporary copy macOS runs
    /// an app from when it was opened straight from Downloads (App Translocation), which is gone after a restart.
    static var stableExecutable: String? {
        let fm = FileManager.default
        let here = Bundle.main.executablePath ?? ""
        if !here.contains("/AppTranslocation/"), fm.isExecutableFile(atPath: here) { return here }
        for app in ["/Applications/Awake.app", NSHomeDirectory() + "/Applications/Awake.app"] {
            let exe = app + "/Contents/MacOS/Awake"
            if fm.isExecutableFile(atPath: exe) { return exe }
        }
        return nil
    }

    /// Points accounts already set up at this Awake again if their command leads nowhere (the app moved,
    /// or it was set up from a temporary copy). Leaves working setups alone.
    static func repairSetUps() {
        guard let exe = stableExecutable else { return }
        for a in Accounts.all() {
            guard let cmd = configuredCommand(a) else { continue }
            let path = String(cmd.dropLast(" statusline".count)).trimmingCharacters(in: CharacterSet(charactersIn: "' "))
                .replacingOccurrences(of: "'\\''", with: "'")
            if !FileManager.default.isExecutableFile(atPath: path) || path.contains("/AppTranslocation/") { _ = setUp(a, executable: exe) }
        }
    }

    /// Every account's latest numbers, for accounts that have any.
    static func readAll() -> [(account: ClaudeAccount, usage: UsageSnapshot)] {
        Accounts.all().compactMap { a in read(a).flatMap { $0.isEmpty ? nil : (a, $0) } }
    }

    /// The numbers to show when there's room for one: the account used most recently.
    static func latest() -> UsageSnapshot? {
        readAll().max { $0.usage.updated < $1.usage.updated }?.usage
    }

    /// An account's latest numbers, without windows that have already reset.
    static func read(_ account: ClaudeAccount) -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: url(account)), let s = try? Awake.decoder.decode(UsageSnapshot.self, from: data) else { return nil }
        return withoutPast(s)
    }

    /// Drops windows that have already reset.
    static func withoutPast(_ snapshot: UsageSnapshot) -> UsageSnapshot {
        var s = snapshot
        let now = Date()
        if let w = s.fiveHour, w.resetsAt <= now { s.fiveHour = nil }
        if let w = s.sevenDay, w.resetsAt <= now { s.sevenDay = nil }
        if let w = s.spend, w.resetsAt <= now { s.spend = nil }
        return s
    }

    static func summary(_ s: UsageSnapshot?) -> String {
        guard let s, !s.isEmpty else { return "" }
        var parts: [String] = []
        if let w = s.fiveHour { parts.append("5h \(Int(w.usedPercent.rounded()))%") }
        if let w = s.sevenDay { parts.append("7d \(Int(w.usedPercent.rounded()))%") }
        if let w = s.spend { parts.append("spend \(Int(w.usedPercent.rounded()))%") }
        return parts.joined(separator: " · ")
    }

    /// "▰▰▰▱▱▱▱▱▱▱"
    static func bar(_ percent: Double, width: Int = 10) -> String {
        let filled = max(0, min(width, Int((percent / 100 * Double(width)).rounded())))
        return String(repeating: "▰", count: filled) + String(repeating: "▱", count: width - filled)
    }

    /// "18:00" today, "Tue 09:00" later this week, "12 Dec" further out.
    static func resetText(_ d: Date) -> String {
        let f = DateFormatter()
        let hours = d.timeIntervalSinceNow / 3600
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(d) ? "jjmm" : hours < 6 * 24 ? "EEEjjmm" : "dMMM")
        return f.string(from: d)
    }

    // MARK: `awake statusline` (run by Claude Code)

    static func statusline() -> Int32 {
        Accounts.rememberCurrent()
        let account = Accounts.current
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let obj = try? JSONSerialization.jsonObject(with: input) as? [String: Any]
        // Note that Claude Code called, and whether it sent limits: the menu explains when it doesn't.
        let seen = StatuslineSeen(at: Date(), hadLimits: obj?["rate_limits"] is [String: Any], claudeVersion: obj?["version"] as? String)
        if let d = try? Awake.encoder.encode(seen) {
            try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
            try? d.write(to: seenURL(account), options: .atomic)
        }
        if let obj, let limits = obj["rate_limits"] as? [String: Any] {
            func window(_ key: String) -> UsageWindow? {
                guard let w = limits[key] as? [String: Any],
                      let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
                      let resets = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
                return UsageWindow(usedPercent: used, resetsAt: Date(timeIntervalSince1970: resets))
            }
            let s = UsageSnapshot(updated: Date(), fiveHour: window("five_hour"), sevenDay: window("seven_day"), spend: window("spend_limit"))
            if !s.isEmpty, let data = try? Awake.encoder.encode(s) {
                try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
                try? data.write(to: url(account), options: .atomic)
            }
        }
        // Show the status line you had before, fed the same input; otherwise a short usage summary.
        if let cmd = try? String(contentsOf: wrappedURL(account), encoding: .utf8), !cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let p = Process(), inPipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", cmd]
            p.standardInput = inPipe   // stdout/stderr go straight to Claude Code
            if (try? p.run()) != nil {
                inPipe.fileHandleForWriting.write(input); try? inPipe.fileHandleForWriting.close()
                p.waitUntilExit()
                return 0
            }
        }
        let line = summary(read(account))
        print(line.isEmpty ? "" : "🐟 \(line)")
        return 0
    }

    // MARK: Setup (from the app)

    /// Is this account's Claude Code status line pointing at Awake?
    static func isSetUp(_ account: ClaudeAccount) -> Bool {
        guard let data = try? Data(contentsOf: account.settings),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmd = (obj["statusLine"] as? [String: Any])?["command"] as? String else { return false }
        return cmd.hasSuffix(" statusline") && cmd.lowercased().contains("awake")
    }

    /// Points an account's Claude Code status line at `Awake statusline`, keeping any status line you had (Awake runs
    /// and shows it). Backs up settings.json first. Returns nil on success, or an error message.
    static func setUp(_ account: ClaudeAccount, executable: String) -> String? {
        let fm = FileManager.default, claudeSettings = account.settings
        var obj: [String: Any] = [:]
        if fm.fileExists(atPath: claudeSettings.path) {
            guard let data = try? Data(contentsOf: claudeSettings),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return "Couldn't read \(account.settingsShown), so Awake left it alone. Is it valid JSON?"
            }
            obj = parsed
            try? fm.removeItem(at: claudeSettings.appendingPathExtension("awake-backup"))
            try? fm.copyItem(at: claudeSettings, to: claudeSettings.appendingPathExtension("awake-backup"))
        }
        var line = obj["statusLine"] as? [String: Any] ?? [:]
        if let old = line["command"] as? String, !old.hasSuffix(" statusline") {
            try? fm.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
            try? old.write(to: wrappedURL(account), atomically: true, encoding: .utf8)
        }
        line["type"] = "command"
        line["command"] = "'\(executable.replacingOccurrences(of: "'", with: "'\\''"))' statusline"
        obj["statusLine"] = line
        do {
            try fm.createDirectory(at: claudeSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: claudeSettings, options: .atomic)
        } catch { return error.localizedDescription }
        return nil
    }
}
