# Wingmirror changelog

[Download for Mac](https://wingmirror.app/#install) · [Update an existing copy](https://wingmirror.app/docs/files/#updating) · [Known limits](https://wingmirror.app/docs/status/)

## [1.1.0](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.1.0) · 18 December 2026

- Try Silk with Sunset on the Ambient page. Choose from five palettes and set **Motion** to **Normal**, **Low Power** or **Off** under **Edit → Display**. Normal is the default. If you previously switched off moving backgrounds, they stay off.
- Flow follows the display’s refresh clock to keep movement even when a card update runs late. The Agents page draws only the area around empty slots. A full grid pauses the background.
- Live updates refresh the affected card. Wingmirror avoids repeating work when saving sessions and preparing the timeline. [See how we measured CPU use](docs/PERFORMANCE.md).
- Connect [Grok Build](docs/grok-build.md) for local session status. Try [Assistant Updates](docs/assistant-progress.md) to see messages, set up task reporting from Dot and Grok Bot or add shortcuts for ChatGPT, Grok Bot and Claude Duet. These integrations are experimental. They leave approvals with the original app.

## [1.0.2](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.0.2) · 17 December 2026

- Moving backgrounds redraw less often, and the panel skips unnecessary updates while idle. Covered widgets pause their animations.
- Animations and moving backgrounds are on by default. For a still background, go to **Edit → Look → Effects**, switch off **Animate backdrops**, then tap **Done**. Alerts, clocks and session updates keep working.
- Turn off **Effects** for less motion throughout the panel. Wingmirror also respects **Reduce Motion** in macOS.

## [1.0.1](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.0.1) · 16 December 2026

- Reopen Wingmirror in Finder to bring back a hidden or minimised panel.
- Setup explains when the Edge needs a different display setting, USB connection or touch permission.
- Test windows on spare ports keep live connections and login settings separate.
- Switch Shopify stores while one is loading. A slow refresh suggests checking your connection and looking for a Keychain prompt. The rolling week is labelled **7 days**.
- The rail loads a saved logo on the first panel update.

## [1.0.0](https://github.com/ecomlabsio/wingmirror-mac/releases/tag/v1.0.0) · 16 December 2026

- First stable source release of Wingmirror for Mac.
