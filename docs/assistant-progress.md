# Assistant updates · Preview

Use **Messages** for short updates and **Action Grid** to open the original app. You choose both in Wingmirror’s **Assistant Updates…** menu. An update says what a task reported at that moment. It can go out of date. Check the original app for the current state, sign-in requests and approvals.

## Try a card first

1. On a regular panel page with room, choose **Edit → Widgets → Messages**. Add the widget and choose **Done**. Leave this page visible.
2. From the Wingmirror menu on the Mac, open **Assistant Updates… → Send Sample**. Look for a **Sample update** card at 50%. It disappears after 30 seconds.

This checks the bundled helper and the local panel. It works without a provider account. Exit Demo first.

## ChatGPT Dot

1. Choose **Install Local Skill**. The app copies [the skill](../Sources/WingmirrorHooks/Resources/wingmirror-progress/SKILL.md) and its [helper](../Sources/WingmirrorHooks/Resources/wingmirror-progress/scripts/progress.sh) to `~/.agents/skills/wingmirror-progress/`. Other local tools that read this folder can also discover the skill.
2. In ChatGPT on this Mac, open your dot’s profile → **Computers**. If you want your dot to access this Mac, review **Allow access**. This grants broader access to files and work on your computer. You can skip this and use the launch buttons alone. [Dot’s local access guide](https://help.openai.com/en/articles/20001530-getting-started-with-your-dot) explains the scope.
3. With Wingmirror and ChatGPT open, start a new local task. Try asking “Use wingmirror-progress on my Mac to send a Dot update called check-42 at 50%.” Ask for another update using the same label when the task finishes.

If the skill is missing, check that the task is on the connected Mac and that local skills are available to your account. Restart ChatGPT if needed. The [local skills folder](https://learn.chatgpt.com/docs/build-skills) is separate from cloud execution. [Cloud tasks skip local hooks](https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration), so Wingmirror cannot automatically follow Dot’s Activity feed.

## Grok Bot and Claude Duet

In **Assistant Updates…**, turn on the shortcuts you want. Add **Action Grid** from **Edit → Widgets** to see them. Buttons open the Mac apps in Applications. If Claude Duet is missing, its button opens [the web app](https://claude.ai/duet). No prompt is submitted. Your own buttons take priority on duplicate IDs and count first towards the 48-button limit. The switches leave `actions.json` untouched.

If you installed the skill above, an authorised local task can also run its helper. Try either command yourself in Terminal for a local test.

```sh
/bin/sh "$HOME/.agents/skills/wingmirror-progress/scripts/progress.sh" grok-bot check-42 working 50
/bin/sh "$HOME/.agents/skills/wingmirror-progress/scripts/progress.sh" duet check-42 done
```

- **Grok Bot** can request a [local command](https://docs.grok.com/grok-bot/approvals-security-and-privacy). Review individual requests. Its [MCP commands](https://docs.grok.com/grok-bot/mcp) run on a separate cloud computer. Grok Build has its own terminal integration.
- **Duet** can [message a local Claude Code session](https://support.claude.com/en/articles/17631495-get-started-with-claude-duet) on eligible accounts. Ask that session to run the helper locally when appropriate. Ordinary Claude Code hooks still report as Claude Code. Duet's cloud conversations remain outside the panel.

## What the helper sends

Each provider and job label identifies one card. Use a different label for each task. Keep it to 1–32 lowercase letters, digits and hyphens, starting with a letter or digit. Use a neutral name rather than a client name or secret.

| State | Result |
| --- | --- |
| `working` | Optional whole percentage from 1 to 99. Expires after 10 minutes. |
| `needs-input` | Reminds you to check the app. Expires after 10 minutes. |
| `done` or `stopped` | Completed or halted. Expires after 5 minutes. |
| `clear` | Removes that provider’s card for this label. |

The helper posts only to the Mac’s loopback address. It uses fixed text and sends no transcript, path or credentials. These are self-reported messages. Local programs can also post messages. The helper cannot make a permission decision.

This preview was tested with synthetic messages. Live Dot discovery, Grok Bot execution and Duet handoffs still need verification on the corresponding accounts.

## Turn it off

Turn off any shortcuts, then choose **Remove Skill…** to move the unmodified skill folder to the Trash. The app leaves changed folders and symbolic links alone. Use **Show Files** to inspect them. If you granted Dot computer access, revoke it separately in ChatGPT. Removing a widget only hides it.
