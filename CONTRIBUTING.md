# Contributing to Wingmirror

Start with a small change and describe the behaviour it fixes. For a new integration, explain which events a provider actually sends, how a user disconnects and what happens if the app is closed. Label simulated and live results separately.

## Reporting problems

[Search existing reports](https://github.com/ecomlabsio/wingmirror-mac/issues) or [report a bug](https://github.com/ecomlabsio/wingmirror-mac/issues/new?template=bug_report.md). Reports are public. Use **Show Demo** for screenshots and leave out private data. [Report security concerns privately](SECURITY.md).

## Test safely

Use an Apple silicon Mac with macOS 14 or later and a current Swift toolchain. Keep test builds on a spare port. The installed app uses port 7317 and can answer real requests.

```sh
swift build --build-tests
WINGMIRROR_TEST_PICTURES="$(mktemp -d)" swift test
swift build -c release
python3 tools/check-resources.py
python3 tools/make-site-docs.py --check
python3 tools/check-site.py
```

For a visual check, run `WINGMIRROR_PORT=7399 swift run Wingmirror --demo`. Use sample sessions and a test store. Keep credentials, real prompts, local paths and private screenshots out of commits and public issues.

## Documentation

The [README](README.md) is the short introduction. Edit [the manual](docs/manual.md) or the relevant guide in `docs/`, then run `python3 tools/make-site-docs.py` and commit the regenerated pages with your change. Keep the homepage and first-install commands in sync.

See [the conventions](docs/CONVENTIONS.md), [release checks](docs/release-checks.md) and [roadmap](docs/ROADMAP.md). Include the checks you ran and any hardware or real provider tests still outstanding with your pull request.
