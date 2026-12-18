# Wingmirror

Wingmirror is a free Mac app designed for the Corsair Xeneon Edge touchscreen. When Claude Code or Codex needs permission to edit a file or run a command, glance down, review the request and tap **Approve** or **Deny**. Your pointer stays in place on your main screen.

**[Download for Mac](https://github.com/ecomlabsio/wingmirror-mac/releases/download/v1.1.0/Wingmirror-1.1.0.dmg)** · [Website](https://wingmirror.app/) · [22-second tour](https://wingmirror.app/#panel) · [Setup guide](https://wingmirror.app/docs/install/) · [Release notes](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.1.0)

![Wingmirror showing four sample coding sessions with a request for approval and a question](docs/images/panel-attention.png)

The display is optional. Use a mouse or trackpad in a Mac window, or [set up touch on the Edge](docs/manual.md#corsair-xeneon-edge). We plan to [support more touchscreens](docs/ROADMAP.md) in future. Wingmirror runs on Apple silicon Macs with macOS 14 or later.

## Quick start

[Download Wingmirror 1.1.0](https://github.com/ecomlabsio/wingmirror-mac/releases/download/v1.1.0/Wingmirror-1.1.0.dmg) · [SHA-256 checksum](https://github.com/ecomlabsio/wingmirror-mac/releases/download/v1.1.0/Wingmirror-1.1.0.dmg.sha256)

Quit any running copy. Open the downloaded disk image, drag **Wingmirror** to **Applications**, eject the disk image and open Wingmirror from Applications. The app is signed and notarised. No Xcode or Terminal required.

1. Open the dotted **w** in the menu bar. Choose **Show Demo** to try a review with sample data. No account, agent or store is needed.
2. Choose **Exit Demo**, open **Setup…** and use **Send Test** to check the panel.
3. In Setup, review what will change and choose **Connect** for your coding tool. For Codex, [review and trust the hooks](docs/manual.md#2-trust-the-hooks-in-codex) before starting a new session.
4. Start a local session in your coding tool and send a prompt. Look for its card on the **Agents** page.

Already installed? Follow the [update instructions](https://wingmirror.app/docs/files/#updating).

**New in 1.1.0** · Live backgrounds, three motion settings and optional assistant updates. [See all changes](CHANGELOG.md).

**Performance** · Choose **Edit → Display → Motion**. Normal gives the smoothest movement. Low Power used about 31% less CPU in a short [Mac Studio and Xeneon Edge test](docs/PERFORMANCE.md). Off holds the background still while cards, clocks and approvals keep updating.

## Build from source

If you prefer to build Wingmirror, install a current version of Xcode or the matching Command Line Tools with the macOS SDK. For a first build, run these commands in Terminal from your projects folder.

```sh
git clone https://github.com/ecomlabsio/wingmirror-mac.git &&
cd wingmirror-mac &&
tools/make-app.sh &&
open "$HOME/Applications/Wingmirror.app"
```

This installs the app in `~/Applications`. Quit any other copy first. Both copies share settings.

## What works

- **Claude Code and Codex** can show local sessions and send requests for review.
- **GitHub Copilot and Cursor** have experimental activity monitoring. Both still need verification with live sessions.
- **[Grok Build](docs/grok-build.md)** can show local terminal sessions. **[Dot and Grok Bot](docs/assistant-progress.md)** can send task reports when they follow a saved instruction. These connections are experimental. Answer prompts in the original apps.
- **Multiple-choice questions** need a tool that uses the optional [HTTP or MCP connection](docs/manual.md#other-agents). Connecting Claude Code or Codex alone enables permission requests.
- **Widgets** can show messages, pull requests, Mac performance and Shopify sales.

Treat panel decisions like terminal prompts. Approving a live request can run a real command. [Review local data, network access and permissions](https://wingmirror.app/docs/privacy/) before connecting tools.

## Known limits and support

Changing pages closes an open review. Reopen it on the Agents page. Claude Code can report a weekly quota without a five-hour reading. [See all known limits](https://wingmirror.app/docs/status/) and [what’s planned](docs/ROADMAP.md).

- [Search the manual](https://wingmirror.app/docs/) or [read it offline](docs/manual.md).
- [Troubleshoot a missing session](https://wingmirror.app/docs/troubleshooting/) or [search existing reports](https://github.com/ecomlabsio/wingmirror-mac/issues).
- [Report a bug on GitHub](https://github.com/ecomlabsio/wingmirror-mac/issues/new?template=bug_report.md). Reports are public. Use **Show Demo** for screenshots and leave out private details.
- [Report a security concern privately](https://github.com/ecomlabsio/wingmirror-mac/security/advisories/new).
- [Build and test](https://wingmirror.app/docs/building/) · [Write a widget](docs/widget-authoring.md) · [Contribute](CONTRIBUTING.md)

## About

Wingmirror is built and maintained by [ecomlabs](https://ecomlabs.io/). Visit [wingmirror.app](https://wingmirror.app/) for the tour, setup guides and release notes.

© 2026 Ecomlabs. Released under the [MIT licence](LICENSE).
