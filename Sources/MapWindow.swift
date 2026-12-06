// The Agent Map in a window of its own: the same page (agent-map.html), shown in a WebKit view instead of the
// browser. While it's open Awake gets a Dock icon and a place in ⌘Tab, like any app; closing it hides them again.
// ⌘R rebuilds the map, ⌘W closes, F or ⌃⌘F is full screen.
import AppKit
import WebKit

final class MapWindow: NSObject, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private var window: NSWindow?
    private var web: WKWebView?
    private var building = false
    var onError: (String) -> Void = { _ in }

    var isOpen: Bool { window?.isVisible == true }

    /// Brings the window forward; builds the map first if the window wasn't open.
    func show() {
        if let window, window.isVisible {
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
            return
        }
        makeWindow()
        rebuild()
    }

    /// Reads every session again (about 10 seconds) and shows the new map.
    func rebuild() {
        guard !building else { return }
        building = true
        if web?.url == nil || web?.url?.isFileURL == false { web?.loadHTMLString(Self.loadingPage, baseURL: nil) }
        else { web?.evaluateJavaScript("document.title = 'Agent Map · updating…'") }
        window?.title = "Agent Map · reading your sessions…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try AgentMap.build() }
            DispatchQueue.main.async {
                self.building = false
                switch result {
                case .success(let r):
                    self.window?.title = "Agent Map"
                    self.window?.subtitle = "\(r.sessions) sessions · \(r.steps.formatted()) steps"
                    self.web?.loadFileURL(r.url, allowingReadAccessTo: r.url.deletingLastPathComponent())
                case .failure(let e):
                    self.window?.close()
                    self.onError(e.localizedDescription)
                }
            }
        }
    }

    private func makeWindow() {
        if window != nil { window?.makeKeyAndOrderFront(nil); NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true); return }
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "awake")
        // The page's errors go to the system log (Console, process Awake), as there's no inspector.
        config.userContentController.addUserScript(WKUserScript(source: """
            window.addEventListener('error', e => window.webkit.messageHandlers.awake.postMessage('error: ' + e.message + ' @' + e.lineno + ':' + e.colno));
            window.addEventListener('unhandledrejection', e => window.webkit.messageHandlers.awake.postMessage('error: ' + e.reason));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = KeyWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")   // black page, no white flash while loading
        web.onKey = { [weak self] key in
            switch key {
            case "r": self?.rebuild()
            case "w": self?.window?.performClose(nil)
            case "fullscreen": self?.window?.toggleFullScreen(nil)
            default: break
            }
        }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = screen.insetBy(dx: screen.width * 0.06, dy: screen.height * 0.06)
        let w = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Agent Map"
        w.backgroundColor = NSColor(red: 0.04, green: 0.035, blue: 0.03, alpha: 1)
        w.appearance = NSAppearance(named: .darkAqua)
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.isReleasedWhenClosed = false
        w.setFrameAutosaveName("AgentMap")
        w.contentView = web
        w.delegate = self
        window = w; self.web = web
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Back to a menu bar app, and let go of the page (it can be tens of MB).
        web?.loadHTMLString("", baseURL: nil)
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    /// The page asks for full screen (its F key) through `window.webkit.messageHandlers.awake`.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? String else { return }
        if body == "fullscreen" { window?.toggleFullScreen(nil) }
        else if body.hasPrefix("error: ") { MapWindow.log("Agent Map page %@", body) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { MapWindow.log("Agent Map page failed %@", error.localizedDescription) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { MapWindow.log("Agent Map page failed %@", error.localizedDescription) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { MapWindow.log("Agent Map page: web process ended") }

    /// Page problems, in ~/Library/Application Support/Awake/agent-map.log (last 50 lines).
    static func log(_ format: String, _ args: CVarArg...) {
        let url = Awake.supportDir.appendingPathComponent("agent-map.log")
        let line = "\(Date()) " + String(format: format, arguments: args)
        let old = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n").suffix(49).joined(separator: "\n") ?? ""
        try? (old.isEmpty ? line : old + "\n" + line).write(to: url, atomically: true, encoding: .utf8)
    }

    private static let loadingPage = """
        <!doctype html><html><body style="margin:0;height:100vh;display:grid;place-items:center;background:#0b0a09;
        color:#8a8580;font:12px ui-monospace,Menlo,monospace;letter-spacing:.12em;text-transform:uppercase">
        <div>Reading your sessions…</div></body></html>
        """
}

/// Awake has no main menu (it lives in the menu bar), so the window's own shortcuts are caught here.
private final class KeyWebView: WKWebView {
    var onKey: (String) -> Void = { _ in }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == .command, ["r", "w"].contains(key) { onKey(key); return true }
        if mods == [.command, .control], key == "f" { onKey("fullscreen"); return true }
        if mods == .command, ["c", "v", "a", "x"].contains(key) {   // copy and paste in the search field
            let sel: Selector = key == "c" ? #selector(NSText.copy(_:)) : key == "v" ? #selector(NSText.paste(_:)) : key == "x" ? #selector(NSText.cut(_:)) : #selector(NSText.selectAll(_:))
            return NSApp.sendAction(sel, to: nil, from: self)
        }
        return super.performKeyEquivalent(with: event)
    }
}
