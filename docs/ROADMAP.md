# Roadmap

You can [build Wingmirror from source](manual.md#from-source) today. This roadmap lists possible improvements and checks that still need real hardware or agent sessions. See [Status and known limits](manual.md#status-and-known-limits) for what has been tested.

## Next after v1.0.1

1. **Offer a Mac download.** Sign with Developer ID, notarise with Apple and verify first launch, updates and removal on a clean Mac.
2. **Keep reviews open.** Restore the review and reading position when returning to the Agents page. Close it if the request has already been answered or expired.
3. **Verify Copilot and Cursor.** Compare panel events with real sessions and turn anonymised examples into repeatable tests.

The sections below cover longer-term ideas and the hardware checks still to run.

## v1.1 integration work

Try the [separate v1.1 preview](https://github.com/ecomlabsio/wingmirror-mac/tree/preview/v1.1) if you want to help test these integrations. They have been exercised with sample events. We still need live tests with each provider. Quit the stable app before opening the preview.

- **ChatGPT Dot** can send short progress updates through a local skill on a connected Mac. Messages expire automatically after five or ten minutes. Decisions stay in ChatGPT.
- **Grok Build** provides hooks for local terminal sessions. The preview follows running and idle states until the session ends. Grok keeps its permission prompts.
- **Grok Bot and Claude Duet** run work in the cloud. The preview offers launch buttons and can display explicit reports from local tasks. Wingmirror cannot see their full activity feeds.

## More coding agents

Claude Code, Codex, GitHub Copilot and Cursor have built-in connections. The [integration guide](integrations.md) covers three candidates for additional connections.

- **Gemini CLI** would need an installer that merges settings and a script that translates hook events into Wingmirror sessions and requests.
- **OpenCode** would need a small plugin. Its plugin interface has recently changed.
- **Grok Build** has a hook format similar to the existing integrations.

For now, the guide includes untested examples that use the [local HTTP API](manual.md#other-agents).

The Copilot and Cursor connections still need testing with real sessions. The MCP server also needs testing with a real client.

## Release

- **Packaging.** The [packaging script](manual.md#making-a-release) builds a disk image for the distribution checks.
- **Updates.** The app checks GitHub for published releases. Source users can [update from their checkout](manual.md#updating). Installing a future release directly from the app is a possible later improvement.

## The panel

- **Keeping a page's widgets when the page is left.** A page's widgets are taken down when the page is left and made again when it is shown, which closes an open reader or an opened session. A widget is told when it is covered and when it is shown again (`wm.onSeen`), so a frame could be kept alive across pages and rest while another page is on show.
- **Taking a new layout in place.** A layout changed from outside the panel (Import Layout…, or a logo chosen from the menu) is taken by loading the page again. Taking it in place would keep whatever is open.
- **More of a long list in the Approvals and Messages widgets.** Approvals shows the oldest requests that fit and their number, with no way to the rest but answering; a tall Messages widget leaves room under its three cards.
- **A label too long for a small action button** is still broken across two lines once it is at 22 px.
- **A control for sleeping on a schedule or after idle time.** The two rules exist and are set by editing `display-rules.json`; nothing in the menu or on the panel sets them.
- **More than one finger.** The Edge's touch controller stays in single-touch mode on macOS, so there are no gestures; rotation and calibration were left out with it.

## Shopify

- **Connecting any store with one click.** A store is connected with an Admin API access token or with the client ID and secret of an app of your own.
- **The client ID and secret route against a real app**, and a store whose timezone is hours from UTC: both are built and neither has been seen.
- **Choosing the store in the widget's settings.** With several stores a widget changes between them by a tap on the store's name.

## Other agents' figures

- **Codex's context and token totals.** Nothing its hooks send carries either; its token totals are not read from its own files.
- **The Git widget for sessions other than Claude Code's.** It follows the folders Claude Code sessions work in.

## To check on the Edge

Built and checked off screen, with made-up sessions; none has been watched on the panel with a finger:

- The Agents widget's empty space: how it looks on the glass, and what it costs the Mac there.
- That the picture in that space rests under the ambient page, the blanked panel, the lock and the settings area in the app's own web view. It was counted in a browser; a panel drawn off screen is a hidden page, where nothing moves to be counted.
- The time left on a request and the bar that drains, the decision lines, Hide card's Undo and the bar's hidden count.
- The Figures widget against a real fortnight, and its settings by touch.
- Arranging the ambient page from the settings area, and the page coming by itself.
- The cover for when the app is not answering, and the bar going grey.
- Setup's test question, tapped on the panel.
- The dot beside the menu bar mark and each question the menu asks before it acts, by clicking them.
- The settings area by finger: Layout, Widgets, Look, Display and Pages, the keyboard, and how its panels slide.
- Whatever moves: the opening, the effects when a request is answered, the ways an agent needing you is said, Guildhall's glow and embers.
- An ambient page that was asked for staying up while sessions work.
- The Shopify widget by finger, and a store connected through the menu and its window.
- Cards coming back after a restart with real sessions, and a session from the Claude desktop app keeping its card between turns.

To check by hand on a Mac, with or without an Edge: the panel on another display chosen under Panel On, the question asked before the main display is covered, the window resized and found again where it was left, and a chosen display unplugged.

## Smaller things

- Capturing real hook payloads from each connected agent as test fixtures, in place of ones written from documentation. Codex's finished-tool event in particular: if it says how long the tool ran, as Claude Code's does, an answer given at the keyboard can be timed to when it was given.
