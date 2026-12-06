// One binary, two faces: the menu bar app (launched from Finder) and the `awake` CLI (run in a terminal).
import Cocoa

var args = Array(CommandLine.arguments.dropFirst())
// Started by the updater: wait (up to 15 s) for the old version to quit, so there's never two of us in the menu bar.
if args.first == "--after-update" {
    if args.count > 1, let old = pid_t(args[1]) {
        for _ in 0..<150 where kill(old, 0) == 0 { usleep(100_000) }
    }
    args = []
}
if let first = args.first, CLI.commands.contains(first) {
    exit(CLI.main(args))
} else if args.isEmpty && CommandLine.arguments.count == 1 && isatty(0) != 0 && isatty(1) != 0 {
    exit(CLI.main([]))   // plain `awake` in a terminal shows the status
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
