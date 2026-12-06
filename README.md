<p align="center">
  <img src="icon/readme-koi.png" width="160" alt="Awake icon: a koi drawn in blue ink with orange spots">
</p>

<h1 align="center">Awake</h1>

<p align="center"><b>Keeps your Mac awake while your AI agents work, then lets it sleep when they're done.</b><br>
A tiny, free, open-source menu bar app. No dependencies, no tracking. The only network request is a daily update check, which you can turn off.</p>

<p align="center"><a href="https://github.com/valerijaspasojevic/awake/releases/latest/download/Awake.zip"><b>⬇ Download Awake for macOS</b></a><br>
<sub>macOS 13+ · Apple Silicon & Intel · or <code>brew install --cask valerijaspasojevic/tap/awake</code></sub></p>

<p align="center"><img src="icon/menu-demo.gif" width="720" alt="The Awake menu: an outlined koi while no agent works, a spotted koi while agents work, a solid koi with Keep Awake on"></p>

---

## Why

You start Claude Code, Codex or another agent on a big task, walk away, and your Mac goes to sleep halfway through. Awake fixes that without leaving your Mac on all night:

- **Agent mode** (on by default) notices when an agent is *working* and keeps the Mac awake. When all agents finish (or sit idle at their prompt for 10 minutes), the Mac sleeps normally again.
- The **screen can turn off** while the Mac keeps working, which saves power and your display.
- **Keep running with the lid closed** (optional): close your MacBook and let the agents finish.
- **Safety limits**: by default, agent mode only runs while you're plugged in, stops after 12 hours, and pauses if the Mac runs hot.
- **Sessions** lists every running agent with its project and status (working, needs you, idle). Click one to jump to its terminal.
- The **Claude usage meter** shows your 5-hour and weekly limits, in the menu and next to the koi.
- **Agent stats**: how many agent sessions you've run this week, on average per week, and all time.
- A **to-do list** you share with your agents: they add what they need from you (a review, a decision), and it shows who asked and in which project.
- A **command-line tool** (`awake`) lets scripts and agents control it.

It also does the classic jobs: **Keep Awake** on demand or for a set time, an optional **Jiggle Mouse** that keeps chat apps showing you as *Active*, **Clean Keyboard & Screen** for wiping your Mac, and things for you: a **To-Do** list, a **Scratchpad** for notes that clear themselves, a **Break Reminder** and **Box Breathing** by a koi pond.

## Install

