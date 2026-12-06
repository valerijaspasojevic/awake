// Claude usage limits. Claude Code passes its subscription limits (5-hour and weekly) to its status line command;
// `awake statusline` is that command: it saves the numbers for the menu, then prints a status line
// (yours, if you had one, or a short usage summary).
import Foundation

struct UsageWindow: Codable { var usedPercent: Double; var resetsAt: Date }
struct UsageSnapshot: Codable {
    var updated: Date
    var fiveHour: UsageWindow?
    var sevenDay: UsageWindow?
    var spend: UsageWindow?
    var isEmpty: Bool { fiveHour == nil && sevenDay == nil && spend == nil }
}

enum Usage {
    static var url: URL { Awake.supportDir.appendingPathComponent("claude-usage.json") }
    /// The status line command you had before Awake's, which `awake statusline` still runs and shows.
    static var wrappedURL: URL { Awake.supportDir.appendingPathComponent("statusline-command.txt") }
    static var claudeSettings: URL {
        let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
        let dir = env.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return dir.appendingPathComponent("settings.json")
    }

    /// Latest numbers, without windows that have already reset.
    static func read() -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: url), var s = try? Awake.decoder.decode(UsageSnapshot.self, from: data) else { return nil }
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
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if let obj = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
           let limits = obj["rate_limits"] as? [String: Any] {
            func window(_ key: String) -> UsageWindow? {
                guard let w = limits[key] as? [String: Any],
                      let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
                      let resets = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
                return UsageWindow(usedPercent: used, resetsAt: Date(timeIntervalSince1970: resets))
            }
            let s = UsageSnapshot(updated: Date(), fiveHour: window("five_hour"), sevenDay: window("seven_day"), spend: window("spend_limit"))
            if !s.isEmpty, let data = try? Awake.encoder.encode(s) {
                try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        }
        // Show the status line you had before, fed the same input; otherwise a short usage summary.
        if let cmd = try? String(contentsOf: wrappedURL, encoding: .utf8), !cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let p = Process(), inPipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", cmd]
            p.standardInput = inPipe   // stdout/stderr go straight to Claude Code
            if (try? p.run()) != nil {
                inPipe.fileHandleForWriting.write(input); try? inPipe.fileHandleForWriting.close()
                p.waitUntilExit()
                return 0
            }
        }
        let line = summary(read())
        print(line.isEmpty ? "" : "🐟 \(line)")
        return 0
    }

    // MARK: Setup (from the app)

    /// Is Claude Code's status line pointing at Awake?
    static var isSetUp: Bool {
        guard let data = try? Data(contentsOf: claudeSettings),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmd = (obj["statusLine"] as? [String: Any])?["command"] as? String else { return false }
        return cmd.hasSuffix(" statusline") && cmd.lowercased().contains("awake")
    }

    /// Points Claude Code's status line at `Awake statusline`, keeping any status line you had (Awake runs and shows it).
    /// Backs up settings.json first. Returns nil on success, or an error message.
    static func setUp(executable: String) -> String? {
        let fm = FileManager.default
        var obj: [String: Any] = [:]
        if fm.fileExists(atPath: claudeSettings.path) {
            guard let data = try? Data(contentsOf: claudeSettings),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return "Couldn't read ~/.claude/settings.json, so Awake left it alone. Is it valid JSON?"
            }
            obj = parsed
            try? fm.removeItem(at: claudeSettings.appendingPathExtension("awake-backup"))
            try? fm.copyItem(at: claudeSettings, to: claudeSettings.appendingPathExtension("awake-backup"))
        }
        var line = obj["statusLine"] as? [String: Any] ?? [:]
        if let old = line["command"] as? String, !old.hasSuffix(" statusline") {
            try? fm.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
            try? old.write(to: wrappedURL, atomically: true, encoding: .utf8)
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
