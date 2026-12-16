# Grok Build terminal sessions

**Wingmirror v1.1 preview.** This optional connection shows local Grok Build terminal sessions in the Agents widget. Its hooks have been exercised with synthetic events. A live Grok Build terminal still needs verification. Grok Bot is a separate product.

## Connect

1. Start the `grok` terminal client on the Mac running Wingmirror and finish its setup.
2. In Wingmirror’s menu choose **Grok Build (preview)**, then **Connect Grok Build**. You can also use the Grok Build row in **Setup**. If you installed an earlier manual bridge, move its registration out of the hooks folder first.
3. Restart Grok Build. Open `/hooks` and check for a single Wingmirror status command per event. Grok Build can also load Claude Code and Cursor hooks. Check for duplicates before trying a real project.
4. Open a scratch folder and ask Grok Build a harmless question. The Agents card should show the folder, change to running, then return to idle. Exit the session and check that the card disappears. Wingmirror’s Setup row shows when it received its last event.

If the row is missing, check that you have the terminal client. The Grok Bot app alone cannot provide these hooks. For a custom install, run the following in Terminal after Grok Build has created `~/.grok`. Run this from the preview checkout. Change the app path if you installed Wingmirror elsewhere.

```sh
app="$PWD/dist/Wingmirror.app/Contents/MacOS/Wingmirror"
"$app" hooks install grok
"$app" hooks status grok
```

## What reaches the panel

Wingmirror installs `~/.grok/hooks/wingmirror.json` and `~/.grok/hooks/wingmirror-grok-build.sh`. The helper sends only the event name, session ID and workspace root to the Wingmirror server on this Mac. It discards its standard input, including prompts and tool arguments. It returns no decision and always exits successfully, even when the panel is closed. Approvals stay in Grok Build.

| Grok Build event | Wingmirror card |
| --- | --- |
| SessionStart | Idle |
| UserPromptSubmit | Running |
| PostToolUse or PostToolUseFailure | Running |
| Stop or StopFailure | Idle |
| SessionEnd | Removed |

An idle card means the turn stopped. It does not say whether the task succeeded. The preview has no model, quota, context or live tool details. There is no heartbeat. After two minutes of silence a card becomes quiet, and after ten it disappears. The next event brings it back.

## Disconnect

Choose **Disconnect Grok Build** in Wingmirror’s menu, or run `"$app" hooks uninstall grok` in the same Terminal window. Restart Grok Build to clear cached hooks. Disconnect removes the matching files and leaves any edited files alone. A file conflict requires a manual review before reconnecting. Keep backup JSON files outside the hooks folder because Grok reads every JSON file there.

See [Grok Build’s terminal hook reference](https://docs.grok.com/build/features/hooks) for the upstream event and configuration formats.
