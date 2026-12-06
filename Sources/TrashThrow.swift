// Throwing the crumpled Scratchpad sheet across the screen into the Trash in the Dock.
// The ball flies in its own see-through window above everything, then drops into the Trash
// with the Mac's own "drag to trash" sound.
import Cocoa
import ApplicationServices
import CoreImage

enum TrashThrow {
    private static var overlay: NSWindow?

    /// Throws `image` (a paper ball `size` points across, centred at `from` in screen coordinates) into the Trash.
    /// Returns false when the Trash can't be found, so the caller can toss it some other way.
    @discardableResult
    static func throwBall(_ image: NSImage, from: CGPoint, size: CGSize, tilt: Double) -> Bool {
        guard let trash = trashTarget(),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        overlay?.orderOut(nil)

        // One window across every screen, so the ball can fly from any screen to the Dock.
        let all = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let w = NSWindow(contentRect: all, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
        w.ignoresMouseEvents = true; w.level = .popUpMenu
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        let host = NSView(frame: CGRect(origin: .zero, size: all.size)); host.wantsLayer = true
        w.contentView = host
        overlay = w

        // Window coordinates: screen minus the window's origin.
        let start = CGPoint(x: from.x - all.minX, y: from.y - all.minY)
        let end = CGPoint(x: trash.center.x - all.minX, y: trash.center.y - all.minY)

        let ball = CALayer()
        ball.contents = cg
        ball.bounds = CGRect(origin: .zero, size: size)
        ball.position = start
        ball.transform = CATransform3DMakeRotation(CGFloat(-tilt * .pi / 180), 0, 0, 1)
        ball.shadowColor = NSColor.black.cgColor; ball.shadowOpacity = 0.25; ball.shadowRadius = 8; ball.shadowOffset = CGSize(width: 0, height: -5)
        host.layer?.addSublayer(ball)
        w.orderFrontRegardless()

        // A high arc: up and over, then down into the Trash.
        let peak = max(start.y, end.y) + max(160, abs(end.x - start.x) * 0.35)
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: CGPoint(x: end.x, y: end.y + trash.size * 0.15),
                          control: CGPoint(x: (start.x + end.x) / 2, y: peak))
        path.addLine(to: CGPoint(x: end.x, y: end.y - trash.size * 0.05))   // and in

        let flight = 0.85
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path; move.calculationMode = .paced
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0, 0.7, 1)

        let endScale = max(0.12, trash.size * 0.5 / max(size.width, size.height))
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1; shrink.toValue = endScale
        shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)

        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = -tilt * .pi / 180; spin.toValue = -tilt * .pi / 180 - .pi * 3

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]; fade.keyTimes = [0, 0.9, 1]

        let group = CAAnimationGroup()
        group.animations = [move, shrink, spin, fade]
        group.duration = flight
        group.fillMode = .forwards; group.isRemovedOnCompletion = false
        ball.add(group, forKey: "throw")

        DispatchQueue.main.asyncAfter(deadline: .now() + flight * 0.9) {
            let sound = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/dock/drag to trash.aif"
            NSSound(contentsOfFile: sound, byReference: true)?.play()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + flight + 0.1) {
            if overlay === w { w.orderOut(nil); overlay = nil }
        }
        return true
    }

    // MARK: where the Trash is

    /// The Trash icon's centre (screen coordinates, y up) and its size.
    static func trashTarget() -> (center: CGPoint, size: CGFloat)? {
        exactTrash() ?? estimatedTrash()
    }

    /// Asks the Dock itself where the Trash is. Works when Awake has Accessibility access.
    static func exactTrash() -> (center: CGPoint, size: CGFloat)? {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        func children(_ e: AXUIElement) -> [AXUIElement] {
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success else { return [] }
            return v as? [AXUIElement] ?? []
        }
        for list in children(app) {
            for item in children(list) {
                var sub: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXSubroleAttribute as CFString, &sub)
                guard (sub as? String) == "AXTrashDockItem" else { continue }
                var pv: CFTypeRef?, sv: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &pv)
                AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sv)
                var pos = CGPoint.zero, size = CGSize.zero
                guard let pv, let sv, AXValueGetValue(pv as! AXValue, .cgPoint, &pos), AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return nil }
                // Accessibility measures from the top of the main screen, downwards.
                let top = NSScreen.screens.first?.frame.maxY ?? 0
                return (CGPoint(x: pos.x + size.width / 2, y: top - pos.y - size.height / 2), min(size.width, size.height))
            }
        }
        return nil
    }

    /// Works out where the Trash should be from the Dock's settings: its side, icon size and what's in it.
    static func estimatedTrash() -> (center: CGPoint, size: CGFloat)? {
        let d = UserDefaults(suiteName: "com.apple.dock")
        let side = d?.string(forKey: "orientation") ?? "bottom"
        let tile = CGFloat(d?.object(forKey: "tilesize") as? Double ?? 48)
        let apps = (d?.array(forKey: "persistent-apps") as? [[String: Any]]) ?? []
        let others = (d?.array(forKey: "persistent-others") as? [[String: Any]])?.count ?? 0
        let showRecents = d?.object(forKey: "show-recents") as? Bool ?? true
        let pinned = Set(apps.compactMap { (($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String)?.lowercased() })
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !pinned.contains(($0.bundleIdentifier ?? "").lowercased()) && $0.bundleIdentifier != "com.apple.finder"
        }.count
        let finderPinned = pinned.contains("com.apple.finder") ? 0 : 1    // Finder is always first
        let slot = tile * 1.15, gap = tile * 0.5, pad = tile * 0.3
        let tiles = CGFloat(finderPinned + apps.count + running + others + 1)
        let separators: CGFloat = showRecents && running > 0 ? 2 : 1
        let length = tiles * slot + separators * gap + pad * 2

        // The Dock sits on the screen whose usable area it trims.
        let screen = NSScreen.screens.first { s in
            switch side {
            case "left": return s.visibleFrame.minX > s.frame.minX
            case "right": return s.visibleFrame.maxX < s.frame.maxX
            default: return s.visibleFrame.minY > s.frame.minY
            }
        } ?? NSScreen.screens.first
        guard let s = screen else { return nil }
        let f = s.frame, v = s.visibleFrame
        switch side {
        case "left":
            let thick = max(v.minX - f.minX, tile + 16)
            return (CGPoint(x: f.minX + thick / 2, y: f.midY - length / 2 + pad + slot / 2), tile)
        case "right":
            let thick = max(f.maxX - v.maxX, tile + 16)
            return (CGPoint(x: f.maxX - thick / 2, y: f.midY - length / 2 + pad + slot / 2), tile)
        default:
            let thick = max(v.minY - f.minY, tile + 16)
            return (CGPoint(x: f.midX + length / 2 - pad - slot / 2, y: f.minY + thick / 2), tile)
        }
    }
}
