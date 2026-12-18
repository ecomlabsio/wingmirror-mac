#!/bin/sh
# Child events (especially SessionEnd) must not change the parent card.
# Inspect only the child marker. Never copy stdin into a variable or send it on.
exec >/dev/null 2>&1
/usr/bin/plutil -extract subagentType raw -expect string - && exit 0

# Registration uses PascalCase. Grok Build can export snake_case at runtime.
case $GROK_HOOK_EVENT in
  SessionStart | session_start) event=SessionStart ;;
  UserPromptSubmit | user_prompt_submit) event=UserPromptSubmit ;;
  PostToolUse | post_tool_use) event=PostToolUse ;;
  PostToolUseFailure | post_tool_use_failure) event=PostToolUseFailure ;;
  Stop | stop) event=Stop ;;
  StopFailure | stop_failure) event=StopFailure ;;
  StopCancelled | stop_cancelled) event=StopCancelled ;;
  # Only idle_prompt notifications are registered, as a fallback for missed stops.
  Notification | notification) event=Stop ;;
  SessionEnd | session_end) event=SessionEnd ;;
  *) exit 0 ;;
esac
[ -n "$GROK_SESSION_ID" ] || exit 0
port=${WINGMIRROR_PORT-7317}
case $port in
  '' | *[!0123456789]* | ??????*) exit 0 ;;
esac
[ "$port" -gt 0 ] && [ "$port" -le 65535 ] || exit 0

# The event name is from the fixed list above. Let plutil escape both free-form
# values, including quotes, backslashes and newlines in a workspace name.
printf '{"hookEventName":"%s"}' "$event" |
  /usr/bin/plutil -insert sessionId -string "$GROK_SESSION_ID" -o - - |
  /usr/bin/plutil -insert workspaceRoot -string "$GROK_WORKSPACE_ROOT" -o - - |
  /usr/bin/curl -q --noproxy '*' --silent --max-time 1 --output /dev/null \
    -H 'Content-Type: application/json' --data-binary @- \
    "http://127.0.0.1:$port/hooks/grok/status"

# Never let a missing panel or an HTTP reply influence the prompt or a tool.
exit 0
