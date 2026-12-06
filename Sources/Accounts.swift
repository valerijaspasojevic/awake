// Claude Code accounts on this Mac. Each account is a config folder: ~/.claude, plus one per extra login, which
// Claude Code uses when started with CLAUDE_CONFIG_DIR pointing at it. Awake finds them three ways: ~/.claude,
// ~/.claude-* folders, and any folder Claude Code was running from when it called Awake's status line or hook
// (remembered in accounts.json). Each is named after its login: a team's name, "Personal", or the email when
// there are two personal logins; the folder name otherwise. Awake reads usage, sessions and history from all.
import Foundation

struct ClaudeAccount: Hashable {
    let dir: URL
    /// What it's called in the menu (see Accounts.named).
    let name: String

    var isMain: Bool { dir.path == NSHomeDirectory() + "/.claude" }
    /// For Awake's own file names, from the folder so it doesn't change when the name does:
    /// "" for ~/.claude, "work" for ~/.claude-work.
    var key: String {
        if isMain { return "" }
        let n = dir.lastPathComponent.hasPrefix(".claude-") ? String(dir.lastPathComponent.dropFirst(8)) : dir.lastPathComponent
        let k = n.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return k.isEmpty ? "account" : k
    }
    var settings: URL { dir.appendingPathComponent("settings.json") }
    /// "~/.claude-work/settings.json", for messages.
    var settingsShown: String { settings.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
}

enum Accounts {
    static var knownURL: URL { Awake.supportDir.appendingPathComponent("accounts.json") }

    /// Every account found, ~/.claude first.
    static func all() -> [ClaudeAccount] {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        var dirs = [home.appendingPathComponent(".claude")]
        for n in ((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).sorted() where n.hasPrefix(".claude-") {
            dirs.append(home.appendingPathComponent(n))
        }
        if let d = try? Data(contentsOf: knownURL), let known = try? JSONDecoder().decode([String].self, from: d) {
            dirs += known.map { URL(fileURLWithPath: $0) }
        }
        if let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !env.isEmpty { dirs.append(URL(fileURLWithPath: env)) }
        var seen = Set<String>(), found: [URL] = []
        for d in dirs {
            let p = d.resolvingSymlinksInPath().standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: p.path, isDirectory: &isDir), isDir.boolValue, seen.insert(p.path).inserted else { continue }
            // Only folders Claude Code has actually used, not backups or other tools' folders.
            guard ["projects", "sessions", "settings.json"].contains(where: { fm.fileExists(atPath: p.appendingPathComponent($0).path) }) else { continue }
            found.append(p)
        }
        return named(found)
    }

    /// The account this process was started for: Claude Code passes its CLAUDE_CONFIG_DIR on to the status line and hooks.
    static var current: ClaudeAccount {
        let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let dir = (env.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"))
            .resolvingSymlinksInPath().standardizedFileURL
        return all().first { $0.dir == dir } ?? named([dir])[0]
    }

    /// Notes an account that isn't at ~/.claude or ~/.claude-*, so the app finds it too. Called by the status line and hooks.
    static func rememberCurrent() {
        guard let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !env.isEmpty else { return }
        let p = URL(fileURLWithPath: env).resolvingSymlinksInPath().standardizedFileURL.path
        let home = NSHomeDirectory()
        if p == home + "/.claude" || (p as NSString).deletingLastPathComponent == home && (p as NSString).lastPathComponent.hasPrefix(".claude-") { return }
        var known = (try? Data(contentsOf: knownURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        guard !known.contains(p) else { return }
        known.append(p)
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(known) { try? d.write(to: knownURL, options: .atomic) }
    }

    // MARK: names

    private struct Login { let email: String?; let team: String? }

    /// What Claude Code knows about the login: ~/.claude.json for the default folder, <folder>/.claude.json otherwise.
    private static func login(_ dir: URL) -> Login? {
        let isDefault = dir.path == NSHomeDirectory() + "/.claude"
        let file = isDefault ? URL(fileURLWithPath: NSHomeDirectory() + "/.claude.json") : dir.appendingPathComponent(".claude.json")
        guard let d = try? Data(contentsOf: file), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let acct = o["oauthAccount"] as? [String: Any] else { return nil }
        let type = (acct["organizationType"] as? String ?? "").lowercased()
        let org = (acct["organizationName"] as? String)?.trimmingCharacters(in: .whitespaces)
        let isTeam = type.contains("team") || type.contains("enterprise")
        return Login(email: acct["emailAddress"] as? String, team: isTeam && org?.isEmpty == false ? org : nil)
    }

    /// Names a set of accounts so each is recognisable and they differ: a team's name, "Personal", or the email
    /// when two personal logins would both be "Personal"; the folder's name when the login isn't known.
    private static func named(_ dirs: [URL]) -> [ClaudeAccount] {
        let logins = dirs.map(login)
        let personal = logins.filter { $0 != nil && $0!.team == nil }.count
        var names = zip(dirs, logins).map { dir, l -> String in
            if let team = l?.team { return team }
            if let l { return personal > 1 ? (l.email ?? folderName(dir)) : "Personal" }
            return folderName(dir)
        }
        // Still the same twice (two logins of one team): add the folder's name.
        for i in names.indices where names.filter({ $0 == names[i] }).count > 1 { names[i] += " (\(folderName(dirs[i])))" }
        return zip(dirs, names).map { ClaudeAccount(dir: $0, name: $1) }
    }

    static func folderName(_ dir: URL) -> String {
        let n = dir.lastPathComponent
        if n == ".claude" { return "Main" }
        let rest = n.hasPrefix(".claude-") ? String(n.dropFirst(8)) : n.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return rest.isEmpty ? n : rest.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
    }
}
