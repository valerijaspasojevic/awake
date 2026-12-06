// Looks for a newer release on GitHub and installs it in place.
// One request a day at most; the only thing sent is the app's version (in the User-Agent).
import Cocoa

final class Updater {
    struct Release { let version: String; let notes: String; let zipURL: URL; let pageURL: URL }
    struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

    static let latestURL = URL(string: "https://api.github.com/repos/valerijaspasojevic/awake/releases/latest")!

    private(set) var available: Release?
    /// Called on the main thread when a check finds a release the user hasn't been told about yet.
    var onFound: ((Release) -> Void)?
    private let d = UserDefaults.standard
    private var timer: Timer?

    var automatic: Bool {
        get { d.bool(forKey: "autoUpdateCheck") }
        set { d.set(newValue, forKey: "autoUpdateCheck"); schedule() }
    }

    func start() { schedule() }

    private func schedule() {
        timer?.invalidate(); timer = nil
        guard automatic else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.checkIfDue() }
    }

    private func checkIfDue() {
        let last = d.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) > 24 * 3600 { check { _ in } }
    }

    // MARK: Check

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String; let body: String?; let html_url: URL; let draft: Bool; let prerelease: Bool; let assets: [Asset]
    }

    /// Finds the latest release. Succeeds with nil when Awake is up to date.
    func check(_ done: @escaping (Result<Release?, Error>) -> Void) {
        var req = URLRequest(url: Self.latestURL, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Awake/\(Awake.version)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let result: Result<Release?, Error>
            if let err { result = .failure(err) }
            else if let data, (resp as? HTTPURLResponse)?.statusCode == 200,
                    let r = try? JSONDecoder().decode(GitHubRelease.self, from: data), !r.draft, !r.prerelease,
                    let zip = r.assets.first(where: { $0.name == "Awake.zip" }) {
                let version = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
                result = .success(Self.isNewer(version, than: Awake.version)
                    ? Release(version: version, notes: r.body ?? "", zipURL: zip.browser_download_url, pageURL: r.html_url) : nil)
            } else { result = .failure(Failure("GitHub didn't answer as expected. Try again later.")) }

            DispatchQueue.main.async {
                if case .success(let r) = result {
                    self.d.set(Date(), forKey: "lastUpdateCheck")
                    self.available = r
                    if let r, self.d.string(forKey: "announcedVersion") != r.version {
                        self.d.set(r.version, forKey: "announcedVersion")
                        self.onFound?(r)
                    }
                }
                done(result)
            }
        }.resume()
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: Install

    /// Downloads the release, checks it really is Awake at that version with an intact signature,
    /// and swaps it in for the running app. Call `relaunch()` afterwards.
    func install(_ r: Release, done: @escaping (Error?) -> Void) {
        URLSession.shared.downloadTask(with: r.zipURL) { zip, resp, err in
            let finish = { (e: Error?) in DispatchQueue.main.async { done(e) } }
            guard let zip, err == nil, (resp as? HTTPURLResponse)?.statusCode == 200 else {
                return finish(err ?? Failure("The download failed."))
            }
            do {
                let fm = FileManager.default
                let current = Bundle.main.bundleURL
                guard current.pathExtension == "app" else { throw Failure("Awake isn't running from an app bundle.") }
                // Unpack next to the app (same volume), so the swap is a rename.
                let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
                defer { try? fm.removeItem(at: work) }
                try Self.run("/usr/bin/ditto", "-x", "-k", zip.path, work.path)
                let fresh = work.appendingPathComponent("Awake.app")
                guard let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist")),
                      info["CFBundleIdentifier"] as? String == Awake.bundleID,
                      info["CFBundleShortVersionString"] as? String == r.version else {
                    throw Failure("The download isn't Awake \(r.version).")
                }
                try Self.run("/usr/bin/codesign", "--verify", "--deep", "--strict", fresh.path)
                _ = try fm.replaceItemAt(current, withItemAt: fresh)
                finish(nil)
            } catch { finish(error) }
        }.resume()
    }

    /// Quits and opens the (new) app at the same path. macOS starts the new copy as an app of its own (a helper
    /// process of ours could be ended together with us, e.g. when Awake was started at login); it waits for this
    /// process to exit before it starts (see main.swift).
    func relaunch() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.activates = false
        cfg.arguments = ["--after-update", String(getpid())]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, error in
            DispatchQueue.main.async {
                if error != nil {
                    // Fall back to a shell that waits for us to quit, then opens the app.
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/bin/sh")
                    p.arguments = ["-c", "while /bin/kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
                    try? p.run()
                }
                NSApp.terminate(nil)
            }
        }
    }

    private static func run(_ exe: String, _ args: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw Failure("\((exe as NSString).lastPathComponent) failed while installing the update.") }
    }
}
