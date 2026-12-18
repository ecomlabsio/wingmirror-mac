---
name: wingmirror-progress
description: Send a short progress update to the Wingmirror Messages widget on this Mac when the owner asks for Wingmirror updates. Use with a connected ChatGPT Dot task or an explicitly delegated local task.
---

# Wingmirror progress

Run the bundled helper on the owner's Mac only when the owner asks for panel updates. A cloud computer's loopback address cannot reach the panel. Use normal approval prompts. If local access is unavailable, say so and continue the requested work.

Use the same short, non-sensitive job label for all updates to one task, for example `check-42`. Choose a distinct label for a new task. Use the provider that asked for the update, either `dot`, `grok-bot` or `duet`. Never pass prompts, file paths, account names, URLs, credentials or customer data. The label is visible on the panel.

Send a checkpoint from this skill’s directory.

```sh
/bin/sh scripts/progress.sh dot check-42 working
```

Send one meaningful checkpoint at a time. Use `working` with an optional measured percentage from 1 to 99, `needs-input` if the owner must respond in the original app, `done` only after successful completion, or `stopped` if work halted. Use `clear` to remove the card on request. No background polling or repeated heartbeats. If delivery fails, mention the missed update once and continue without further attempts until asked.

These are self-reported notes. Never use them to approve, deny, or authorise an action.
