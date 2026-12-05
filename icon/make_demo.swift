// Draws the README demo frames (menu bar + Awake menu in three states) as PNGs.
// Usage: swift icon/make_demo.swift OUTDIR   then see build_demo.sh for the GIF.
import Cocoa

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "demo-frames")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let W: CGFloat = 560, H: CGFloat = 760, scale: CGFloat = 2
let barH: CGFloat = 26, iconX: CGFloat = 200

enum Row { case header(String), info(String), mono(String, Double), session(String, NSColor), sep, item(String, check: Bool, key: String?, sub: Bool) }

struct State { let symbol: String; let caption: String; let rows: [Row]; var percent = "42%" }

func menu(summary: String, detail: String?, lid: String?, keepAwake: Bool, lidOn: Bool, sessions: [(String, NSColor)]) -> [Row] {
    var r: [Row] = [.header(summary)]
    if let detail { r.append(.info(detail)) }
    if let lid { r.append(.info(lid)) }
    r.append(.sep)
    if !sessions.isEmpty { r.append(.header("Sessions")); r += sessions.map { .session($0.0, $0.1) }; r.append(.sep) }
    r += [.header("Claude Usage"), .mono("5-hour  42%  · resets 18:00", 42), .mono("Weekly  18%  · resets Tue 09:00", 18),
          .item("Show Usage in Menu Bar", check: true, key: nil, sub: false),
          .sep,
          .item("Keep Awake", check: keepAwake, key: "⌘ A", sub: false),
          .item("Keep Awake For", check: false, key: nil, sub: true),
          .item("Keep Running With Lid Closed", check: lidOn, key: nil, sub: false),
          .sep,
          .item("Stay Awake While Agents Work", check: true, key: nil, sub: false),
          .item("Agent Settings", check: false, key: nil, sub: true),
          .sep,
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

let states = [
    State(symbol: "cup.and.saucer", caption: "No agent working: your Mac sleeps normally",
          rows: menu(summary: "Off: Mac sleeps normally", detail: "Watching for agents", lid: nil, keepAwake: false, lidOn: true,
                     sessions: [("website — idle", .gray)])),
    State(symbol: "cup.and.heat.waves.fill", caption: "Agents are working: the Mac stays awake, the screen can sleep",
          rows: menu(summary: "2 agents working (claude, codex)", detail: "Screen can turn off, Mac stays awake", lid: "Safe to close the lid", keepAwake: false, lidOn: true,
                     sessions: [("api — needs you · 2 min", .systemOrange), ("website — working · 14 min", .systemGreen), ("docs — working · 3 min", .systemGreen)])),
    State(symbol: "cup.and.saucer.fill", caption: "Keep Awake: the Mac and screen stay on",
          rows: menu(summary: "Keeping awake", detail: nil, lid: "Safe to close the lid", keepAwake: true, lidOn: true,
                     sessions: [("website — working · 15 min", .systemGreen)])),
]

func text(_ s: String, _ size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .regular) -> NSAttributedString {
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
}

func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular).applying(.init(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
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

    // Menu bar with a few neutral placeholder icons, so Awake's cup sits among others.
    NSColor(white: 0.08, alpha: 0.55).setFill(); NSRect(x: 0, y: 0, width: W, height: barH).fill()
    if open {
        NSColor(white: 1, alpha: 0.22).setFill()
        NSBezierPath(roundedRect: NSRect(x: iconX - 6, y: 3, width: 56, height: barH - 6), xRadius: 6, yRadius: 6).fill()
    }
    func flipped(_ img: NSImage, at p: NSPoint) {
        img.draw(in: NSRect(origin: p, size: img.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    let cup = symbol(st.symbol, size: 14, color: .white)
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
        let mw: CGFloat = 310, rowH: CGFloat = 22, pad: CGFloat = 5
        func height(_ r: Row) -> CGFloat { if case .sep = r { return 11 } else { return rowH } }
        let h = st.rows.reduce(pad * 2) { $0 + height($1) }
        let m = NSRect(x: iconX - 8, y: barH + 4, width: mw, height: h)
        let shape = NSBezierPath(roundedRect: m, xRadius: 10, yRadius: 10)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = NSColor(white: 0, alpha: 0.45); sh.shadowBlurRadius = 18; sh.shadowOffset = NSSize(width: 0, height: -6); sh.set()
        NSColor(white: 0.13, alpha: 0.97).setFill(); shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 1, alpha: 0.12).setStroke(); shape.lineWidth = 1; shape.stroke()

        var y = m.minY + pad
        let left = m.minX + 24, right = m.maxX - 14
        for r in st.rows {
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
                color.setFill(); NSBezierPath(ovalIn: NSRect(x: left - 1, y: y + 7, width: 8, height: 8)).fill()
                text(s, 13, .white).draw(at: NSPoint(x: left + 14, y: y + 3)); y += rowH
            case .item(let s, let check, let key, let sub):
                if check { text("✓", 13, .white, weight: .semibold).draw(at: NSPoint(x: m.minX + 9, y: y + 3)) }
                text(s, 13, .white).draw(at: NSPoint(x: left, y: y + 3))
                if let key { let k = text(key, 13, NSColor(white: 1, alpha: 0.38)); k.draw(at: NSPoint(x: right - k.size().width, y: y + 3)) }
                if sub { let c = text("›", 16, NSColor(white: 1, alpha: 0.7), weight: .medium); c.draw(at: NSPoint(x: right - c.size().width, y: y + 1)) }
                y += rowH
            }
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

var n = 0
for st in states {
    for open in [false, true] {
        render(st, open: open, to: out.appendingPathComponent(String(format: "frame%02d.png", n))); n += 1
    }
}
print("Wrote \(n) frames to \(out.path)")
