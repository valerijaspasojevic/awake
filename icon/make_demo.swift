// Draws the README demo frames (menu bar + Awake menu in three states) as PNGs. Run it from icon/.
// Usage: swift icon/make_demo.swift OUTDIR   then see build_demo.sh for the GIF.
import Cocoa

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "demo-frames")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let W: CGFloat = 860, H: CGFloat = 660, scale: CGFloat = 2
let barH: CGFloat = 26, iconX: CGFloat = 190

enum Row { case header(String), info(String), mono(String, Double), session(String, NSColor), sep, item(String, check: Bool, key: String?, sub: Bool) }

struct State { let symbol: String; let caption: String; let rows: [Row]; var submenu: (anchor: String, rows: [Row])? = nil; var percent = "42%" }

func menu(summary: String, detail: String?, lid: String?, keepAwake: Bool, lidOn: Bool, sessions: String) -> [Row] {
    var r: [Row] = [.header(summary)]
    if let detail { r.append(.info(detail)) }
    if let lid { r.append(.info(lid)) }
    r.append(.sep)
    r += [.item("Keep Awake", check: keepAwake, key: "⌘ A", sub: false),
          .item("Keep Awake For", check: false, key: nil, sub: true),
          .item("Keep Running With Lid Closed", check: lidOn, key: nil, sub: false),
          .sep,
          .item("Stay Awake While Agents Work", check: true, key: nil, sub: false),
          .item("Agent Settings", check: false, key: nil, sub: true),
          .item(sessions, check: false, key: nil, sub: true),
          .item("Claude Usage · 5h 42%", check: false, key: nil, sub: true),
          .item("Agent Stats · 5 this week", check: false, key: nil, sub: true),
          .sep,
          .item("To-Do · 2 open", check: false, key: "⌘ T", sub: false),
          .item("Scratchpad · clears in 23 h", check: false, key: "⌘ N", sub: false),
          .item("Break Reminder", check: true, key: nil, sub: true),
          .item("Box Breathing", check: false, key: nil, sub: true),
          .sep,
          .item("Jiggle Mouse", check: false, key: "⌘ J", sub: false),
          .item("Clean Keyboard & Screen (2 min)", check: false, key: nil, sub: false),
          .sep,
          .item("Open at Login", check: true, key: nil, sub: false),
          .item("Check for Updates…", check: false, key: nil, sub: false),
          .item("Quit Awake", check: false, key: "⌘ Q", sub: false)]
    return r
}

let working = "Sessions · 1 needs you, 2 working"
let states = [
    State(symbol: "koi-menu-outline", caption: "No agent working: your Mac sleeps normally",
          rows: menu(summary: "Off: Mac sleeps normally", detail: "Watching for agents", lid: nil, keepAwake: false, lidOn: true,
                     sessions: "Sessions · 1 idle"),
          submenu: ("Agent Stats · 5 this week", [.info("This week  5"), .info("Weekly average  7.7"), .info("All time  284  · since 28 Mar"),
                                                 .sep, .info("codex  244"), .info("claude  40")])),
    State(symbol: "koi-menu-spots", caption: "Agents are working: the Mac stays awake, the screen can sleep",
          rows: menu(summary: "2 agents working (claude, codex)", detail: "Screen can turn off, Mac stays awake", lid: "Safe to close the lid", keepAwake: false, lidOn: true,
                     sessions: working),
          submenu: (working, [.session("api — needs you · 2 min · 1% CPU", .systemOrange), .session("website — working · 14 min · 38% CPU", .systemGreen),
                              .session("docs — working · 3 min · 12% CPU", .systemGreen)])),
    State(symbol: "koi-menu-filled", caption: "Keep Awake: the Mac and screen stay on",
          rows: menu(summary: "Keeping awake", detail: "1 agent working (claude)", lid: "Safe to close the lid", keepAwake: true, lidOn: true,
                     sessions: "Sessions · 1 working"),
          submenu: ("Claude Usage · 5h 42%", [.mono("5-hour  42%  · resets 18:00", 42), .mono("Weekly  18%  · resets Tue 09:00", 18),
                                             .info("Updated just now"), .sep, .item("Show in Menu Bar", check: true, key: nil, sub: false)])),
]

