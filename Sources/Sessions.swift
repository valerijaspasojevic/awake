// The list of running agent sessions: project folder, what each is doing, and a way to jump to its terminal.
// Claude Code (2.1+) writes <account>/sessions/<pid>.json with its status (busy, waiting, idle), for every account
// (~/.claude, ~/.claude-work, ...); for other agents Awake uses its own working/idle detection.
import Cocoa

struct AgentSession {
    enum State { case working, needsYou, idle }
    let pid: pid_t
    let agent: String
    let folder: String
    let title: String?
    let state: State
    let detail: String?      // what it's waiting for, when known
    let since: Date?         // when it entered this state
    var account: ClaudeAccount? = nil   // which Claude account it runs under, when known
}

enum Sessions {
    private struct ClaudeFile: Decodable {
        let pid: Int32; let cwd: String?; let name: String?; let status: String?
        let statusUpdatedAt: Double?; let waitingFor: String?
    }

    static func list(agents: [AgentTracker.Agent]) -> [AgentSession] {
        var out: [pid_t: AgentSession] = [:]
        for account in Accounts.all() {
        let dir = account.dir.appendingPathComponent("sessions")
        for url in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(ClaudeFile.self, from: data),
                  kill(f.pid, 0) == 0 || errno == EPERM,
                  Procs.names(f.pid, comm: "").contains(where: { $0.lowercased().contains("claude") }) else { continue }
            let state: AgentSession.State
            switch f.status {
            case "busy": state = .working
            case "waiting": state = .needsYou
            default: state = .idle
            }
            out[f.pid] = AgentSession(pid: f.pid, agent: "claude", folder: folderName(f.cwd ?? Procs.cwd(f.pid)),
                                      title: f.name?.isEmpty == false ? f.name : nil, state: state,
                                      detail: f.waitingFor, since: f.statusUpdatedAt.map(date), account: account)
        }
        }
        for a in agents where out[a.pid] == nil {
            out[a.pid] = AgentSession(pid: a.pid, agent: a.name, folder: folderName(Procs.cwd(a.pid)), title: nil,
                                      state: a.working ? .working : .idle, detail: nil, since: nil)
        }
        let order: [AgentSession.State: Int] = [.needsYou: 0, .working: 1, .idle: 2]
        return out.values.sorted { (order[$0.state]!, $0.folder) < (order[$1.state]!, $1.folder) }
    }

    private static func folderName(_ path: String?) -> String {
        guard let path, !path.isEmpty else { return "?" }
        return path == NSHomeDirectory() ? "~" : (path as NSString).lastPathComponent
    }

    /// Accepts seconds or milliseconds since 1970.
    private static func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t > 1e12 ? t / 1000 : t) }

    // MARK: Jump to the session

    /// Brings the session's terminal to the front, and selects its tab in Terminal and iTerm2.
    static func reveal(_ pid: pid_t) {
        var p = pid, app: NSRunningApplication?, hops = 0
        while p > 1, hops < 32 {
            if let a = NSRunningApplication(processIdentifier: p), a.activationPolicy == .regular { app = a; break }
            guard let parent = Procs.parent(of: p) else { break }
            p = parent; hops += 1
        }
        guard let app else { NSSound.beep(); return }   // e.g. a session started over SSH or by a background service
        if let tty = Procs.tty(pid) {
            let script: String?
            switch app.bundleIdentifier {
            case "com.apple.Terminal":
                script = """
                tell application "Terminal"
                  repeat with w in windows
                    repeat with t in tabs of w
                      if tty of t is "\(tty)" then
                        set selected of t to true
                        set index of w to 1
                      end if
                    end repeat
                  end repeat
                end tell
                """
            case "com.googlecode.iterm2":
                script = """
                tell application "iTerm2"
                  repeat with w in windows
                    repeat with t in tabs of w
                      repeat with s in sessions of t
                        if tty of s is "\(tty)" then
                          select w
                          tell t to select
                          tell s to select
                        end if
                      end repeat
                    end repeat
                  end repeat
                end tell
                """
            default: script = nil
            }
            if let script { var err: NSDictionary?; NSAppleScript(source: script)?.executeAndReturnError(&err) }
        }
        app.activate()
    }
}

func formatAgo(_ d: Date) -> String {
    let t = Date().timeIntervalSince(d)
    return t < 60 ? "just now" : formatDuration(t)
}
