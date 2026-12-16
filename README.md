# Wingmirror

Wingmirror is a free Mac app that brings your AI coding tasks into one window. When Claude Code or Codex pauses to ask a question or change a file, you can see what it needs, review the change and answer from the panel.

[Website](https://wingmirror.app/) · [22-second tour](https://wingmirror.app/#panel) · [Setup guide](https://wingmirror.app/docs/install/) · [Release notes](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.0.1)

![Wingmirror showing four sample coding sessions with a request for approval and a question](docs/images/panel-attention.png)

Use a window on any display, or tap the panel on a Corsair Xeneon Edge. A second screen is optional. The app is free and runs locally on Apple silicon Macs with macOS 14 or later.

## Quick start

Install a current Xcode or its matching Command Line Tools with the macOS SDK. For a first install, run these commands in Terminal from your projects folder.

```sh
git clone https://github.com/ecomlabsio/wingmirror-mac.git &&
cd wingmirror-mac &&
tools/make-app.sh &&
open "$HOME/Applications/Wingmirror.app"
```

1. Open the dotted **w** in the menu bar. Choose **Show Demo** to try a review with sample data. No account, agent or store is needed.
2. Choose **Exit Demo**, open **Setup…** and use **Send Test** to check the panel.
3. Read the settings changes for your agent before connecting it. Start a new local session. For Codex, [review and trust the hooks](https://wingmirror.app/docs/codex/).

Already installed? Follow the [update instructions](https://wingmirror.app/docs/files/#updating).

## What works

- **Claude Code and Codex** can show local sessions and send requests for review.
- **GitHub Copilot and Cursor** have experimental activity monitoring. Both still need verification with live sessions.
- **Other tools** can post [status updates and messages](https://wingmirror.app/docs/other-agents/) over loopback. Optional widgets show pull requests, Mac performance and Shopify sales.

Treat panel decisions like terminal prompts. Approving a live request can run a real command. [Review local data, network access and permissions](https://wingmirror.app/docs/privacy/) before connecting tools.

## Known limits and support

Changing pages closes an open review. Reopen it on the Agents page. Claude Code can report a weekly quota without a five-hour reading. [See all known limits](https://wingmirror.app/docs/status/) and [what’s planned for v1.1](docs/ROADMAP.md). The [v1.1 preview](https://github.com/ecomlabsio/wingmirror-mac/tree/preview/v1.1) is available separately for testing.

- [Search the manual](https://wingmirror.app/docs/) or [read it offline](docs/manual.md).
- [Troubleshoot a missing session](https://wingmirror.app/docs/troubleshooting/) or [report an issue](https://github.com/ecomlabsio/wingmirror-mac/issues). Use Show Demo for screenshots and redact private data.
- [Build and test](https://wingmirror.app/docs/building/) · [Write a widget](docs/widget-authoring.md) · [Contribute](CONTRIBUTING.md)

## About

Wingmirror is built and maintained by [ecomlabs](https://ecomlabs.io/). Visit [wingmirror.app](https://wingmirror.app/) for the tour, setup guides and release notes.

© 2026 Ecomlabs. Released under the [MIT licence](LICENSE).
