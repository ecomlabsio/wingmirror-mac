#!/bin/sh
# fake-agent: replays one recorded Claude Code session into a running bus.
#
#   tools/fake-agent.sh [allow|deny|timeout|keyboard]
#
#   allow     tap Approve on the pending permission (default)
#   deny      tap Deny
#   timeout   leave it alone until the bus gives up and answers with an empty body
#   keyboard  answer "at the keyboard": the matching PostToolUse clears the card
#
# The payloads are the ones in Tests/fixtures/claude, captured from a real
# session, sent under a fresh session id so runs do not collide.

set -eu
MODE="${1:-allow}"
# Sample traffic belongs on an isolated listener, never on the installed app.
PORT="${WINGMIRROR_PORT:-7399}"
case "$PORT" in
  *[!0-9]*|0*|7317|??????*) echo "use a spare port (for example 7399), never live port 7317" >&2; exit 1 ;;
esac
[ "$PORT" -le 65535 ] || { echo "invalid port" >&2; exit 1; }
BUS="http://127.0.0.1:$PORT"
FIXTURES="$(cd "$(dirname "$0")/../Tests/fixtures/claude" && pwd)"
RECORDED="11111111-2222-4333-8444-555555555555"
SID="fake-$$"

WORK="$(mktemp -d)"
trap 'rm -r "$WORK"' EXIT

# Writes a fixture to a temporary file with the session id swapped, and prints the file's path.
payload() {
  sed "s/$RECORDED/$SID/g" "$FIXTURES/$1.json" > "$WORK/$1.json"
  printf '%s' "$WORK/$1.json"
}

post() {
  curl -sS -o /dev/null -w "  %{http_code} $1\n" -H 'Content-Type: application/json' --data-binary "@$(payload "$2")" "$BUS$1"
}

curl -sf -o /dev/null "$BUS/api/health" || { echo "no bus on $BUS; start one with: WINGMIRROR_PORT=$PORT swift run Wingmirror --headless" >&2; exit 1; }

echo "status line"
post /hooks/claude/statusline status-line
echo "prompt"
post /hooks/claude/turn user-prompt-submit

echo "permission request (held open by the bus)"
curl -sS -o "$WORK/reply" -w "  %{http_code} /hooks/claude/permission, %{size_download} byte body after %{time_total}s\n" \
  -H 'Content-Type: application/json' --data-binary "@$(payload permission-request)" \
  "$BUS/hooks/claude/permission" &
HELD=$!

# The action id comes from the snapshot, saved to a file and then read.
ACTION=""
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  curl -s -o "$WORK/state" "$BUS/api/state"
  ACTION="$(/usr/bin/python3 -I -c "import json,sys; print(next((p['id'] for p in json.load(open(sys.argv[1]))['pending'] if p['session_id']==sys.argv[2]), ''))" "$WORK/state" "$SID")"
  [ -n "$ACTION" ] && break
  sleep 0.1
done
[ -n "$ACTION" ] || { echo "the permission request never showed up as pending" >&2; exit 1; }
echo "  pending as $ACTION"

case "$MODE" in
  allow|deny)
    echo "tap $MODE"
    printf '{"behavior":"%s"}' "$MODE" > "$WORK/tap.json"
    curl -sS -o /dev/null -w "  %{http_code} /api/actions/$ACTION\n" -H 'Content-Type: application/json' --data-binary "@$WORK/tap.json" "$BUS/api/actions/$ACTION" ;;
  keyboard)
    echo "answered at the keyboard"
    post /hooks/claude/tool-done post-tool-use ;;
  timeout)
    echo "waiting for the bus to give up" ;;
  *)
    echo "unknown mode: $MODE" >&2; kill "$HELD" 2>/dev/null; exit 2 ;;
esac

wait "$HELD"
echo "  hook reply: $(cat "$WORK/reply")"

echo "turn ends, session ends"
post /hooks/claude/turn stop
post /hooks/claude/session-end session-end
