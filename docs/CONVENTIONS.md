# Conventions

Working rules for this repository. `docs/BUILD_PLAN.md` is the design and its decisions; this file is how changes are made.

- Swift Package Manager only; `swift build` must pass with zero warnings before every commit.
- No third-party dependencies unless BUILD_PLAN.md names them; open an issue before adding one. The DDC slice in WingmirrorDisplay is our own code against the private IOAVService API; EdgeLine (GPL-3.0), m1ddc and xeneonctl are references for facts only, and no code is copied from them.
- The bus contract in BUILD_PLAN.md is the source of truth; if it needs to change, change the doc in the same commit.
- Every parser is pinned to a fixture captured from the real installation or panel where one has been captured: Claude Code's status line and hooks, its transcripts, its own record of a running session, the Claude desktop app's session record, the DDC capabilities and values, the Corsair channel, the touch reports, and Shopify's answers. Never invent a field name or a VCP value. Where no capture exists yet (Codex's, GitHub Copilot's and Cursor's hook events, and Claude Code's `PostToolBatch`, `SubagentStop` and `PreToolUse`), the fields are the ones the tool's own reference names, the tests post made-up events in the documented shapes, and the manual’s "Not verified" list says so until a capture replaces them. Capture first when you can.
- Touch code lives in its own target with a menubar switch, on by default, and must not be imported by the panel or bus targets.
- Display code never writes VCP 0x60 (input source) or colour gain; every write is clamped to the maximum the panel reported; all DDC I/O runs on one serial background queue.
- Hooks are installed by WingmirrorHooks, which backs up and merges; it never overwrites `~/.claude/settings.json`, `~/.codex/hooks.json`, `~/.codex/config.toml` or `~/.cursor/hooks.json` wholesale, and takes out only its own entries. GitHub Copilot reads every file in its hooks folder, so there the connection is one file of Wingmirror's own, `~/.copilot/hooks/wingmirror.json`, written whole.
- Nothing binds to any interface other than 127.0.0.1.
- The Shopify client only reads: it sends the fixed queries in `ShopifyQuery` and nothing else, to the store's own address and nowhere else. A new figure is a new case there, run once against a real store and pinned to a made-up fixture in its shape; never a mutation. A store's secret lives in the Keychain alone, and nothing from a request or an answer is logged. No real store's name, address or figures in any committed file.
- The default look matches docs/mockups/ at 2560x720; buttons get smaller with the finer type sizes but no touch target is ever under 64x64 px on the glass, and nothing scrolls.
- Everything on the panel that shows what the agents, the Mac or a store are doing is a widget in a sandboxed iframe using the wm SDK, as specified under Widget model, the bar included. The host page draws only what no widget may: the settings area, the opening, the covers (locked, blanked, not answering), the page's background and the part of an effect that crosses the whole panel.
- Widgets and agents can never define actions; actions exist only in local config and in manifests the user installed.
- Develop and test the panel on a spare port (`WINGMIRROR_PORT=7399`) with made-up sessions. Port 7317 receives real permission requests from every open session, and a stray click there approves a real command.
- Commits: one change per commit, made once `swift build --build-tests` has no warnings and `swift test` passes. History is not rewritten.
- The docs pages under `site/docs` are written by `tools/make-site-docs.py` from the manual and three files in `docs/`. After changing any of them, run it and commit what it writes in the same commit; `tools/make-site-docs.py --check` must pass, and the checks run it.
- No unit serial numbers in any committed file.
- A change that can only be proved on the Edge itself says so, with exactly what needs running on the hardware.
- Hardware writes: the Corsair control device (0x1b1c:0x1d0d) and the touch controller (0x27c0:0x0859) may be written to. Never write VCP 0x60. Leave the Prolific USB-I2C device (0x067b:0x2360) alone.
