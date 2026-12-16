#!/bin/sh
# Grok Build also sends the prompt or tool arguments on stdin. Drain it without
# storing or forwarding it. Only the three documented environment fields are needed.
exec >/dev/null 2>&1
/bin/cat >/dev/null

case $GROK_HOOK_EVENT in
  SessionStart | UserPromptSubmit | PostToolUse | PostToolUseFailure | Stop | StopFailure | SessionEnd) ;;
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
printf '{"hookEventName":"%s"}' "$GROK_HOOK_EVENT" |
  /usr/bin/plutil -insert sessionId -string "$GROK_SESSION_ID" -o - - |
  /usr/bin/plutil -insert workspaceRoot -string "$GROK_WORKSPACE_ROOT" -o - - |
  /usr/bin/curl -q --noproxy '*' --silent --max-time 1 --output /dev/null \
    -H 'Content-Type: application/json' --data-binary @- \
    "http://127.0.0.1:$port/hooks/grok/status"

# Never let a missing panel or an HTTP reply influence the prompt or a tool.
exit 0