func text(_ s: String, _ size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .regular) -> NSAttributedString {
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
}

func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular).applying(.init(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
}

/// The menu bar koi (icon/menu/*.png, black templates drawn at 2x), in white like a real menu bar item.
func koi(_ name: String) -> NSImage {
    let src = NSImage(contentsOfFile: "menu/\(name).png")!
    let size = NSSize(width: src.size.width / 2, height: src.size.height / 2)
    return NSImage(size: size, flipped: false) { r in
        src.draw(in: r)
        NSColor.white.set(); r.fill(using: .sourceAtop)
        return true
    }
}

func render(_ st: State, open: Bool, to url: URL) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    // A flipped context, so y grows downward like a screen and text still draws upright.
    let cg = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    cg.translateBy(x: 0, y: H); cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

    // Wallpaper
    NSGradient(colors: [NSColor(red: 0.16, green: 0.13, blue: 0.30, alpha: 1), NSColor(red: 0.42, green: 0.24, blue: 0.38, alpha: 1),
                        NSColor(red: 0.85, green: 0.55, blue: 0.42, alpha: 1)])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -60)

    // Menu bar with a few neutral placeholder icons, so Awake's koi sits among others.
    NSColor(white: 0.08, alpha: 0.55).setFill(); NSRect(x: 0, y: 0, width: W, height: barH).fill()
    if open {
        NSColor(white: 1, alpha: 0.22).setFill()
        NSBezierPath(roundedRect: NSRect(x: iconX - 6, y: 3, width: 56, height: barH - 6), xRadius: 6, yRadius: 6).fill()
    }
    func flipped(_ img: NSImage, at p: NSPoint) {
        img.draw(in: NSRect(origin: p, size: img.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    let cup = koi(st.symbol)
    flipped(cup, at: NSPoint(x: iconX + 9 - cup.size.width / 2, y: barH / 2 - cup.size.height / 2))
    NSAttributedString(string: st.percent, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.white])
        .draw(at: NSPoint(x: iconX + 20, y: 5))
    for (i, s) in ["wifi", "battery.75percent", "magnifyingglass"].enumerated() {
        let img = symbol(s, size: 13, color: NSColor(white: 1, alpha: 0.85))
        flipped(img, at: NSPoint(x: iconX + 70 + CGFloat(i) * 34, y: barH / 2 - img.size.height / 2))
    }
    let clock = text("Sat 9:41", 13, .white, weight: .medium)
    clock.draw(at: NSPoint(x: W - clock.size().width - 14, y: 5))

    // Caption
    let cap = text(st.caption, 15, .white, weight: .semibold)
    let capRect = NSRect(x: (W - cap.size().width) / 2 - 14, y: H - 46, width: cap.size().width + 28, height: 30)
    NSColor(white: 0, alpha: 0.35).setFill(); NSBezierPath(roundedRect: capRect, xRadius: 15, yRadius: 15).fill()
    cap.draw(at: NSPoint(x: capRect.minX + 14, y: capRect.minY + 6))

    if open {
        let anchors = drawMenu(st.rows, x: iconX - 8, y: barH + 4, width: 310, highlight: st.submenu?.anchor)
        if let sub = st.submenu, let ay = anchors[sub.anchor] {
            _ = drawMenu(sub.rows, x: iconX - 8 + 310 - 4, y: ay - 5, width: 330, highlight: nil)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

/// Draws a menu; returns the y of each item's row, so a submenu can open beside it.
func drawMenu(_ rows: [Row], x: CGFloat, y y0: CGFloat, width mw: CGFloat, highlight: String?) -> [String: CGFloat] {
    let rowH: CGFloat = 22, pad: CGFloat = 5
    func height(_ r: Row) -> CGFloat { if case .sep = r { return 11 } else { return rowH } }
    let h = rows.reduce(pad * 2) { $0 + height($1) }
    let m = NSRect(x: x, y: y0, width: mw, height: h)
    let shape = NSBezierPath(roundedRect: m, xRadius: 10, yRadius: 10)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = NSColor(white: 0, alpha: 0.45); sh.shadowBlurRadius = 18; sh.shadowOffset = NSSize(width: 0, height: -6); sh.set()
    NSColor(white: 0.13, alpha: 0.97).setFill(); shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.12).setStroke(); shape.lineWidth = 1; shape.stroke()

    var anchors: [String: CGFloat] = [:]
    var y = m.minY + pad
    let left = m.minX + 24, right = m.maxX - 14
    for r in rows {
        switch r {
        case .sep:
            NSColor(white: 1, alpha: 0.12).setFill(); NSRect(x: m.minX + 12, y: y + 5, width: mw - 24, height: 1).fill(); y += 11
        case .header(let s):
            text(s, 13, NSColor(white: 1, alpha: 0.55), weight: .semibold).draw(at: NSPoint(x: left, y: y + 3)); y += rowH
        case .info(let s):
            text(s, 13, NSColor(white: 1, alpha: 0.42)).draw(at: NSPoint(x: left, y: y + 3)); y += rowH
        case .mono(let s, let pct):
            NSColor(white: 1, alpha: 0.18).setFill()
            NSBezierPath(roundedRect: NSRect(x: left, y: y + 7, width: 64, height: 8), xRadius: 4, yRadius: 4).fill()
            (pct >= 90 ? NSColor.systemRed : pct >= 70 ? .systemOrange : .systemGreen).setFill()
            NSBezierPath(roundedRect: NSRect(x: left, y: y + 7, width: max(8, 64 * pct / 100), height: 8), xRadius: 4, yRadius: 4).fill()
            text(s, 13, NSColor(white: 1, alpha: 0.42)).draw(at: NSPoint(x: left + 72, y: y + 3)); y += rowH
        case .session(let s, let color):
            text("●", 13, color).draw(at: NSPoint(x: left, y: y + 3))
            text(s, 13, .white).draw(at: NSPoint(x: left + 18, y: y + 3)); y += rowH
        case .item(let s, let check, let key, let sub):
            anchors[s] = y
            if s == highlight {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: NSRect(x: m.minX + 5, y: y, width: mw - 10, height: rowH), xRadius: 5, yRadius: 5).fill()
            }
            if check { text("✓", 13, .white, weight: .semibold).draw(at: NSPoint(x: m.minX + 9, y: y + 3)) }
            if s.hasPrefix("Sessions · ") && s.contains("needs you") {
                let a = NSMutableAttributedString(attributedString: text(s, 13, .white))
                if s != highlight { a.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: (s as NSString).range(of: "1 needs you")) }
                a.draw(at: NSPoint(x: left, y: y + 3))
            } else {
                text(s, 13, .white).draw(at: NSPoint(x: left, y: y + 3))
            }
            if let key { let k = text(key, 13, NSColor(white: 1, alpha: 0.38)); k.draw(at: NSPoint(x: right - k.size().width, y: y + 3)) }
            if sub { let c = text("›", 16, NSColor(white: 1, alpha: 0.7), weight: .medium); c.draw(at: NSPoint(x: right - c.size().width, y: y + 1)) }
            y += rowH
        }
    }
    return anchors
}

var n = 0
for st in states {
    for open in [false, true] {
        render(st, open: open, to: out.appendingPathComponent(String(format: "frame%02d.png", n))); n += 1
    }
}
print("Wrote \(n) frames to \(out.path)")
