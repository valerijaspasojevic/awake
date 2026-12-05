// Lid-closed mode: stops a MacBook from sleeping when its lid closes, only while Awake is keeping it awake.
// macOS ignores power assertions when the lid closes; only `pmset -a disablesleep 1` (root) overrides that.
// A one-time sudo rule lets Awake run exactly `pmset -a disablesleep 0|1` without asking for a password again.
import Foundation
import IOKit.ps

enum LidMode {
    static let rulePath = "/etc/sudoers.d/awake"

    static var permissionInstalled: Bool { FileManager.default.fileExists(atPath: rulePath) }

    /// Is lid sleep currently disabled system-wide (by us or anyone)?
    static var sleepDisabled: Bool {
        let out = run("/usr/bin/pmset", ["-g"]).output
        return out.split(separator: "\n").contains { $0.contains("SleepDisabled") && $0.hasSuffix("1") }
    }

    /// Turns lid sleep off (true) or back on (false). Needs the sudo rule.
    @discardableResult
    static func set(_ disabled: Bool) -> Bool {
        run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"]).status == 0
    }

    /// Installs the sudo rule, asking for an admin password. Returns nil on success, or an error message
    /// ("" if the user cancelled).
    static func installPermission() -> String? {
        let user = NSUserName()
        guard !user.isEmpty, user.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else { return "Unsupported user name." }
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1\n"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("awake-sudoers-\(UUID().uuidString)")
        guard (try? rule.write(to: tmp, atomically: true, encoding: .utf8)) != nil else { return "Couldn't write a temporary file." }
        defer { try? FileManager.default.removeItem(at: tmp) }
        // visudo checks the syntax first, so a bad rule can never break sudo.
        let shell = "/usr/sbin/visudo -cf '\(tmp.path)' && /usr/bin/install -m 0440 -o root -g wheel '\(tmp.path)' \(rulePath)"
        return admin(shell, prompt: "Awake wants to allow itself to keep your Mac running with the lid closed.")
    }

    /// Turns lid sleep back on and removes the sudo rule.
    static func removePermission() -> String? {
        admin("/usr/bin/pmset -a disablesleep 0; /bin/rm -f \(rulePath)", prompt: "Awake wants to remove its lid-closed permission.")
    }

    /// Battery charge in percent, or nil on Macs without a battery.
    static func batteryPercent() -> Int? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return cur * 100 / max
        }
        return nil
    }

    static var hasLid: Bool { batteryPercent() != nil }

    private static func admin(_ shell: String, prompt: String) -> String? {
        guard !shell.contains("\"") else { return "Unsupported path." }
        var err: NSDictionary?
        NSAppleScript(source: "do shell script \"\(shell)\" with prompt \"\(prompt)\" with administrator privileges")?.executeAndReturnError(&err)
        guard let err else { return nil }
        return (err[NSAppleScript.errorNumber] as? Int) == -128 ? "" : "\(err[NSAppleScript.errorMessage] ?? "Unknown error")"
    }

    private static func run(_ exe: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
