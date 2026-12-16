# Wingmirror

Wingmirror is a macOS menu bar app that shows which coding sessions are working and which need your attention. Read a proposed change, approve a command or bring the session's terminal forward from one panel.

[Wingmirror v1.0.1](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.0.1) · [Website](https://wingmirror.app/) · [Documentation](https://wingmirror.app/docs/) · [Quick start](#quick-start) · [Known limits](#status-and-known-limits) · [Roadmap](ROADMAP.md) · [MIT licence](../LICENSE)

![The Agents page with four sample sessions. One needs approval, one is waiting for a reply and two are working.](images/panel-attention.png)

Claude Code and Codex can send permission requests to the panel. GitHub Copilot and Cursor show activity by default. Both of those integrations [still need testing with live sessions](#status-and-known-limits). Other local agents can [report over HTTP](#other-agents).

Use a window on any display with the mouse, or tap the panel on a Corsair Xeneon Edge. Wingmirror starts with **Agents** and **Usage** pages. You can [arrange your own widgets](#arranging-the-panel) and optionally [show Shopify sales beside your sessions](#agents-and-shopify-side-by-side).

**v1.1 preview · 16 December 2026.** For this preview, follow the [preview build instructions](https://github.com/ecomlabsio/wingmirror-mac/tree/preview/v1.1). The general installation instructions below are for the stable app. Build from source and choose **Show Demo** in the menu bar to try the panel with sample sessions and store figures. Open the release notes in the menu for current issues and planned upgrades.

- **Known issues.** Switching pages closes an open review. Reopen it on the Agents page. Finish pending requests before quitting. Claude Code can report a weekly quota without a five-hour reading. See [current limits](#status-and-known-limits).
- **Up next.** Verify the Dot skill and Grok Build hooks with live tasks. Both are preview features. See the [roadmap](ROADMAP.md).

## Quick start

**Build from source** on an Apple silicon Mac running macOS 14 or later. Install a current version of Xcode or the matching Command Line Tools with the macOS SDK. There is no prebuilt app to download yet.

For a first install, open Terminal in your projects folder and run the following commands. Each step runs only if the previous one succeeds. If you already have a checkout, see [Updating](#updating).

```
git clone https://github.com/ecomlabsio/wingmirror-mac.git &&
cd wingmirror-mac &&
tools/make-app.sh &&
open "$HOME/Applications/Wingmirror.app"
```

1. Look for the dotted “w” in the Mac menu bar. **Setup** opens on first launch. Choose **Setup…** from the menu to reopen it.
2. Use the mouse, or [enable touch](#permissions-it-asks-for) on a Xeneon Edge. For touch, allow **Input Monitoring** and choose **Reopen Wingmirror**.
3. On the **Agents** page, try **Send Test** from Setup. Answer the sample question within a minute and check that Setup says **Answered on the panel**. The test runs no commands and needs no agent or store.
4. Review the [settings changes](#the-setup-window) beside your agent, then choose **Connect**. For Codex, [review the hooks](#2-trust-the-hooks-in-codex) in **Settings → Hooks** or with `/hooks` in the terminal.
5. Open a new local session and send a prompt. Look for its card and a recent **Last event** in Setup. If either is missing, see [Sessions that are missing or incomplete](#sessions-that-are-missing-or-incomplete).

To read file changes before approving them, choose **Edit**, select **Agents**, turn off **Approve edits from the card** and choose **Done**. Review oversized changes in the originating client.

[Install and set up](#install) · [Troubleshooting](#troubleshooting) · [Privacy and security](#privacy-and-security) · [Build and test](#building-from-source)

## Contents

- [Quick start](#quick-start)
- [What it does](#what-it-does)
- [Requirements](#requirements)
- [Install](#install)
- [Connecting Claude Code](#connecting-claude-code)
- [Connecting Codex](#connecting-codex)
- [Connecting GitHub Copilot](#connecting-github-copilot)
- [Connecting Cursor](#connecting-cursor)
- [Other agents](#other-agents)
- [Arranging the panel](#arranging-the-panel)
- [The action grid](#the-action-grid)
- [Pull requests in the Git widget](#pull-requests-in-the-git-widget)
- [Shopify](#shopify)
- [Panel control and rules](#panel-control-and-rules)
- [Approving and answering](#approving-and-answering)
- [The menu](#the-menu)
- [Diagnostics](#diagnostics)
- [Files, updating and removing](#files-updating-and-removing)
- [Privacy and security](#privacy-and-security)
- [Writing your own widgets](#writing-your-own-widgets)
- [Building from source](#building-from-source)
- [Troubleshooting](#troubleshooting)
- [Status and known limits](#status-and-known-limits)
- [Licence](#licence)

## What it does

When the app opens, the panel comes up behind its name: "wingmirror" in dot-matrix letters rises into view, the cursor block after it blinks, and the opening lifts away once every widget on the page has loaded, after two seconds at least and five at most. With the name hidden from the bar, the opening shows the mark alone: the first letter and the block.

### The agents page

Choose 3, 4, 5, 6 or 8 columns. Each session card shows the project, agent and current state. Additional details depend on what the agent reports. Claude Code's terminal status line supplies context use, cost and lines changed. Codex reports the model and tool activity but supplies no context percentage.

What you decide on the panel is on the card too, among the tools: "Approved" or "Denied" with the command, or "Answered" with the answer you tapped and the question. A command you denied is struck through, since it did not run, and an approval followed at once by the command itself is one line. The latest of them stays on the card for two minutes however much the session gets through meanwhile.

![One command approved and one denied, each on its card among the tools, and a helper's request with under half a minute left](images/decision.png)

While a session works, one line on its card says what it is doing this moment and for how long: the tool that is running ("Running npm test", "Editing cart.js"), that it is thinking, or, when it has handed work to helpers, how many are at it and what the latest is doing.

![Four sessions at work, each with a line saying what it is doing](images/agents-working.png)

A session that is idle or done says in the same place when it last did something: "Last active 14 min ago", then hours, then days. It is counted from the end of its last turn or stretch of work, or its last finished tool if that is later. A session that was already open and at rest when the app started says nothing there until it has worked: the app does not know when it last did.

**After the app has been restarted** the cards that were on the panel are there again, each as it was left: the app keeps a short list of its sessions on disk for this. A session that was in the middle of a turn, or asking for approval, when the app stopped comes back at rest and says "Was working when Wingmirror restarted" until one of its hooks is heard, since whether it is still at work is not known and a request the app was holding went with it; answer such a request in its terminal. A Claude Code session that is still sitting at that prompt says so: its card reads "Needs approval" and "Answer this one in the terminal" as soon as the app is open again, however long it was away (see [When nobody taps](#when-nobody-taps)). A session whose time ran out while the app was away (ten minutes of silence for one in a terminal, and so on) is not put back, and one in a terminal that does not report again goes quiet and then goes, as it would have.

A session that needs you turns into a card in the accent colour in the place it has, and no other card moves for it. (With **Keep cards in place** switched off the cards order themselves, and it moves to the front.) With more sessions than columns the cards go to two rows, and anything beyond that is listed in the last cell, as many as fit on lines large enough to tap; a listed session that needs you is outlined in the accent colour at the head of that list, and a tap on its line opens the request across the widget. A project name too long for its card is set a size smaller, and if it is still too long it loses its middle, not its end. Idle sessions can be hidden. Where there is no card, the widget shows a slow starfield, or another picture of your choosing, or nothing: see **Empty space** under [the built-in widgets](#the-built-in-widgets).

![Two sessions with room beside them, and stars in the room](images/empty-space.png)

### Approvals

A permission request appears on the session's card with **Approve**, **Deny** and **Terminal**. The card counts how long it has waited. A request is held for only so long (twelve hours for a Claude Code session's own; see [When nobody taps](#when-nobody-taps)), and in its last minute the card also says how long is left ("0:45 left") while a thin bar drains along its bottom edge; a helper’s request waits five minutes by default. You can change that wait in the menu. The same is on a question and on a request opened to read; the picture above has one. A file edit can be approved on its file name, or opened and read first; a long command is read in pages before Approve comes alive. See [Approving and answering](#approving-and-answering).

![A file edit on its card, with Approve, Read change, Deny and Terminal](images/edit-card.png)

![The same edit opened in the reader, page one of two, with Approve waiting for the last page](images/reader.png)

### The usage page

Claude Code's five-hour and weekly quota as rings (in the accent colour from 90%), today's token totals, and a timeline with one bar per session marking the moments it needed you. The sessions in this picture are a few seconds old, so their bars are still empty.

![The usage page: quota rings, today's token totals and the activity timeline](images/usage.png)

Claude Code reports each quota window separately through its [status line](https://code.claude.com/docs/en/statusline) on eligible plans. The rings show the percentage used. Token totals are an estimate read from Claude Code's transcripts on this Mac.

### The look

The type size, the accent colour, flat widgets or cards, and what is behind them can be set for the whole panel or for one page. The bar can go along the top or the bottom, lose its name, show your own logo in place of the mark, and carry a button for the ambient page. See [Look, Display and Pages](#look-display-and-pages).

![Twelve sessions at the fine type size, on cards, with a cyan accent](images/look-cards.png)

![A page with its own look: a green accent of the owner's choosing, the glow background, the bar along the top, and six widgets](images/look-own.png)

### The ambient page

The time over drifting lights, flowing lines or stars, with a few figures and, if you like, a short line to work by. It takes the panel after a few quiet minutes (2, 5 or 15; off by default) or from a button on the bar, and goes at a touch or the moment a session starts work or needs you. The clock moves slowly about the page so that it does not sit on the same pixels all day; it can be told to keep still.

It is arranged like any other page. The clock and the figures are a widget, **Ambient**, which starts as large as the panel; make it smaller or take it off, and any other widget can stand beside it or in its place over the same backdrop: a clock with seconds, the quota, the Mac's figures, one of your own. See [Arranging the panel](#arranging-the-panel).

![The ambient page: the time, the date, a line to work by and three figures over drifting lights](images/ambient.png)

![The ambient page arranged: the Ambient widget on the left, and a clock with seconds, the Mac's figures and the quota beside it over the stars](images/ambient-arranged.png)

### Widgets and pages

The panel is a grid of 24 columns by 8 rows, and everything on it is a widget. A settings area on the panel itself, made for a finger, moves and resizes them, changes their settings, adds pages, and sets the look and the brightness. See [Arranging the panel](#arranging-the-panel).

![The settings area on Layout, with the Agents widget chosen and its panel open](images/editor.png)

### System, Git and the action grid

![A page of the action grid, the Git widget and the System widget](images/desk.png)

The System widget shows the Mac's own figures. The Git widget shows the state of each repository a Claude Code session is working in. The action grid is a set of buttons you define in a file on the Mac: each opens a file, folder, app or web address, runs a shortcut from the Shortcuts app, or runs a command.

### A Shopify store

![The Shopify widget across the whole panel: total sales today with the line through the day against yesterday's, the top three products, and orders, sessions, conversion and the average order](images/shopify.png)

The optional Shopify widget compares sales today, over the last seven days or over the last thirty days with the preceding period. It shows the top three products, orders, sessions, conversion and average order value. Wingmirror reads store analytics and product names without changing the store. [Connect a store](#connecting-a-store) and [add its widget to the panel](#agents-and-shopify-side-by-side).

### Touch

Taps go to the panel and nowhere else: the Mac's pointer does not move and nothing on another display reacts. Without the app, macOS treats the Edge's touch layer as a mouse aimed at whichever display holds the pointer.

### Locking

While the Mac is locked the panel shows a black cover and takes no touches.

## Requirements

- **Mac** — Apple Silicon running macOS 14 or later.
- **Build tools** — a current version of Xcode or the matching Command Line Tools with the [macOS SDK](#building-from-source).
- **Display** — use a window or fill a display of your choice.
- **Agent** — Claude Code, Codex, GitHub Copilot, Cursor or a local agent that can send an HTTP request. You can run **Send Test** before connecting one.

Touch, brightness, blanking and display sleep require a Corsair Xeneon Edge. USB-C can carry video, power and touch on one cable if the port supports video. With HDMI video, also connect USB-C for power and touch. See [Without an Edge](#without-an-edge) for mouse controls and display options.

### Without an Edge

With no Edge attached the panel opens in an ordinary window on the main display, and moves to the Edge by itself if one is connected later. That is **Automatic**, and it is how the app starts. **Panel ▸ Panel On** in the menu has the other choices:

| Choice | What it does |
| --- | --- |
| **Automatic (the Edge when attached, otherwise a window)** | As above. |
| **Full Screen on** *a display* | One line for each attached display. The panel covers that display inside its menu bar and Dock. It is an ordinary window in every other way: it is not above the menu bar, it stays on the Space it opened on, and other windows can be brought in front of it. Choosing your main display asks first, and says how to get back: the menu bar icon stays where it is. Choosing the Edge is the Edge as Automatic has it, with touch. |
| **In a Window** | A window even with the Edge attached. It can be resized, keeps the panel's shape, goes no smaller than 1280 × 360, can be dragged to any display, and opens next time where it was left. |

The choice is kept. A chosen display is known by what macOS knows it by, not by its name, so two displays of the same model are told apart; the menu marks the main display, and numbers displays that would still read the same from the left. If the chosen display is not attached the panel goes where Automatic puts it, the menu says so, and it goes back when the display returns. Changing the choice moves the panel at once and loads its page again.

The panel is always drawn as 2560 × 720 and scaled as one piece to fit what holds it. On a display of another shape it sits in the middle, with bands of the panel's own background above and below it, or to either side. On a 16:9 display it takes about the middle half of the height.

What works on any display, with the mouse: every session and its card, Approve, Deny and the other answers, the settings area and everything arranged in it, the ambient page, and every widget.

What needs the Edge:

- **Touch.** On another display a click does what a tap does. The menu's Touch line says "Touch: needs a Xeneon Edge", and the setup window asks for no permission.
- **Brightness, blanking, sleep and Reset Picture**, and the two rules that dim and wake the panel. The menu's **Display** group says "Brightness, blanking and sleep need a Xeneon Edge", and the **Display** screen of the settings area says the same in place of its controls. The Panel widget, if it is on a page, says "Controls unavailable".
- With an Edge attached and the panel on some other display, those controls still act on the Edge, and the menu says so above them. Blanking then also covers the panel where it is, as it does on the Edge, until a click or **Wake Panel**.

No display other than the Edge has had the panel on it in front of a person: this is checked by tests and by pictures drawn off screen, as [Status and known limits](#status-and-known-limits) says.

## Install

### From a release

Wingmirror is available as source code. There is no downloadable app or disk image yet. Follow [From source](#from-source) to build the app on your Mac.

### From source

For a first install, open Terminal in the folder where you want to keep the source. With the [build tools](#building-from-source) installed, run the following commands together. If you already have a checkout, follow [Updating](#updating).

```
git clone https://github.com/ecomlabsio/wingmirror-mac.git &&
cd wingmirror-mac &&
tools/make-app.sh &&
open "$HOME/Applications/Wingmirror.app"
```

The script installs `~/Applications/Wingmirror.app` and reports the version, build number and signature. The last command launches the app. You can build for your own Mac without an Apple Developer ID. See [Building from source](#building-from-source) for signing options and [Starting and updating problems](#starting-and-updating-problems) if a step fails.

### First launch

Look for a dotted “w” with a solid block in the Mac menu bar. Wingmirror has no Dock icon. **Setup** opens automatically the first time you launch the app. Choose **Setup…** in the menu to reopen it. The panel opens on the Edge if attached, otherwise in a window. Follow the [quick start](#quick-start) to check the panel and connect an agent.

When the app opens it may also ask one or two questions, each at most once per launch:

- **"Update the Claude Code connection?"** or **"Update the Codex connection?"**, when a connection made by an earlier version lacks something this version listens for. See [Updating the Claude Code connection](#updating-the-claude-code-connection) and [Updating the Codex connection](#updating-the-codex-connection).
- **"Wingmirror *version* is available"**, when the update check finds a newer release.

If you see **"Wingmirror could not start"**, look for the dotted w in the menu bar. Quit the old copy before opening a replacement. If you move from a source build in your home folder to an app in Applications, turn off **Open at Login** in the old copy first. Turn it back on in the new copy if needed. If you set up MCP, point each client at the new executable path.

### The setup window

Choose **Demo** at the top of Setup to [try the panel with sample data](#recording-a-demo). No accounts, store or agents are needed.

![The setup window on a first run: the panel found, and the four agents, touch, the test and opening at login still to do](images/setup.png)

Each row has a circle that fills in when the step is done, and a button when there is something to do. The window looks again once a second, so a permission allowed in System Settings shows up without a click. On a short screen, scroll through the steps while **Done** stays in view. Each agent row distinguishes installed hooks from the first event received during this run and shows when the agent last reported.

| Row | What it says | Button |
| --- | --- | --- |
| **The panel** | "Xeneon Edge found" with its size and "The panel is on it now.", whether the Edge's brightness and blanking are answering, and that the panel is arranged from **Edit** at the end of its bar. Without an Edge, or with the panel put elsewhere: that it is in a window or full screen on the display named, worked with the mouse, and that touch, brightness, blanking and sleep need the Edge. | None |
| **Claude Code** | What Connect adds to `~/.claude/settings.json`; "It is partly connected now; Connect repairs it." when some of it is already there. The row shows when the first event arrives. | **Connect** |
| **Codex** | Shown only if the folder `~/.codex` exists. Connect backs up and adds hooks to `~/.codex/hooks.json`. If `~/.codex/config.toml` exists it also backs up that file and updates `notify`. Review and trust the hooks in Codex. | **Connect** |
| **GitHub Copilot** | Shown only if the folder `~/.copilot` exists. That Connect writes one file of its own, `~/.copilot/hooks/wingmirror.json`, and changes nothing else. Once connected, where its requests are answered: in Copilot, or, with **Ask on the Panel Before Risky Commands** ticked in the menu, on the panel for a command that looks risky. | **Connect** |
| **Cursor** | Shown only if the folder `~/.cursor` exists. That Connect adds hooks to `~/.cursor/hooks.json` beside any already there, with a copy of the file kept first. Once connected, where its requests are answered: in Cursor, or, with **Ask on the Panel Before Risky Commands** ticked in the menu, on the panel first for a shell command that looks risky, where Deny refuses it and Approve leaves it to Cursor's own settings. | **Connect** |
| **Grok Build (preview)** | Shown when local Grok Build is detected. Installs status hooks only. See [Grok Build](grok-build.md). | **Connect** |
| **Touch** | If touch is paused, Setup explains how to show the panel on the Edge, turn touch back on or check the USB connection. When ready, macOS asks for Input Monitoring before an app may read a touchscreen. Once allowed: "Input Monitoring is allowed, but macOS applies it when the app next opens." Once working: "On." | **Allow…**, then **Reopen Wingmirror** |
| **Try it** | That it sends one made-up question to the panel, marked as a test. Then "Waiting for a tap on the panel…", and once tapped, "Answered on the panel" with the answer; or that nobody tapped within a minute and the question has gone. | **Send Test**, then **Send Again** |
| **Open at login** | Shown when running from the app bundle. | **Turn On** or **Turn Off** |

**Connect** applies the listed changes immediately. Read the row first. Wingmirror adds local scripts called hooks so your agent can send events, including commands and file changes that need permission. See [Privacy and security](#privacy-and-security) for what the app reads and keeps. If a step fails, look below the rows for the reason. Codex can update one file successfully and fail on the second. **Done** closes the window.

**Send Test** checks that a question reaches the panel and your answer gets back to Setup. Look for **Setup test** on the Agents widget. Either **Yes** or **No** completes the test without approving anything. The question disappears after a minute or when you close Setup. The panel counts it while it waits, but it leaves no card, timeline entry or tally and does not wake the panel. To check real hooks, start a new local agent session and look for **Last event** in the matching row.

For touch: press **Allow…**, switch Wingmirror on in the Input Monitoring list that opens, come back, and press **Reopen Wingmirror**. The app quits and opens again a second later with touch on.

### Permissions it asks for

| Permission | When | Why |
| --- | --- | --- |
| Input Monitoring | To enable touch on the Edge | macOS requires it before an app may read a touchscreen. Wingmirror takes the Edge's touch controller for itself so taps reach only the panel. It reads no keyboard input. The mouse works without this permission. |
| Control of Terminal or iTerm | Once, the first time you tap Terminal on a session running in one of them | To select that session's tab and raise its window. If you refuse, the button brings the app forward and no more. To allow it later: System Settings, Privacy & Security, Automation. |

It asks for nothing else: not Accessibility, not Screen Recording, not Full Disk Access.

**An ad hoc build and Input Monitoring.** macOS ties Input Monitoring to the app's signature. If an ad hoc rebuild leaves touch off despite Wingmirror appearing as allowed, first try switching permission off and on and reopening the app. If the old entry persists, the following command clears Wingmirror's Input Monitoring grant. Use it only if you need to grant access again.

```
tccutil reset ListenEvent app.wingmirror.Wingmirror
```

In the menu, choose **Open Input Monitoring Settings…**, switch Wingmirror on, then quit and reopen the app. If you build often, see [local signing options](#building-from-source).

## Connecting Claude Code

Press **Connect** in the setup window, or choose **Connect Claude Code…** in the menu and confirm. The menu line then reads "Claude Code: Connected". A new session appears on the panel with its first status line.

To connect from Terminal instead, use the installed app.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks install
```

**Sessions in the Claude desktop app.** A Claude Code session run on this Mac from the Claude desktop app's Code tab uses the same settings file, so its hooks reach the panel: its card appears with its first prompt, and its requests show on it. Such a session sends no status line, so its card has no context figure, cost or lines changed, and the desktop app stops the session's program a couple of minutes after each turn and starts it again for the next. Its card stays through that, at rest, until the next turn. It goes when you archive or delete the session in the desktop app (within half a minute), or after six hours with nothing heard from it, and comes back with its next prompt. Wingmirror knows which sessions these are by reading the desktop app's own records of them in `~/Library/Application Support/Claude/claude-code-sessions/`: which session, and whether it is archived, and nothing else. A session that runs in the cloud, or in the desktop app's sandbox, cannot appear at all: its hooks never run on this Mac. **End session** does nothing to one of these; end or archive it in the desktop app.

### What is added to `~/.claude/settings.json`

**The status line.** `statusLine` is pointed at `~/Library/Application Support/Wingmirror/hooks/claude-statusline.sh`. The script forwards each status update to the app, along with which terminal the session is in, and then runs the status line command you had, so what you see in the terminal is unchanged. Its refresh interval is set to 10 seconds, or left alone if yours is shorter; that is how the app knows a session is still there.

**The hooks.** One HTTP hook is added for each of ten events, each posting to `http://127.0.0.1:7317/hooks/claude/…`. Your own hooks are left where they are.

| Event | Posts to | Timeout | What it is for |
| --- | --- | --- | --- |
| `PermissionRequest` | `permission` | 43200 s | The request is held until you tap Approve or Deny, and the answer goes back to Claude Code. Twelve hours, so that a request made while you are away from the desk is still on the panel when you come back; the prompt is in the terminal all the while and the first answer wins. The app lets go ten seconds before the timeout, so it always ends first. |
| `PreToolUse` | `tool-start` | 1 s | What the session is doing as it does it: the line on a working card. The reply is always empty, so it never decides anything about the tool. Claude Code waits for this hook before every tool, so it is given one second and no more. |
| `PostToolUse`, `PostToolUseFailure` | `tool-done` | 5 s | A tool has finished: the recent tools on the card, and a request answered at the keyboard is cleared. |
| `PostToolBatch` | `batch-done` | 5 s | Every tool called together has been dealt with, refused ones included. This is how the panel learns that a prompt was refused at the keyboard, which sends nothing else. |
| `SubagentStop` | `helper-done` | 5 s | A helper has finished, so nothing of its is waiting any longer. |
| `Stop`, `UserPromptSubmit` | `turn` | 5 s | A turn has ended or begun: idle or working. |
| `Notification` | `notification` | 5 s | The session is waiting for a prompt, needs input, or has finished. |
| `SessionEnd` | `session-end` | Claude Code's own | The session is taken off the panel about twenty seconds later, unless it is heard from again in that time. A helper's end is not the session's. |

**The allow-list.** If you have an `allowedHttpHookUrls` list, `http://127.0.0.1:7317/*` is added to it. If you have none, none is made.

**The backup.** The file is copied to `settings.json.wingmirror-backup-<date>-<time>` beside it before every change, and the "Done" message gives the copy's path.

### Updating the Claude Code connection

A newer version may listen for an event that the connection on your Mac does not send yet, or give Claude Code longer to wait for an answer than the connection does: one made before the twelve-hour hold lets Claude Code wait ten minutes. The menu then says "Claude Code: Partly Connected", and when the app opens it asks **"Update the Claude Code connection?"** with **Update** and **Later**. Update adds the missing hooks and writes the longer timeout, backing the file up first; the question says which of the two it is for. **Repair Claude Code Connection** in the menu does the same at any time. The status line script is brought up to date by itself when the app opens, without touching `settings.json`.

Sessions that were already open pick the new hooks up when they are restarted. Until then such a session shows on the panel without whatever the new hook brings, for instance the line saying what it is doing.

Claude Code sessions inherit the timeout in effect when they start. Restart any session that still uses the old ten-minute limit. To check the installed timeout and see whether the connection needs an update, run the following command.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks status
```

### Disconnecting Claude Code

Choose **Disconnect Claude Code** in the menu. Wingmirror backs up the settings file and removes its hooks and any allow-list entry it added. If its status line is still in place, it restores the previous one or removes the line it created. You can also disconnect from Terminal.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks uninstall
```

With the app not running, Claude Code behaves as if nothing were installed: the forward fails quietly and nothing waits on it.

## Connecting Codex

The Codex lines are in the setup window and the menu only if the folder `~/.codex` exists. Connecting takes two steps, and the second is done in Codex.

### 1. Connect

Press **Connect** in the setup window, or choose **Connect Codex…** in the menu and confirm. The "Done" message lists the backups and reminds you of step 2.

To connect from Terminal instead, use the installed app. Then [review the hooks in Codex](#2-trust-the-hooks-in-codex).

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks install codex
```

**In `~/.codex/hooks.json`**, one entry is added for each of nine events. Each runs `/bin/sh '~/Library/Application Support/Wingmirror/hooks/codex-hook.sh' <path>` (with the full path written out), which posts the event to `http://127.0.0.1:7317/hooks/codex/<path>`.

| Event | Path | Does Codex wait? | What it is for |
| --- | --- | --- | --- |
| `SessionStart` | `session-start` | No | The session appears on the panel. |
| `SessionEnd` | `session-end` | No | The card goes idle and stays for an hour. The Codex app shuts a thread down soon after its turn ends and opens it again when you pick it up, so an end there is rarely the end of the work. Use **Hide card** to clear one sooner. |
| `UserPromptSubmit`, `Stop`, `Interrupt` | `turn` | No | A turn has begun, ended or been interrupted. |
| `PreToolUse` | `tool-start` | No | What the session is doing: the line on a working card. |
| `PostToolUse` | `tool-done` | No | A tool has finished. |
| `SubagentStop` | `helper-done` | No | A helper has finished. |
| `PermissionRequest` | `permission` | Yes, up to 600 s | The request is held until you tap Approve or Deny, and the script prints the answer for Codex. With no answer it prints nothing and Codex asks in its own way. |

The eight that only report are marked asynchronous, with a five-second timeout, or three seconds for `SessionEnd` and `Interrupt`, the most Codex allows those two. Entries that were already in the file, from you or from another tool, are left as they were and in their place. The file is copied to `hooks.json.wingmirror-backup-<date>-<time>` first; if there was no file, one is made. The file is written back as indented JSON with its keys in alphabetical order, so the order of its keys may change, but nothing in it is lost.

**In `~/.codex/config.toml`**, if that file exists, `codex-notify.sh` is put first in the top-level `notify` list, as earlier versions of Wingmirror did, with whatever was there left after it and still run. It is backed up first as well. The app ignores what arrives this way once any hook has been heard, since both would describe the same session.

### 2. Trust the hooks in Codex

Codex runs a hook only after you have reviewed and trusted it. Until you do, the menu reads "Codex: Connected" but the hooks send nothing: at most a session shows when one of its turns ends, through the `notify` entry, with no line saying what it is doing and no approvals.

- In the Codex desktop app: **Settings → Hooks**.
- In the terminal: type `/hooks`.

Codex may ask again after an update of Wingmirror: the script the hooks run is replaced with the new version's when the app opens, and Codex notices that what it trusted has changed.

### What a Codex card shows

A Codex session shows from its start, with its project, its model, what it is doing, and its permission requests with Approve and Deny. Codex asks twice at the same moment for one request; the panel shows that as one card, and one tap answers both.

What it does not show:

- **No context figure.** Nothing Codex sends carries one. Its token totals are not read either.
- **Local sessions only.** Hooks do not run for cloud tasks, so those never appear.
- **Terminal** brings the Codex app, or failing that a terminal app, to the front. It does not select a tab.
- The Git widget does not follow Codex sessions.

A Codex session sends nothing between events, so it is kept on the panel through its silences until it says it has ended, or for a day without a word.

### Updating the Codex connection

The menu's Codex line says which of four states the connection is in:

| Line | What to do |
| --- | --- |
| Codex: Connected | Nothing. |
| Codex: Partly Connected | **Repair Codex Connection**. Some of this version's hooks are missing. |
| Codex: Connected the Old Way, with "Shows a session only when a turn ends" under it | **Update Codex Connection…**. Only the `notify` entry is there, from a version before hooks. |
| Codex: Not Connected | **Connect Codex…** |

In the second and third cases the app also asks **"Update the Codex connection?"** when it opens, with **Update** and **Later**. After any of these, trust the hooks in Codex again (step 2).

### Disconnecting Codex

Choose **Disconnect Codex**. Wingmirror removes its entries from `hooks.json` and deletes that file if Wingmirror created it and it is now empty. It removes its own script from the start of `notify` in `config.toml`, preserving the rest of the command, including later edits. Existing files are backed up before changes. You can also disconnect from Terminal.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks uninstall codex
```

With the app not running, Codex behaves as if nothing were installed.

## Connecting GitHub Copilot

The GitHub Copilot connection shows sessions by default. You can opt in to reviewing potentially destructive commands on the panel. This integration follows GitHub’s hooks reference and [still needs testing with a real install](#status-and-known-limits).

The GitHub Copilot lines are in the setup window and the menu only if the folder `~/.copilot` exists. The connection is written for Copilot CLI. VS Code's documentation says the GitHub Copilot app and agent sessions in VS Code with Copilot chosen as the session target read the same hooks folder in the same format, so their sessions should appear too; whether they send the notification that says a session is waiting is not stated. Copilot's cloud agent runs on GitHub's machines and never appears.

### What is written

Press **Connect** in the setup window, or choose **Connect GitHub Copilot…** in the menu and confirm. One file is written, `~/.copilot/hooks/wingmirror.json`, and nothing else of Copilot's is touched: Copilot loads every `.json` file in that folder as hooks, so Wingmirror keeps to a file of its own. The `hooks` folder is made if it is not there yet.

To connect from Terminal instead, use the installed app.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks install copilot
```

The file holds one entry for each of eight events. Each runs `/bin/sh '~/Library/Application Support/Wingmirror/hooks/copilot-hook.sh' <path>` (with the full path written out), which posts the event to `http://127.0.0.1:7317/hooks/copilot/<path>`, gives up after a second, prints nothing and always succeeds. Copilot is told to give each five seconds.

| Event | Path | What it is for |
| --- | --- | --- |
| `SessionStart` | `session-start` | The session appears, idle, with its project |
| `SessionEnd` | `session-end` | The session is taken off the panel |
| `UserPromptSubmit`, `Stop` | `turn` | Working when a prompt is sent, idle when the turn ends |
| `PostToolUse`, `PostToolUseFailure` | `tool-done` | The tool that has just finished, whether it ran or failed |
| `SubagentStop` | `helper-done` | A helper has finished |
| `notification` | `notification` | Limited to `permission_prompt` and `elicitation_dialog`: the session is waiting for you |

Copilot sends an event in one of two shapes, chosen by how the event's name is written in the file. The names with capitals give the shape Claude Code uses, which the app already reads. `notification` has the one name and the one shape.

### What a Copilot card shows

A Copilot session shows from its start, with its project, whether it is running or idle, and the last tool it finished. When Copilot asks permission to run something the card turns to the accent colour and reads "Needs approval"; when it asks you a question it reads "Needs input". It goes back to running at the next tool that finishes or the next prompt, and to idle when the turn ends.

What it does not do yet:

- **Approve and Deny only if you switch it on, and only for risky commands.** As connected, a request is answered in Copilot itself and the card only says that one is waiting. Copilot has a hook that can answer, but it is asked about every request before Copilot's own rules and saved approvals, including the ones Copilot would have allowed by itself. Tick **Ask on the Panel Before Risky Commands** under **GitHub Copilot** in the menu and that hook is registered too: the bus answers at once, leaving the request to Copilot, unless the command looks destructive (`rm`, `sudo`, `git push`, `git reset --hard`, `--force`, a deploy or a publish, `terraform apply`, `kubectl delete`, `find … -delete`, piping a download into a shell, and the like), and those wait up to five minutes for Approve or Deny on the panel. With no answer Copilot asks in its own way. The list is built in, and you can add words and phrases of your own to it: **Edit Your Risky Commands…** under **GitHub Copilot** opens `risky-commands.txt`, one to a line, and a command with any of them in it is asked about too. It still cannot catch everything: a file edit, or a command that overwrites a file with `>`, is not held. It is a convenience, so keep Copilot's own permission settings as the real guard. What that hook is sent is not laid out in Copilot's reference, so this part is the least certain of the connection until it has been tried against a real install. No hook is ever registered for the event that runs before each tool, where a command that fails refuses the tool.
- **A tool shows once it has finished, not while it runs**, for the same reason. While a session is working its card reads "Working…".
- **No model and no context figure.** No hook carries either.
- **No helpers line.** A helper finishing is heard; a helper starting is not followed.
- **A request answered while another tool is running** can show as running a moment early: with tools called together, one finishing is taken to mean the prompt was answered.
- **A turn that is interrupted may go on reading as running.** Copilot's reference lists an event for a turn that ends and none for one that is stopped part-way; if nothing is sent, the card stays as it was until the next prompt or the session's end.
- The Git widget does not follow Copilot sessions, and **Terminal** brings a terminal app forward without selecting a tab.

A Copilot session sends nothing between events, so it is kept on the panel through its silences until it says it has ended, or for a day without a word.

Things to know about Copilot's side:

- Copilot gives each hook a time limit and reads what it prints, so it is taken to wait for each one: with the app running every event costs it the few milliseconds the post takes, and with the app not running the post is refused at once.
- With `COPILOT_HOME` set, Copilot keeps its files there and not in `~/.copilot`. The app follows the variable only if it is set for the app too, which a variable exported in a shell is not when the app is opened from the Finder. From a terminal the commands below see it.
- In a sandboxed Copilot session hooks run inside the sandbox, which may not let the script be read from Wingmirror's folder or reach the app. Nothing is known to go wrong beyond the session not appearing and Copilot noting once that a hook failed.
- `disableAllHooks` in Copilot's settings stops these as it stops any others.

### Updating the GitHub Copilot connection

| Line | What to do |
| --- | --- |
| GitHub Copilot: Connected | Nothing. |
| GitHub Copilot: Connection Out of Date | **Update GitHub Copilot Connection…**. The file is not what this version writes: it was left by another version or edited by hand. It is written again, and a copy of the file as it was is kept in Wingmirror's `hooks` folder. |
| GitHub Copilot: Not Connected | **Connect GitHub Copilot…** |

The app does not ask about this when it opens; the menu line is where it shows. The script the hooks run is brought up to date by itself.

### Disconnecting GitHub Copilot

Choose **Disconnect GitHub Copilot** to remove `wingmirror.json`. Wingmirror removes the `hooks` folder too if it created the folder and it is empty. You can also disconnect from Terminal.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks uninstall copilot
```

With the app not running, Copilot behaves as if nothing were installed.

## Connecting Cursor

This is a first version: it shows Cursor's sessions and what they are doing, and answers for them only as far as described below. It is written from Cursor's hooks reference and from reading the code of the Cursor that was installed on the Mac it was written on. No Cursor session has been run with it; see [Status and known limits](#status-and-known-limits).

The Cursor lines are in the setup window and the menu only if the folder `~/.cursor` exists. The connection is for the agent in the Cursor editor. Cursor's command line tool reads the same file, so its sessions can appear too, with less on the card (see below). Cursor's cloud agents do not read the file in your home folder and never appear.

### What is written

Press **Connect** in the setup window, or choose **Connect Cursor…** in the menu and confirm. Wingmirror's entries are added to `~/.cursor/hooks.json`, beside whatever is there. That file is shared: you and other tools write hooks in it, so only entries whose command names Wingmirror's script are ever added, replaced or removed, and they go after anyone else's. If there is no file one is made; `"version": 1` is added if the file has none, because Cursor does not load a file without it.

To connect from Terminal instead, use the installed app.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks install cursor
```

Before every change a copy of the file is kept in Wingmirror's `hooks` folder, never in Cursor's. While connected the file is rewritten with its keys sorted, so its layout changes; nothing in it is lost. A file that is not valid JSON, or whose `hooks` is not laid out as Cursor reads it, is refused and left alone.

There is one entry for each of seven events. Each runs `/bin/sh '~/Library/Application Support/Wingmirror/hooks/cursor-hook.sh' <path>` (with the full path written out), which posts the event to `http://127.0.0.1:7317/hooks/cursor/<path>`, gives up after a second, prints nothing and always ends with status 0. Cursor is told to give each five seconds.

| Event | Path | What it is for |
| --- | --- | --- |
| `sessionStart` | `session-start` | The session appears, idle, with its project and model |
| `sessionEnd` | `session-end` | The session is taken off the panel |
| `beforeSubmitPrompt` | `prompt` | Working when a prompt is sent |
| `stop` | `stop` | Idle when the turn ends, however it ended |
| `preToolUse` | `tool-start` | The tool that is about to run, as the line that says what the session is doing |
| `postToolUse`, `postToolUseFailure` | `tool-done` | The tool that has just finished, whether it ran, failed or was refused |

Cursor reads what a hook prints as its answer. Printing nothing is no answer, and Cursor goes on as if the hook were not there: that holds for `beforeSubmitPrompt`, which could stop a prompt, and for `preToolUse`, which could refuse a tool. Only output that is not the JSON Cursor expects, or an exit status of 2, refuses anything, and the script produces neither; if the script itself has gone, the shell ends with 127, which Cursor lets through. No entry sets `failClosed`.

Cursor refuses the whole file, everyone's hooks with it, if one event in it has a name it does not know. The seven names above, and the eighth below, are accepted by both the editor and the command line tool that were read.

### What a Cursor card shows

A Cursor session shows from the moment its conversation is made, with its project (the first folder of the workspace), its model, whether it is running or idle, the tool it is running now and the last few it finished. A tool that Cursor marks as called by a subagent is shown on the helpers line, not as the session's own.

What it does not do:

- **It does not say when Cursor is waiting for you.** Cursor has no event for its own approval prompt, so a card reads as running, with the command in hand, while Cursor waits at the keyboard. The card moves on when the tool finishes or is refused.
- **Approve and Deny only if you switch it on, only for risky shell commands, and Approve does not run anything.** Tick **Ask on the Panel Before Risky Commands** under **Cursor** in the menu and an eighth entry is written, for `beforeShellExecution`, with a time limit of five minutes. Cursor runs that hook before every shell command and before its own rules; there is no event only for the commands it would have asked about. The bus answers at once with nothing, which leaves the command to Cursor, unless it looks destructive (the same list as for GitHub Copilot: `rm`, `sudo`, `git push`, `git reset --hard`, `--force`, a deploy or a publish, and the like, and your own words and phrases from **Edit Your Risky Commands…**, which is under **Cursor** in the menu too). Those wait up to five minutes for a tap. **Deny** refuses the command, and Cursor tells the session it was denied on the panel. **Approve** answers `allow`, which the Cursor that was read treats exactly as no answer: the command then goes to Cursor's own allowlist and run mode, which run it or ask again at the keyboard. So the card is badged **Advisory approval**: on the panel you can stop a risky command, not wave one through. With no answer, or with the app not running, nothing is printed and Cursor decides alone. Only shell commands are covered: not file edits, not file reads, not MCP tools. Keep Cursor's own settings as the real guard.
- **No context figure.** No hook that is used carries one.
- **A session from the command line tool may show less.** The one that was read (January 2026) sends the tool events and none for a session starting, a prompt, a turn ending or a session ending. Its card appears at the first tool, reads as running, and goes after ten minutes without a tool. A later one may send the rest.
- **Every open conversation may have a card.** Cursor says a session starts when a conversation is made and ends when it is closed; whether a chat left open in a tab for days stays on the panel that long has not been seen. A session is kept through its silences until it says it has ended, or for a day without a word.
- The Git widget does not follow Cursor sessions, and **Terminal** on a card brings a terminal app forward, which is not where an editor session lives.

Things to know about Cursor's side:

- Cursor watches the file and reloads it when it changes; its reference says to restart Cursor if hooks do not load. Its reference asks for a trusted workspace only for a project's own hooks file, not for the one in the home folder. The **Hooks** tab in **Customize** and the Hooks output channel show what is loaded and what ran.
- Cursor waits for each hook: with the app running every event costs it the few milliseconds the post takes, and with the app not running the post is refused at once.
- What Cursor sends with each event includes the email address of the signed-in user and, after a tool, the tool's output. The bus reads neither. A capture folder set with `WINGMIRROR_CAPTURE_DIR` would hold both.
- Cursor also loads Claude Code's hooks from `~/.claude/settings.json`, unless that is switched off under Third-Party Imports in its settings. Wingmirror's Claude Code hooks are HTTP hooks, and Cursor takes only command and prompt hooks from that file, so they do not run from Cursor and a Cursor session does not also appear as a Claude Code one. That was read in the code of the editor and the command line tool, not watched.

### Updating the Cursor connection

| Line | What to do |
| --- | --- |
| Cursor: Connected | Nothing. |
| Cursor: Connection Out of Date | **Update Cursor Connection…**. Wingmirror's entries are not what this version writes: one is missing, they were left by another version, or the risky-commands entry does not match the menu. They are replaced; everything else in the file stays. |
| Cursor: Not Connected | **Connect Cursor…** |

The app does not ask about this when it opens; the menu line is where it shows. The script the hooks run is brought up to date by itself.

### Disconnecting Cursor

Choose **Disconnect Cursor**. Wingmirror removes its hooks and any empty event lists it added. If the file has no other changes, Wingmirror restores the original bytes or removes the file it created. You can also disconnect from Terminal.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks uninstall cursor
```

With the app not running, Cursor behaves as if nothing were installed.

## Other agents

**v1.1 preview.** See [Grok Build](grok-build.md) for local terminal sessions. Open [Assistant updates](assistant-progress.md) for a sample message, the optional Dot skill and app shortcuts. Preview features keep all approvals in the original client.

[docs/integrations.md](integrations.md) includes experimental examples for Gemini CLI and OpenCode.

Anything that can make an HTTP request can put a session on the panel, ask for a decision, post a note or ask a question. None of this needs setting up in the app. The four addresses:

| Request | Body | Answer |
| --- | --- | --- |
| `POST /hooks/agent/<name>` | `session_id` (required), and any of `state`, `cwd`, `model`, `context_pct`, `activity` (what it is doing this moment, up to 120 characters, shown on the card while it is running; an empty string clears it), `reports_end` (`true` if the agent will say when the session ends, so its silences are not taken for its going). A field left out keeps its last value. `"ended": true` removes the session. | `204`, or `400` with the reason |
| `POST /hooks/agent/<name>/permission` | `session_id` (required), `tool`, `summary` (the text to show and to read before approving), `cwd`, `hold_seconds` | Held open until someone taps: `200 {"behavior":"allow"}` or `{"behavior":"deny"}`. `200` with an empty body if nobody decided in time. |
| `POST /hooks/agent/<name>/card` | `title` (required, up to 80 characters), and any of `text` (up to 400), `progress` (0 to 100), `id` (to change a card posted before: letters, digits, dots, hyphens and underscores, up to 64), `ttl_seconds` (5 to 86400; 900 if left out), `session_id`. `{"id": "...", "remove": true}` takes a card away. | `200 {"id": "..."}`; `400` or `429` with `{"error": "..."}` |
| `POST /hooks/agent/<name>/ask` | `question` (required, up to 300 characters), `choices` (two to four different answers, each up to 40 characters), and any of `hold_seconds` (590 at most; 300 if left out), `session_id`, `cwd` | Held open until an answer is tapped: `200 {"choice": "<the answer>", "index": <its place, from 0>}`, or `200` with an empty body if nobody answered; `409` if that session already has a question open |

`<name>` is the agent's name as the card shows it: lower-case letters, digits and hyphens, up to 32 characters. `state` is `running`, `waiting_permission`, `needs_input`, `idle` or `completed`. The project name on the card is the last part of `cwd`.

Choose a stable `session_id` within each agent and keep sending that original value. Different agents may reuse a local ID. The panel gives each session an opaque ID. A widget should pass that returned ID unchanged to panel actions.

### Sessions and permission requests

Report a session:

```
curl -s -H 'Content-Type: application/json' \
  -d '{"session_id":"abc","cwd":"'"$PWD"'","model":"my-model","state":"running"}' \
  http://127.0.0.1:7317/hooks/agent/my-agent
```

A card for "my-agent" appears on the Agents widget. A running or idle session that sends nothing for two minutes is dimmed and its card reads "Quiet" with how long it has been, and after ten it is taken off the panel, so report at least that often. A session that is waiting for you is kept however quiet it is.

Ask and wait:

```
curl -s -H 'Content-Type: application/json' \
  -d '{"session_id":"abc","tool":"Bash","summary":"rm -rf build/","hold_seconds":120}' \
  http://127.0.0.1:7317/hooks/agent/my-agent/permission
```

The card turns to the accent colour with Approve and Deny, and the `curl` returns when one is tapped. Its badge reads **Advisory approval**: nothing but the agent's own good behaviour makes it wait for the answer or obey it, unlike a request that comes through Claude Code's or Codex's hooks, so keep the agent's own permission settings as the real guard. The request is held for `hold_seconds`, 590 at most and by default. An empty answer is not a refusal: it means nobody decided, and the agent should fall back to asking its own way. The session's card goes on reading "Needs approval" until the agent reports another state. A `summary` over 20,000 characters is cut, and can then be denied from the panel but not approved.

### Cards and questions

Neither needs a session to have been reported first.

```
curl -s -H 'Content-Type: application/json' \
  -d '{"id":"deploy","title":"Deploying storefront","text":"Uploading assets.","progress":40}' \
  http://127.0.0.1:7317/hooks/agent/deployer/card

curl -s -H 'Content-Type: application/json' \
  -d '{"question":"Which environment first?","choices":["Staging","Production","Stop here"],"hold_seconds":120}' \
  http://127.0.0.1:7317/hooks/agent/deployer/ask
```

Cards show in the Messages widget, which you add to a page from the layout editor; without it on a page they are not shown anywhere. Each can be dismissed with a tap, and leaves by itself when its time is up. A question shows on the Agents widget as a card of its own; see [Questions from agents](#questions-from-agents). An agent sends words and a number and nothing more: it cannot say what a button does, and an answer goes only to the request that asked. One agent may post 60 cards a minute and keeps 20 at most.

### For agents that call tools (MCP)

The app is also a Model Context Protocol server, so an agent that can call tools gets cards and questions without any scripting. To set it up for Claude Code:

1. Choose **Copy MCP Setup Command**, under **Claude Code** in the menu. The line is shown only when Wingmirror is running as an app, since the command names the app's own program.
2. A message says "Setup command copied". Paste the command into a terminal.

For the default source build, the equivalent command in Terminal is shown below.

```
claude mcp add --scope user wingmirror -- "$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" mcp
```

If you installed elsewhere, use the command copied from the menu. It includes the full path to the running app.

Any other MCP client can be pointed at the same program with the one argument `mcp`. To undo it, remove the `wingmirror` server from the client, in the way that client provides.

The three tools:

| Tool | Arguments | What it does |
| --- | --- | --- |
| `show_card` | `title` (required), `text`, `progress` (0 to 100), `id` (to change a card shown before), `minutes` (1 to 1440; 15 if left out) | Puts a note on the panel or changes one, and returns its id |
| `remove_card` | `id` (required) | Takes a note away before its time is up |
| `ask_owner` | `question` and `choices` (both required; two to four answers), `wait_seconds` (1 to 590; 300 if left out) | Asks a question on the panel and waits for a tap. With no tap in time the result says there was no answer, which is not a refusal. |

The server speaks the 2025-11-25 revision of the protocol (and answers a client that asks for 2025-06-18 or 2024-11-05) over standard input and output, and each tool call is one request to the app on this Mac. On the panel the agent is named after the client, as the client gives its name, or `mcp` if it gives none; set `WINGMIRROR_AGENT` in the server's environment to choose the name yourself. `ask_owner` is for decisions worth interrupting you for; it is not a way round permission prompts, which already come to the panel, and an answer to it permits nothing.

This has not yet been tried with a real client.

## Arranging the panel

### Agents and Shopify side by side

![A sample Shopify store's sales on the left and three coding sessions on the right, one waiting for permission to run a command.](images/shopify-agents.png)

The default **Agents** page fills the panel with one widget. To split that page in half and keep **Usage** as a separate page, start with the default layout.

1. [Connect a store](#connecting-a-store) in the Mac menu. Return to the **Agents** page on the panel and choose **Edit**.
2. Select the **Agents** tile and set **Columns** to **3**. Drag the bottom-right corner to the left until the tile reads **12 × 8**. Use the corner for this size.
3. For Shopify on the left, drag the smaller Agents tile across to the right edge. Leave it where it is for Shopify on the right.
4. Choose **Widgets**, then **Shopify**. Select **12 × 8**, check the dashed outline in the empty half and choose **Add Shopify**.
5. Choose **Done** to save. The store figures load once the widget is on a saved page.

If the editor offers **Add to a new page**, check that the free half is 12 columns wide and 8 rows tall before adding the widget.

### The settings area

Tap the four-squares button, marked **Edit**, at the end of the bar. It opens on **Layout**, for the page on show. There are five sections, listed down the left of every screen: **Layout**, **Widgets**, **Look**, **Display** and **Pages**. The bar is in the same place in all five, where the panel's own bar is, and three buttons are at the same spot on the glass in every one of them:

- **Undo** takes back the last change: a move, a resize, a widget or page added or removed, a rename, a setting, a choice of look. Tap it again for the one before, up to thirty. It reaches back no further than the moment the settings area was opened. Beside it are a few words saying what the last change was, or what was just taken back.
- **Cancel** puts everything back, the look included. If anything has been changed it asks **Discard?** and wants a second tap; a tap anywhere else, or a few seconds, withdraws the question.
- **Done** saves. Nothing of the layout is saved until then. If it cannot be saved the reason is shown, and every change is still there to try again.

Whenever a tap changes what is under the finger (another section, a panel sliding in, cards changing places) taps are ignored for a moment, so a second touch meant for the button that was there cannot land on whatever took its place. Every control is at least 64 px each way at every text size; the lettering follows the text size and the controls keep their places.

**Layout.** The board takes all the width beside the sections: the page drawn at about nine tenths of its size (2328 of its 2560 px), its widgets covered by tiles, each with the widget's name and its size in cells, on a grid of 24 columns by 8 rows. A cell is 89 by 62 px on the glass. The bar has a tab for each page, then one set a little apart for the ambient page, and the three buttons; the few words are beside it, under the board's far end.

- **Drag** a tile to move it. It follows in whole cells. Where it cannot be dropped it turns to the accent colour and the bar says **No room here**; let go there and it goes back, and the bar says so.
- **Pull the corner** of the chosen tile to resize it to any size the widget can take. Where it cannot go the tile turns to the accent colour, the bar says whether there is no room or the widget does not take that size, and the tile stays as it was.
- **Tap** a tile and its panel slides in over the board: the widget's name and what it is, **Remove**, its own settings, and its **Size**. The panel is 720 px wide and comes in from the right. If the tile reaches under where the panel would be, it comes in from the left, beside the sections and never over them, so the tile's corner is never covered. It slides away when a drag or a resize starts, when the board between the tiles is tapped, and when the tile is tapped a second time.
- **In the panel**, a setting with a few choices is a dark track with the one in force filled light; one that is on or off is a switch, in the accent colour when on. A text setting is a field that brings the keyboard into the panel when tapped; a colour is a row of swatches to tap and a slider for any other hue. Each change is one step for **Undo**. A widget with more settings than fit turns them over with **More**.
- **Size** offers the sizes the widget was designed at. One there is no room for is greyed.
- **Remove** takes the widget off the page. **Undo** brings it back.

A change of text size can leave a widget smaller than it needs. It is grown where there is room and marked "too small" where there is not.

**Ambient**, after the pages on the bar, is the ambient page on the same board, worked the same way: tiles to drag and resize, a panel for each, **Widgets** to add to it, and **Undo**, **Cancel** and **Done** as for everything else. It is not one of the numbered pages: it has no tab on the panel's bar, no bar of its own and no look of its own, and it is not in **Look** or **Pages**.

- It starts with one widget, **Ambient**, as large as the page, so nothing else has room until that is made smaller (tap it and choose a size, or pull its corner) or removed. The list of widgets says so.
- What is behind the widgets is the page's own backdrop, chosen under **Display**. It is drawn across the whole panel whatever is placed and stays if every widget is taken off.
- The grid is the one every page has, set in the middle of the panel's height, since there is no bar here. A widget that covers all of it is drawn to the panel's edges.
- Widgets here are for looking at. A touch anywhere sends the page away, as it always did, so none of them can be pressed, and none is allowed any action while it is on this page, whatever it can do elsewhere: an Approvals widget placed here shows nothing that can be answered, and a request arriving sends the page away in any case.
- What is placed here stays put for as long as the page is up, which can be hours. Only the Ambient widget's clock wanders. Keep bright, unchanging things small, or have the panel blank or sleep when you are away.
- A layout that has never arranged the page shows it exactly as before, and its ambient choices are where they always were.

![The settings area on Ambient: the Ambient widget made smaller, with a clock, the System widget and the quota beside it](images/editor-ambient.png)

**Widgets.** The board stays as it is under Layout and the list of what can be added slides in over one end of it, whichever has less empty room. Each widget has a line saying what it is, or a note that it is **on this page**, in which case tapping it adds another. Tap one and a dashed outline on the board shows where it will go; drag the outline to put it elsewhere. Under the list are up to three of the sizes there is room for, and **Add**, which puts it on the page and opens its panel. On a page with no room for a widget its line reads **Goes on a new page**, and **Add to a new page** makes the page, puts the widget on it and shows it, as one step for **Undo**. With six pages already, which is the most, the line reads **No room on this page** and the widget cannot be picked. Tapping the board closes the list.

**The keyboard.** The panel has no keyboard of its own, so the settings area shows one in the panel of controls, for a page's name and for a widget's text setting: letters, Space, a key that deletes the last character, and **123** for the digits and a few marks. The shift key holds for one character; an empty field starts with it on. What is typed appears above the keys with a count of the characters used, and a button to clear it. With the panel in a window on the Mac, the Mac's keyboard types into it too.

### The built-in widgets

Sizes are in the editor's cells, columns by rows. "Least" is the smallest a widget can be pulled to at the large type size; a finer type size lets it go proportionally smaller.

| Widget | What it shows | Sizes | Least | Settings (default) |
| --- | --- | --- | --- | --- |
| Agents | The session cards, with approvals and questions on them | 16 × 8, 24 × 8 | 12 × 6 | Columns: 3, 4, 5, 6 or 8 (6). Fill the width when few (on). Empty space: Off, Drift, Flow or Stars (Stars). Show which agent (on). Agent mark colour: Own, Accent or Plain (Own). Keep cards in place (on). Playful words while thinking (off). Approve edits from the card (on). Show idle sessions (on). |
| Approvals | The requests waiting, oldest first, with Approve and Deny, for a page without the Agents widget. Each says which agent is asking, and "Advisory" where the agent may not be bound by the answer. A command shown whole, or an edit on its file name, can be approved. It has no reader: for anything longer, Approve's place is taken by **Terminal**, which brings that session's terminal to the front. Questions are not shown here. | 8 × 4, 8 × 8, 12 × 4, 12 × 8 | 8 × 4 | None |
| Messages | The cards agents have posted, newest first. A tap on one opens it across the widget to read in full, with **Back** and **Dismiss**; the cross at its end dismisses it from the list. With more than one, the top line has **Clear all**, and a button that turns to the next page when they do not all fit. Whatever is dismissed can be brought back with **Undo** for five seconds. | 6 × 4, 8 × 4, 8 × 8, 12 × 4, 12 × 8, 24 × 4 | 4 × 3 | Show who sent it (on) |
| Action Grid | Buttons that run your own shortcuts, scripts and links | 4 × 4, 8 × 4, 12 × 4, 8 × 8, 12 × 8, 24 × 4, 24 × 8 | 2 × 2 | Columns: auto or 2 to 8 (auto). Show labels (on). |
| System | The Mac's processor and memory use, with the last two minutes as lines, free disk space, the battery, load and uptime | 6 × 4, 8 × 4, 6 × 8, 8 × 8 | 4 × 3 | Show the last two minutes (on). Show disk space (on). Show the battery (on). |
| Git | For each repository a Claude Code session is working in: the branch, how far ahead and behind it is, what is staged, changed and new, the last commit and, if switched on, the branch's pull request with its checks | 8 × 4, 12 × 4, 8 × 8, 12 × 8, 24 × 4 | 6 × 3 | Hide clean repositories (off) |
| Quota | Claude Code's five-hour and weekly quota as rings | 6 × 8, 8 × 8, 8 × 4, 12 × 4 | 6 × 4 | None |
| Tokens | Today's input, output and cache-read totals | 6 × 8, 8 × 8, 6 × 4, 8 × 4 | 4 × 4 | None |
| Activity | The day's timeline, one bar per session | 10 × 8, 12 × 8, 16 × 8, 24 × 8, 12 × 4, 16 × 4 | 8 × 4 | None |
| Shopify | A connected store's total sales for today, the last seven days or the last thirty, chosen on the widget itself, with the change against the span before; a line of sales against the period before; the top three products; and orders, sessions, conversion and the average order, each with a small line. See [Shopify](#shopify). | 24 × 8, 12 × 8, 16 × 8, 8 × 8, 6 × 8, 24 × 4, 12 × 4, 8 × 4, 4 × 4 | 4 × 4 | Draw the period before (on). Orders (on). Sessions (on). Conversion (on). Average order (on). A small line under each figure (on). Top products (on). |
| Figures | Your own figures for today or the last seven days: what you answered on the panel, what was answered in the terminal or ran out unanswered, the sessions heard from, how long an answer typically took, an estimate of the time the panel saved, and a bar for each of the last fourteen days | 6 × 4, 8 × 4, 12 × 4, 6 × 8, 8 × 8 | 4 × 4 | Period: Today or 7 days (Today). Answered on the panel (on). Answered in the terminal (on). Sessions (on). Time saved, an estimate (on). Typical time to answer (on). Show the last 14 days (on). |
| Clock | The time and date | 4 × 4, 6 × 4, 8 × 4, 8 × 8 | 3 × 1 | Show seconds (off) |
| Panel | The brightness, with buttons for dimmer, brighter and Blank | 4 × 4, 6 × 4, 8 × 4, 4 × 8, 6 × 8 | 4 × 4 | Brightness step: 5, 10 or 20 (10) |

Two more are built in. The bar itself is in no list. **Ambient**, the clock, the line and the figures of the ambient page, is in the **Widgets** list for that page alone; its choices are set under **Display**, and at Large it is 24 × 8, 16 × 8 or 12 × 8 and no smaller than 10 × 8.

**The Figures widget** counts from the app's own tally of the last fourteen days, which is kept on this Mac and holds counts, times and the ids of the sessions counted, never a command or a project's name. Each figure can be switched off, and a smaller widget shows fewer of them, the first in the list kept longest. Time saved is an estimate and says so, on the widget and under its switch in the settings area: what an answer typically took in the terminal, less what one typically took on the panel, times the answers given on the panel. It is not a measurement. The terminal's time runs until the app learned of the answer: for Claude Code that is the moment you answered, or, if it is only heard of when the command finishes, the finish less the time the command ran; for Codex and any other agent it can run until the command has finished or the turn has ended, so a long build approved at the keyboard counts as a slow answer and the figure errs high. It is shown only once five requests have been answered in the terminal in the period, and only when the panel was the quicker; until then the widget says what is missing. Over seven days a typical time is the average of each day's median, weighted by that day's answers. Setup's test question is in none of it.

![The Figures widget beside four sessions: eleven requests answered on the panel today, six in the terminal, and an estimate of the time saved](images/figures.png)

The figures in that picture are made up, like the sessions beside them.

**The Agents widget's settings**, in its panel under **Layout**:

- **Columns.** How many cards across. With more sessions than columns the cards go to two shorter rows.
- **Fill the width when few.** With fewer sessions than columns, the cards share the whole width, never fewer than three across. With the cards kept in place the width runs as far as the last card, so a gap a session left is still a gap.
- **Empty space.** What is shown where the widget has no card: the spare columns beside a few cards, the end of a second row, or the whole widget when no session is open. **Drift**, **Flow** and **Stars** are the slow pictures of the ambient page, drawn quietly; **Off** leaves the space bare. On a page with the Dusk or Glow background, or a theme's own, the lights are drawn over the page's background with no black of their own. On the ambient page the space is always bare where the widgets lie flat, since that page has its picture behind everything. Under Guildhall, Drift is embers from a hearth, and with cards each empty place is a frame the picture is seen through. A card that turns up eases in as the picture gives way under it, and the picture comes back where a session ends. It dims and holds still while any session needs you, is not drawn at all while cards fill the widget or a request or a session is open across it, and is one still frame with **Effects** off in Look or with the Mac set to reduce motion.
- **Tap a card to open the session.** A card that is not asking for anything opens across the widget when tapped, with where the session is working, what it last did, and the card's figures with more room: context use as a figure and as a line over time, lines changed and cost. **Back** is at the bottom right, where it is on an opened request, and **End session** is alone at the top. A session in the list of the rest opens the same way from its line. There are three things to do with an opened session:
  - **Terminal** brings its terminal to the front.
  - **Hide card** takes the card off the panel. It comes back when the session next does something: takes a prompt, finishes, or asks for something. Use it for a session that is sitting idle and in the way. For six seconds after hiding, a button under the cards names the card and offers **Undo**. While any cards are hidden the bar says how many ("2 hidden") beside its count, and a touch there brings them all back.
  - **End session** (Claude Code only) stops the session's own process on the Mac, as closing its terminal would. It takes three taps, the second and third each asking again, and says so if the session is still working. If the process cannot be found for certain, nothing is stopped and the panel says to end it in its terminal. A session the Claude desktop app runs is never looked for, and the panel says to end or archive it there. The process is the one in the session's own terminal tab, or failing that the only one in its folder, and it must have been running before the panel first heard from the session: a card can outlast a session that crashed, and a newer session started in the same place is never stopped in its stead. For a card like that, use **Hide card**.

  ![A session opened across the widget: where it is working, what it last did, its context over time, and End session, Terminal, Hide card and Back](images/session.png)

  While any request is waiting, a tap on a calm card opens nothing and the card says "Answer the open request first" for a moment. A session with a request open has to be answered first, and the opened session closes by itself if any session starts needing you, so a request is never hidden behind it.
- **Show which agent.** On by default: each card carries a two-letter mark ahead of the agent's name, CC for Claude Code, CX for Codex, CP for GitHub Copilot, CU for Cursor, and the first two letters of any other agent's name. **Agent mark colour** chooses how it is coloured: each agent's own colour, the panel's accent, or plain grey. A picture of your own can take the place of an agent's letters: see [Your own agent icons](#your-own-agent-icons).
- **Keep cards in place.** On by default: every card has a cell of its own, a column and a row, and stays in it whatever its session or any other is doing. Switched off, the cards order themselves and a session that needs you moves to the front, two rows tall when there are two rows.
  - **A request changes no place.** A session that needs you turns to the accent colour in its own cell, at the size the cell is. In one row that is the full-height card. In two rows it is a shorter one: what is asked and which tool, the project, as many whole lines of the command or question as fit, and one row of buttons, Approve and Deny (or the answers to a question) and Terminal where there is room, none under 64 px on the glass. A command too long to show whole offers **Read all** in place of Approve, as on any card. Where the buttons do not fit (an edit in eight columns at the large text size, a question with long answers) the card has one button, **Answer**, which opens the request across the widget with everything at full size. A tap on such a card anywhere but a button opens it the same way, which is also where Terminal is when the card had no room for it.
  - **A place left empty stays empty** until a session with no card takes it: a card that ends, goes quiet or is hidden leaves a gap, and no card slides along to fill it. A project that comes back takes its own place again if that is free, otherwise the first free one. Two sessions of one agent in one project are two cards with a place each.
  - **The grid changes only when it must**, once, and never because of a request: a second row when there are more sessions than columns, another column while few cards share the width, your own change of the Columns setting or of the widget's size (the cards then keep their order along the rows). Rows and columns no longer needed go only once nothing has needed you for eight seconds; a card from the row that goes takes the free place nearest its column, and the top row stays as it is. Approve is deaf for a moment after any such change.
  - **More sessions than places:** the last cell lists the rest, and the card that was in it joins the list. A listed session that needs you is answered from its line there, which opens the request across the widget; it takes no card's place. When a place comes free a listed session is given it, one that needs you first.
  - **Arranging them yourself:** press and hold a card for about half a second, then drag it onto another card's place, and the two change places, or onto an empty place. A press that starts on a button is still a press on that button, and letting go at the end of a move never counts as a tap, so moving a card cannot approve anything.
  - The places are kept with the layout, by agent and project name, so the cards are where you left them after a restart; they are left out of an exported layout.
- **Playful words while thinking.** A turn of phrase in place of "Thinking…".
- **Approve edits from the card.** On by default: a file edit or a new file can be approved on its file name and the size of the change. Switch it off to make every change be opened and read first.
- **Show idle sessions.** Switch it off to hide sessions waiting for a prompt.

### Look, Display and Pages

These three sections are three columns: the sections on the left, as everywhere, the thing being changed in the middle, and its controls on the right.

![The Look section: the page as it will look, drawn small, beside the choices](images/look-sheet.png)

**Look.** The middle column is the page itself, drawn at three fifths of its size with the bar under it or over it: the real widgets, wearing the look as it is being chosen, so a text size, a theme, an accent, a widget style or a background is seen as it will be. It cannot be pressed. The buttons above it choose which page is shown.

| Row | Choices |
| --- | --- |
| Theme | Classic, Midnight or Guildhall. A theme is taken whole: choosing one gives its own accent, background, widget style and lettering. Each of the rows below can then be changed again. The theme belongs to the whole panel. |
| Text size | Large, Standard, Fine. A finer setting gives every widget more room; buttons never go under a size a finger can find. |
| Accent | The theme's own, six colours (amber, cyan, green, violet, rose, white), or your own |
| Own colour | A slider for the hue of your own accent. Moving it chooses it. |
| Widget style | Flat, with rules between widgets, or on Cards |
| Background | The theme's own, Black, Graphite, Dusk, Glow |
| Logo | A small picture of your logo, or "None". **Choose on the Mac…** opens the file chooser on the Mac, and **Remove**, there when a logo is set, takes it away. See [Your logo](#your-logo). |
| "wingmirror" on the bar | A switch: the name spelt out on the bar, beside your logo if you have set one. Off, the bar shows your logo alone, or the mark: the first letter and its block |
| Guildhall wording | A switch, there only while the theme is Guildhall: the theme's own words for states and labels, or the plain ones. With it, **Back to defaults** reads **Defaults** and the switch beside it reads **Name on the bar**, to make room. |

Under the picture of the page is **Bar**: along the bottom or along the top. The settings area's own bar moves with it. Beside it is **Effects**, a button that says how the effects stand (the way in force, or "Off") and puts their controls in the right-hand column in place of the look's; **Back to Look** brings those back. The effects belong to the whole panel.

**Effects.** With the switch on, which it is out of the box, answering a request is marked by a short effect, and so is a request arriving. Each is decoration only. Your answer goes to the agent the moment you tap, exactly as with the switch off; the effect is drawn afterwards, and only once the answer has been taken, so a tap on a request that has gone in the meantime shows none. Nothing in an effect can be touched or is in the way of a touch: another card can be answered straight through one. The longest is over in nine tenths of a second on the card and seven tenths across the panel, and nothing runs between them. None play over the lock, the ambient page or the settings area, and none play at all while the Mac's **Reduce motion** setting is on.

| When | Classic and Midnight | Guildhall |
| --- | --- | --- |
| A request is approved | The button fills and shows a tick; a soft ring in the accent spreads from the card | A sheen crosses the button, a gold seal reading "Granted" is pressed onto the card, and a gold wave with sparks goes out from the card across the whole panel |
| A request is denied | The button shows a cross; a soft grey ring | A red slash across the card with "Refused", and the rest of the panel darkens for a moment as a dark ring goes out |
| A question is answered | A tick on the answer chosen; a smaller ring | The answer chosen flares gold while the others go dark; a smaller wave |
| An agent starts to need you | In the way chosen: see below | The same |
| A session's turn ends | Nothing | A shimmer crosses its card under a small banner, "Quest complete" (or "Done" with the theme's wording off) |

A turn's end is marked only after at least fifteen seconds of work, no more than once a minute for a session, and never while a request is on show.

**When an agent needs you.** A session asking for approval, asking a question or waiting for a reply in its terminal is said once, the moment it starts: not again when anything is redrawn, and not if it was already waiting when the panel opened. It is said whichever page is on show; if the session's card is not on that page, it points at the bar's count instead. There are five ways, each drawn in the theme's own manner, and **Theme's own** leaves the choice to the theme:

| Way | Classic | Midnight | Guildhall |
| --- | --- | --- | --- |
| Quiet | The card is outlined once and a ring in the accent draws in to it | The same, in blue | The same, in gold |
| Sweep | A bright upright line with a tail of the accent behind it crosses the panel and stops on the card, which lights as it arrives. **Classic's own.** | Two slanting bands of soft light, the second a little behind and a little violet | A slanting band of gold light. **Guildhall's own.** |
| Beacon | The edge of the whole panel lights twice, sharply, and the card with it | The edge swells and sinks twice, wide and soft | The edge glows gold and ember twice |
| Ping | Three thin rings go out from the card, one after another | Three sonar rings, each with a glow trailing inside it. **Midnight's own.** | Three gold rings |
| Banner | A strip rises over the bar's count for under three seconds: the project's name and "needs approval", "has a question" or "needs input" | The same on the cards' blue, with a round light | The same on a dark plate, in Guildhall's words while its wording is on |

The banner is drawn inside the bar and nowhere else, so it is never over a card, its command or its buttons; it starts where the count starts and is as wide as its words, over the page names if it must be, and whatever is under it can still be pressed. It shows the project's name and the kind of thing wanted, never the request. The sweep lasts under a second, the beacon and the ping about a second and a half.

Choosing a way plays it once on the picture of the page, and **Play it** plays it again. **Remind** says it again while a request is still unanswered, every 30 seconds, minute or two minutes, at half the strength; it is off out of the box. It stops with the last request, and says nothing while the panel is locked, blanked, in the settings area or showing the ambient page. **Effects** at the top switches every effect off, these included.

![The Guildhall theme on the agents page: six sessions in gold frames, two of them resting and one awaiting your word](images/look-guildhall.png)

**Guildhall** is the one theme that changes more than colours and lettering. It dresses the whole panel as the interface of a fantasy role-playing game, drawn entirely in the panel's own stylesheets:

- **Frames and surfaces.** Every card is dark leather with a grain, in a gold frame with a studded plate at each corner. On the agents page each session has a frame of its own. A card that needs you has a brighter frame with a red stone in each corner and a slow glow, and what it asks is on a gold banner. With **Flat** chosen the widgets lie on the page without frames, divided by gold rules; a card that needs you keeps its frame.
- **Buttons.** Bevelled, with a gold rim. **Approve** is gold with dark lettering, the others dark; a button being pressed sinks, and one that cannot be pressed is flat and dull.
- **Bars and dials.** A session's context is a blue bar with a tick every tenth and a bright cap where it has got to. The two quota rings are dials: a gold bezel, the arc cut into forty, blue until 90% and ember orange from there. Every figure and timer keeps the plain numeral face.
- **Agents.** An agent's two letters are on a small shield in its colour, and a session's state is a stone, green while it works. A picture of your own for an agent is shown as it is, without the shield.
- **The bar.** A strip trimmed in gold along both edges, the clock on a dark plate, the pages as tabs.
- **The ambient page.** **Drift** is drawn as embers rising from a hearth's glow; **Flow** and **Stars** are as they are. The time is in raised gold lettering, and the lines to work by are a set of its own, the sort of thing an old adventurer says to a young one.
- **The opening** sets the name in gold over a forge's glow, and **the settings area** wears the same leather, trim and buttons.

Its wording, while the switch is on:

| Plain | Guildhall |
| --- | --- |
| Running, Idle, Done | On a quest, Resting, Quest complete |
| Needs approval, Needs input | Awaits your word, Seeks counsel |
| Context | Focus |
| Thinking…, Working… | Channelling…, Adventuring… |
| Last active 14 min ago, Last active just now | At rest for 14 min, Newly at rest |
| Quiet 4m (a session that has stopped reporting) | No word for 4m |
| Approved, Denied, Answered (what you decided, among a card's tools) | Granted, Refused, Counselled |
| The playful thinking words | A list of its own: Scrying, Conjuring, Forging and so on |
| 2 need you · 4 agents (on the bar) | 2 await your word · 4 in the party |
| 3 agents running · 1 idle (on the bar) | 3 on a quest · 1 resting |
| needed you (Activity), Nothing waiting (Approvals), No messages, Agents open (ambient) | awaited your word, None await your word, No tidings, In the party |
| 4 approved · 2 denied · 1 answered, Nothing to count yet (Figures) | 4 granted · 2 refused · 1 counselled, No deeds to count yet |

Only states and labels are reworded. **Approve**, **Deny**, **Advisory**, tool names, commands, project and model names, percentages and times are never changed, and nor is anything that tells you where to answer a request. Where there is no room for the longer words, with many columns or many pages on the bar, the shorter or the plain ones are used. The frames and trim are always gold; a different accent chosen under Guildhall colours what the accent colours in any theme.

At the top are **Whole panel** and a button with the page's name followed by "only". With **Whole panel** chosen, the rows change every page that has no look of its own. With the page's button chosen, text size, accent, widget style and background change that page alone, and it keeps them from then on whatever the panel's are; **Same as panel** gives the page's own look up again. The theme, its wording, the bar's place and its name always belong to the whole panel. **Back to defaults** puts every row on this screen back.

Out of the box the look is Classic, Large, amber, Flat, Black, with the ambient page off, the bar along the bottom, its name shown, effects on, an agent needing you said the theme's own way and no reminder.

**Display.** The Edge's own controls, and what the panel does by itself. See [Panel control and rules](#panel-control-and-rules) for what each does.

- **Brightness** is a bar to press or drag, with a button at each end that moves it by a twentieth. When the dimming rule is on, a mark on the bar shows where it dims to.
- **Blank now**, **Show ambient now** and **Reset picture**.
- **Dim when calm, brighten when needed** and **Wake when an agent needs you** are switches: the same two rules as the menu's.

Brightness, Blank, Reset and the two rules take effect at once. They are not part of the layout, so **Undo** and **Cancel** leave them be. If the Edge is not answering they are greyed, and the screen says "Not available: the Edge is not answering". With no Edge attached the brightness bar, **Blank now**, **Reset picture** and the two switches are not shown, and the screen says that they need one; the ambient page and **Show ambient now** are there all the same.

The rest of the screen is the ambient page, with a picture of it as it is arranged and as it will be, and **Show ambient now** shows the same. What is on the page is arranged under **Layout**, on the **Ambient** entry after the pages. These choices are part of the layout and are saved with **Done**:

| Row | Choices |
| --- | --- |
| Ambient after | Never, 2 min, 5 min, 15 min: how long with no session at work and none needing you before the ambient page takes the panel |
| Backdrop | Drift, Flow, Stars |
| Clock | Large, Small, Off |
| Quotes under the clock | A short line to work by, changing every five minutes |
| Agent and quota figures | How many agents are open, and the five-hour and weekly quota |
| Ambient button on the bar | A button on the bar that shows the ambient page straight away |
| Keep the clock still | Off unless you switch it on. The clock, the date and the line under them stay in one place, under every backdrop; what is behind them still moves. |

Clock, the quotes, the figures and keeping still belong to the Ambient widget, and are in its own panel on the board as well: the same choices, not a second set. With that widget taken off the ambient page they are greyed here.

The clock moves by default for the panel's sake. It wanders a little way across the page, to a new place every minute, so that nothing bright sits on the same pixels for hours. A still clock on a panel left on all day can leave a mark, a faint shape of the digits that shows on other pages. If you keep it still, have the panel blank or sleep when you are away (see [Panel control and rules](#panel-control-and-rules)).

The ambient page goes at a touch, which is taken by the page and presses nothing underneath, or the moment a session starts work or needs you. One you asked for, with **Show ambient now** or the bar's button, stays while sessions work and goes only at a touch or when one needs you. It is a page, not a blank: the panel's backlight is as it was.

**Pages.** A card for each page, in the order of their tabs on the bar: a small plan of its widgets, its name, how many widgets it has, and whether it has a look of its own.

- The two arrows move the page left or right among the others.
- **Rename** chooses the page. Its name is then in the field on the right with the keyboard under it: type, or tap one of the suggested names, and **Use name**. A name is up to 24 characters; one left empty stays as it was. The page keeps its id whatever it is called.
- **Delete**, on the card of the page chosen, removes it, widgets and all, without asking; **Undo** brings it back. The last page cannot be deleted.
- **Add a page** adds an empty one, up to six.

### Your logo

The logo can be changed from two places: the **Logo** row under **Look** in the settings area on the panel, and **Panel** in the menu on the Mac. Either way the file is picked on the Mac, because the panel has no way to browse for one.

From the panel:

1. Open the settings area, tap **Look**, and on the **Logo** row tap **Choose on the Mac…**. The bar says "The file chooser is open on the Mac".
2. On the Mac, pick a PNG, JPEG, WebP or SVG of up to 4 MB, ideally wide and on a transparent background.
3. Within a few seconds the row shows the logo, and so do the bar and the ambient page. The switch under the row hides or shows "wingmirror" beside it; a logo usually carries a name of its own.

**Remove**, on the same row once a logo is set, takes it away at once. If the name was hidden it is switched back on, so the bar is not left with the mark alone. Choosing and removing happen straight away and are not part of the layout: **Undo** and **Cancel** leave the logo as it is. The switch for the name is part of the layout, and is saved with **Done**.

From the menu:

1. Choose **Choose Logo…**, under **Panel**, and pick the file.
2. The app asks **"Hide “wingmirror” beside your logo?"** with **Hide the Name** and **Keep It**. You can change your mind later under **Look**.

**Remove Logo** there asks first, then takes it away and shows the name again. The menu's two change the saved look and reload the panel, so use the row on the panel while the settings area is open with changes not yet saved.

The picture is copied into the app's folder as `logo.png` (or `.jpg`, `.jpeg`, `.svg`, `.webp`), so the original can be moved or deleted. A copy of the app run on a spare port keeps no logo unless it is told where (`WINGMIRROR_LOGO_DIR`), and its Logo row says so when tapped.

### Your own agent icons

Each session card shows two letters for its agent. You can put a picture of your own in their place, one per agent.

**No logos or icons of any agent come with the app.** The folder starts empty, and nothing is downloaded or installed into it. Any picture you put there is yours to answer for: whether you may use a company's logo or trade mark on your own panel is between you and its owner.

1. Choose **Reveal Agent Icons Folder**, under **Widgets** in the menu. It opens `~/Library/Application Support/Wingmirror/agent-icons/`, making it first if it is not there.
2. Put a picture in it named for the agent as the card names it: `claude.png`, `codex.svg`, `copilot.webp`, `cursor.png`, or for any other agent the name it reports under, such as `my-agent.png`. Names are lower-case letters, digits and hyphens.
3. Within a few seconds every card of that agent shows the picture in place of the letters. Take the file away and the letters come back.

A picture can be a PNG, JPEG, WebP or SVG of up to 1 MB. It is drawn square, whole, at the height the letters' mark has at every text size, so a square picture on a transparent background works best. One file per agent: if there are two with different endings, one is used. A file that is too large, empty, a link to a file elsewhere, or not a picture is left out and the letters stay. **Show which agent**, in the Agents widget's settings, switches letters and pictures off together; **Agent mark colour** applies to letters only.

The pictures are served by the app to the panel alone, at `/agent-icons/<name>`, as pictures and nothing more: an SVG there cannot run a script. Only the built-in widgets are told about them.

### Moving a layout to another Mac

**Export Layout…** saves the pages and the ambient page, their widgets with their settings, and the look as one JSON file, "Wingmirror Layout.json" unless you name it otherwise. **Import Layout…** reads one back, asks before replacing the layout on the panel, and reloads the panel; the layout already there is kept unless every part of the new one is sound, and the reason is shown if it is not. The layout that was replaced is saved as `layout.previous.json` in the app's folder, over any earlier one, and **Import Layout…** can put it back. A copy of the app run on a spare port saves no layout and keeps no previous one. The file does not carry your logo, your actions, your own widgets, or the panel rules.

## The action grid

1. In the layout editor, add the **Action Grid** widget to a page. Until there are actions it says "No actions yet".
2. Choose **Edit Actions…**, under **Widgets** in the menu. The first time, it writes `~/Library/Application Support/Wingmirror/actions.json` with four examples and opens it in whatever you edit JSON with, or TextEdit. **Reveal Actions File** shows it in Finder.
3. Edit and save. The panel picks the change up within a few seconds.

Each entry under `actions` is one button:

```json
{
  "actions": [
    { "id": "downloads", "label": "Downloads", "icon": "folder", "open": "~/Downloads" },
    { "id": "focus", "label": "Focus", "icon": "bolt", "shortcut": "Start Focus" },
    { "id": "deploy", "label": "Deploy", "icon": "rocket", "colour": "accent", "confirm": true,
      "shell": "cd ~/Sites/shop && ./deploy.sh", "timeout": 900 }
  ]
}
```

| Key | Meaning |
| --- | --- |
| `id` | Required. Lower-case letters, digits and hyphens, starting with a letter or digit, up to 40 characters, and no two the same |
| `label` | Required. What the button says, up to 24 characters |
| `open`, `shortcut` or `shell` | Exactly one. `open` is a web address or the path of a file, folder or app (`~` is understood). `shortcut` is the name of a shortcut in the Shortcuts app. `shell` is a command line, run by `/bin/zsh -lc` in your home folder. |
| `icon` | Optional: `play`, `stop`, `terminal`, `folder`, `globe`, `rocket`, `refresh`, `lock`, `moon`, `sun`, `speaker`, `mute`, `camera`, `mail`, `calendar`, `branch`, `hammer`, `bug`, `check` or `bolt`. `deploy`, `git` and `build` are also understood, as the rocket, the branch and the hammer. Without one, or with any other name, the button shows the label's first letter. |
| `colour` | Optional: `accent` or `plain`. Plain unless given. |
| `confirm` | Optional: `true` asks for a second tap before running. The button says "Tap again to run" and waits three seconds for it. |
| `timeout` | Optional: seconds before a run is stopped, 1 to 3600. Ten minutes unless given. |

The rules of the file:

- Up to 48 actions, and the file no larger than 256 KB.
- Other keys at the top level are ignored, so the file can carry notes; the examples keep theirs under `about`. A key inside an action that is not in the table is an error, so that a misspelt `confirm` cannot quietly become a button that runs on one tap.
- If anything in the file is wrong, nothing changes: the last good set stays and the grid says what the problem is, naming the entry and the rule.
- Sending key presses is not supported, since that would need the Accessibility permission.

What a button does when tapped: it shows "Running" while its action runs and whether it finished or failed, with the last line the command printed when it failed. An action that is already running is not started again, and one that outlasts its timeout is stopped. Commands run with a clean environment: your home folder, a `PATH` of `/opt/homebrew/bin`, `/usr/local/bin` and the system folders, and nothing of the app's own.

What the panel can and cannot do with it: the commands run as you, with your full rights, so they are read from this file and nowhere else. The panel is told each button's id, label, icon and colour, and sends back an id and nothing more. It never sees a command, and no widget or agent can add an action or change what one does.

## Pull requests in the Git widget

The Git widget works without any setup: while it is on a page, the app asks git about each folder a Claude Code session is working in, every ten seconds, and changes nothing.

Pull requests are off by default, because showing them means asking GitHub. To switch them on:

1. Install the GitHub CLI (`gh`) and sign in to it, if you have not already.
2. Tick **Show Pull Requests in the Git Widget (asks GitHub)** in the menu.

From then on, while a Git widget is on a page, the app runs `gh pr view` in each of those repositories at most once a minute, and the widget shows the branch's pull request and whether its checks are passing, failing or still running. The request goes to GitHub as you, through your own `gh`; Wingmirror holds no GitHub token. Untick the menu line to stop.

## Shopify

The optional Shopify widget reads a store's analytics and product names. The first request to a store happens when you choose **Check Connection**. After connecting, [place the widget on a page](#agents-and-shopify-side-by-side) to start automatic updates.

### What it shows

- **Total sales**, as the one large figure, for the period chosen on the widget: **Today**, **7 days** or **30 days**. Under it, how that stands against the same span just before, as a rise or a fall in per cent.
- **A line of sales** through the period, with the period before as a dashed line behind it. For today it is a running total by the hour that stops at the present, with a dot there, against the whole of yesterday's. For the other two it is one point for each day.
- **The top three products** by sales in the period.
- **Orders, sessions, conversion and the average order**, each with its change and a small line of its own.

What each period means:

| On the widget | What is asked of Shopify | Set against |
| --- | --- | --- |
| Today | The store's own day so far, by the hour | Yesterday up to the same time of day, for sales, orders and sessions. Conversion and the average order, which are not sums, against the whole of yesterday. |
| 7 days | A rolling seven days including today. | The seven days before those |
| 30 days | The last thirty days, counting today | The thirty days before those |

Days and hours are the store's, in the timezone the store is set to, whatever the Mac's is. Money is in the store's currency. Today is part of the last two periods and is not over, so early in the day they run a little behind the spans they are set against.

The three periods are fetched together, so changing between them does not wait, and the line turns from one shape into the other. The choice is kept with the widget's place in the layout. With several stores connected the widget shows the first, and a tap on the store's name goes to the next; that choice is kept too. Each widget on the panel keeps its own, so two can show two stores side by side.

A figure Shopify has not given yet is shown as a dash with "not in yet", never as a nought: sessions can arrive later than sales. Up and down are told by an arrow and by brightness, not by colour: the panel's one colour means an agent needs you, and a store never does.

The widget is drawn to fit what it is given. Across the whole panel (24 × 8) it shows everything. As it is made smaller it gives up, in order: the top products; the small line under each figure; the square of four figures, which becomes a row; the chart's scale, title and key; the chart; and last the four figures. Total sales and the three periods are there at every size, down to 4 × 4.

| Size | What is on it |
| --- | --- |
| 24 × 8 | Everything |
| 16 × 8 | Sales, the chart beside it, the four figures in a row with their small lines |
| 12 × 8 | Sales, the chart with its hours or days, the four figures in a row |
| 8 × 8 | Sales, a small chart, the four figures in a row |
| 6 × 8 | Sales and the four figures in a square |
| 24 × 4 | Sales, the chart, the four figures in a row |
| 12 × 4, 8 × 4 | Sales and the chart |
| 4 × 4 | Sales |

On the ambient page nothing can be pressed, so the widget is drawn there without its three buttons, showing the period it was last left on.

### Connecting a store

Choose **Shopify ▸ Connect a Store…** in the menu. The window asks what you have to sign in with, the store, and then checks before it keeps anything.

![The window that connects a store, checked: the store's own name and address and today's sales, with Connect](images/shopify-connect.png)

There are two ways to sign in, and both need one scope, `read_reports`.

**With an Admin API access token.** This is a token from an app that is already installed on the store.

1. In the app's settings in Shopify, make sure it has the `read_reports` scope.
2. In the window choose **I have an Admin API access token**.
3. Give the store: the name that comes before `.myshopify.com`. The store's whole address, or a link into its admin, can be pasted and is brought down to that.
4. Paste the token.
5. Click **Check Connection**.

**With a Dev Dashboard app's client ID and secret.** This works only for a store in the same Shopify organisation as the app.

1. Choose **Open Dev Dashboard** in Wingmirror and sign in to Shopify. Follow [Shopify’s instructions for creating an app](https://shopify.dev/docs/apps/build/dev-dashboard/create-apps-using-dev-dashboard). Give the app version the `read_reports` scope and install it on your store.
2. Copy the **Client ID** and **Client secret** from the app's **Settings**.
3. In the window choose **I have a Dev Dashboard app's client ID and secret**, give the store, and paste the two values.
4. Click **Check Connection**.

Wingmirror exchanges the two values for a token at the store's own address. Shopify's tokens of this kind last a day; a new one is asked for a minute before the old one runs out, and nothing needs doing.

**Check Connection** asks the store for its details and today's sales. Confirm the store name and address before clicking **Connect**. You can change the details and repeat the check or choose **Cancel**. The app saves credentials in the Mac's Keychain only when you connect.

On the panel, choose **Edit → Widgets → Shopify**, add the widget and choose **Done**. If you want the store beside your session cards, follow [Agents and Shopify side by side](#agents-and-shopify-side-by-side). You can connect additional stores one at a time.

**Shopify ▸ Check Now** requests a refresh while a Shopify widget is on a page. Choose **Disconnect** beside a store's name to remove its local credentials and take it off the panel. To revoke a token or remove the Shopify app itself, use Shopify.

### What is read, and what is not

- **Store information and analytics.** Wingmirror reads the store's name, domain, currency and timezone. It requests sales, orders, sessions, conversion, average order value, hourly or daily totals and up to five top product names with their sales. The widget shows up to three products. These queries exclude individual orders, customer records, addresses, payment details and inventory.
- **Read-only, by construction.** The part of the app that talks to Shopify can send sixteen fixed queries and no others. It has no way to be given another, and it checks each against that set before it leaves. None of them changes anything. A token that could do more is used for these queries only.
- **Straight to the store.** Requests go from the Mac to `https://<store>.myshopify.com` and nowhere else. A redirect is not followed, so the token is never sent on to another address.
- **Where the secret is kept.** The token, or the client ID and secret, is kept in the Mac's Keychain, as an item named "Wingmirror: *store*" that stays on this Mac. It is not in the layout, the preferences, the log, the diagnostics report or any file, and it never reaches the panel or a widget. The list of connected stores, their addresses and names only, is in the app's preferences.
- **Automatic refresh.** Wingmirror checks connected stores while the saved layout includes a Shopify widget, even if another page is visible. Remove the widget from every page to stop automatic checks.

### How often it asks

While a Shopify widget is on a page: today's figures every minute, and the other two periods every five. Each period is five queries. Shopify allows each store 1,000 points of its analytics budget a minute, and a period costs about 25, so the busiest minute costs about 75 and ten minutes about 350, in 70 requests.

When Shopify asks for a pause, the app waits for as long as it says before sending anything more. If a request fails, the last figures stay on the widget with their age and the reason beside them, and the app tries again after half a minute, then one, two, four and five minutes. For something only you can put right (a refused token, a missing scope, a frozen store) it tries again every fifteen minutes, or at once with **Check Now**.

A failure adds one line to the app's log, with one word for its kind. While **Record Diagnostics** is on, each refresh adds a line too: which periods, and how many requests and points have been spent since the app opened. Neither ever has a figure, a store's name or address, or anything from a request or an answer.

### Limits

- **Shopify only.**
- **One click for any store is not built.** Connecting means having a token, or an app of your own, as above.
- **The client ID and secret route has not been run against a real app.** It is built from Shopify's documentation and tested against stand-in answers only. The access token route is the one that has been used with a real store.
- **Seen working with one store, on one Mac.**
- **Today's hours have been seen for one timezone only.** The rows Shopify returns for today are taken to be the hours of the store's own day, in order, and where the line stops comes from the clock in the store's timezone. The one store this was run against keeps a timezone that was level with UTC at the time, so a store hours away from UTC has not been seen, and Shopify's reference does not say how the hours are stamped. If today's line stops at the wrong hour for such a store, that is why.
- **The figures are Shopify's analytics**, which can differ a little from the Orders page and can run some minutes behind, sessions most of all.

## Panel control and rules

Brightness and sleep go to the Edge through the display cable, and the backlight alone through the USB cable when that fails.

| Control | Where | What it does |
| --- | --- | --- |
| Brightness | The slider in the menu; the bar under **Display** in the settings area; dimmer and brighter on the Panel widget | Sets the backlight, never past what the Edge reports as its most. The Panel widget moves it by the step in its settings. |
| Blank | **Blank Panel (tap to wake)** in the menu; **Blank now** under **Display**; **Blank** on the Panel widget | Backlight to zero behind a black page. The panel glows faintly, and a touch wakes it without pressing anything. |
| Sleep | **Sleep Panel (fully dark)** in the menu | Truly dark. The Edge switches its touch layer off in this state, so a tap cannot wake it. |
| Wake | **Wake Panel** in the menu, in place of the two lines above while the panel is dark | Lights it again. |
| Reset Picture | The menu; **Reset picture** under **Display** | Puts brightness, contrast, colour preset and sharpness back to fixed values. |

Two rules can be ticked in the menu, or switched under **Display** in the settings area on the panel; the two are the same rules and each shows what the other set:

- **Dim When Calm, Brighten When Needed** drops the brightness to 30 while nothing needs you and brings it back up when something does.
- **Wake When an Agent Needs You** lights a blanked or sleeping panel when a session asks for approval or input.

A change made by hand holds the rules off for ten minutes. If the Edge is not answering, the menu shows "Not available: the Edge is not answering" in place of these lines, the Display section greys its controls and says the same, and the Panel widget says "Controls unavailable". With no Edge attached that is not a fault, and the menu and the Display section say instead that these controls need one; see [Without an Edge](#without-an-edge).

What is done under **Display** to the brightness, the blanking and the two rules happens at once and is not undone by the settings area's **Undo** or **Cancel**.

Quitting the app lights the panel again if it was dark.

### Sleeping on a schedule or after idle time

The app can also put the panel to sleep between two times of day, or after a number of minutes with no session at work. These are set only by file; there is no control for them in the menu or on the panel. They are read when the app opens from `~/Library/Application Support/Wingmirror/display-rules.json`, so quit the app, create or edit the file with the keys you want, and open it again:

```json
{
  "schedule": { "from": "23:00", "to": "07:00" },
  "blank_after_idle_minutes": 30,
  "blank_mode": "standby"
}
```

`blank_mode` is `standby` (fully dark, cannot be woken by a tap) or `blank` (wakes at a tap). The app rewrites the file whenever a rule is switched from the menu, keeping these keys. To undo it, quit the app, remove the keys or the file, and open it again.

## Approving and answering

### Approve, Deny and Terminal

A permission request appears on the session's card in the accent colour. For a Claude Code terminal session's own request, answer on the panel or at the keyboard. The first answer wins. Codex and background helpers can wait for the panel before showing a prompt in the originating client. See [When nobody taps](#when-nobody-taps) for the time limits.

How soon it clears depends on the agent. For **Claude Code in a terminal** the card goes within about a quarter of a second of the key, whether the answer was yes or no and whatever the tool: Claude Code keeps a small record of each running session that says when a prompt is open and when it has gone, and Wingmirror follows the prompt status for Claude sessions on the panel. A second watch tracks the specific request while it waits. It used to wait for the approved command to finish, however long that ran. It still does wait, as before, when two requests of one session are waiting at once, when the same thing is asked twice together, for a request from a helper, and whenever the record is missing or says something unexpected: a card that lingers is a smaller fault than Approve going while the terminal still asks. For **a session in the Claude desktop app** the same watch is in place, but it has not been seen whether the record says anything while the desktop app shows the prompt; if it does not, the card clears when the tool finishes, as it did. **Codex, GitHub Copilot and Cursor**, going by their hooks references, do not ask in their own window while the panel holds a request: each waits for the panel first and asks in its own way only after, so there is no keyboard answer to learn of, and nothing was changed for them.

Approve is offered only for what you have been shown:

- **A command** gets Approve when the whole command is on the card. What the agent says the command is for is shown too when there is room.
- **A longer command** gets **Read all** in place of a live Approve.
- **A file edit or a new file** can be approved from its card on the file's name and the size of the change. **Read change** beside Approve opens what it removes and adds.
- **A request too long for the app to carry whole** (over 20,000 characters) can be read as far as it goes and denied, but not approved from the panel. Both approval widgets direct you to the terminal. **Preview** opens the part that fits. The reader says "Too long to show in full · answer it in the terminal".

### The reader

**Read all** and **Read change** open the request across the whole widget, at the panel's type size, in as many pages as it needs. **Next** turns the page and the reader says "Page 1 of 2". Approve says "Approve after the last page" and comes alive once every page has been on show. **Deny** works on any page, and **Back** returns to the cards without answering.

### Reading every edit first

By default an edit takes one tap. To make every edit and new file be opened and read before it can be approved, tap **Edit**, tap the Agents widget, and switch **Approve edits from the card** off in its panel. Approve on such a card then waits for **Read change** and its last page.

### Questions from agents

An agent can ask a question with two to four answers of its own, over [HTTP or MCP](#other-agents). It shows on the Agents widget as a card of its own, with each answer a button when they fit beside the question. When they do not, the card has one **Answer** button, which opens the question and its answers across the widget; **Back** returns without answering. A tap sends that answer to the agent that asked and to nothing else. A session has one question open at a time.

### The Terminal button

**Terminal** brings the session's own terminal forward. In Terminal and iTerm it selects the right tab and raises its window; macOS asks once whether Wingmirror may control the app. In other terminals, and for Codex, it brings the app forward and no more.

### When nobody taps

- **A Claude Code session's own request** is held for twelve hours, less ten seconds. The prompt is in the terminal all that time, so the keyboard answers it whenever you like and the panel answers it for as long as it is held; the first answer wins. (Twelve hours is what the connection tells Claude Code to wait. A connection made by an earlier version says ten minutes: see [Updating the Claude Code connection](#updating-the-claude-code-connection).) After the hold the card's buttons go and only the terminal can answer.
- **A request from a helper** (a subagent) is held for five minutes. For a helper working in the background, which is how the Claude Code 2.1.335 session that was watched ran its helper even when asked not to, Claude Code does not put the prompt in the terminal until the panel has let go of the request, so for that long the panel is the only place to answer it; then the prompt comes up in the terminal. **Claude Code ▸ Hold a Helper's Request for** in the menu makes it 30 seconds, 2 minutes, 15 minutes or an hour instead: longer keeps the panel in charge, and is as much longer before someone at the keyboard sees the prompt. A helper working in the foreground has its prompt in the terminal from the start, like the session's own, and the first answer wins; its request is held for the same time all the same, since the request does not say which kind of helper sent it. A helper working in the background keeps its request on the card when the session's own turn ends.
- **A Codex request** is held for 590 seconds, under the 600 its hook is given. After that the card's buttons go and Codex asks in its own way.
- **A Claude Code session that is waiting always says so.** Claude Code keeps a record of each running session that says when a permission prompt is open in it. Whenever that record says one is, and the panel holds nothing for the session that can be tapped, the card reads "Needs approval" and "Answer this one in the terminal", counts among the sessions that need you, and wakes the panel as a request does, from the moment the prompt opens until the record says it has gone, less than half a second after the key. That covers a hold that ran out, a helper's prompt after its hold, a prompt that never reached the panel as a request, a request lost when the app was restarted, and a session still on the ten-minute timeout it was started with. Nothing its hooks say takes the card out of that state while the record says the prompt is open, and a request that can still be tapped keeps its Approve throughout.
- **Without that record** (it cannot be read, its program has gone, it speaks of another session, or Claude Code keeps its files somewhere other than `~/.claude`), and for Codex, the card reads "Needs approval" after a hold until the prompt is answered: it clears when the tool runs, when the turn ends or a new prompt is sent, when Claude Code reports that the tools called together have all been dealt with or that a helper has finished, when it reports that it is waiting for the next prompt, or when the session ends.
- **A request from another agent** is held for the `hold_seconds` it asked for and then answered with an empty body. The card reads "Needs approval" until that agent reports another state.
- **A question** nobody answered is cleared when its time is up (300 seconds unless the agent asked for another), since there is no terminal prompt behind it.

A tap that lands in the moment after the cards have moved is ignored, so that it cannot approve a request other than the one you meant.

### While the Mac is locked

The panel shows a black cover and takes no touches, so nobody can read what your agents are doing or approve a command while you are away. Requests wait, and can be answered at the keyboard once you are back.

## The menu

Every line is rebuilt each time the menu opens, so it is the state at that moment. The top level is kept short; what belongs together opens from one line. A greyed line says how something stands, and the lines under or beside it are what you can do about it.

The icon itself says when you are needed: while a session is waiting for a decision or an answer, a dot stands beside the mark, and it goes when nothing is waiting. The app asks its own bus every five seconds, so the dot can be that far behind the panel. A session you have hidden from the panel is not counted.

Eight kinds of line ask before they act, because one click cannot take them back: the four agents' **Disconnect** lines, **Disconnect** with the store's name for a Shopify store, **Remove Logo**, **Import Layout…** (once a file is picked) and **Reset Picture**. **Full Screen on** your main display asks too, because it covers the desktop you are working on. Each question says what will happen and what is kept, such as where the backup of a settings file goes. **Cancel** is the button Return presses.

| Line | What it is |
| --- | --- |
| Xeneon Edge: … or Panel: … | Where the panel is. "Xeneon Edge: connected" and its size; "Xeneon Edge: not connected, showing in a window"; "Panel: full screen on" a display; "Panel: in a window" when that was chosen, with "(the Xeneon Edge is connected)" after it when one is; or "Panel: no display to show it on". A second line says when the display chosen under **Panel On** is not attached. |
| *n* sessions are waiting for you on the panel | Shown only while the icon has its dot. |
| Touch Needs Permission: Open Input Monitoring Settings… | Shown only when macOS has refused touch. |
| Brightness: … | The level as a percentage, "blanked" or "asleep", and a slider. Shown when the Edge answers. |
| Claude Code: … ▸ | Connected, Partly Connected or Not Connected. Inside: **Connect Claude Code…**, **Repair Claude Code Connection** or **Disconnect Claude Code**; when connected, **Hold a Helper's Request for** (30 Seconds, 2 Minutes, 5 Minutes, 15 Minutes or 1 Hour: see [When nobody taps](#when-nobody-taps)); and, when connected and running as an app, **Copy MCP Setup Command** (see [For agents that call tools (MCP)](#for-agents-that-call-tools-mcp)). |
| Codex: … ▸ | Shown only when `~/.codex` exists. One of the four states under [Connecting Codex](#connecting-codex). Inside: **Connect Codex…**, **Repair Codex Connection**, **Update Codex Connection…** or **Disconnect Codex**. |
| GitHub Copilot: … ▸ | Shown only when `~/.copilot` exists. One of the three states under [Connecting GitHub Copilot](#connecting-github-copilot). Inside: **Connect GitHub Copilot…**, **Update GitHub Copilot Connection…** or **Disconnect GitHub Copilot**, **Ask on the Panel Before Risky Commands**, ticked when on, and **Edit Your Risky Commands…**. |
| Cursor: … ▸ | Shown only when `~/.cursor` exists. One of the three states under [Connecting Cursor](#connecting-cursor). Inside: **Connect Cursor…**, **Update Cursor Connection…** or **Disconnect Cursor**, and **Ask on the Panel Before Risky Commands**, ticked when on, and **Edit Your Risky Commands…**. |
| Panel ▸ | **Hide Panel** / **Show Panel** (hiding also hands touch back to macOS) and **Reload Panel**. **Panel On ▸**: **Automatic (the Edge when attached, otherwise a window)**, **Full Screen on** each attached display, and **In a Window**, with the one in use ticked (see [Without an Edge](#without-an-edge)). The Touch line: on; waiting for the Edge's touch controller; refused, with the reason, **Open Input Monitoring Settings…** and **Retry Touch**; off because the panel is not on the Edge, with **Retry Touch**; "needs a Xeneon Edge" when none is attached; or switched off, with **Turn Touch On**. While it is on or waiting the next line is **Turn Touch Off**. **Export Layout…** / **Import Layout…** (see [Moving a layout to another Mac](#moving-a-layout-to-another-mac)). **Choose Logo…** / **Remove Logo** (see [Your logo](#your-logo)). |
| Display ▸ | **Blank Panel (tap to wake)**, **Sleep Panel (fully dark)** or **Wake Panel**; the two rules, **Dim When Calm, Brighten When Needed** and **Wake When an Agent Needs You**, ticked when on; **Reset Picture**. See [Panel control and rules](#panel-control-and-rules). "Not available" when the Edge is not answering, and "Brightness, blanking and sleep need a Xeneon Edge" when none is attached. |
| Widgets ▸ | **Widget Permissions**, shown when a widget of your own asks to do more than draw (see [Writing your own widgets](#writing-your-own-widgets)). **Edit Actions…** / **Reveal Actions File** (see [The action grid](#the-action-grid)). **Reveal Agent Icons Folder** (see [Your own agent icons](#your-own-agent-icons)). **Show Pull Requests in the Git Widget (asks GitHub)**, off unless you tick it (see [Pull requests in the Git widget](#pull-requests-in-the-git-widget)). |
| Shopify ▸ | A line for each connected store, its name and how it stands: "Connected", or what is wrong, such as "Token Refused, Connect Again" or "Shopify Cannot Be Reached"; "No Store Connected" when there is none. **Connect a Store…** opens the window that connects one. With a store connected, **Check Now** asks Shopify again at once, and **Disconnect** with the store's name, one line for each store, takes the store off the panel and its secret out of the Keychain. See [Shopify](#shopify). |
| Diagnostics ▸ | **Record Diagnostics**, ticked when on and off unless you tick it; **Copy Diagnostics Report**; **Reveal Log in Finder**, or on a run that keeps no log file a line saying that it writes to the terminal. See [Diagnostics](#diagnostics). |
| Open at Login | Shown when running as an app. |
| Setup… | The setup window. |
| Show Demo | Opens a temporary panel with sample sessions and figures. See [Recording a demo](#recording-a-demo). |
| Check for Updates… | Asks GitHub for the latest release. |
| Wingmirror *version* · bus on 127.0.0.1:7317 | The version, and the address the app listens on. |
| Quit Wingmirror | Lights the panel again if it was blanked, and hands touch back. |

### Recording a demo

1. Finish any layout changes with **Done**. Choose **Show Demo** from the Wingmirror menu or **Demo** at the top of Setup. Wait for **Demo** to appear beside the menu bar icon and for the sample cards to appear before starting your recording.
2. Record just the panel. **Agents** shows six fictional sessions. Try **Read Change**, approve or deny a sample edit, or answer a question. Another request appears after a short pause. **Usage** shows example activity, **Store** pairs sales with session cards and **Desk** shows Git, system usage and daily figures.
3. Choose **Shuffle Demo** for fresh examples. Edits to the demo layout last until you shuffle or exit. The demo uses the built-in widgets and its own layout, without your store, project paths, logo, agent pictures or custom widgets. The clock shows local time.
4. Stop recording before choosing **Exit Demo**. Your usual panel and saved layout return. Closing or hiding the demo panel keeps Demo active.

Real sessions continue in the background. Their requests can time out while you record. Demo buttons cannot answer them, open terminals, run commands or change display settings. Other windows and macOS notifications can still contain personal information.

## Diagnostics

When a tap does nothing, nothing says why. Diagnostics are the app keeping a record of what each touch and each tap came to, so that the reason can be read afterwards. They are off unless you switch them on: **Diagnostics ▸ Record Diagnostics** in the menu. The panel hears of the switch at once; nothing has to be reloaded. Off, nothing is recorded and none of this code runs.

On, the app adds lines beginning `diag` to its log, `~/Library/Application Support/Wingmirror/wingmirror.log` (**Reveal Log in Finder** shows it), each one fact on one line:

| Line | What it says |
| --- | --- |
| `diag touch 07f at 2225,431 to 2225,431, 84 ms, 0 px in 0 moves, lifted, delivered, 2140 ms after the last` | One for each touch, when it ends: a short name for it, where the finger went down and came up in the panel's pixels, how long it lasted, how far it got and in how many moves, how it ended (lifted, lost when the touch controller went away under the finger, cancelled when the app let go of the controller), whether the panel was handed it or why not (the Mac was locked, the panel was hidden, the contact was taken for bounce), and how long after the touch before. `flagged:` follows when it looks like trouble: `short` (under 30 ms), `long` (over 800 ms), `travelled` (over 12 pixels), `lost`, `cancelled`, `bounce` (within 120 ms of the last), `dropped`, and `second try after 07e` when it lands where a touch that came to nothing just did. |
| `diag tap 07f agents: Approve (Bash), 82 ms; ignored: this card moved 240 ms ago` | What the tap landed on and what came of it, with the touch's name. The control is named by a fixed word for what it is, with the tool's name beside a request's buttons. Then what happened: `asked: allow`, `opened the session instead`, `click`, or why nothing did, said by the code that decided it: `ignored: this card moved 240 ms ago`, `ignored: button disabled (not read to the end)`, `ignored: busy`, `ignored: tail of a move`, `ignored: settling after a change`, `no click: down and up on different controls`, `no click: the card was redrawn under the finger`, `no click: the touch ended off the panel`. |
| `diag action 07f agents: allow act_…3f2a, taken after 38 ms` | What was asked of the app for a request and how it answered, with the time it took: `taken`, or `refused: already answered`. |
| `diag again 080 agents: Approve (Bash), second try 1656 ms after 07f (ignored: this card moved 449 ms ago)` | The same control tapped again within three seconds of a tap that came to nothing, and what that first tap came to. This is the line to look for when something took two taps. |
| `diag health touch active, 412 reports, 0 unread; bus 1 stream, 14 hook requests, 0 refused, 4 sessions, 1 waiting; page rail+agents, 2 of 2 ready, online; web 143 MB, app 61 MB; unlocked, lit, on the Edge` | Once a minute: the touch controller, the connections to the app, the widgets loaded, the memory in use, and whether the panel can be seen and pressed. |
| `diag error …`, `diag device …`, `diag widget …`, `diag on …`, `diag off …` | An uncaught error in the panel's page or a built-in widget (its kind, a short message with anything quoted taken out, the file and line); the page's process ending; the touch controller changing state; a note from a widget of your own (see [docs/widget-authoring.md](widget-authoring.md)); and the switch itself. |

**What is never recorded:** a command, a file's path or contents, a project's name, the words of a question or its answers, a page's name, a session's id beyond the four characters the log already uses, or anything typed. A request is known by its tool's name and the last four characters of its id. A note from a widget of your own is that widget's words, cut to 120 characters and marked as its own; it is counted in the report and never quoted there.

**Copy Diagnostics Report** puts a page of plain text on the clipboard, made from the log and the file before it: the app's version and build, the macOS version, how the app is signed (ad hoc, development or Developer ID), the display, the theme and text size, which agents are connected and when diagnostics were switched on; then, for the last 24 hours, the touches and how many were flagged for what, the taps that came to nothing by reason, the second tries by reason, what was asked and how it was answered with the middle and the worst time, the errors, and the highest and lowest figures of the once-a-minute lines; then the last 40 `diag` lines as they were written. It says how far back the log goes, since a busy day does not fit in it. Read it through before sending it to anyone.

What it costs: a touch writes one line and a tap one to three, about 400 bytes in all, and the once-a-minute line about 14 KB an hour. The log starts again at 512 KB and keeps the one before, so an hour of steady use does not fill it. Lines from the panel are limited to thirty at once and two a second after that, and the app's own to sixty at once and four a second; what is over is dropped and counted. Nothing is recorded for a finger moving, and nothing is looked at more often than once a second.

A build run from the command line on a spare port records with `WINGMIRROR_DIAGNOSTICS=1`, writes the lines to the terminal, and to a file as well if `WINGMIRROR_LOG_FILE` names one. `Wingmirror diagnostics report <log file>` prints the report made from such a file.

## Files, updating and removing

### Where the app keeps its files

Everything is in `~/Library/Application Support/Wingmirror/`. A file is there only once the feature it belongs to has been used. Two things are kept elsewhere: what a Shopify store is signed in to with is in the Keychain, one item for each store under the service `app.wingmirror.Wingmirror.shopify`, and the list of connected stores, their addresses and names, is in the app's preferences under `shopifyStores`.

| File | What it is |
| --- | --- |
| `layout.json` | The pages, their widgets with their settings, and the look |
| `layout.previous.json` | The layout the last **Import Layout…** replaced |
| `sessions.json` | The sessions on the panel, so that they are there again after a restart. For each: its id, its agent, the folder it works in, its model, its state and since when, when it started, was last changed and was last heard from, its terminal (program, tty and the terminal's own name for the tab) where its status line gave one, whether it has a status line, whether its agent says when it ends, whether you had put its card away, whether it was at work when the app last stopped, when it was said to have ended or to have finished a turn, and its last context, cost and lines figures. No command, tool, request, answer or prompt, and nothing of what a session did. Readable by you alone. |
| `tally.json` | The last fourteen days counted, for the Figures widget: how many requests were held each day, how they ended, how long the answers took, and which sessions were heard from, by their ids. No command, path or project name. |
| `risky-commands.txt` | Your own words and phrases for **Ask on the Panel Before Risky Commands**, one to a line |
| `display-rules.json` | The panel rules: the two in the menu, and the schedule and idle keys if you added them |
| `display-state.json` | The brightness to return to after a blank or a sleep |
| `wingmirror.log`, `wingmirror.log.1` | The app's log: a line for each request held, cleared or lapsed, each notice, each turn and each refusal, a line with one word for its kind when a Shopify store could not be asked, and the [diagnostics](#diagnostics) while they are on. It starts again at 512 KB and keeps the one before. Never a command or a path. |
| `widget-grants.json` | What each widget of your own has been allowed to do |
| `logo.png`, `.jpg`, `.jpeg`, `.svg` or `.webp` | Your logo |
| `agent-icons/` | Your own pictures for agents, one file each, named for the agent. Empty unless you put something there. |
| `actions.json` | The action grid's buttons |
| `widgets/` | Your own widgets, one folder each |
| `hooks/claude-statusline.sh` | The status line script Claude Code runs |
| `hooks/previous-statusline-command` | The status line command you had, which the script runs after forwarding |
| `hooks/state.json` | What the Claude Code connection replaced and added, for putting it back |
| `hooks/codex-hook.sh` | The script Codex's hooks run |
| `hooks/codex-hooks-state.json` | Whether `hooks.json` or its `hooks` key was made by Wingmirror, for putting it back |
| `hooks/codex-notify.sh` | The script first in Codex's `notify` list |
| `hooks/codex-state.json` | The `notify` text that was there, for putting it back |
| `hooks/copilot-hook.sh` | The script GitHub Copilot's hooks run |
| `hooks/copilot-hooks-state.json` | Whether Copilot's `hooks` folder was made by Wingmirror, for taking it away again |
| `hooks/wingmirror.json.wingmirror-backup-<date>-<time>` | A Copilot hooks file that an update replaced |
| `hooks/cursor-hook.sh` | The script Cursor's hooks run |
| `hooks/cursor-hooks-state.json` | What Wingmirror added to Cursor's hooks file, for taking exactly that away again |
| `hooks/cursor-hooks.json.wingmirror-backup-<date>-<time>` | Cursor's hooks file as it was before each change |

Outside that folder:

- Backups named `…wingmirror-backup-<date>-<time>` beside `~/.claude/settings.json`, `~/.codex/hooks.json` and `~/.codex/config.toml`, one for each change.
- `~/.copilot/hooks/wingmirror.json`, the whole of the GitHub Copilot connection.
- Its entries in `~/.cursor/hooks.json`: the ones whose command names `cursor-hook.sh`.
- A few switches and choices in the app's macOS preferences, under `app.wingmirror.Wingmirror`: touch on or off, pull requests, **Ask on the Panel Before Risky Commands** for GitHub Copilot and for Cursor, diagnostics and when they were switched on, the choice under **Panel On** with the chosen display's name, where the panel's window was left, whether setup has been shown, when updates were last checked and which version was last offered, and the list of Shopify stores.
- The status line script keeps one small file per Claude Code session in the temporary folder, named `wingmirror-tty-<number>`, so that it does not look up the terminal on every redraw.

Requests, cards, what each session was doing and had done, and the day's timeline are held in memory and gone when the app quits. Two things are kept: the counts behind the Figures widget, in `tally.json`, which go back fourteen days, and the list of sessions in `sessions.json`, which is what puts the cards back after a restart.

### Updating

**Update from source.** Answer pending requests before restarting. Wingmirror drops unanswered requests when it quits. In Terminal, return to the `wingmirror-mac` folder you cloned and check `git status`. If you are on the default branch with no local changes, run each line in order. Stop if a command fails.

```
git pull --ff-only &&
tools/make-app.sh --restart &&
open "$HOME/Applications/Wingmirror.app"
```

The script reopens the menu app if it was running at the destination. The final command covers the case where it was closed. If you used a custom folder, pass that same folder after `--restart` and open the app there. Reconnect any MCP clients when you want their helpers to use the new build.

1. **Touch.** If the build was signed ad hoc and you use an Edge, [check Input Monitoring](#permissions-it-asks-for).
2. **Connections.** Review any request to update the Claude Code or Codex connection. If you accept the changes, choose **Update**. Check the menu for **Connection Out of Date** beside Copilot or Cursor.
3. **Codex.** Review changed hooks in **Settings → Hooks** or with `/hooks` in the terminal.
4. **Verify the update.** Check the version at the bottom of the Wingmirror menu, run **Send Test** in Setup and start a new local agent session. Look for a fresh event in Setup. Several builds may share a version number. The build script also prints the build number.

An update preserves your layout, logo, actions, widgets and rules. The stronger widget fingerprint in this version invalidates earlier custom widget permissions. Review the files and grant only the actions you still want under **Widget Permissions**.

**Check for Updates…** looks for a newer release tag on GitHub. The same check runs at launch at most once a day. It ignores new commits and build numbers, so use the steps above to update from source. Open the release notes in the menu for known issues and planned upgrades. Wingmirror never installs updates itself.

### Removing it

1. If enabled, disconnect Grok Build in the menu. Open **Assistant Updates…**, turn off shortcuts and remove the local skill if installed. Then choose **Disconnect Claude Code**, **Disconnect Codex**, **Disconnect GitHub Copilot** and **Disconnect Cursor** in the menu, and disconnect each Shopify store under **Shopify**, which takes its secret out of the Keychain.
2. If you added the MCP server to a client, remove the `wingmirror` server there.
3. Untick **Open at Login**, then **Quit Wingmirror**.
4. Delete the app.
5. Delete what it kept:

```
rm -r ~/Library/Application\ Support/Wingmirror
defaults delete app.wingmirror.Wingmirror
tccutil reset ListenEvent app.wingmirror.Wingmirror
```

The last line removes the Input Monitoring entry. A Shopify store that was not disconnected first leaves its secret behind: in Keychain Access, search for "Wingmirror" and delete the items named for the stores. The backups of your settings files stay beside the originals until you delete them.

## Privacy and security

Wingmirror handles session and approval data on your Mac. There is no Wingmirror account or telemetry. The built-in network requests, local records and optional integrations are described below.

- **It listens on 127.0.0.1 only.** Nothing off the Mac can reach it. It also refuses any request addressed to another host name, and its API, the agents' endpoints and the live stream refuse any request from a web page other than its own, so a page open in your browser cannot read your sessions or post a decision. The panel's own page, fonts and widget files are plain read-only files and are served to anything on the Mac that asks.
- **What goes out.** The update check asks `api.github.com` for the latest release without sending session data. If you enable **Show Pull Requests in the Git Widget**, a Git widget on a page can run `gh pr view` in each active Claude Code repository at most once a minute. This uses your GitHub CLI credentials. Shopify connection checks, token requests and analytics queries go directly to the store's own `myshopify.com` address. [Automatic refresh](#what-is-read-and-what-is-not) requires a connected store and a Shopify widget in the layout. Built-in widgets declare no network hosts. Custom widgets may contact hosts in their manifest, and actions you configure can open URLs or run commands that use the network.
- **Only the panel can answer.** Approving, denying, answering a question, changing a setting and reading what the agents are asking to run all need a secret that is made afresh each time the app opens. The live app passes it directly to its own panel page. The native menu has separate credentials. A headless test server on a spare port intentionally accepts local test calls without this secret. Use only synthetic data in that mode. Another program on the Mac, an agent included, cannot approve a request by calling the app.
- **What other programs can do.** The endpoints agents report to carry no secret, so any program on your Mac can put a session or a card on the panel, or ask for a decision. None can answer one.
- **What it reads.** Claude Code's transcripts under `~/.claude/projects/`, for the token counts of today's messages and nothing else. The three settings files it connects through, its own hooks file in GitHub Copilot's folder, and Cursor's hooks file. The status updates and hook events the agents send it, which include the commands and file changes they ask permission for. The list of running processes, to find a session's terminal and the folders Claude Code is working in. The Claude desktop app's records of its Claude Code sessions, for which sessions it lists and whether each is archived; a record's other contents, the session's title among them, are not kept, logged or shown. Claude Code's own record of a running session (under `~/.claude/sessions/`), for each unended Claude session on the panel, to show when its permission prompt opens or closes and clear a request answered at the keyboard; nothing else in it is kept, logged or shown. While a Git widget is on a page, it asks git three questions in those folders every ten seconds (`rev-parse`, `status`, `log`) and changes nothing. While a System widget is on a page, the Mac's own processor, memory, disk and battery figures.
- **Shopify credentials.** Wingmirror stores the token or app credentials in the Mac's Keychain. The widget receives store information, product names and analytics without the credentials. **Disconnect** removes the Keychain entry. If removal fails, the connection stays listed so you can retry.
- **What it keeps.** Requests, cards, what each session was doing and the day's timeline are held in memory and gone when the app quits. A fortnight of counts and answer times, with no command or project name among them, is kept for the Figures widget. The list of sessions on the panel is kept so that a restart does not empty it: which sessions, the folders they work in, their models, states, times and last figures, in a file only you can read, and never a command, a request, an answer or a prompt. What is on disk is listed under [Where the app keeps its files](#where-the-app-keeps-its-files).
- **Diagnostics and developer captures.** Optional [diagnostics](#diagnostics) record taps, times and fixed button and tool names locally. You can copy the report to your clipboard. The separate developer setting `WINGMIRROR_CAPTURE_DIR` writes raw hook headers and bodies to disk, including potentially sensitive commands and file contents. Leave it unset for ordinary use and use synthetic sessions for fixtures.
- **Widgets are boxed in.** Every widget, built-in ones included, runs in a sandboxed frame that can run scripts and nothing more: it cannot see the panel's page, call the app, open a window, or reach the network beyond any hosts its manifest names. It gets the data its manifest lists, through the panel. A widget you added gets the short summary of a request, never its whole text, and cannot approve, deny, answer a question, bring a terminal forward, change the brightness, run one of your actions, or hide or end a session unless you allow it from the menu; Wingmirror serves a verified copy of the files, checks for changes every two seconds and withdraws permissions before serving a changed copy.
- **A locked Mac shows nothing.** While the Mac is locked the panel is covered in black and takes no touches.
- **Actions are yours alone.** What the action grid's buttons run is defined in a file on the Mac. The panel never sees the commands, only the buttons' names and icons.
- **Your logo is shown as a picture only.** An SVG chosen as a logo can run no script and load nothing.

## Writing your own widgets

A widget is a folder with two files, `manifest.json` and `index.html`, in `~/Library/Application Support/Wingmirror/widgets/`. The panel scans for changes every two seconds. Each folder must pass the same checks as `widget validate`. It may contain at most 500 regular files, 500 subfolders and 32 MiB in total. Unreadable files, symbolic links inside the folder or incomplete scans keep it off the panel.

To create a starter widget with the installed app, run this command in Terminal.

```
"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" widget new needs-me "Needs Me"
```

From a checkout, you can use Swift Package Manager instead.

```
swift run Wingmirror widget new needs-me "Needs Me"
```

That creates a working widget that counts the sessions at work. Here it is changed to count the sessions waiting for you, and to turn to the accent colour when there are any.

`manifest.json`:

```json
{
  "id": "needs-me",
  "name": "Needs Me",
  "version": "1.0.0",
  "sizes": [[2, 2], [3, 2]],
  "data": ["sessions"],
  "actions": [],
  "network": [],
  "settings": []
}
```

`index.html`:

```html
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Needs Me</title>
<link rel="stylesheet" href="/web/tokens.css">
<style>
  #root { position: absolute; inset: 0; box-sizing: border-box; padding: 20px 24px;
          border: 1px solid var(--wm-line); border-radius: var(--wm-radius);
          display: flex; flex-direction: column; justify-content: space-between; }
  #count { font-size: 150px; font-weight: 500; line-height: 1; }
  #root.asking { border: 2px solid var(--wm-accent); }
  .asking span { color: var(--wm-accent); }
</style>
</head>
<body>
<div id="root">
  <span class="wm-label">Waiting for you</span>
  <span id="count" class="wm-mono">0</span>
</div>
<script src="/web/sdk/wm.js"></script>
<script>
(async () => {
  await wm.ready();
  wm.subscribe("sessions", (sessions) => {
    const waiting = sessions.filter((s) => s.state === "waiting_permission" || s.state === "needs_input").length;
    document.getElementById("count").textContent = String(waiting);
    document.getElementById("root").classList.toggle("asking", waiting > 0);
  });
})();
</script>
</body>
</html>
```

Tap **Edit**, then **Widgets**, and it is in the list.

![The example widget at the top right of the agents page, counting one session waiting](images/own-widget.png)

What the example uses:

- `sizes` are the sizes the widget was designed at, counted on a 12 by 4 grid (one cell there is two by two cells in the editor). `[2, 2]` is 416 × 296 pixels.
- `data` lists the topics the widget may subscribe to. `wm.subscribe` calls back with the current value at once, then on every change.
- `tokens.css` carries the panel's colours, fonts and shared classes, and follows the owner's look. Use `var(--wm-accent)` and the rest; name no colour of your own.
- `actions` and `network` are empty: this widget does nothing but draw, and connects to nothing.

Check a widget, and zip it to hand to someone else:

```
swift run Wingmirror widget validate ~/Library/Application\ Support/Wingmirror/widgets/needs-me
swift run Wingmirror widget pack     ~/Library/Application\ Support/Wingmirror/widgets/needs-me
```

A widget with errors is kept off the panel. To install a packed widget, unzip the `.wmwidget` file into the widgets folder.

A widget that lists `resolve_pending`, `answer_pending`, `open_terminal`, `set_display`, `run_action`, `hide_session` or `end_session` among its actions is asking to reach outside the panel. Nothing happens until you allow it under **Widget Permissions** in the menu, and the permission lapses whenever the widget's files change.

[docs/widget-authoring.md](widget-authoring.md) is the guide: the manifest fields, the SDK, the topics and what each carries, the actions, the tokens, the rules that keep a widget readable on this panel, and two longer examples.

## Building from source

Use an Apple silicon Mac running macOS 14 or later. Install a current version of Xcode or the matching Command Line Tools with the macOS SDK. To request the tools from Terminal, run `xcode-select --install`. Wingmirror uses Apple frameworks and has no third-party package dependencies.

The development Mac uses Xcode 27.0 and Swift 6.4. `Package.swift` declares Swift tools 5.10 and a macOS 14 deployment target. The tools version describes the package manifest. Older SDKs can still lack SwiftUI APIs used by the app.

For a first install, use the [four commands in Install](#from-source). To check the toolchain and run the test suite from the root of an existing checkout, use Terminal.

```
swift --version
xcrun --sdk macosx --show-sdk-version
swift build
swift test
```

Build the app bundle from that same folder. If the menu app is already running, follow [Updating](#updating) instead.

```
tools/make-app.sh
open "$HOME/Applications/Wingmirror.app"
```

The script installs to `~/Applications` by default. Pass a different destination folder as the last argument if needed. It stages the bundle on the same volume, checks the signature before and after replacement and attempts to restore the old bundle if the final check fails. Without `--restart`, an open app keeps running its old executable and can load resources from the new bundle. Quit and reopen it before testing.

The last line beginning with `built` shows how the bundle was signed. Signing affects [Input Monitoring](#permissions-it-asks-for) for Edge touch.

- **Ad hoc.** The default if you have no Wingmirror development identity. A new build may need fresh Input Monitoring permission. Set `WINGMIRROR_SIGN_IDENTITY=-` to force this mode for a packaging test.
- **Local development.** For repeated builds on one Mac, the optional `tools/make-dev-identity.sh` creates a self-signed **Wingmirror Development** identity in your login Keychain. Subsequent builds find it automatically. Review any Keychain prompt from `codesign`. A stable signature helps keep Input Monitoring permission across rebuilds. This identity is for your own Mac.
- **Developer ID.** Set `WINGMIRROR_SIGN_IDENTITY` to the certificate name or hash to use a Developer ID Application identity. See [Making a release](#making-a-release) for distribution checks.

If you are contributing, read the [project conventions](CONVENTIONS.md) and use [a spare port](#port-7317-is-the-live-one) for sample sessions. Keep personal settings, credentials and raw session captures out of commits and bug reports.

The **Checks** workflow validates resources, documentation and the website on Linux for pull requests and pushes to `main`. Maintainers can start it manually to include the macOS build and tests. Before distributing a build, run the [release checks](release-checks.md).

### Port 7317 is the live one

The app listens on 127.0.0.1:7317. Once Claude Code is connected, that port receives real permission requests from every open session, and a click on Approve there approves a real command. Develop on a spare port, with made-up sessions:

```
WINGMIRROR_PORT=7399 swift run Wingmirror    # always in a window, so it cannot cover the real panel
tools/demo-sessions.sh attention             # also: calm, one, many, eight, twelve
```

Both sample scripts default to port 7399 and refuse the live port 7317. To choose another spare port, set `WINGMIRROR_PORT` for both the app and the script.

A run on a spare port keeps to itself: its layout is not saved, its tally is kept in memory, it reads no transcripts, it has no logo and no actions, the System and Git widgets stay empty, and it leaves the real panel's backlight and touch alone. Supply `WINGMIRROR_WIDGETS_DIR` to use a test widget folder. A normal launch without `WINGMIRROR_PORT` uses the live port. Headless and all screenshot modes default to port 7399, refuse port 7317 and real display control, and use temporary or in-memory state unless you supply fixture paths. They do not run action grid commands, activate terminals or connect to a real Shopify store. A malformed port stops startup.

Other ways to run it:

```
WINGMIRROR_PORT=7399 swift run Wingmirror --headless   # no panel, only the server
tools/fake-agent.sh allow     # replays a recorded Claude Code session; also deny, timeout, keyboard
```

`--window` keeps the live instance in a window even with the Edge attached, whatever is chosen under **Panel On**. A spare-port run is always in a window and offers no choice of display.

`--view-size 1920x1080`, with `--snapshot`, draws the picture as a view of that size holds the panel, to check where it sits on a display of another shape. `--inject-tap` is then measured from that view's top left.

`tools/fake-agent.sh` answers its own request, which only the panel may do when there is one, so it needs a `--headless` run.

To drive a windowed run from a script, choose its secret with `WINGMIRROR_PANEL_TOKEN=dev` and send it as the header `X-Wingmirror-Panel: dev`. Port 7317 never takes a secret from outside.

### Pictures and checks without a screen

`--snapshot` draws the panel off screen in the same web view the app uses, prints a line for each widget (its size, whether anything overflows, any button on show under 64 × 64 pixels as the widget is drawn, whether the panel's three faces are loaded there), writes a picture and quits. For a [demo](#recording-a-demo) picture, use the following commands. Choose page 0 for Agents, 1 for Usage, 2 for Store or 3 for Desk.

```
swift build
.build/debug/Wingmirror --snapshot /tmp/store.png --demo --page 2
```

To supply your own example sessions instead, send them to the temporary panel before the picture is taken.

```
swift build
WINGMIRROR_PORT=7399 .build/debug/Wingmirror --snapshot /tmp/panel.png &
until curl -sf -o /dev/null http://127.0.0.1:7399/api/health; do sleep 0.1; done
tools/demo-sessions.sh attention
wait
```

| Flag | What it does |
| --- | --- |
| `--demo` | Uses a fresh set of fictional sessions and figures. Requires `--snapshot`. |
| `--page <n>` | Shows page `n` of the layout, counting from 0 |
| `--eval '<javascript>'` | Runs a line in the panel's page first, for example `wingmirror.editLayout()` to open the settings area or `wingmirror.showAmbient(true)` for the ambient page |
| `--inject-tap <x>,<y>` | Taps a point, measured from the panel's top left, the way a touch is delivered. Can be given more than once. |
| `--inject-drag <x1>,<y1>,<x2>,<y2>` | Holds a finger at the first point, drags it to the second and lifts, the way a touch is delivered. Can be given more than once. |
| `--inject-lost` | The injected touches are lost instead of lifted, as when the controller is unplugged under a finger |
| `--tap-approve` | Presses the first Approve button |
| `--gate-check` | Has every widget try an action and a topic it may not have, and prints what happened |
| `--settle <seconds>` | Waits that long before the picture, in place of four seconds, for figures that take longer to arrive |
| `--setup-snapshot <png>` | Draws the first-run setup window with sample data, and quits |
| `--shopify-snapshot <png>` | Draws the window that connects a Shopify store, as it opens, and quits |

The pictures of the panel in the documentation are drawn the same way, by one script:

```
tools/make-pictures.sh
```

It redraws every picture in `docs/images`, at the sizes they are kept at, from made-up sessions and files it writes to a temporary folder. The landing page has pictures of its own for a narrow screen, parts of the panel cut out, and one of the settings area with a widget about to be added; those it draws into `site/images`. Each picture is then written again by `tools/shrink-png.py`, which keeps every pixel and packs them into fewer bytes. The setup window is not drawn as it is on this Mac, which would show what is installed here, but from the made-up first run the tests keep, so that one picture runs a test; the window that connects a Shopify store is drawn the same way, and the Shopify widget from the made-up store in `Tests/fixtures/shopify`, with no network. It uses port 7466 unless `WINGMIRROR_PORT` says otherwise and refuses 7317. Run it after a change to how the panel looks, and give it a folder to draw into (`tools/make-pictures.sh /tmp/pictures`) to see the result before replacing the ones here. Names after the folder draw only those pictures (`tools/make-pictures.sh /tmp/pictures editor.png`).

### Environment variables

| Variable | Effect |
| --- | --- |
| `WINGMIRROR_PORT` | The port to listen on. Anything but 7317 is a spare-port run. |
| `WINGMIRROR_PANEL_TOKEN` | The panel's secret, on a spare port only |
| `WINGMIRROR_REAL_DISPLAY=1` | Lets an interactive spare-port run use the Edge and its backlight |
| `WINGMIRROR_NO_EDGE=1` | Makes a spare-port run behave as a Mac with no Edge: its brightness and blanking do not answer |
| `WINGMIRROR_WIDGETS_DIR` | A folder of widgets to use in place of the one in Application Support. `widget new` writes there too. |
| `WINGMIRROR_TRANSCRIPTS` | A folder of transcripts to read token totals from, for a spare port, which otherwise reads none |
| `WINGMIRROR_LOGO_DIR` | A folder holding a logo, for a spare port, which otherwise has none |
| `WINGMIRROR_AGENT_ICONS_DIR` | A folder holding your own pictures for agents, for a spare port, which otherwise has none |
| `WINGMIRROR_ACTIONS_DIR` | A folder holding an `actions.json`, for a spare port, which otherwise has no actions |
| `WINGMIRROR_DEMO_DATA=1` | Made-up figures for the System and Git widgets, on a spare port |
| `WINGMIRROR_SHOPIFY_FIXTURES` | A folder of made-up Shopify answers, one file for each question (`Tests/fixtures/shopify` is one), on a spare port: the Shopify widget shows a store called Demo Store from them and nothing goes out to the network |
| `WINGMIRROR_SHOPIFY_STORE`, `WINGMIRROR_SHOPIFY_TOKEN` | A real store and an Admin API access token for one interactive run on a spare port. Neither is written anywhere, and the live app ignores both. |
| `WINGMIRROR_TALLY_FILE` | A file to keep the Figures widget's tally in, on a spare port, which otherwise keeps it in memory |
| `WINGMIRROR_SESSIONS_FILE` | A file to keep the list of sessions in across a restart, on a spare port, which otherwise keeps none |
| `WINGMIRROR_RISKY_FILE` | A file of your own risky words and phrases, for a spare port, which otherwise has none |
| `WINGMIRROR_DESKTOP_SESSIONS_DIR` | A folder laid out as the Claude desktop app's record of its Claude Code sessions, for a spare port, which otherwise reads none |
| `WINGMIRROR_CLAUDE_SESSIONS_DIR` | A folder laid out as Claude Code's records of its running sessions (`<pid>.json`), for a spare port, which otherwise watches none: it then clears a request answered at the keyboard only when its tool finishes, and shows a session as waiting only by what its hooks said |
| `WINGMIRROR_TEST_PICTURES` | For `swift test`: a folder for the pictures three tests draw for looking at: the menu bar marks, the setup window in states that need a person at the panel, and the window that connects a Shopify store in states that need a store. Without it they draw nothing. |
| `WINGMIRROR_DIAGNOSTICS=1` | Records [diagnostics](#diagnostics) for this run whatever the menu's switch says; `0` keeps them off |
| `WINGMIRROR_LOG_FILE` | A file to write the log to as well as the terminal, on a spare port |
| `WINGMIRROR_HOLD_SECONDS` | How long a session's own permission request is held, in place of the usual time (twelve hours less ten seconds for Claude Code, 590 seconds for the others), though for Claude Code never past what the settings file in use lets it wait. Helpers use a separate setting. The live app defaults to five minutes and spare ports to 30 seconds. |
| `WINGMIRROR_HELPER_HOLD_SECONDS` | How long a helper's request is held, on a spare port, in place of 30 seconds |
| `WINGMIRROR_CAPTURE_DIR` | Saves every hook request, headers included, as a JSON file, for making fixtures |
| `WINGMIRROR_SETTINGS`, `WINGMIRROR_CODEX_HOOKS`, `WINGMIRROR_CODEX_CONFIG`, `WINGMIRROR_COPILOT_HOOKS`, `WINGMIRROR_CURSOR_HOOKS`, `WINGMIRROR_SUPPORT_DIR` | For `hooks install` and `uninstall`: a Claude Code settings file, a Codex hooks file, a Codex config, a GitHub Copilot hooks file (in a `hooks` folder inside a folder that exists), a Cursor hooks file (inside a folder that exists) and a scripts folder other than the real ones. `WINGMIRROR_CURSOR_HOOKS` is also followed by the app itself, so a spare-port run can be kept off the real file, and so are `WINGMIRROR_SETTINGS` and `WINGMIRROR_SUPPORT_DIR` where the app looks to see whether Claude Code is connected, to tell the panel. |
| `WINGMIRROR_AGENT` | For `Wingmirror mcp`: the name the agent has on the panel, in place of the client's own |

The six folders and files given as "for a spare port" are followed by a run on 7317 as well, in place of the real ones. `WINGMIRROR_PANEL_TOKEN`, `WINGMIRROR_TALLY_FILE`, `WINGMIRROR_SESSIONS_FILE`, `WINGMIRROR_LOG_FILE`, `WINGMIRROR_DEMO_DATA` and the three Shopify variables are ignored on 7317.

### The command line

In this reference, `Wingmirror` stands for `"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror"` with the default install, or `swift run Wingmirror` from a checkout. Choose one subcommand at a time.

```
Wingmirror --version                              print the version and exit
Wingmirror hooks install | uninstall | status       Claude Code
Wingmirror hooks install codex | uninstall codex    Codex
Wingmirror hooks install copilot | uninstall copilot    GitHub Copilot
Wingmirror hooks install cursor | uninstall cursor      Cursor
Wingmirror widget new <id> [name]
Wingmirror widget validate <folder>
Wingmirror widget pack <folder>
Wingmirror mcp                                       the MCP server, on standard input and output
Wingmirror diagnostics report <log file>             the diagnostics report made from a log file
```

`hooks install codex` adds the hooks and updates `notify` if the Codex configuration file exists. [Review the hooks in Codex](#2-trust-the-hooks-in-codex) before starting a new session. The five scripts the connections install read `WINGMIRROR_PORT` and default to 7317.

### Tests

`swift test` covers the server's contract, the panel rules, the daily tally, the token scanner, the list of sessions kept across a restart, the reading of the Claude desktop app's records, the watching of Claude Code's own record of a session for a prompt answered at the keyboard, the MCP server driven from the outside, the installers for the four agents, screen placement, the widget kit, the display driver against a stand-in panel, terminal selection, the touch parser, and the diagnostics: what is said of a touch, what the panel may write and how fast, and the report made from a log. `WingmirrorAppTests` covers the app itself where that can be done without a person: the questions the menu asks before it acts and what each says, the menu bar mark with and without its dot, the count of sessions waiting against a bus started for the test, the setup window's wording and its test question, the words for where the panel is and the choices under **Panel On**, finding a session's process, the window that connects a Shopify store, and what an exported layout leaves out. Every bus a test starts takes a free port, never 7317. Three of its tests draw pictures for looking at and are skipped unless `WINGMIRROR_TEST_PICTURES` names a folder. The parsers are pinned to payloads captured from real sessions and the real panel, kept in `Tests/fixtures/` with paths and ids replaced. Those with no capture yet are listed under [Status and known limits](#status-and-known-limits). `WingmirrorShopifyTests` covers the Shopify client against made-up answers in the shapes a real store gave: the fixed queries, both ways of signing in, every refusal and pause, the figures made from the answers, and the provider's pace. No test touches the network or the Keychain.

### The website

The static website lives in `site/`. Edit the landing page in `site/index.html`. For the manual, edit `docs/manual.md`, `docs/widget-authoring.md`, `docs/integrations.md`, `docs/ROADMAP.md` or `tools/site-docs.css`. Register new second-level manual headings in the page list in `tools/make-site-docs.py`. That script uses Python 3 to generate the pages and search index in `site/docs/` and write `site/sitemap.xml`.

Keep the landing page, [Quick start](#quick-start) and [From source](#from-source) in sync. Point visitors to the source and build instructions until a signed and notarised download has been tested.

Run these commands from the repository root and include generated changes with their source files.

```
python3 tools/make-site-docs.py
python3 tools/make-site-docs.py --check
python3 tools/check-site.py
```

CI runs the last two checks offline. The generator checks for stale output and unsupported Markdown. The site check covers local links, fragments, assets, page metadata, the sitemap and the install instructions. Review external references separately to make sure they still open the intended pages.

To preview at `http://127.0.0.1:8000/`, run the following command. Stop the server with Control-C.

```
python3 -m http.server --directory site --bind 127.0.0.1 8000
```

Run `python3 tools/check-site.py --public-source` before deploying the website. This additional network check verifies that GitHub returns the same commit on `main` to a signed-out visitor as your clean checkout. It also checks that the v1.0.1 release is public and stable.

After a deployment, `python3 tools/check-site.py --live` compares the published pages and selected assets on `wingmirror.app` with the local files and checks the missing-page response. It sends no requests to third-party sites.

### Source layout

| Path | What |
| --- | --- |
| `Sources/WingmirrorBus` | The server: sessions and the list of them kept across a restart, held requests, panel rules, the daily tally, static files, the token scanner, the reader of the Claude desktop app's records, the watcher of Claude Code's own session records. No interface of its own. |
| `Sources/WingmirrorPanel` | Screen choice, the widget kit, and `Resources/` with the web app, its SDK and shared backdrop, fonts and built-in widgets |
| `Sources/WingmirrorTouch` | The touch controller: seize, parse, track, and what the diagnostics say of each touch |
| `Sources/WingmirrorDiagnostics` | The diagnostics report, made from the log |
| `Sources/WingmirrorDisplay` | The real panel: DDC/CI, the USB channel, blanking |
| `Sources/WingmirrorHooks` | The Claude Code, Codex, GitHub Copilot and Cursor connections, and their five shell scripts |
| `Sources/WingmirrorTerminal` | Working out how to bring a session's terminal forward |
| `Sources/WingmirrorShopify` | The Shopify client: the fixed queries, the two ways of signing in, reading the answers, the Keychain, and the provider that keeps to Shopify's budget. No interface and no knowledge of the server. |
| `Sources/Wingmirror` | The app: menu, windows, setup, touch delivery, the System and Git figures, the Shopify stores and the window that connects one, the owner's actions, the MCP server, the command line |
| `Tests/` | One folder of tests for each target, `WingmirrorAppTests` for the app among them, and `fixtures`: payloads, reports and readings captured from real sessions and the real panel |
| `tools/` | Hardware probes, demo and replay scripts, the scripts that draw the documentation's pictures and the app's icon, the script that makes the website's docs pages and their stylesheet, the app and release builders, and the script that makes a signing identity for local builds |
| `site/` | The website: the landing page, the stylesheet every page shares and the landing page's own, fonts and pictures, and the docs pages `tools/make-site-docs.py` writes |
| `docs/` | [BUILD_PLAN.md](BUILD_PLAN.md) (design notes and the server's contract), [hardware-probe.md](hardware-probe.md) (what was measured on the Edge), [CONVENTIONS.md](CONVENTIONS.md) (working rules), [widget-authoring.md](widget-authoring.md), [integrations.md](integrations.md) (connecting more coding agents), [ROADMAP.md](ROADMAP.md) (what is not built yet), and the design mockups |

The panel is plain HTML, CSS and JavaScript served by the app, with no build step. The app is one Swift package using Apple frameworks only.

### Making a release

This is a packaging step for maintainers. For a local install, use [From source](#from-source). The following example creates `dist/Wingmirror-1.0.1.dmg` with the app and a link to Applications. A test build stops if a file with that name exists. A distribution build replaces the previous image only after verification. The app is built in a temporary folder, leaving your installed copy alone.

```
tools/make-release.sh 1.0.1
```

The script accepts these environment variables.

| Variable | Effect |
| --- | --- |
| `WINGMIRROR_SIGN_IDENTITY` | A "Developer ID Application: …" name or its hash. The app uses the hardened runtime and the image is signed too. Set this to `-` for an ad hoc app signature without a Keychain lookup. Also read by `tools/make-app.sh`. |
| `WINGMIRROR_NOTARY_PROFILE` | A keychain profile saved with `xcrun notarytool store-credentials`. The image is sent to Apple for notarisation and the ticket is stapled to it. Needs the identity. |
| `WINGMIRROR_BUILD` | The build number. The commit count unless given. |
| `WINGMIRROR_VERSION` | Set by the release script from its version argument. When you run `tools/make-app.sh` directly this overrides the default app version. |

For distribution, use a Developer ID Application identity and a saved Keychain profile. The script checks the signature and team of the app and disk image, hardened runtime, stapled ticket and Gatekeeper before replacing the output. You can repeat the checks with `tools/verify-release.sh dist/Wingmirror-1.0.1.dmg 1.0.1`. Test a fresh installation on a separate Mac before announcing the download.

Without a Developer ID, the image is unsigned and the app uses the local development identity if available, otherwise an ad hoc signature. Keep these builds for local packaging tests. The script prints the image's size and SHA-256 and leaves publication to the maintainer. Developer ID signing, notarisation and first launch on a clean Mac still need [verification](#status-and-known-limits).

## Troubleshooting

### Touch problems

**Touch does nothing, or moves the Mac's pointer.** The menu says why on its Touch line. If Input Monitoring is not allowed, choose **Open Input Monitoring Settings…**, allow Wingmirror, then quit and reopen it: macOS applies the permission when the app next opens. If the line says it is waiting for the touch controller, check the USB-C cable; over HDMI the USB cable must be in too. If it says the panel is not on the Edge, the panel is in a window or on another display and touch is left with macOS: choose **Automatic** under **Panel ▸ Panel On** to put it back. If it says touch needs a Xeneon Edge, none is attached, and the panel is worked with the mouse.

**Touch stopped after a rebuild.** Check the signature in the build output. If it says **signed ad hoc**, [refresh Input Monitoring](#permissions-it-asks-for) for the new copy and reopen it. A [local development identity](#building-from-source) can help with repeated builds.

**The panel does not react while the Mac is locked.** That is meant: it is covered and takes no touches until the Mac is unlocked.

### Sessions that are missing or incomplete

**Weekly usage appears but Session · 5h is missing.** Claude Code can omit either window, including after a reset. **Waiting** means Wingmirror has no current reading. **Reset** means the panel saw the previous window end. Send a message in a connected Claude Code session and check again after the reply. If both rings stay empty, check the status line connection in Setup and whether your plan reports usage. Wingmirror keeps a valid reading through partial updates and shows **0%** only when Claude reports zero. Local token counts cannot tell you how much quota remains.

**Setup says “Installed. Waiting for the first event since launch.”** The connection files are present. Start a new local session and send a prompt. The event time starts fresh when Wingmirror opens, even if cards from an earlier run are visible. A successful **Send Test** checks the panel separately from the agent. If the event time stays empty, follow the instructions for your agent below.

**An agent is missing from Setup.** Launch the agent locally first. The Codex, Copilot and Cursor rows appear when their settings folders exist. For Copilot, check whether the app and your terminal use the same `COPILOT_HOME`.

**A Claude Code session is not on the panel.** Check the menu says "Claude Code: Connected". A session that was already open when you connected may need restarting. A new session appears with its first status line. A session that has sent nothing for ten minutes is taken off, and comes back with its next report; one in the middle of a turn is kept however quiet it is, until its turn stops or it ends, or until its program is no longer running: a session whose terminal was closed mid-turn goes within a minute or so of the ten.

**The panel was empty, or short of a card, after the app was restarted.** Cards are put back from `sessions.json`, which is brought up to date within a couple of seconds of a session changing state and every half minute otherwise. A session is not put back if its time had run out by the time the app opened again, and a file the app cannot read is started afresh, so that the panel fills again as each session next reports. The day's timeline always starts again at the restart.

**A session in the Claude desktop app is not on the panel, or its card went.** Only a session that runs on this Mac can show: one in the cloud or in the desktop app's sandbox never reaches the panel. A local one appears with its first prompt after Claude Code was connected, and its card stays between turns for as long as the desktop app lists the session and has not archived it. If its card goes about two minutes after each turn, the desktop app's records were not found or not understood, which an update to the desktop app can cause; the card still shows while a turn runs.

**A Codex task is not on the panel.** In the order they come up:

- The hooks have not been trusted. Codex runs none until you review them: Settings → Hooks in the desktop app, or `/hooks` in the terminal. Look here again after updating Wingmirror.
- The connection is an old one. If the menu says "Codex: Connected the Old Way" or "Partly Connected", choose **Update Codex Connection…** or **Repair Codex Connection**, then trust the hooks.
- It is a cloud task. Hooks run only for local sessions.
- The session was open before the hooks were added or trusted. It may not report until a new one is started.

**A Codex card has no context figure.** Codex's hooks do not report one.

**A GitHub Copilot session is not on the panel.** The connection has not been tried against a real Copilot install, so the first thing to rule out is that Copilot is not loading or running the hooks:

- Check the menu says "GitHub Copilot: Connected", and start a new session: one that was open before may not have the hooks.
- If Copilot prints "Invalid hook configuration" naming `wingmirror.json` when it starts, it does not accept the file as this version writes it.
- If `COPILOT_HOME` is set in your shell, the file may have gone to `~/.copilot` and not where Copilot looks. Run `"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" hooks install copilot` from that shell.
- In a sandboxed session the hook may not be allowed to read its script or reach the app.

**A Cursor session is not on the panel.** The connection has not been run under a real Cursor session, so the first thing to rule out is that Cursor is not loading or running the hooks:

- Check the menu says "Cursor: Connected", and start a new chat.
- In Cursor, open **Customize**, then **Hooks**: Wingmirror's entries should be listed. The Hooks output channel shows each hook as it runs, and any error in the file. If the file is reported as invalid, every hook in it is off, not only Wingmirror's: choose **Disconnect Cursor** and report it.
- If the hooks are listed and nothing appears, restart Cursor; its reference says that is sometimes needed for a changed file to load.
- A session from Cursor's command line tool appears at its first tool, not when it starts.
- It is a cloud session. Hooks on this Mac do not run there.

**A card does not show what the session is doing.** The line comes from a hook added in a later version. Check the menu does not say "Partly Connected" (choose **Repair Claude Code Connection** if it does), then restart the session: one that was started before the connection was updated does not send it.

**"Claude Code: Partly Connected".** The status line or some of the hooks are missing, or the permission hook still has the ten-minute timeout an earlier version wrote, most often because a newer version of Wingmirror listens for more events, or waits longer, than the version that connected. Choose **Repair Claude Code Connection**. The app also offers this by itself when it opens.

**To see what is arriving.** Whether the app is listening:

```
curl -s http://127.0.0.1:7317/api/health
```

Requests the app refused are in the system log:

```
log show --last 10m --predicate 'subsystem == "app.wingmirror.Wingmirror"'
```

### Approval problems

**A Codex approval needed two taps.** Codex asks twice at the same moment for one request, and the second asking used to need a tap of its own. The two now show as one card and one tap answers both. If it still takes two, the app is older than the fix: update it.

**A card is stuck on "Needs approval" with nothing to tap.** The request ran out of time on the panel and is still open in the terminal, or was answered there. It clears when the tool runs, the turn ends, a new prompt is sent, Claude Code reports that the tools called together have been dealt with or that it is waiting for the next prompt, or the session ends. A request refused at the keyboard, or a turn that was interrupted, used to leave the card behind; both now clear it, provided the connection has this version's hooks (if the menu says "Claude Code: Partly Connected", see [Updating the Claude Code connection](#updating-the-claude-code-connection)). A Claude Code session left waiting with nothing to tap and silent for six hours is taken off. For another agent's session, the card clears when that agent reports another state. If a card says it needs approval after you have answered, or keeps its buttons, the app's own log says what it heard and when: `~/Library/Application Support/Wingmirror/wingmirror.log` has a line for each request held, cleared or lapsed, each notice and each turn, with the tool's name and the state but never a command or a path.

**Approve is grey.** The request has not been shown whole. Tap **Read all** or **Read change** and go to the last page. If the reader says the request is too long to show in full, answer it in the terminal.

**Approve did nothing.** A tap in the moment after the cards moved is ignored on purpose. Tap again. If it happens often, switch on **Record Diagnostics**, and after the next time choose **Copy Diagnostics Report**: its "second tries" say what the first tap came to. See [Diagnostics](#diagnostics).

### Terminal button problems

**It brings the app forward but not the right window.** Tab and window selection works in Terminal and iTerm only, and not for Codex sessions. Where it should work and does not:

- The permission was refused. Allow Wingmirror to control Terminal or iTerm under System Settings, Privacy & Security, Automation.
- The session has not said which terminal it is in. That comes with the status line; a session that was open before the connection was made or updated may need restarting.

### Panel problems

**The panel says "Wingmirror on the Mac is not answering".** The page on the panel cannot reach the app's server. The panel is a page the app itself shows, so this is seen while the app is stopping or starting, if its server has stopped while its window has not, or on a copy of the panel left open in a browser after the app has quit. The cover says how long there has been no answer, and the bar's counts go grey and cannot be pressed, since what they say is only what was last heard. Nothing is lost on the agents' side: a request the app was holding is let go when the app goes, and every agent asks in its own terminal until it is back. The page tries again by itself every few seconds and the cover lifts the moment the app answers, with no reload; sessions come back as they next report, so a quiet one can take a little while. If the cover stays for a minute it says to open Wingmirror on the Mac. If the menu bar icon is there and the cover still is, choose **Reload Panel**, under **Panel** in the menu, and if that does not lift it, quit the app and open it again. The sessions, the day's timeline and any cards agents had posted start again from empty when the app does; the layout, the look and the Figures widget's counts are on disk and come back as they were.

**"Not available: the Edge is not answering".** This is said only while an Edge is attached; with none the line reads "Brightness, blanking and sleep need a Xeneon Edge", which is how things are and not a fault. Brightness and sleep go through the display cable, and the backlight alone through the USB cable when that fails: check both are in. The display-cable route uses a private macOS interface, so a macOS update can switch it off until the app catches up. Everything else keeps working.

**The panel covers a display I need, or I cannot find it.** Open the same copy of Wingmirror in Finder to restore a hidden or minimised panel. The menu bar icon is always reachable: the panel is above the menu bar only on the Edge. Choose **Panel ▸ Panel On ▸ Automatic** or **In a Window**, or **Hide Panel**. If the display that was chosen has been unplugged, the panel is already where Automatic puts it and the menu's second line says so.

**The panel is small, with bands above and below it.** It is on a display that is not 32:9. The panel keeps its shape and sits in the middle; see [Without an Edge](#without-an-edge).

**The panel went dark and a tap does not wake it.** It is asleep, not blanked. Choose **Wake Panel**, under **Display** in the menu.

**The action grid says "Actions file has a problem".** The reason is beside it, naming the entry and the rule. Fix `actions.json` and save it; the last good set of buttons stays until then.

**A card posted by an agent is nowhere to be seen.** Cards show in the Messages widget only. Add it to a page.

### Starting and updating problems

**Git says “Repository not found” or asks for credentials.** Check the HTTPS address against [the source instructions](#from-source). Cloning a public repository over HTTPS requires no GitHub sign-in. If Git asks for a password, cancel and check whether your Git configuration rewrites GitHub URLs.

**Git says the destination already exists.** If the existing `wingmirror` folder is your checkout, open it in Terminal and follow [Updating](#updating). Otherwise choose a different parent folder for the clone.

**The build cannot find Swift, the SDK or a SwiftUI method.** Check `swift --version` and `xcrun --sdk macosx --show-sdk-version` in Terminal. If either fails or the selected SDK is old, check the active developer tools with `xcode-select --print-path` and use a current [Xcode toolchain](#building-from-source).

**The build succeeded but no window opened.** A first build installs the app without launching it. Open it from Terminal with `open "$HOME/Applications/Wingmirror.app"`. Look for the dotted “w” in the menu bar and choose **Setup…**. If the panel is hidden, choose **Show Panel**.

**The previous build is still running.** A rebuild without `--restart` leaves an open app running. Finish pending approvals, choose **Quit Wingmirror**, then reopen the installed copy. The menu shows the running version. To check the version on disk, run `"$HOME/Applications/Wingmirror.app/Contents/MacOS/Wingmirror" --version`. Reconnect MCP clients to pick up the replacement too.

**The installer reports a failed replacement.** Keep the build folder named in the error. If the final signature check fails, the installer attempts to put the previous bundle back. A rollback failure can leave the previous bundle in that folder. Inspect the error before retrying.

**"Wingmirror could not start".** It could not listen on 127.0.0.1:7317. Another copy is usually already running: look for its icon in the menu bar. Otherwise another program has the port:

```
lsof -nP -iTCP:7317 -sTCP:LISTEN
```

**"Could not check for updates".** Wingmirror checks GitHub for published releases. Check the network connection and open the [release page](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.0.1) in your browser. GitHub can temporarily limit update checks. Follow [Updating](#updating) to rebuild from the latest source.

### Shopify problems

**The panel stays on “Fetching the figures”.** After 20 seconds Wingmirror suggests checking your connection and looking for a macOS Keychain prompt behind other windows. With multiple stores, **Next store** switches to another store while you wait. Check that it names the Wingmirror copy you opened before allowing access. Then choose **Check Now** for the store.

The menu says how each store stands under **Shopify**, and the widget says the same in a sentence. While there is a problem the last figures stay up, with their age.

**The store connected but no sales appeared.** Connecting saves access to the store. Add a Shopify widget to the layout and choose **Done** to start updates. See [Agents and Shopify side by side](#agents-and-shopify-side-by-side) for the split view.

**"No store connected".** Choose **Shopify ▸ Connect a Store…** in the menu.

**"Shopify refused the token."** The token is wrong, or has been withdrawn, or the app it came from has been removed from the store. Connect the store again with a token that works; connecting a store that is already listed replaces what was kept for it.

**"The token may not read reports. It needs the read_reports scope."** Add `read_reports` to the app in Shopify (for a Dev Dashboard app, release a version with it and approve the change on the store), then **Check Now**.

**"Shopify refused the app's client ID or secret."** Copy both again from the app's **Settings** in the Dev Dashboard and connect again.

**"Shopify will not give this app a token for this store."** The client ID and secret route works only when the app and the store are in the same Shopify organisation. Use an Admin API access token for a store that is not.

**"Shopify says the store is frozen."** or **"Shopify has no store at this address."** The store's plan has lapsed, or the store has been closed or renamed. Put it right in Shopify, or disconnect it.

**"Shopify asked for a pause."** Too much was asked of the store's analytics in a minute, by this app and anything else using the same token. It carries on by itself when Shopify says it may.

**"Shopify cannot be reached."** The Mac is offline, or Shopify is. The widget shows "as of" and the age of what it has, and carries on by itself.

**A figure shows a dash and "not in yet".** Shopify has not given that figure. Sessions and conversion can arrive some minutes after sales, and a new store may have none for the period before.

**"Nothing is kept to sign in to this store with."** The store is on the list and its Keychain item is not: it was deleted in Keychain Access, or the list came from another Mac. Connect the store again.

**macOS asks whether Wingmirror may use the Keychain.** It asks when a copy of the app that is signed differently from the one that kept the item reads it, as a build of your own does after a release. Allow it, or connect the store again from that copy.

## Status and known limits

Wingmirror is distributed as [source code](#from-source). Hardware testing so far covers one Mac with one Xeneon Edge mounted horizontally. The notes below distinguish hands-on testing from automated checks and features that still need verification.

Seen working on the real panel:

- The panel on the Edge, brightness, blank, sleep and wake.
- The layout editor by touch, drag included, as it first was. The settings area that has since taken its place is under **Not verified**.
- Touch, and approving requests by touch.
- Approving a Claude Code request from the app, on real sessions (Claude Code 2.1.325).
- Codex sessions through its hooks.
- Cards posted over HTTP.
- The look, the logo and the System widget.

Seen working, but not on the Edge by finger: the Shopify widget against one real store with an Admin API access token, drawn off screen in the app's own view, with its figures filling, refreshing and changing between periods.

Limits:

- **Codex.** Its card has no context figure and its token totals are not read. Cloud tasks are not shown. Codex must be told to trust the hooks before it runs them, and may ask again after an update. The Terminal button does not select a Codex session's tab.
- **GitHub Copilot.** Its card shows the session, its state and the tools it has finished, and says when it is waiting for you; the request itself is answered in Copilot. There is no model, no context figure and no helpers line, and a tool shows only once it has finished.
- **Cursor.** Its card shows the session, its model, its state, the tool it is running and the ones it has finished. It does not say when Cursor is waiting at its own prompt, and there is no context figure. With the menu switch on, Deny on the panel refuses a risky shell command; Approve only hands it back to Cursor's own rules.
- **One finger.** The Edge's touch controller stays in single-touch mode on macOS, so there are no gestures. There is no rotation and no calibration; taps at the corners land within about 1% of each edge.
- **Sleep cannot be woken by a tap**, because the Edge switches its touch layer off. The menu can wake it, and so can an agent needing you if that rule is on.
- **Display control uses a private macOS interface** for DDC/CI on Apple Silicon. A macOS update can break it. The input source is never switched.
- **The Terminal button** selects the session's own tab in Terminal and iTerm only. In other terminals it brings the app forward.
- **Sessions in the Claude desktop app.** Local ones only, with no context figure, cost or lines changed, and End session does not stop one. Keeping the card between turns rests on reading the desktop app's own records, which are its private files and can change shape with any update; when they cannot be read, such a session shows only while a turn runs, as it did before.
- **Sleeping on a schedule or after idle time has no control** in the menu or on the panel; see [Sleeping on a schedule or after idle time](#sleeping-on-a-schedule-or-after-idle-time).
- **Token totals are an estimate**: this Mac's Claude Code transcripts only, counted from local midnight.
- **Claude quota.** The weekly and five-hour readings can arrive separately. A missing percentage can appear after the next reply. See [quota troubleshooting](#sessions-that-are-missing-or-incomplete).
- **Reviews and restarts.** Switching pages closes the review. Reopen it from the pending request. Cards can return after a restart, but unanswered requests cannot. Answer them before quitting.
- **One copy at a time.** Wingmirror listens on 127.0.0.1 port 7317. Check the menu bar before starting a second copy. See [startup help](#starting-and-updating-problems).
- **A permission request from a helper** working in the background is held for five minutes (or the time chosen in the menu, from 30 seconds to an hour) before its prompt appears in the terminal, unless it is answered on the panel first. Claude Code offers no way to have both at once for such a helper. A helper working in the foreground does have both at once, but its request leaves the panel after the same time, where it could stay as long as the session's own.
- **A request can be answered from the panel for twelve hours and no longer**, and only while the app keeps running: a request held when the app quits or is restarted is gone from the panel, and is answered in the terminal. A session started before the connection was updated keeps the ten minutes it started with.
- **Showing a session as waiting at its own prompt** is for Claude Code in a terminal only, and rests on the same record of the session as the next item. When the record cannot be read the card shows what the session's hooks last said, as it did before. A session the panel has never heard from has no card to say it on: one sitting at a prompt sends no status line, so a session that was already waiting when the app was first opened appears when it next says something. Codex, GitHub Copilot and Cursor keep no such record that is read.
- **A keyboard answer clearing the card at once** is for Claude Code only, and rests on reading Claude Code's own record of the session (`~/.claude/sessions/<pid>.json`). The fields read are the ones `claude agents --json` reports, but the file is Claude Code's private one and can change shape with any update; when it cannot be read, the card clears when the approved tool finishes, as it did before. It is also left to clear that way when two requests of one session wait together, when one thing is asked twice at once, and for a helper's request. A Claude Code that keeps its files somewhere other than `~/.claude` is not looked for.
- **The editor's keyboard** types unaccented letters, digits and a few marks, and only at the end of what is there: to change the middle of a name, delete back to it.
- **The Git widget follows Claude Code sessions only.** Pull requests are off until switched on in the menu, and need the GitHub CLI installed and signed in.
- **Shopify.** Shopify only; one click for any store is not built; the client ID and secret route has not been run against a real app; with several stores the widget changes between them by a tap on the name, not by a setting. See [Limits](#limits).
- **Changing page closes whatever was open on the page left**: a request opened to read, or an opened session. The request itself is still waiting on its card.
- **The action grid cannot send key presses.**
- **An ad hoc build loses Input Monitoring at every rebuild.**
- **No Intel Macs**, and nothing for Windows or Linux.

Not verified:

- **The panel on any display but the Edge.** Panel On, the panel full screen on another display, the window that can be resized and remembers where it was, and the panel sitting in the middle of a display of another shape are covered by tests with made-up displays and by pictures drawn off screen at 1920 × 1080, 1920 × 480, 3440 × 1440 and 1728 × 1117, with a press sent to where a button was drawn. Nobody has chosen a display in the real menu, seen the question asked before the main display is covered, clicked the panel on another display with a real mouse, or unplugged a chosen display.
- **MCP with a real client.** The server is written from the specification and is tested from the outside, by a test that starts the program and speaks the protocol to it; no real client has been connected to it.
- **The action grid's `open` and `shortcut` kinds.** An action was run through a test instance; these two kinds have not been tried from the panel.
- **Signing with a Developer ID and notarising.** The scripts are written for both; neither is recorded as having been run with a real identity.
- **Waking the panel by rule.** Wake When an Agent Needs You is covered by tests of the rules; waking a sleeping panel this way is not recorded as checked on the hardware.
- **Codex's hook events against captured ones.** The field names are from Codex's hooks reference. Sessions have been seen working; no payload has been captured as a fixture, and whether Codex honours hooks marked asynchronous has not been measured.
- **The GitHub Copilot connection, all of it at run time.** Copilot was not installed on the Mac it was written on. The hooks file, the event names and the fields are from GitHub's hooks reference as read on 17 Nov 2026, and the tests post made-up events in the documented shapes. Not known: whether Copilot loads the file and runs the hooks without being asked to trust anything, whether the notification names its session the same way the other events do, what a tool's arguments look like, and how the hooks behave in a sandboxed session.
- **The Cursor connection, all of it at run time.** Cursor was installed on the Mac it was written on (the editor 3.30.14 and the command line tool 2026.01.23), but no Cursor session was run with the hooks in place: its real hooks file was not touched and nothing was posted to a live panel. What is known comes from Cursor's hooks reference as read on 18 Nov 2026 and from reading the code of those two programs: the file's layout, the event names both accept, that an unknown name or a malformed entry turns the whole file off, that a hook which prints nothing gives no answer, that only a refusal and a request to ask are acted on for a shell command, and that HTTP hooks in Claude Code's settings are passed over. The installer was run from the command line against a file of the same content in a temporary folder, and the script against a bus started for the tests. Not seen: any event as a real Cursor sends it, when a session is said to start and end, whether a subagent's tools carry the parent's conversation id, what a file edit's input looks like, and what Cursor shows after Approve.
- **Sessions in the Claude desktop app, beyond one.** That its hooks reach the panel, that it has no status line, and that its program is ended about two minutes after each turn and started again under the same id were seen with one session on one Mac. The record's layout was read from the ten records on that Mac. Keeping the card between turns, and taking it away on archiving, are covered by tests against a record with its contents replaced; neither has been watched on the real panel. Not known: whether the id stays the same after the desktop app is restarted or the session is compacted (a new id would be a new card, and the old one would go within half a minute), and whether a turn that is interrupted is followed by the same end.
- **Cards put back after a restart, on the real panel.** Covered by tests and by stopping and starting the app on a spare port with made-up sessions. Not yet watched on the Edge with real sessions: the card that says it was working when the app restarted, and how soon real sessions take their cards up again.
- **A keyboard answer clearing the card at once, on the real panel and in the Claude desktop app.** Measured with a real Claude Code 2.1.334 session in a terminal against a bus on a spare port (0.23 seconds from the key to the card clearing, where it had been the 12.9 seconds the command ran), and covered by tests for every case in which it must do nothing. Not yet watched on the Edge. For a session in the Claude desktop app it is not known whether Claude Code's record says a prompt is open while the desktop app shows it; nothing was run there.
- **The whole of the twelve-hour hold, and a Mac that sleeps in the middle of one.** Claude Code's reference names no largest timeout for a hook (read 3 Dec 2026). With a real Claude Code 2.1.335 session against a bus on a spare port, a request held for 774 seconds was approved from the bus and its command ran, while a session left on the ten-minute timeout hung up at 600 seconds with its prompt still open. Twelve hours has not been waited out. The hold is timed by the clock on the wall, so time asleep counts towards it, and a request Claude Code has given up on is shown as waiting in the terminal by the session's record; neither was watched across a real sleep, and whether Claude Code's own timeout counts time asleep is not known.
- **A waiting session saying so, on the real panel.** Seen with real Claude Code 2.1.335 sessions against a bus on a spare port, by the state the bus reports and not by eye on the Edge. Sessions in the Claude desktop app have a record too, but whether it says a prompt is open while the desktop app shows one has not been seen.
- **The two newest Claude Code hooks**, `PostToolBatch` and `SubagentStop`. Their field names are from the reference, not from a capture.
- **The helpers line on a real session.** It is built from the documented fields and tested against made-up events; the tool-start fixture is derived from a captured tool-finish payload, not captured itself. A helper's permission request was seen on a real session (3 Dec, Claude Code 2.1.335) and one is kept as a fixture.
- **The reader's handling of edits and new files against a captured request.** The field names are from Claude Code's documented tools.
- **Questions from agents** answered by touch on the real panel. They are covered by tests against made-up requests.
- **Keeping cards in place and arranging them by hand** has had little use.
- **The newest parts on the Edge itself.** The empty space's slow pictures, the time left on a request and its draining bar, the decision lines, Hide card's Undo and the bar's hidden count, the Figures widget, the ambient page arranged from the settings area, the cover for when the app is not answering, and the setup window's test question were built and checked in a browser and in the app's own web view off screen, with made-up sessions. None has been watched on the panel by a person with a finger, and what the slow pictures cost the Mac has been measured in a browser only.
- **The settings area by touch.** Layout, Widgets, Look, Display and Pages, with Undo, the keyboard and the ambient page's board, were walked off screen with taps and drags sent the way a touch is delivered, at all three text sizes, both places for the bar and all three themes. The pull requests that built them do not record any of it as tried by finger on the Edge, and how the panels slide has not been watched.
- **Anything that moves.** The opening, the effects when a request is answered, the five ways of saying an agent needs you and the reminder, and Guildhall's glow and embers were posed as stills at set moments, or proved by made-up events to happen once and to be in the way of nothing. None has been watched running on the panel, and nor has the ambient clock holding still for longer than a picture takes.
- **Widgets resting while they cannot be seen.** That the slow pictures stop under the ambient page, the covers and the settings area was counted in a browser. A panel drawn off screen by the app runs no frames, so it has not been counted there, and it has not been watched on the Edge.
- **An ambient page that was asked for staying while sessions work.** Built; the rule has not been watched on a panel.
- **Shopify setup across different Macs.** The connection window has automated coverage with a temporary credential store. Check Keychain access after rebuilding.
- **Diagnostics from the menu.** What is recorded, how fast, and the report made from a log are covered by tests. Record Diagnostics, Copy Diagnostics Report and Reveal Log in Finder are not recorded as chosen in the real menu by anyone.
- **What only a click on the Mac can show.** The dot beside the menu bar mark, the questions asked before Disconnect, Remove Logo, Import Layout… and Reset Picture, a real import and the copy it keeps of the layout it replaced, Export Layout… through its dialog, and the file chooser opening for **Choose on the Mac…** are covered by tests of what they say and decide, not by anyone clicking them. The setup window's Connect buttons were not pressed when it was built, since they change the real settings files.
- **End session, and Terminal from the Approvals widget.** Read through and tested as far as the bus; not pressed on a real session since the opened session was redrawn.
- **The Git widget and its pull requests.** The real readings have not been compared with git by hand, and the roll-up of checks is not pinned to a captured reply from `gh`. The System widget's figures have not been compared with Activity Monitor.
- **The USB brightness fallback on an HDMI link.** The code is there; no HDMI link was available to try it on.
- **Sleep held for hours.** It has been held for minutes.
- **Sleeping on a schedule or after idle time when set by editing the file.** The rules are covered by tests; the file route has not been tried on the hardware.
- **Token totals against Claude Code's own figures.**
- **The plan's count of touch accuracy** (20 taps on each of six targets) is not recorded as done.
- **Distribution on a clean Mac.** The public release contains source code. Developer ID signing, notarisation and installation of a prebuilt copy still need verification.
- **Vertical mounting.**
- **Any Mac, any Edge and any Claude Code or Codex version other than the ones it was built on.** Claude Code, Codex, GitHub Copilot and Cursor change their hook formats over time; when that happens a connection can stop reporting until the app is updated.

## Licence

MIT. See [LICENSE](../LICENSE).

### Fonts

The panel uses Barlow, Barlow Semi Condensed and JetBrains Mono, bundled unmodified in `Sources/WingmirrorPanel/Resources/web/fonts/` under the SIL Open Font License 1.1; each family's licence file sits beside it. The website uses Doto, IBM Plex Sans and IBM Plex Mono, in `site/fonts/` under the same licence and with their licence files beside them.

### Not affiliated

Wingmirror is an independent project. It is not made, endorsed or supported by Corsair, by Shopify or by the makers of Claude Code, Codex, GitHub Copilot or Cursor. Xeneon Edge, Shopify, Claude Code, Codex, GitHub Copilot and Cursor are named only to say what it works with, and belong to their owners.
