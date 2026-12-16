# Grok Build terminal sessions

**Wingmirror v1.1 preview.** This optional connection shows local Grok Build terminal sessions in the Agents widget. We’ve seen a live Grok Build 2.0.21 terminal appear as idle on the Mac. Automated tests cover the other session states. We still need to check a complete turn and exit on a live account. Grok Bot is a separate product.

## Connect

1. Follow the [preview Quick start](https://github.com/ecomlabsio/wingmirror-mac/tree/preview/v1.1#quick-start). Exit Demo. In **Edit → Layout**, tap **Agents** and check that **Show idle sessions** is on. Choose **Done**.
2. Install [Grok Build](https://docs.grok.com/build/overview) on the same Mac. Run `grok login --oauth` and finish sign-in in the browser.
3. If you installed an earlier manual bridge, move its registration out of the hooks folder first. In Wingmirror’s menu choose **Grok Build (preview)**, then **Connect Grok Build…**. You can also use the Grok Build row in **Setup**.
4. Start a fresh `grok` session in an empty folder you control. Review any folder trust prompt carefully. Trust can enable other tools and project instructions too. Check `/hooks` for one Wingmirror status command per event. Grok can also import Claude Code and Cursor hooks. Review any duplicates before continuing.
5. Ask “What is 12 times 7? Answer without using tools.” The Agents card should show the folder, change to running, then return to idle. Exit the session and check that the card disappears. Wingmirror’s Setup row shows when it received its last event.

If the row is missing, check that you have started the terminal client at least once. The Grok Bot app alone cannot provide these hooks. For a custom install, run the following from the preview checkout in Terminal after Grok Build has created `~/.grok`. Change the app path if you moved the preview elsewhere.

```sh
app="$PWD/dist/Wingmirror.app/Contents/MacOS/Wingmirror"
"$app" hooks install grok
"$app" hooks status grok
```

## What reaches the panel

Wingmirror installs `~/.grok/hooks/wingmirror.json` and `~/.grok/hooks/wingmirror-grok-build.sh`. The helper sends only the event name, session ID and workspace root to the Wingmirror server on this Mac. It checks for a child session marker and discards the input. It never forwards prompts or tool arguments. It returns no decision and always exits successfully, even when the panel is closed. Approvals stay in Grok Build.

| Grok Build event | Wingmirror card |
| --- | --- |
| SessionStart | Idle |
| UserPromptSubmit | Running |
| PostToolUse or PostToolUseFailure | Running |
| Stop, StopFailure or StopCancelled | Idle |
| Notification matching `idle_prompt` | Idle if the stop was missed |
| SessionEnd | Removed |

An idle card can mean the session has just started or a turn has stopped. It does not say whether the task succeeded. The preview has no model, quota, context or live tool details. There is no heartbeat. After two minutes of silence a card becomes quiet, and after ten it disappears. A new turn brings it back. A late event from an interrupted turn can briefly change the status of a newer turn. Check the terminal if the card looks out of date.

## Disconnect

Choose **Disconnect Grok Build** in Wingmirror’s menu, or run `"$app" hooks uninstall grok` in the same Terminal window. Restart Grok Build to clear cached hooks. Disconnect removes the matching files and leaves any edited files alone. A file conflict requires a manual review before reconnecting. Keep backup JSON files outside the hooks folder because Grok reads every JSON file there.

See [Grok Build’s terminal hook reference](https://docs.grok.com/build/features/hooks) for the upstream event and configuration formats.
