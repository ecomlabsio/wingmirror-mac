# Mockups

Open any of these HTML files directly in a browser. The three panel layouts are 2560 × 720 pixels. The wordmark sheet is 2560 × 480. Zoom out to fit a smaller screen.

These static examples show the original layouts with sample sessions and usage figures. The **Approve** button in Attention changes colour while pressed. The pages run no scripts, send no decisions and need no running app.

| File | State |
| --- | --- |
| [calm.html](calm.html) | Four agents running without any pending requests |
| [attention.html](attention.html) | A permission request and a question beside two smaller session cards |
| [overview.html](overview.html) | Sample quota, token counts and activity |
| [wordmark.html](wordmark.html) | The wordmark and its proportions |

## Tokens

The measurements below describe the mockups. The current Agents widget supports 3, 4, 5, 6 or 8 columns, adjustable text sizes and custom themes. Its touch targets can be as small as 64 px. For current widget values, use the custom properties in [tokens.css](../../Sources/WingmirrorPanel/Resources/web/tokens.css) or `wm.ready()` for canvas drawing.

### Colour

| Token | Value | Used for |
| --- | --- | --- |
| `bg` | `#0B0C0E` | Panel background; text on the accent |
| `surface` | `#15171B` | Selected tab in the rail |
| `track` | `#1C1F24` | Empty part of a meter |
| `line` | `#262A30` | Dividers and quiet card borders |
| `border` | `#3A3F47` | Secondary button outline |
| `mark` | `#4A4F57` | Wordmark rule |
| `dim` | `#7B818A` | Tertiary text, demoted cards |
| `muted` | `#A3A8B0` | Labels, secondary text |
| `fg` | `#F4F5F7` | Primary text, meters, primary outlines |
| `accent` | `#FFB020` | "Needs you": the only colour on the panel |
| `accent-pressed` | `#FFD27A` | Accent button while pressed |

One accent, and it means one thing. A calm panel is entirely greyscale.

### Type

| Role | Family | Notes |
| --- | --- | --- |
| Text and project names | Barlow 400 / 500 / 600 | Project name 60 px / 600, tracking -0.01em |
| Labels and buttons | Barlow Semi Condensed 600 | Uppercase, tracking 0.1em (0.06em on 40 px buttons) |
| Numbers, commands, model lines | JetBrains Mono 400 / 500 | Tabular figures everywhere a number can change |

Sizes in use: 22, 24, 26 (labels and secondary lines), 28, 30, 34 (commands), 38, 40 (buttons), 52 (rail clock and counts), 60 (project names), 72 (the big percentage). Nothing on the panel is smaller than 22 px.

The pages use the app's [bundled fonts](../../Sources/WingmirrorPanel/Resources/web/fonts/) under the SIL Open Font License. If you move a page outside the checkout or your browser blocks local fonts, it falls back to system fonts.

### Layout

- Rail: 96 px high along the bottom, items separated by 1 px `line` rules, 32 px side padding. Wordmark, clock, agent count, view tabs (200 px minimum width each), layout button (96 × 96).
- Calm: four equal columns, 40 px padding, divided by 1 px rules, no card borders.
- Attention: cards that need you are 920 px wide with a 2 px accent border and 8 px radius; everything else stacks in the remaining column with 1 px `line` borders. 24 px gaps.
- Action buttons: 112 px high, 6 px radius, in a row of three with 16 px gaps. The primary action is filled with the accent; the others are outlined.
- Touch targets are never under 96 px in either direction.
- Meters are flat bars: 14 px high on a calm card, 10 px on a demoted one, no radius.
