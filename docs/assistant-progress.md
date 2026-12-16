# Assistant updates · Preview

Start with the [v1.1 preview build](https://github.com/ecomlabsio/wingmirror-mac/tree/preview/v1.1). Quit the stable app and exit Demo before testing. Choose what you want to see on the panel.

- **Agents** can show tasks reported by Dot or Grok Bot. [Save a standing instruction](#report-tasks-without-asking-every-time) in the assistant. You can skip the skill installation.
- **Messages** shows short updates sent on request. Open **Assistant Updates…** in Wingmirror’s Mac menu to try a sample or install the local skill.
- **Action Grid** opens ChatGPT, Grok Bot or Claude Duet. Enable the [shortcuts](#grok-bot-and-claude-duet) you want in **Assistant Updates…**.

Updates can go out of date. Check the original app for the current state, sign-in requests and approvals.

## Try a card first

1. On a regular panel page, choose **Edit → Widgets → Messages → Add**. If the page is full, choose **Add to a new page** or resize an existing widget to make room. Choose **Done** and leave the Messages page visible.
2. From the Wingmirror menu on the Mac, open **Assistant Updates… → Send Sample**. Look for a **Sample update** card at 50%. It disappears after 30 seconds.

This checks the bundled helper and the local panel. It works without a provider account.

## ChatGPT Dot

1. Choose **Install Local Skill**. The app copies [the skill](../Sources/WingmirrorHooks/Resources/wingmirror-progress/SKILL.md) and its [helper](../Sources/WingmirrorHooks/Resources/wingmirror-progress/scripts/progress.sh) to `~/.agents/skills/wingmirror-progress/`. Other local tools that read this folder can also discover the skill.
2. In ChatGPT on this Mac, open your dot’s profile → **Computers**. If you want your dot to access this Mac, review **Allow access**. This grants broader access to files and work on your computer. You can skip this and use the launch buttons alone. [Dot’s local access guide](https://help.openai.com/en/articles/20001530-getting-started-with-your-dot) explains the scope.
3. With Wingmirror and ChatGPT open, start a new local task. Try asking “Use wingmirror-progress on my Mac to send a Dot update called check-42 at 50%.” Ask for another update using the same label when the task finishes.

If the skill is missing, check that the task is on the connected Mac and that local skills are available to your account. Restart ChatGPT if needed. The [local skills folder](https://learn.chatgpt.com/docs/build-skills) is separate from cloud execution. [Cloud tasks skip local hooks](https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration), so Wingmirror cannot automatically follow Dot’s Activity feed.

## Grok Bot and Claude Duet

In **Assistant Updates…**, turn on the shortcuts you want. Add **Action Grid** from **Edit → Widgets** to see them. ChatGPT and Grok Bot need their Mac apps in `/Applications` or `~/Applications`. If Claude Duet is missing, its button tries to open the web app at `claude.ai/duet`. Access depends on your account. No prompt is submitted. Your own buttons take priority on duplicate IDs and count first towards the 48-button limit. The switches leave `actions.json` untouched.

If you installed the skill above, an authorised local task can also run its helper. Try either command yourself in Terminal for a local test.

```sh
/bin/sh "$HOME/.agents/skills/wingmirror-progress/scripts/progress.sh" grok-bot check-42 working 50
/bin/sh "$HOME/.agents/skills/wingmirror-progress/scripts/progress.sh" duet check-42 done
```

- **Grok Bot** can request a [local command](https://docs.grok.com/grok-bot/approvals-security-and-privacy). Review individual requests. Its [MCP commands](https://docs.grok.com/grok-bot/mcp) run on a separate cloud computer. Grok Build has its own terminal integration.
- **Duet** can [message a local Claude Code session](https://support.claude.com/en/articles/17631495-get-started-with-claude-duet) on eligible accounts. Ask that session to run the helper locally when appropriate. Ordinary Claude Code hooks still report as Claude Code. Duet's cloud conversations remain outside the panel.

## Report tasks without asking every time

**Personal accounts · experimental.** You can give [your dot](https://learn.chatgpt.com/docs/dots/controls) or [one Grok Bot](https://docs.grok.com/grok-bot/bots) a standing instruction. A task that follows the instruction on your Mac can appear under **Agents**. Wingmirror labels it **Reported**. It only knows the last update the assistant sent.

**Verified on macOS 27.2.1 with Wingmirror 1.1.0 preview, build 44.** Dot and Grok Bot (Primary) each saved the instruction and then reported **Running** and **Done** for a new read-only Mac task without a reminder. Dot needed one-time approval for the local command to reach Wingmirror. Other states have been tested with simulated updates.

Dot needs [access to this Mac](https://learn.chatgpt.com/docs/dots/computers-and-apps). Grok Bot needs [local execution](https://docs.grok.com/grok-bot/settings-and-notifications). Keep the preview checkout on your Mac and review [the reporting script](../tools/assistant-session.sh) before using it. Leave command approvals on.

1. Add **Agents** from **Edit → Widgets** if needed. In **Edit → Layout**, tap **Agents** and turn on **Show idle sessions** so completed tasks stay visible. Choose **Done**.
2. In Terminal, run `pwd` from the preview checkout created in [Quick start](https://github.com/ecomlabsio/wingmirror-mac/tree/preview/v1.1#quick-start). Replace `/path/to/wingmirror-preview` below with that folder path. For Grok Bot, replace `dot` in the command with `grok-bot`.
3. Send this instruction once to the assistant you want to test. Check that it saved the preference.

```text
Remember this for future tasks that already run on my Mac.
Report each task to Wingmirror at the start and when its status changes.
Run this on my Mac, keeping the normal approval rules in place.
/bin/sh "/path/to/wingmirror-preview/tools/assistant-session.sh" dot JOB STATE
Replace JOB with a new short, neutral label like task-42. Use the same
label until this task ends. Never include names, prompts or filenames.
Replace STATE with working, needs-input, done or stopped as appropriate.
If the command needs approval, ask me for one-time permission.
If this Mac is unavailable, permission is denied or delivery fails,
skip the report and continue the task.
Never use a cloud shell for this or change permissions to make it work.
Confirm that you saved the instruction.
```

Try a fresh task, such as “Check the macOS version on my Mac.” Look for a **Reported** card. A short task may already show **Done**. `stopped` leaves the session idle. `needs-input` also leaves it idle and adds a reminder to **Messages** for up to ten minutes. The next update clears the reminder. After two minutes without updates a card goes quiet. After ten minutes of silence it disappears. A later update can bring it back.

A saved instruction can be missed, and local commands can still require approval. Cloud-only chats are outside this connection. Personal dots do not run [local lifecycle hooks](https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration) for cloud tasks, and [Grok Bot MCP](https://docs.grok.com/grok-bot/mcp) does not provide a session subscription.

To stop reporting, ask that assistant to forget the Wingmirror instruction. To remove one card immediately, run the command with the same provider and job label and the state `clear`. Revoke Mac access separately in the assistant’s settings if desired.

## What the Messages helper sends

The Messages helper and the Agents script both take a provider and a job label. Use a different label for each task. Keep it to 1–32 lowercase letters, digits and hyphens, starting with a letter or digit. Never include client names or secrets. These options apply to the Messages helper.

| State | Result |
| --- | --- |
| `working` | Optional whole percentage from 1 to 99. Expires after 10 minutes. |
| `needs-input` | Reminds you to check the app. Expires after 10 minutes. |
| `done` or `stopped` | Completed or halted. Expires after 5 minutes. |
| `clear` | Removes that provider’s card for this label. |

The helper posts only to the Mac’s loopback address. It uses fixed text and sends no transcript, path or credentials. These are self-reported messages. Local programs can also post messages. The helper cannot make a permission decision.

We tested the Messages helper with sample data. We still need to verify Dot finding this skill, Grok Bot using this helper and Duet handing off to Claude Code on live accounts.

## Turn it off

If you saved a standing instruction, remove it in each assistant. Removing the Messages skill leaves that instruction active. In **Assistant Updates…**, turn off any shortcuts, then choose **Remove Skill…** to move the unmodified skill folder to the Trash. The app leaves changed folders and symbolic links alone. Use **Show Files** to inspect them. If you granted Dot computer access, revoke it separately in ChatGPT. Removing a widget only hides it.
