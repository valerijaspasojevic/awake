// Codex usage limits. Codex keeps no copy of them on disk, so Awake asks the Codex CLI's own app server
// (`codex app-server`, JSON-RPC over stdio) with `account/rateLimits/read`: a read-only call, made with the
// login Codex already has. The limits belong to the ChatGPT account, so they cover the Codex app, CLI and IDE alike.
import Foundation

enum CodexUsage {
    static var url: URL { Awake.supportDir.appendingPathComponent("codex-usage.json") }

    /// Codex has been used on this Mac (its folder exists). Its login may be in a file or in the Keychain,
    /// so whether it's signed in only shows when Awake asks.
    static var isUsed: Bool { FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.codex") }

    /// Why the last attempt failed, for the menu ("" when it worked).
    static var errorURL: URL { Awake.supportDir.appendingPathComponent("codex-usage-error.txt") }
    static var lastError: String? {
        (try? String(contentsOf: errorURL, encoding: .utf8)).flatMap { $0.isEmpty ? nil : $0 }
    }
    private static func setError(_ e: String) {
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        try? e.write(to: errorURL, atomically: true, encoding: .utf8)
    }

    /// The `codex` command, wherever it was installed. Awake doesn't get the terminal's PATH, so it looks in the
    /// usual places: Homebrew, ~/.local, Volta, Bun, and every nvm Node (the newest file wins).
    static func executable() -> URL? {
        let fm = FileManager.default, home = NSHomeDirectory()
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.volta/bin", home + "/.bun/bin", home + "/bin"]
        let nvm = home + "/.nvm/versions/node"
        dirs += ((try? fm.contentsOfDirectory(atPath: nvm)) ?? []).map { "\(nvm)/\($0)/bin" }
        var found = dirs.map { URL(fileURLWithPath: $0).appendingPathComponent("codex") }.filter { fm.isExecutableFile(atPath: $0.path) }
        // The Codex app carries its own copy of the CLI.
        for app in ["/Applications/Codex.app", home + "/Applications/Codex.app"] where fm.fileExists(atPath: app) {
            for sub in ["Contents/Resources", "Contents/Resources/bin", "Contents/MacOS", "Contents/Helpers"] {
                let u = URL(fileURLWithPath: "\(app)/\(sub)/codex")
                if fm.isExecutableFile(atPath: u.path) { found.append(u) }
            }
        }
        func date(_ u: URL) -> Date {
            (try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return found.max { date($0) < date($1) }
    }

    static var isAvailable: Bool { executable() != nil }

    static func read() -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: url), let s = try? Awake.decoder.decode(UsageSnapshot.self, from: data) else { return nil }
        return Usage.withoutPast(s)
    }

    /// Asks Codex for its limits and saves them. Blocks for a second or two: call it off the main thread.
    @discardableResult
    static func refresh() -> UsageSnapshot? {
        guard let exe = executable() else { setError("Needs the Codex CLI: brew install codex"); return nil }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["app-server"]
        // An npm install is a Node script: its `node` sits in the same folder.
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = exe.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        p.environment = env
        let input = Pipe(), output = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { setError("Couldn't start \(exe.path): \(error.localizedDescription)"); return nil }
        defer { if p.isRunning { p.terminate() } }

        func send(_ o: [String: Any]) {
            guard var d = try? JSONSerialization.data(withJSONObject: o) else { return }
            d.append(0x0A)
            try? input.fileHandleForWriting.write(contentsOf: d)
        }
        send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["clientInfo": ["name": "awake", "version": Awake.version]]])
        send(["jsonrpc": "2.0", "method": "initialized"])
        send(["jsonrpc": "2.0", "id": 2, "method": "account/rateLimits/read", "params": ["excludeResetCreditDetails": true]])

        // Read replies line by line until ours arrives, for at most 20 seconds.
        let done = DispatchSemaphore(value: 0)
        var result: [String: Any]?, rpcError: String?
        let reader = output.fileHandleForReading
        DispatchQueue.global().async {
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<nl]
                    buffer.removeSubrange(buffer.startIndex...nl)
                    if let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], (m["id"] as? Int) == 2 {
                        result = m["result"] as? [String: Any]
                        rpcError = (m["error"] as? [String: Any])?["message"] as? String
                        done.signal(); return
                    }
                }
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 20)
        guard let limits = result?["rateLimits"] as? [String: Any] else {
            setError(rpcError ?? (result == nil ? "Codex didn't answer (is it signed in? run `codex login`)" : "Codex sent no limits"))
            return nil
        }
        setError("")

        var s = UsageSnapshot(updated: Date())
        for key in ["primary", "secondary"] {
            guard let w = limits[key] as? [String: Any], let used = (w["usedPercent"] as? NSNumber)?.doubleValue,
                  let resets = (w["resetsAt"] as? NSNumber)?.doubleValue else { continue }
            let window = UsageWindow(usedPercent: used, resetsAt: Date(timeIntervalSince1970: resets))
            // Sorted by length, not by name: 5 hours or less is the short window.
            if ((w["windowDurationMins"] as? NSNumber)?.intValue ?? (key == "primary" ? 300 : 10080)) <= 360 { s.fiveHour = window } else { s.sevenDay = window }
        }
        if let plan = limits["planType"] as? String { s.plan = plan }
        try? FileManager.default.createDirectory(at: Awake.supportDir, withIntermediateDirectories: true)
        if let d = try? Awake.encoder.encode(s) { try? d.write(to: url, options: .atomic) }
        return s
    }
}
