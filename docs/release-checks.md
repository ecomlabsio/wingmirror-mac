# Wingmirror release checks

Use an isolated test profile and sample sessions for integration checks. Port 7317 belongs to the installed app. Keep screenshots, logs and credentials out of the checkout.

## Every build

- On the Edge, compare **Normal** and **Low Power** with the same clock, palette and sessions. Confirm Ambient is visible during both runs. Record build, interval length and session activity. Keep WindowServer separate and flag outliers. [Performance notes](PERFORMANCE.md).
- Test migration from **Animate backdrops** off, each motion mode, Reduce Motion, sleep and wake. Under **Off**, the clock and approval cards should still update. Check that a full grid stops background drawing and freeing a slot resumes it.

- Test Claude quota with just a weekly figure, a true five-hour zero, a partial report and a reset while idle. Confirm the weekly ring stays current and a fresh reading replaces the waiting state.
- Check the release notes menu item opens the matching version, issues and roadmap. Verify the tagged source and update check without GitHub credentials.

- Choose Show Demo while a sample request is waiting on a spare port. Confirm the live card, its project name and any custom branding stay hidden through a shuffle and a reload. Answer the demo prompts, switch pages, then choose Exit Demo and verify the original request and layout are unchanged.
- Run `python3 tools/check-resources.py`, `python3 tools/make-site-docs.py --check` and `python3 tools/check-site.py`.
- Run `swift build --build-tests`, `WINGMIRROR_TEST_PICTURES="$(mktemp -d)" swift test` and `swift build -c release`. Check warnings, failures and skips. Run the manual **Checks** workflow for a clean Mac build.
- On a spare port, start two synthetic sessions with a temporary sessions file. Quit right away, reopen, and check that both cards return and no held decisions survive.
- Review an ordinary write, a request over 20,000 characters and two edits of the same file. Check both approval widgets. Only complete eligible requests should be actionable. Completing one edit must leave the other pending.
- In a disposable settings folder, connect and disconnect each agent. Preserve unrelated hooks and later edits. In Setup, verify that an installed hook changes to a last-event time when a new session reports.
- Exercise a failed save, retry and restart. Check layout, rules and custom widget permissions. Revoke a widget permission while the editor is open. Its existing frame must lose access immediately.
- Install a test bundle with `WINGMIRROR_SIGN_IDENTITY=- tools/make-app.sh "$(mktemp -d)"` to exercise ad hoc signing without using a development identity. Reinstall with an active test MCP client, confirm the client still answers, reconnect it and check the reported version. Simulate a failed replacement and verify that the old bundle is restored.

## On a Mac with an Edge

- Record the initial brightness. Change contrast during blanking, wake immediately, then quit while blanked. Check that brightness returns and the touch controller returns to macOS.
- Repeat after sleep, a cable disconnect and a locked screen. Check that a locked panel stays hidden and accepts no taps. Check wake latency and touch target alignment.
- Compare an overnight run with a static page, an animated page and a busy agent layout. Include WebKit and MCP helpers when measuring memory, CPU and energy. Check helper termination when clients close.

## Website

- Edit `site/index.html`, `site/home.css` and `site/demo.js` for the homepage. Edit `docs/manual.md`, the linked guides and `tools/site-docs.css` or `tools/site-search.js` for the manual. Run `python3 tools/make-site-docs.py` to refresh the docs, search index and sitemap together.
- After a change to the headline or sample request, run `node tools/make-site-share.cjs` with Playwright and Chromium available. Inspect the 1200 × 630 share image. Playwright is only needed for this optional refresh.
- At 320, 375, 390 and 1280 pixels, try both demo answers and replay. Check the stable download and checksum links, source build steps, quick start, store layout and update instructions. Confirm the copy button copies exactly the commands shown. Follow a search result with the keyboard. Disable scripts and check navigation still works. Open a deep link and check the heading clears the header.
- Before publishing source, review the files, history, branches, author details, pull requests and workflow logs that visitors will see. Build and test from a fresh checkout. Publish only the reviewed source.
- Once the source and the stable tag are public, run `python3 tools/check-site.py --public-source` from a clean checkout of the published commit. Try the first install steps signed out on a Mac before publishing the site. Check that the download points to the verified stable disk image and the optional integration guides point to the installed app.
- Publish only `site/` as the web root. Its Caddyfile handles directory redirects and missing pages. After the deployment succeeds, run `python3 tools/check-site.py --live` from the same checkout. Review changed external links separately in a signed-out browser.

## Before distribution

- Use a test store to exercise credential replacement, a failed removal, retry and disconnect during a refresh. Verify that polling stops and no stale figures return.
- Verify the final disk image with the exact version being distributed. For 1.1.0, run `tools/verify-release.sh dist/Wingmirror-1.1.0.dmg 1.1.0`. Recheck its SHA-256 after downloading it anonymously. Check first launch on a clean Mac. Verify first launch, Input Monitoring, login, updates and uninstall. Record the commit, build number, OS, hardware and any checks still outstanding.
