# Wingmirror · v1.1 preview

Wingmirror is a free Mac app designed for the Corsair Xeneon Edge touchscreen. When Claude Code or Codex needs permission to edit a file or run a command, glance down, review the request and tap **Approve** or **Deny**. Your pointer stays in place on your main screen.

[Website](https://wingmirror.app/) · [22-second tour](https://wingmirror.app/#panel) · [Preview setup](docs/manual.md#from-source) · [Stable release notes](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.0.1)

![Wingmirror showing four sample coding sessions with a request for approval and a question](docs/images/panel-attention.png)

The display is optional. Use a mouse or trackpad in a Mac window, or [set up touch on the Edge](docs/manual.md#corsair-xeneon-edge). We plan to [support more touchscreens](docs/ROADMAP.md) in future. Wingmirror runs on Apple silicon Macs with macOS 14 or later.

## Try the integrations

For everyday use, [download the stable Wingmirror 1.0.1 app](https://github.com/ecomlabsio/wingmirror-mac/releases/download/v1.0.1/Wingmirror-1.0.1.dmg) or [read the installation guide](https://wingmirror.app/docs/install/). This preview adds the following connections. Approvals stay in the original apps.

- [ChatGPT Dot and Grok Bot](docs/assistant-progress.md#report-tasks-without-asking-every-time) can report local tasks after you save an instruction. We tested one task each with Dot and the primary Grok Bot on one Mac. Both cards changed from **Running** to **Done**. Reports can be missed. Wingmirror cannot monitor cloud chats.
- [Grok Build](docs/grok-build.md) showed a live terminal session as idle. We’ve tested the other states with simulated events.
- [Claude Duet](docs/assistant-progress.md#grok-bot-and-claude-duet) has an optional shortcut. We haven’t verified a handoff with a live account.

## Quick start

**The v1.1 preview is available as source code only.** To build it, install a current version of Xcode or the matching Command Line Tools with the macOS SDK. Quit Wingmirror first. The two versions share settings and only one can run at a time. In Terminal, run these commands from your projects folder. The preview stays in its own folder.

```sh
git clone --branch preview/v1.1 https://github.com/ecomlabsio/wingmirror-mac.git wingmirror-preview &&
cd wingmirror-preview &&
tools/make-app.sh "$PWD/dist" &&
open "$PWD/dist/Wingmirror.app"
```

1. Open the dotted **w** in the menu bar. Choose **Show Demo** to try a review with sample data. No account, agent or store is needed.
2. Choose **Exit Demo**, open **Setup…** and use **Send Test** to check the panel.
3. In Setup, review what will change and choose **Connect** for your coding tool. For Codex, [review and trust the hooks](docs/manual.md#2-trust-the-hooks-in-codex) before starting a new session.
4. Start a local session in your coding tool and send a prompt. Look for its card on the **Agents** page.

[Update the preview](docs/manual.md#updating) or [remove it and stop assistant reports](docs/manual.md#removing-it).

## What works

- **Claude Code and Codex** can show local sessions and send requests for review.
- **GitHub Copilot and Cursor** have experimental activity monitoring. Both still need verification with live sessions.
- **Multiple-choice questions** need a tool that uses the optional [HTTP or MCP connection](docs/manual.md#other-agents). Connecting Claude Code or Codex alone enables permission requests.
- **Widgets** can show messages, pull requests, Mac performance and Shopify sales.

Treat panel decisions like terminal prompts. Approving a live request can run a real command. [Review local data, network access and permissions](docs/manual.md#privacy-and-security) before connecting tools.

## Known limits and support

Changing pages closes an open review. Reopen it on the Agents page. Claude Code can report a weekly quota without a five-hour reading. [See preview limits and test results](docs/manual.md#status-and-known-limits) and [what’s planned](docs/ROADMAP.md).

- [Read the preview manual](docs/manual.md) or [search the stable guide](https://wingmirror.app/docs/).
- [Troubleshoot a missing session](docs/manual.md#troubleshooting) or [search existing reports](https://github.com/ecomlabsio/wingmirror-mac/issues).
- [Report a bug on GitHub](https://github.com/ecomlabsio/wingmirror-mac/issues/new?template=bug_report.md). Reports are public. Use **Show Demo** for screenshots and leave out private details.
- [Report a security concern privately](https://github.com/ecomlabsio/wingmirror-mac/security/advisories/new).
- [Build and test](docs/manual.md#building-from-source) · [Write a widget](docs/widget-authoring.md) · [Contribute](CONTRIBUTING.md)

## About

Wingmirror is built and maintained by [ecomlabs](https://ecomlabs.io/). Visit [wingmirror.app](https://wingmirror.app/) for the tour, setup guides and release notes.

© 2026 Ecomlabs. Released under the [MIT licence](LICENSE).