1. Download **[Awake.zip](https://github.com/valerijaspasojevic/awake/releases/latest/download/Awake.zip)**, unzip it and drag **Awake** into your **Applications** folder.
2. Open it. A little koi appears in your menu bar. That's it.

> **First launch:** Awake is free and not notarized by Apple, so macOS says it *"could not verify"* the app.
> Click **Done**, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Awake.
> (On macOS 14 and older: right-click Awake → **Open** → **Open**.) You only do this once.

Or with [Homebrew](https://brew.sh):

```sh
brew tap valerijaspasojevic/tap
brew trust valerijaspasojevic/tap    # Homebrew 7+ asks you to trust taps outside its own
brew install --cask awake            # also installs the `awake` command
```

Optional, from the Awake menu:
- **Open at Login** to start Awake automatically.
- **Install Command Line Tool…** adds the `awake` command (asks for your password once).

## The menu

| Item | What it does |
|---|---|
| **Keep Awake** (⌃⌥A) / **Keep Awake For…** | Mac and screen stay on, indefinitely or for 30 min to 8 h. |
| **Keep Running With Lid Closed** | MacBooks only. While Awake keeps the Mac awake, closing the lid doesn't put it to sleep (see [below](#lid-closed-mode)). |
| **Stay Awake While Agents Work** | Agent mode (see below). |
| **Agent Settings** | Keep Screen On · Ignore Idle Agents · Only When Plugged In · Pause When Mac Runs Hot · Stop After (4–24 h or no limit) · Watched Agents. |
| **Sessions** | The row says how many agents need you, are working or are idle. Its submenu has one line per agent: project folder, status, for how long, and CPU use. Click one to bring its terminal to the front (in Terminal and iTerm2 it also selects the right tab). With several Claude accounts, each line says which one. |
| **Agent Usage** | The row shows your 5-hour usage; its submenu has the 5-hour and weekly limits of each Claude account and of Codex, with when they reset, and what the menu bar shows (see [below](#agent-usage)). |
| **Agent Stats** | How many agent sessions you've run this week, your weekly average and the all-time total, with a small chart of the last 12 weeks (see [below](#agent-stats)). |
| **Agent Map** (⌃⌥M) | A zoomable map of everything your agents did, grouped by project, in its own window (see [below](#agent-map)). |
| **To-Do** (⌃⌥T) | Your to-do list on a sheet of notepad paper in the middle of the screen: type and press Return to add, click the circle to tick it off with a pen. Items your agents add type themselves in and show which agent and project they came from (see [below](#to-do-list)). |
| **Scratchpad** (⌃⌥N) | A sheet for quick notes you don't need to keep: a phone number, a command, a shopping list. It clears itself after an hour, a day or a week (or never), and **throw away** crumples it up and tosses it in the Trash (see [below](#scratchpad)). |
| **Break Reminder** | After 30, 45, 60 or 90 minutes of typing, clicking or scrolling, a gentle nudge to stand up. Five minutes away counts as a break and starts the count again. |
| **Box Breathing** | A calm full-screen exercise over an illustrated koi pond: breathe in 4 s, hold 4 s, out 4 s, hold 4 s, for 4, 6 or 8 cycles, with a timer. The light on the water and the koi move while you breathe and rest while you hold. Awake's notifications wait until you're done. To silence other apps too, make two shortcuts (Awake shows how): *Awake Focus On* and *Awake Focus Off*, which turn Do Not Disturb on and off. Esc or **Done** stops it. |
| **Jiggle Mouse** (⌃⌥J) | When you've been idle for ~25 s, nudges the pointer 1 px and back. Needs Accessibility permission (macOS asks the first time). |
| **Clean Keyboard & Screen** | Turns every screen black (smudges show up best on black) and ignores every key, including media and brightness keys, for up to 2 minutes, so you can wipe both. Clicks on the black screens go nowhere. Click **Done** in the floating window or **Stop Cleaning** in the Awake menu, or press **⌃⌥⌘U**. Needs Accessibility permission. |
| **Check for Updates…** | Shows what's new and installs the update in place. Awake also checks once a day and tells you when there's a new version; turn that off in the update window. |

The shortcuts work from any app, without opening the menu. Change or clear them under **Keyboard Shortcuts…** in the menu. If another app already uses one, that app keeps it.

To-Do, Scratchpad and the Agent Map stay open behind your other windows when you click elsewhere. While one is open, Awake shows in the Dock and ⌘Tab, so you can get back to it (or press its shortcut).

The koi in the menu bar shows what's happening:

| Icon | Meaning |
|---|---|
| outlined koi | not keeping awake (or paused, e.g. on battery) |
| koi with spots | agents or tasks are working: Mac stays awake, screen may turn off |
| solid koi | Keep Awake is on: Mac and screen stay on |

## Agent mode

Awake checks every 15 seconds for processes named like a known agent:
`claude`, `codex`, `cursor-agent`, `gemini`, `aider`, `goose`, `opencode`, `amp`, `qwen`, `crush`.
Change the list in **Agent Settings → Watched Agents…** or with `awake agents add NAME`.

An agent counts as **working** while it and the tools it runs (tests, builds…) use at least 4% of a CPU core, averaged over 2 minutes. An idle agent at its prompt uses about 1%. After 10 minutes without work, it counts as idle and no longer keeps the Mac awake, so a terminal left open won't keep your Mac up all night. Turn off **Ignore Idle Agents** to keep the Mac awake whenever an agent is open at all.

### Claude Code hooks (most precise)

For Claude Code you can skip the guesswork: these hooks tell Awake exactly when Claude starts and finishes a turn. Install the command line tool first, then add this to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "awake hook start" }] }],
    "Stop":             [{ "hooks": [{ "type": "command", "command": "awake hook end" }] }],
    "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "awake hook end" }] }]
  }
}
```

Each hook takes a few milliseconds. If Claude Code crashes, the hold ends with it.

### Heat and runaway guards

- If the Mac has been **running hot** for 10 minutes (macOS reports its thermal state as serious or critical), Awake tells you, and agents and holds stop keeping it awake so it can cool down and sleep. Turn off **Agent Settings → Pause When Mac Runs Hot** to only get the notification. *Keep Awake* and `awake run` stay on, because you asked for them.
- If one agent keeps more than **2 CPU cores** busy for 30 minutes straight, Awake tells you once: it may be stuck in a loop.

## Agent stats

**Agent Stats** in the menu counts your agent sessions: this week, your weekly average and all time, per agent, with a chart of the last 12 weeks. The first time, Awake counts the sessions already in your agents' own history (Claude Code's `~/.claude/projects` and Codex's `~/.codex/sessions`); from then on it counts every agent it sees start. With several Claude accounts, each is counted on its own line, named after its team or *Personal*. `awake stats` prints the same numbers (`--json` for scripts). The counts stay in `~/Library/Application Support/Awake/agent-stats.json`, and nothing leaves your Mac.

## Agent map

**Agent Map** (⌃⌥M, or `awake map`) reads the history of every Claude Code account and of Claude Cowork and draws what your agents did as a map, on black: each project is a cluster, each session a branch, each finished piece of work a dot (edits in amber, errors in red). Zoom and drag around it, click anything to read what the agent did, filter by period and account, or jump to your five most recent projects with keys 1–5.

Projects are the folders the agents actually worked in, not just where they were started: a session started in your home folder that edited files in `~/code/shop` counts toward *shop*. The map opens in its own window (⌘R rebuilds it, F is full screen); `awake map --browser` makes the same page for your browser. It's built on your Mac from files already there, and nothing leaves it.

## Claude accounts

If you use more than one Claude account (for example one for work, started with `CLAUDE_CONFIG_DIR=~/.claude-work`), Awake finds them all: `~/.claude`, every `~/.claude-*` folder, and any other folder Claude Code runs from once it has used Awake's status line or hooks. Each is named after its login: the team's name, or *Personal*. Usage, sessions, stats and the map cover all of them.

## To-do list

<p align="center"><img src="icon/todo-list.png" width="300" alt="The Awake to-do window, on notepad paper: items added by claude and codex are typewritten and show the agent and project"> <img src="icon/todo-done.png" width="300" alt="When everything is done, a holographic DONE seal appears and tilts toward the pointer"></p>

You add to-dos in the window (Awake menu → **To-Do**, or `awake todo open`). They're written in ink; tick one off and a pen draws the tick and strikes it through. Your agents add them from the command line: their items type themselves onto the page, and Awake notes which agent and which project each one came from. When everything is done, a holographic **DONE** seal appears, and it catches the light as you move the pointer over it.

```sh
awake todo add "Review the migration before merging"   # run by an agent: shows "claude · api"
awake todo                                              # list open to-dos
awake todo done 3                                       # tick one off (also: undo, rm, clear)
```

To make your agents use it, click **copy instructions** at the bottom of the window and paste the text into your `CLAUDE.md` or `AGENTS.md`. It tells them to add a to-do whenever they leave something for you to do.

Sandboxed agents can use it too. Codex, for example, may only write inside the project it works on; when `awake todo` can't write Awake's files, it hands the change to the running app through a private folder in `/tmp`, and the app makes it within a couple of seconds. The list is a plain JSON file in `~/Library/Application Support/Awake/`, and nothing leaves your Mac.

## Scratchpad

<p align="center"><img src="icon/scratchpad.png" width="300" alt="The Awake scratchpad: a sheet of ruled notepad paper with a few quick notes and a hand-drawn doodle in the corner"></p>

For things you need for a moment and then never again: a phone number, a command you're about to run, a list for the shop. Open it from the menu (⌘N) or with `awake note open`, and just type; it saves as you go. Each time you open it there's a different coloured-pencil doodle in the corner, from Japan, Berlin, Belgrade or Cagliari.

- It **clears itself**: click **keep 1 day** at the bottom to switch between 1 hour, 1 day, 1 week and keep until you clear it.
- **throw away** crumples the page into a ball and throws it into the Trash in your Dock. Closing the window folds the sheet away.
- Agents and scripts can use it too: `awake note add "…"` adds a line, `echo … | awake note add -` reads it from stdin, `awake note` prints it, `awake note clear` empties it. Click **for agents** at the bottom to copy an instruction for your `CLAUDE.md` or `AGENTS.md`: agents then put anything you'll want to copy (a command, a reply to send, a link) on the scratchpad. Like the to-do list, it works from a sandbox.

## Box breathing

<p align="center"><img src="icon/breathing.jpg" width="720" alt="Box breathing over an illustrated koi pond: a glowing lily-pad orb with the countdown, Breathe in, and four step markers"></p>

**Box Breathing** fills the screen with a koi pond. The orb grows as you breathe in and shrinks as you breathe out. The light on the water and the koi move while you breathe and come to rest while you hold, so the pond breathes with you.

## Agent usage

**Agent Usage** shows the 5-hour and weekly limits of each Claude account and of Codex. Limits belong to the account, so they include what you used in the Claude and Codex apps too. Awake tells you when a limit passes 80% and 95%, and the menu bar can show Claude's, Codex's or whichever is highest.

- **Claude**: Claude Code reports your subscription's limits to its status line. **Set Up Usage Meter…** makes Awake that status line: it adds one entry to that account's `settings.json` (a backup is saved next to it). If you already had a status line, it keeps showing, because Awake runs it for you. The numbers update with each Claude Code reply.
- **Codex**: if the Codex CLI is installed and signed in, Awake asks it for the limits every 5 minutes (`codex app-server`, read-only, with Codex's own login).

`awake usage` prints Claude's numbers in the terminal. If a meter stays empty, `awake usage --check` goes through each step (setup, whether Claude Code runs Awake, whether it sends limits, the Codex CLI) and says where it stops. This works with subscriptions (Pro, Max, Team, Plus…).

## Lid-closed mode

A MacBook goes to sleep when you close its lid, whatever apps ask. **Keep Running With Lid Closed** changes that, but only while Awake is keeping the Mac awake (Keep Awake, a working agent, a hold or `awake run`). As soon as nothing needs it, or you quit Awake, closing the lid sleeps the Mac again.

- The first time, Awake asks for your password to install a one-line rule in `/etc/sudoers.d/awake`. The rule lets it run exactly two commands without asking again: `pmset -a disablesleep 1` and `pmset -a disablesleep 0`.
- For safety, closing the lid sleeps the Mac anyway while it is **running hot** or the **battery is below 20%**. The Awake menu says *Safe to close the lid* when it isn't going to sleep.
- A closed MacBook cools less well. Leave it on a desk, never in a bag.
- To remove the permission: `sudo rm /etc/sudoers.d/awake`. If Awake ever crashes with lid sleep off, opening it again turns lid sleep back on (or run `sudo pmset -a disablesleep 0`).

## Command line

```sh
awake                         # status
awake status --json           # machine-readable status
awake on                      # keep awake (screen on) until `awake off`
awake on 2h                   # ...for 2 hours (also 90m, 1h30m)
awake off                     # stop (clears `on` and all holds)

awake run -- npm test         # keep awake exactly while a command runs, then exit with its code
awake run --screen -- ./train.sh   # same, keep the screen on too
awake run --notify -- make release # notify when it's done (✅ or ❌, with how long it took)

awake wait                    # block until no agent is working (exit 0)
awake wait --timeout 2h && say "agents done"   # exit 2 if still busy after 2 h

awake hold backup 3h          # keep awake until released (or for 3 h at most)
awake release backup

awake todo add "Check the deploy"   # add to your to-do list (agents too)
awake todo                    # open to-dos; awake todo done 3 ticks one off
awake note add "+44 20 7946 0000"   # add a line to the scratchpad (awake note prints it)
awake stats                   # agent sessions: this week, weekly average, all time
awake usage                   # Claude 5-hour and weekly limits, per account
awake map                     # open the Agent Map (--browser for a page in your browser)
awake agents                  # watched names + detected agents with CPU use
awake agents add my-agent
awake agents off              # turn agent mode off (on to turn it back on)
```

`awake run` holds its own sleep lock, so it works even when the app isn't running. Every other command starts the app if needed.

`awake wait` waits for working agents and for holds (including other `awake run` commands). It ignores the agent or `awake run` it was started from, so an agent can call it without waiting for itself. Without the Claude Code hooks, an agent counts as working until it has been idle for 10 minutes.

## Good to know

- **Closing a MacBook's lid** puts it to sleep, whatever any app says, unless you turn on [lid-closed mode](#lid-closed-mode) or use clamshell mode with power and an external display connected.
- **Plugged in only** and **Stop After** apply to agents and holds. *Keep Awake* and `awake run` are always honored, because you asked for them explicitly.
- Awake uses the same mechanism as Apple's built-in `caffeinate`. You can see what it's doing with `pmset -g assertions`.

## How it works

- Keeping awake is a macOS power assertion: `PreventUserIdleSystemSleep` (Mac on, screen may sleep) or `PreventUserIdleDisplaySleep` (screen stays on). Quitting Awake releases it immediately.
- Agent detection reads the process list and CPU time with public APIs (`libproc`, `sysctl`) for your own user's processes only. Nothing about them leaves your Mac.
- The Agent Map, stats, usage, to-dos and scratchpad are files in `~/Library/Application Support/Awake/`, made from files already on your Mac. Codex's limits come from the Codex CLI, which asks OpenAI with your own Codex login, as Codex itself does.
- The update check asks GitHub's API for the latest release, at most once a day, sending nothing but Awake's version. An update is installed only after checking that the download is Awake, at the expected version, with an intact signature.
- The `awake` command is the same program as the app. It sends commands to the running app as local notifications and reads its status from `~/Library/Application Support/Awake/status.json`.

## Build from source

You need macOS 13+ and the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/valerijaspasojevic/awake.git
cd awake
./build.sh            # builds ~/Applications/Awake.app (universal); ./build.sh --zip also makes dist/Awake.zip
open ~/Applications/Awake.app
```

```
Sources/main.swift       picks app or CLI mode
Sources/App.swift        menu bar app: menu, settings, power assertion
Sources/Processes.swift  finds agents and measures their CPU use
Sources/LidMode.swift    lid-closed mode (pmset disablesleep)
Sources/Sessions.swift   the session list and jumping to a terminal
Sources/Usage.swift      Claude usage meter (`awake statusline`)
Sources/Todos.swift      the to-do list (shared by app and CLI)
Sources/TodoPanel.swift  the to-do window and its DONE seal
Sources/Scratchpad.swift the scratchpad: paper, doodles, crumple and fold
Sources/TrashThrow.swift throwing the crumpled page into the Dock's Trash
Sources/PanelStyle.swift shared look of the paper windows
Sources/AgentStats.swift agent session counts
Sources/Breaks.swift     break reminder
Sources/Breathing.swift  box breathing and the koi pond
Sources/KeyboardLock.swift  Clean Keyboard & Screen
Sources/Updater.swift    update check and in-place install
Sources/Notifier.swift   notifications
Sources/CLI.swift        the `awake` command
Sources/Shared.swift     types shared by app and CLI
icon/app-icon.png        the app icon (build.sh turns it into Awake.icns)
icon/menu/               the menu bar koi (template images)
icon/doodles/, crumple/, koi/, pond.jpg …   artwork for the windows, made with ChatGPT
icon/make_demo.sh        redraws icon/menu-demo.gif (needs ffmpeg)
homebrew/awake.rb        the Homebrew cask (copied to the tap on each release)
```

The app is ad-hoc signed, not notarized. That's fine for apps you build yourself. Downloaded copies need the one-time *Open Anyway* step above.

## License

[MIT](LICENSE). Free to use, change and share.
