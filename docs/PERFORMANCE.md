# Performance optimisation

## Choosing a motion setting

Open **Edit → Display → Motion** and tap **Done** to save. This controls Ambient and the empty spaces between agent cards. Turning off **Effects** or enabling macOS Reduce Motion also stops background motion.

| Mode | Behaviour |
| --- | --- |
| Normal (default) | Live animation at full detail. On the Edge the GPU renderer targets 60 frames per second. |
| Low Power | Targets 15 frames per second, uses 65% of the width and height and draws fewer particles. |
| Off | Draws the scene once and holds it still. The clock, cards and approvals stay live. |

## What changed

Wingmirror generates the scenes locally. Flow follows the display refresh timestamp so a late callback won’t cause the next on-time refresh to be discarded on the Edge. The panel stops drawing backgrounds behind a full card grid. It avoids rebuilding unchanged cards and preparing identical session data.

## Checking Flow on the Agents page

We tested four sample sessions in WebKit. The one-second clock update alone didn’t reproduce the hitch. We then delayed one callback by 12 milliseconds every 60 refreshes. In that test, the earlier renderer drew 619 times for 630 callbacks. Build 56 drew on all 631 callbacks. The largest step in the animation fell from 30 to 18 milliseconds.

Both runs still had ten gaps longer than 25 milliseconds between draw calls. The timing change prevents a late callback from costing the following frame. A long task can still delay drawing. This test measures what the app submitted to WebKit. It cannot tell us exactly when a frame appeared on the physical display.

## What we measured

18 December 2026 · Mac Studio · Wingmirror 1.1.0 preview build 54 · Full-screen Ambient · Silk and Sunset

**Low Power used 31.3% less CPU than Normal** in the paired one-minute runs. The difference was 7.12 percentage points of one logical core. Most of the saving came from WebKit page content and graphics.

The measurements predate the frame timing change in build 56. They describe this setup only. The release installer still needs a longer run.

## Matched runs

Both runs used the installed app with four idle sessions, the same layout, displays awake and no waiting requests. Wingmirror confirmed Ambient on the Edge at startup and again during each run. Temporary diagnostics recorded no touches. All readings use the Activity Monitor convention in which 100% represents one logical core.

| Process | Normal | Low Power |
| --- | ---: | ---: |
| Wingmirror | 6.76% | 5.56% |
| WebKit page content | 11.80% | 7.74% |
| WebKit graphics process | 4.08% | 2.21% |
| WebKit networking | 0.13% | 0.13% |
| **Wingmirror and its helpers** | 22.77% | 15.65% |
| WindowServer, excluded from total | 53.74% | 51.00% |

WindowServer serves every display. Its readings cannot isolate the cost of the Edge. The graphics process figure reports CPU time. This test does not measure GPU utilisation, energy consumption or delivered frame rate.

## All runs in order

| Run | Session activity | Seconds | Mean | Median | Range of five-second readings |
| --- | --- | ---: | ---: | ---: | ---: |
| Normal, initial | idle | 40 | 10.80% | 10.20% | 10.03% to 14.34% |
| Low Power, initial | running | 80 | 15.50% | 15.54% | 11.82% to 16.98% |
| Normal, repeat | idle, then running | 40 | 22.08% | 22.01% | 21.55% to 23.23% |
| Low Power, matched | idle | 60 | 15.65% | 15.49% | 14.81% to 16.81% |
| Normal, matched | idle | 60 | 22.77% | 22.96% | 20.64% to 24.09% |
| Normal, restored | idle | 30 | 22.13% | 22.03% | 21.60% to 23.16% |

The first Normal run was unusually low. Ambient was confirmed at launch only in the initial series, and session activity changed between runs. The reason for that low result is unresolved. The comparison above uses the two runs with matched activity and a second visibility check. After restoring Normal with the usual logging settings, a further 30 seconds averaged 22.13%. The original layout file was verified byte for byte.

Every run started with a fresh launch of the installed app. Sampling began seven seconds after the initial visibility check. The change in cumulative CPU time was divided by actual elapsed time for each process. The averages are weighted by elapsed time. macOS attributed all three WebKit helpers to Wingmirror. These short measurements describe this setup and do not establish overnight performance.

## Longer tests

The previous renderer moved pre-drawn layers. Build 52 averaged 11.86% of one core during 34 minutes 30 seconds of qualifying readings in an eight-hour run. This missed our under-10% target. Those readings used different conditions and did not confirm which page was visible. They cannot establish the energy cost of the current renderer.

We plan to repeat the full-screen test over a longer period and check frame pacing while the Agents page is busy. When comparing results, record the app build, Mac, display resolution, chosen animation, mode and session activity. Keep the panel awake and record when it’s actually visible. Report [unexpected behaviour](https://github.com/ecomlabsio/wingmirror-mac/issues/new?template=bug_report.md) without including private sessions or logs.
