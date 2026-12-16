#!/bin/sh
# demo-sessions: fills a bus with made-up sessions so the panel has something to show.
#
#   tools/demo-sessions.sh            four sessions, all working (the Calm state)
#   tools/demo-sessions.sh attention  one waiting for approval and one for input
#   tools/demo-sessions.sh one        a single approval, with a long command
#   tools/demo-sessions.sh many       nine sessions, three of them waiting
#   tools/demo-sessions.sh eight      eight sessions, one waiting (two full rows)
#   tools/demo-sessions.sh twelve     twelve sessions, one waiting (two rows and an overflow cell)
#
# It talks to port 7399 unless WINGMIRROR_PORT says otherwise, and refuses 7317: that is where
# real sessions and real approvals live. Approval requests are held open in the background until
# they are answered or the bus gives up.

set -eu
MODE="${1:-calm}"
# Sample traffic belongs on an isolated listener, never on the installed app.
PORT="${WINGMIRROR_PORT:-7399}"
case "$PORT" in
  *[!0-9]*|0*|7317|??????*) echo "use a spare port (for example 7399), never live port 7317" >&2; exit 1 ;;
esac
[ "$PORT" -le 65535 ] || { echo "invalid port" >&2; exit 1; }
BUS="http://127.0.0.1:$PORT"
WORK="$(mktemp -d)"

send() {
  printf '%s' "$2" > "$WORK/body.json"
  curl -sS -o /dev/null -H 'Content-Type: application/json' --data-binary "@$WORK/body.json" "$BUS$1"
}

session() {   # id, folder, model, context %, last tool, last tool input (JSON)
  # A little history first: context climbing to where it is now, and a few earlier tools.
  for step in 5 4 3 2 1; do
    send /hooks/claude/statusline "{\"session_id\":\"$1\",\"workspace\":{\"current_dir\":\"/Users/example/code/$2\"},\"context_window\":{\"used_percentage\":$(( $4 * (6 - step) / 7 ))}}"
  done
  send /hooks/claude/statusline "{\"session_id\":\"$1\",\"workspace\":{\"current_dir\":\"/Users/example/code/$2\"},\"model\":{\"display_name\":\"$3\"},\"context_window\":{\"used_percentage\":$4},\"cost\":{\"total_duration_ms\":$7,\"total_cost_usd\":$(( $4 / 9 )).$(( $4 % 90 + 10 )),\"total_lines_added\":$(( $4 * 13 )),\"total_lines_removed\":$(( $4 * 4 ))}}"
  send /hooks/claude/turn "{\"session_id\":\"$1\",\"hook_event_name\":\"UserPromptSubmit\"}"
  send /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"README.md\"}}"
  send /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"git status --short\"}}"
  send /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Grep\",\"tool_input\":{\"pattern\":\"TODO\"}}"
  send /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"$5\",\"tool_input\":$6}"
}

ask() {   # session id, folder, command
  printf '{"session_id":"%s","cwd":"/Users/example/code/%s","tool":"Bash","summary":"%s","hold_seconds":300}' "$1" "$2" "$3" > "$WORK/ask-$1.json"
  # Detached from this script's output, so a caller reading it is not kept waiting.
  ( curl -sS -o "$WORK/answer-$1" -H 'Content-Type: application/json' --data-binary "@$WORK/ask-$1.json" "$BUS/hooks/agent/codex/permission" ) >/dev/null 2>&1 &
}

curl -sf -o /dev/null "$BUS/api/health" || { echo "no bus on $BUS" >&2; exit 1; }

session demo-1 orders-api Opus 41 Edit '{"file_path":"Sources/OrderCard.swift"}' 2832000
# Quota figures for the Usage page: 62% of the five-hour window, 41% of the week.
send /hooks/claude/statusline "{\"session_id\":\"demo-1\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":62,\"resets_at\":$(( $(date +%s) + 5280 ))},\"seven_day\":{\"used_percentage\":41,\"resets_at\":$(( $(date +%s) + 151200 ))}}}"
session demo-2 horizon-theme Sonnet 68 Bash '{"command":"shopify theme check"}' 8140000
session demo-4 ios-app-poc Opus 87 Write '{"file_path":"Tests/CartStore.swift"}' 10971000
send /hooks/agent/codex '{"session_id":"demo-3","cwd":"/Users/example/code/stock-sync","model":"codex-1","context_pct":23,"state":"running"}'

# Two of them are in the middle of something; the first is between tools, thinking.
send /hooks/claude/tool-start '{"session_id":"demo-2","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"demo-run-2","tool_input":{"command":"shopify theme check --fail-level error"}}'
send /hooks/claude/tool-start '{"session_id":"demo-4","hook_event_name":"PreToolUse","tool_name":"Edit","tool_use_id":"demo-run-4","tool_input":{"file_path":"Tests/CartStoreTests.swift"}}'

case "$MODE" in
  calm) ;;
  attention)
    send /hooks/claude/notification '{"session_id":"demo-4","hook_event_name":"Notification","notification_type":"agent_needs_input"}'
    ask demo-3 stock-sync "git push origin feature/order-sync --force-with-lease" ;;
  one)
    ask demo-3 stock-sync "find . -name '*.generated.swift' -not -path './.build/*' -print0 | xargs -0 rm -f && swift package clean && swift build -c release --arch arm64 2>&1 | tee build.log" ;;
  many)
    session demo-5 storefront-api Sonnet 12 Read '{"file_path":"src/orders/mapper.ts"}' 600000
    session demo-6 invoice-flow Opus 55 Bash '{"command":"npm test"}' 4000000
    session demo-7 a-project-with-a-very-long-name-indeed Haiku 5 Edit '{"file_path":"README.md"}' 90000
    send /hooks/agent/grok '{"session_id":"demo-8","cwd":"/Users/example/code/research","model":"grok-4","context_pct":31,"state":"idle"}'
    send /hooks/agent/codex '{"session_id":"demo-9","cwd":"/Users/example/code/sync-worker","model":"codex-1","state":"completed"}'
    send /hooks/claude/notification '{"session_id":"demo-6","hook_event_name":"Notification","notification_type":"agent_needs_input"}'
    ask demo-3 stock-sync "git push origin feature/order-sync --force-with-lease"
    ask demo-9 sync-worker "terraform apply -auto-approve" ;;
  eight|twelve)
    session demo-5 storefront-api Sonnet 12 Read '{"file_path":"src/orders/mapper.ts"}' 600000
    session demo-6 invoice-flow Opus 55 Bash '{"command":"npm test"}' 4000000
    send /hooks/agent/grok '{"session_id":"demo-8","cwd":"/Users/example/code/research","model":"grok-4","context_pct":31,"state":"idle"}'
    send /hooks/agent/codex '{"session_id":"demo-9","cwd":"/Users/example/code/sync-worker","model":"codex-1","context_pct":64,"state":"completed"}'
    if [ "$MODE" = "twelve" ]; then
      for n in 10 11 12 13; do session "demo-$n" "service-$n" Sonnet $((n * 5)) Bash '{"command":"make test"}' 120000; done
    fi
    ask demo-3 stock-sync "git push origin feature/order-sync --force-with-lease" ;;
  *) echo "unknown mode: $MODE" >&2; exit 2 ;;
esac
echo "sessions sent to $BUS ($MODE)"
