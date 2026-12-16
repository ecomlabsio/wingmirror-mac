#!/bin/sh
# make-pictures: redraws the README's pictures of the panel, off screen, from made-up sessions.
#
#   tools/make-pictures.sh                     every picture, into docs/images and site/images
#   tools/make-pictures.sh <folder>            the same, all into another folder
#   tools/make-pictures.sh <folder> <name>...  only the pictures named, as in editor.png
#
# Each picture is one run of the app with --snapshot on a spare port, given a layout and a few
# made-up sessions in the seconds before the picture is taken. Everything it needs (layouts, a
# transcript for the token totals, a fortnight's tally for the Figures widget, an actions file,
# the README's example widget) is written to a temporary folder and removed afterwards. No
# project, path or name in them is a real one.
#
# It uses port 7466 unless WINGMIRROR_PORT says otherwise, and refuses 7317: that is where real
# sessions and real approvals live. It needs a debug build and makes one if there is none.
#
# The Shopify widget is drawn from the made-up store in Tests/fixtures/shopify, with no network.
#
# The website's landing page has a few pictures of its own, drawn last: parts of the panel cut
# out for a phone's narrow column, where a 32:9 picture is too small to read, and the settings
# area with a widget about to be added. They go to site/images, not docs/images, since no page
# of the README shows them.
#
# Every picture is written again by tools/shrink-png.py before it is kept: the same pixels in
# fewer bytes. The two windows are kept at the size they are drawn at, wider than the docs pages
# ever show them: made narrower they come out larger in bytes, not smaller.
#
# `setup.png` is the setup window. It is not drawn from this Mac, which would show what is
# installed here, but from the made-up first run the tests keep for looking at, so it needs the
# tests built: the one test that draws it is run with WINGMIRROR_TEST_PICTURES. `shopify-connect.png`,
# the window that connects a store, is drawn the same way.

set -eu
PORT="${WINGMIRROR_PORT:-7466}"
[ "$PORT" != "7317" ] || { echo "refusing to draw pictures on the live port 7317" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/docs/images}"
SITE="${1:-$ROOT/site/images}"
[ "$#" -eq 0 ] || shift
ONLY="$*"
APP="$ROOT/.build/debug/Wingmirror"
BUS="http://127.0.0.1:$PORT"
[ -x "$APP" ] || (cd "$ROOT" && swift build)
if curl -sf -o /dev/null "$BUS/api/health"; then echo "something is already listening on port $PORT" >&2; exit 1; fi
mkdir -p "$OUT" "$SITE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

export WINGMIRROR_PORT="$PORT" WINGMIRROR_PANEL_TOKEN=pictures WINGMIRROR_DEMO_DATA=1
export WINGMIRROR_TRANSCRIPTS="$WORK/transcripts" WINGMIRROR_ACTIONS_DIR="$WORK/actions" WINGMIRROR_WIDGETS_DIR="$WORK/widgets"
export WINGMIRROR_TALLY_FILE="$WORK/tally.json" WINGMIRROR_SHOPIFY_FIXTURES="$ROOT/Tests/fixtures/shopify"

# ---- what the pictures are made from ----------------------------------------------------------

CODE=/Users/example/code

# Today's token totals come from a transcript, so one is written with today's date on it.
mkdir -p "$WORK/transcripts/-Users-example-code-demo"
NOW="$(date -u +%Y-%m-%dT%H:%M:%S.000Z)"
for usage in '"input_tokens":21500,"output_tokens":75400,"cache_read_input_tokens":4300000' \
             '"input_tokens":30100,"output_tokens":98200,"cache_read_input_tokens":5200000' \
             '"input_tokens":12900,"output_tokens":52400,"cache_read_input_tokens":3500000'; do
  n=$(( ${n:-0} + 1 ))
  printf '{"type":"assistant","timestamp":"%s","sessionId":"demo","isSidechain":false,"requestId":"req_demo%s","message":{"id":"msg_demo%s","role":"assistant","model":"demo","content":[],"usage":{%s}}}\n' "$NOW" "$n" "$n" "$usage"
done > "$WORK/transcripts/-Users-example-code-demo/demo.jsonl"

# The Figures widget counts from a tally of the last fourteen days. A spare port keeps none
# unless told where, so one is written: a fortnight of made-up answers, most of them on the panel.
tally() {
  printf '{"version":1,"days":{'
  back=13
  while [ "$back" -ge 0 ]; do
    day="$(date -v-"${back}"d +%Y-%m-%d)"
    on=$(( 6 + (back * 7) % 9 )); off=$(( 5 + (back * 5) % 4 )); out=$(( back % 3 ))
    [ "$back" -eq 0 ] && { on=11; off=6; out=1; }
    here=""; i=0; while [ "$i" -lt "$on" ]; do here="$here$(( 3 + (i * 5 + back) % 9 )).$(( (i * 7) % 10 )),"; i=$(( i + 1 )); done
    there=""; i=0; while [ "$i" -lt "$off" ]; do there="$there$(( 19 + (i * 11 + back) % 23 )).$(( (i * 3) % 10 )),"; i=$(( i + 1 )); done
    printf '"%s":{"held":%s,"outcomes":{"approved":%s,"denied":%s,"answered":%s,"answered_elsewhere":%s,"lapsed":%s},' "$day" "$(( on + off + out ))" "$(( on - 3 ))" 2 1 "$off" "$out"
    printf '"panel":{"count":%s,"total":%s,"durations":[%s]},"elsewhere":{"count":%s,"total":%s,"durations":[%s]},' "$on" "$(( on * 7 ))" "${here%,}" "$off" "$(( off * 30 ))" "${there%,}"
    printf '"sessions":{"claude":["a","b","c","d"],"codex":["e","f"]}}'
    [ "$back" -gt 0 ] && printf ','
    back=$(( back - 1 ))
  done
  printf '}}'
}
tally > "$WORK/tally.json"

mkdir -p "$WORK/actions"
cat > "$WORK/actions/actions.json" <<'EOF'
{
  "actions": [
    { "id": "downloads", "label": "Downloads", "icon": "folder", "open": "~/Downloads" },
    { "id": "tests", "label": "Run tests", "icon": "check", "shell": "cd ~/code/storefront && npm test" },
    { "id": "github", "label": "GitHub", "icon": "globe", "open": "https://github.com" },
    { "id": "focus", "label": "Focus", "icon": "bolt", "shortcut": "Start Focus" },
    { "id": "deploy", "label": "Deploy", "icon": "rocket", "colour": "accent", "confirm": true, "shell": "cd ~/code/storefront && ./deploy.sh", "timeout": 900 },
    { "id": "display-sleep", "label": "Sleep displays", "icon": "moon", "confirm": true, "shell": "pmset displaysleepnow" }
  ]
}
EOF

# The example widget from "Writing your own widgets" in the README.
mkdir -p "$WORK/widgets/needs-me"
cat > "$WORK/widgets/needs-me/manifest.json" <<'EOF'
{
  "id": "needs-me",
  "name": "Needs Me",
  "version": "1.0.0",
  "sizes": [[2, 2], [3, 2]],
  "data": ["sessions"],
  "actions": [],
  "network": [],
  "settings": []
}
EOF
cat > "$WORK/widgets/needs-me/index.html" <<'EOF'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Needs Me</title>
<link rel="stylesheet" href="/web/tokens.css">
<style>
  #root { position: absolute; inset: 0; box-sizing: border-box; padding: 20px 24px;
          border: 1px solid var(--wm-line); border-radius: var(--wm-radius);
          display: flex; flex-direction: column; justify-content: space-between; }
  #count { font-size: 150px; font-weight: 500; line-height: 1; }
  .asking { border: 2px solid var(--wm-accent) !important; }
  .asking span { color: var(--wm-accent); }
</style>
</head>
<body>
<div id="root">
  <span class="wm-label">Waiting for you</span>
  <span id="count" class="wm-mono">0</span>
</div>
<script src="/web/sdk/wm.js"></script>
<script>
(async () => {
  await wm.ready();
  wm.subscribe("sessions", (sessions) => {
    const waiting = sessions.filter((s) => s.state === "waiting_permission" || s.state === "needs_input").length;
    document.getElementById("count").textContent = String(waiting);
    document.getElementById("root").classList.toggle("asking", waiting > 0);
  });
})();
</script>
</body>
</html>
EOF

# The Agents widget shows a slow starfield where it has no card. That is right for the picture
# at the top and for the one that is about it; the rest are kept calm, with the space bare.
AGENTS='{"widget":"agents","col":0,"row":0,"cols":24,"rows":8,"settings":{"empty_space":"Off"}}'
STARRY='{"widget":"agents","col":0,"row":0,"cols":24,"rows":8,"settings":{"empty_space":"Stars","fill":false}}'
USAGE='{"id":"usage","name":"Usage","widgets":[{"widget":"quota","col":0,"row":0,"cols":8,"rows":8,"settings":{}},{"widget":"tokens","col":8,"row":0,"cols":6,"rows":8,"settings":{}},{"widget":"activity","col":14,"row":0,"cols":10,"rows":8,"settings":{}}]}'
layout() { printf '%s' "$2" > "$WORK/$1.json"; }
layout plain "{\"grid\":24,\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[$AGENTS]},$USAGE]}"
layout quiet "{\"grid\":24,\"look\":{\"ambient_quotes\":true},\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[$AGENTS]},$USAGE]}"
layout starry "{\"grid\":24,\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[$STARRY]},$USAGE]}"
layout figures "{\"grid\":24,\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[{\"widget\":\"agents\",\"col\":0,\"row\":0,\"cols\":16,\"rows\":8,\"settings\":{\"empty_space\":\"Off\"}},{\"widget\":\"figures\",\"col\":16,\"row\":0,\"cols\":8,\"rows\":8,\"settings\":{}}]},$USAGE]}"
# A made-up store: across the whole page, and on half of it beside the agents.
layout shop "{\"grid\":24,\"pages\":[{\"id\":\"shop\",\"name\":\"Shop\",\"widgets\":[{\"widget\":\"shopify\",\"col\":0,\"row\":0,\"cols\":24,\"rows\":8,\"settings\":{}}]},{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[$AGENTS]}]}"
layout shopagents "{\"grid\":24,\"look\":{\"density\":\"standard\"},\"pages\":[{\"id\":\"desk\",\"name\":\"Desk\",\"widgets\":[{\"widget\":\"shopify\",\"col\":0,\"row\":0,\"cols\":12,\"rows\":8,\"settings\":{}},{\"widget\":\"agents\",\"col\":12,\"row\":0,\"cols\":12,\"rows\":8,\"settings\":{\"empty_space\":\"Off\",\"columns\":3}}]},$USAGE]}"
# The ambient page arranged: the Ambient widget on the left half, three more beside it.
ARRANGED='"ambient":{"widgets":[{"widget":"ambient","col":0,"row":0,"cols":12,"rows":8,"settings":{}},{"widget":"clock","col":12,"row":0,"cols":4,"rows":4,"settings":{"seconds":true}},{"widget":"system","col":16,"row":0,"cols":8,"rows":4,"settings":{}},{"widget":"quota","col":12,"row":4,"cols":12,"rows":4,"settings":{}}]}'
layout arranged "{\"grid\":24,\"look\":{\"ambient_style\":\"stars\"},\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[$AGENTS]},$USAGE],$ARRANGED}"
layout cards "{\"grid\":24,\"look\":{\"density\":\"fine\",\"accent\":\"cyan\",\"surface\":\"cards\"},\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[{\"widget\":\"agents\",\"col\":0,\"row\":0,\"cols\":24,\"rows\":8,\"settings\":{\"columns\":8,\"fill\":false}}]},$USAGE]}"
layout own '{"grid":24,"look":{"density":"standard","accent":"custom","accent_hue":150,"surface":"flat","background":"dusk","rail":"top","wordmark":false,"ambient_button":true,"ambient_style":"flow"},"pages":[{"id":"agents","name":"Agents","look":{"density":"fine","background":"glow"},"widgets":[{"widget":"agents","col":0,"row":0,"cols":14,"rows":8,"settings":{"columns":4}},{"widget":"quota","col":14,"row":0,"cols":6,"rows":4,"settings":{}},{"widget":"clock","col":20,"row":0,"cols":4,"rows":1,"settings":{}},{"widget":"panel","col":20,"row":1,"cols":4,"rows":3,"settings":{}},{"widget":"tokens","col":14,"row":4,"cols":4,"rows":4,"settings":{}},{"widget":"approvals","col":18,"row":4,"cols":6,"rows":4,"settings":{}}]},{"id":"usage","name":"Usage","widgets":[{"widget":"quota","col":0,"row":0,"cols":8,"rows":8,"settings":{}}]}]}'
layout guildhall "{\"grid\":24,\"look\":{\"theme\":\"guildhall\",\"accent\":\"theme\",\"background\":\"theme\",\"surface\":\"cards\"},\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[$AGENTS]},$USAGE]}"
layout widget '{"grid":24,"pages":[{"id":"agents","name":"Agents","widgets":[{"widget":"agents","col":0,"row":0,"cols":20,"rows":8,"settings":{}},{"widget":"needs-me","col":20,"row":0,"cols":4,"rows":4,"settings":{}},{"widget":"clock","col":20,"row":4,"cols":4,"rows":4,"settings":{}}]},{"id":"usage","name":"Usage","widgets":[]}]}'
layout desk "{\"grid\":24,\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[$AGENTS]},{\"id\":\"desk\",\"name\":\"Desk\",\"widgets\":[{\"widget\":\"grid\",\"col\":0,\"row\":0,\"cols\":8,\"rows\":8,\"settings\":{}},{\"widget\":\"git\",\"col\":8,\"row\":0,\"cols\":10,\"rows\":8,\"settings\":{}},{\"widget\":\"system\",\"col\":18,\"row\":0,\"cols\":6,\"rows\":8,\"settings\":{}}]}]}"
layout editor "{\"grid\":24,\"pages\":[{\"id\":\"agents\",\"name\":\"Agents\",\"widgets\":[{\"widget\":\"agents\",\"col\":0,\"row\":0,\"cols\":16,\"rows\":8,\"settings\":{}},{\"widget\":\"clock\",\"col\":16,\"row\":0,\"cols\":8,\"rows\":4,\"settings\":{}},{\"widget\":\"quota\",\"col\":16,\"row\":4,\"cols\":8,\"rows\":4,\"settings\":{}}]},$USAGE,{\"id\":\"mixed\",\"name\":\"Mixed\",\"widgets\":[]}]}"

# ---- made-up sessions ---------------------------------------------------------------------------

post() {   # path, body
  printf '%s' "$2" > "$WORK/body.json"
  curl -sS -o /dev/null -H 'Content-Type: application/json' --data-binary "@$WORK/body.json" "$BUS$1"
}

held() {   # path, body: a request that waits for an answer, left waiting until the picture is taken
  file="$WORK/held-$(date +%s)-$$-$(( ${held:-0} + 1 )).json"
  held=$(( ${held:-0} + 1 ))
  printf '%s' "$2" > "$file"
  ( curl -sS -o /dev/null -H 'Content-Type: application/json' --data-binary "@$file" "$BUS$1" ) >/dev/null 2>&1 &
}

session() {   # id, folder, model, context %, last tool, its input (JSON), how long it has been open (ms)
  for step in 5 4 3 2 1; do
    post /hooks/claude/statusline "{\"session_id\":\"$1\",\"workspace\":{\"current_dir\":\"$CODE/$2\"},\"context_window\":{\"used_percentage\":$(( $4 * (6 - step) / 7 ))}}"
  done
  post /hooks/claude/statusline "{\"session_id\":\"$1\",\"workspace\":{\"current_dir\":\"$CODE/$2\"},\"model\":{\"display_name\":\"$3\"},\"context_window\":{\"used_percentage\":$4},\"cost\":{\"total_duration_ms\":$7,\"total_cost_usd\":$(( $4 / 9 )).$(( $4 % 90 + 10 )),\"total_lines_added\":$(( $4 * 13 )),\"total_lines_removed\":$(( $4 * 4 ))}}"
  post /hooks/claude/turn "{\"session_id\":\"$1\",\"hook_event_name\":\"UserPromptSubmit\"}"
  post /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"README.md\"}}"
  post /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"git status --short\"}}"
  post /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Grep\",\"tool_input\":{\"pattern\":\"TODO\"}}"
  post /hooks/claude/tool-done "{\"session_id\":\"$1\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"$5\",\"tool_input\":$6}"
}

PUSH='git push origin feature/order-export --force-with-lease'
EDIT='{"file_path":"'$CODE'/checkout-theme/assets/cart-drawer.js","old_string":"  async refresh() {\n    const response = await fetch('"'"'/cart.js'"'"');\n    const cart = await response.json();\n    this.items = cart.items;\n    this.render();\n  }","new_string":"  async refresh() {\n    this.setBusy(true);\n    try {\n      const response = await fetch('"'"'/cart.js'"'"', { headers: { Accept: '"'"'application/json'"'"' } });\n      if (!response.ok) throw new Error(`cart request failed: ${response.status}`);\n      const cart = await response.json();\n      this.items = cart.items;\n      this.total = cart.total_price;\n      this.render();\n    } catch (error) {\n      this.showError('"'"'The cart could not be updated. Try again.'"'"');\n      console.error(error);\n    } finally {\n      this.setBusy(false);\n    }\n  }\n\n  setBusy(busy) {\n    this.drawer.toggleAttribute('"'"'aria-busy'"'"', busy);\n    this.checkoutButton.disabled = busy;\n  }"}'

working() {   # four sessions, all at work
  session demo-1 orders-api Opus 41 Edit '{"file_path":"Sources/OrderCard.swift"}' 2832000
  # Quota figures for the Usage page: 62% of the five-hour window, 41% of the week.
  post /hooks/claude/statusline "{\"session_id\":\"demo-1\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":62,\"resets_at\":$(( $(date +%s) + 5280 ))},\"seven_day\":{\"used_percentage\":41,\"resets_at\":$(( $(date +%s) + 151200 ))}}}"
  session demo-2 checkout-theme Sonnet 68 Bash '{"command":"npm run lint"}' 8140000
  session demo-3 mobile-app Opus 87 Write '{"file_path":"Tests/CartStore.swift"}' 10971000
  post /hooks/agent/codex "{\"session_id\":\"demo-4\",\"cwd\":\"$CODE/stock-sync\",\"model\":\"codex-1\",\"context_pct\":23,\"state\":\"running\"}"
  post /hooks/claude/tool-start '{"session_id":"demo-2","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"demo-run-2","tool_input":{"command":"npm run lint -- --max-warnings 0"}}'
  post /hooks/claude/tool-start '{"session_id":"demo-3","hook_event_name":"PreToolUse","tool_name":"Edit","tool_use_id":"demo-run-3","tool_input":{"file_path":"Tests/CartStoreTests.swift"}}'
}

attention() {   # one waiting for approval and one for a reply
  working
  post /hooks/claude/notification '{"session_id":"demo-3","hook_event_name":"Notification","notification_type":"agent_needs_input"}'
  held /hooks/agent/codex/permission "{\"session_id\":\"demo-4\",\"cwd\":\"$CODE/stock-sync\",\"tool\":\"Bash\",\"summary\":\"$PUSH\",\"hold_seconds\":300}"
}

asking() {   # two at work and one asking to run a command
  session demo-1 orders-api Opus 41 Edit '{"file_path":"Sources/OrderCard.swift"}' 2832000
  session demo-3 mobile-app Opus 87 Write '{"file_path":"Tests/CartStore.swift"}' 10971000
  session demo-2 storefront Sonnet 68 Bash '{"command":"npm run lint"}' 8140000
  post /hooks/claude/tool-start '{"session_id":"demo-3","hook_event_name":"PreToolUse","tool_name":"Edit","tool_use_id":"demo-run-3","tool_input":{"file_path":"Tests/CartStoreTests.swift"}}'
  held /hooks/claude/permission "{\"session_id\":\"demo-2\",\"cwd\":\"$CODE/storefront\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"npm run deploy -- --env staging\",\"description\":\"Deploy the theme to staging\"}}"
}

waiting() {   # one waiting for a reply, for the example widget to count
  working
  post /hooks/claude/notification '{"session_id":"demo-3","hook_event_name":"Notification","notification_type":"agent_needs_input"}'
}

edit() {   # a fifth session asking to change a file
  working
  post /hooks/claude/statusline "{\"session_id\":\"demo-5\",\"workspace\":{\"current_dir\":\"$CODE/gift-cards\"}}"
  held /hooks/claude/permission "{\"session_id\":\"demo-5\",\"cwd\":\"$CODE/gift-cards\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Edit\",\"tool_input\":$(printf '%s' "$EDIT" | sed 's#checkout-theme#gift-cards#')}"
}

reading() {   # the same change asked for by one of the four, to open in the reader
  working
  held /hooks/claude/permission "{\"session_id\":\"demo-2\",\"cwd\":\"$CODE/checkout-theme\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Edit\",\"tool_input\":$EDIT}"
}

twelve() {   # twelve sessions, one of them asking
  working
  session demo-5 storefront-api Sonnet 12 Read '{"file_path":"src/orders/mapper.ts"}' 600000
  session demo-6 invoice-flow Opus 55 Bash '{"command":"npm test"}' 4000000
  post /hooks/agent/my-agent "{\"session_id\":\"demo-7\",\"cwd\":\"$CODE/research\",\"model\":\"local\",\"context_pct\":31,\"state\":\"idle\"}"
  post /hooks/agent/codex "{\"session_id\":\"demo-8\",\"cwd\":\"$CODE/report-builder\",\"model\":\"codex-1\",\"context_pct\":64,\"state\":\"completed\"}"
  for n in 10 11 12 13; do session "demo-$n" "service-$n" Sonnet $(( n * 5 )) Bash '{"command":"make test"}' 120000; done
  held /hooks/agent/codex/permission "{\"session_id\":\"demo-4\",\"cwd\":\"$CODE/stock-sync\",\"tool\":\"Bash\",\"summary\":\"$PUSH\",\"hold_seconds\":300}"
}

hall() {   # six for the Guildhall picture: three at work, two that have finished a turn, one asking
  working
  session demo-5 storefront-api Sonnet 12 Read '{"file_path":"src/orders/mapper.ts"}' 600000
  session demo-6 invoice-flow Opus 55 Bash '{"command":"npm test"}' 4000000
  post /hooks/claude/turn '{"session_id":"demo-5","hook_event_name":"Stop"}'
  post /hooks/claude/turn '{"session_id":"demo-1","hook_event_name":"Stop"}'
  held /hooks/agent/codex/permission "{\"session_id\":\"demo-4\",\"cwd\":\"$CODE/stock-sync\",\"tool\":\"Bash\",\"summary\":\"$PUSH\",\"hold_seconds\":300}"
}

resting() {   # three sessions at rest, so the ambient page stays up and has something to count
  for folder in orders-api checkout-theme stock-sync; do
    post /hooks/agent/my-agent "{\"session_id\":\"rest-$folder\",\"cwd\":\"$CODE/$folder\",\"model\":\"local\",\"context_pct\":31,\"state\":\"idle\"}"
  done
  post /hooks/claude/statusline "{\"session_id\":\"rest-quota\",\"workspace\":{\"current_dir\":\"$CODE/mobile-app\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":62,\"resets_at\":$(( $(date +%s) + 5280 ))},\"seven_day\":{\"used_percentage\":41,\"resets_at\":$(( $(date +%s) + 151200 ))}}}"
  post /hooks/claude/turn '{"session_id":"rest-quota","hook_event_name":"Stop"}'
}

two() {   # two at work, with room beside them
  session demo-1 orders-api Opus 41 Edit '{"file_path":"Sources/OrderCard.swift"}' 2832000
  session demo-2 checkout-theme Sonnet 68 Bash '{"command":"npm run lint"}' 8140000
  post /hooks/claude/tool-start '{"session_id":"demo-2","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"demo-run-2","tool_input":{"command":"npm run lint -- --max-warnings 0"}}'
}

answer() {   # the open request of a session, and how it is answered, as the panel would
  tries=0
  while :; do
    curl -sS -o "$WORK/state.json" -H "X-Wingmirror-Panel: $WINGMIRROR_PANEL_TOKEN" "$BUS/api/state"
    id="$(/usr/bin/python3 -I -c "import json,sys; print(next((p['id'] for p in json.load(open(sys.argv[1]))['pending'] if p['session_id']==sys.argv[2]), ''))" "$WORK/state.json" "$1")"
    [ -n "$id" ] && break
    tries=$(( tries + 1 )); [ "$tries" -lt 30 ] || return 0
    sleep 0.1
  done
  curl -sS -o /dev/null -H "X-Wingmirror-Panel: $WINGMIRROR_PANEL_TOKEN" -H 'Content-Type: application/json' -d "{\"behavior\":\"$2\"}" "$BUS/api/actions/$id"
}

decided() {   # one approved and one denied on the panel, then a helper's request with half a minute to run
  working
  held /hooks/claude/permission "{\"session_id\":\"demo-1\",\"cwd\":\"$CODE/orders-api\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"swift test --filter OrderCardTests\"}}"
  answer demo-1 allow
  held /hooks/agent/codex/permission "{\"session_id\":\"demo-4\",\"cwd\":\"$CODE/stock-sync\",\"tool\":\"Bash\",\"summary\":\"$PUSH\",\"hold_seconds\":300}"
  answer demo-4 deny
  held /hooks/claude/permission "{\"session_id\":\"demo-3\",\"cwd\":\"$CODE/mobile-app\",\"agent_id\":\"helper-1\",\"agent_type\":\"Explore\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"xcodebuild -list -json\",\"description\":\"List the schemes\"}}"
}

# ---- the pictures -----------------------------------------------------------------------------

wanted() {   # whether a picture is to be drawn: every one, unless some were named
  [ -z "$ONLY" ] && return 0
  for one in $ONLY; do [ "$one" = "$1" ] && return 0; done
  return 1
}

shot() {   # picture, its size, layout, sessions, then what else the app is told
  wanted "$1" || return 0
  name="$1"; size="$2"; plan="$3"; scene="$4"; shift 4
  "$APP" --snapshot "$WORK/$name" "$@" > "$WORK/$name.log" 2>&1 &
  app=$!
  tries=0
  until curl -sf -o /dev/null "$BUS/api/health"; do
    tries=$(( tries + 1 ))
    [ "$tries" -lt 100 ] || { echo "the app did not start for $name" >&2; cat "$WORK/$name.log" >&2; exit 1; }
    sleep 0.1
  done
  curl -sS -o /dev/null -X PUT -H "X-Wingmirror-Panel: $WINGMIRROR_PANEL_TOKEN" -H 'Content-Type: application/json' --data-binary "@$WORK/$plan.json" "$BUS/api/layout"
  "$scene"
  wait "$app" || { echo "no picture for $name" >&2; cat "$WORK/$name.log" >&2; exit 1; }
  # Brought to the size the README keeps it at. The picture comes out at the panel's 2560 by
  # 720 or at twice that, depending on the screen the Mac has; two are kept at three quarters.
  [ "$(sips -g pixelWidth "$WORK/$name" | awk '/pixelWidth/ { print $2 }')" = "${size%x*}" ] || sips -z "${size#*x}" "${size%x*}" "$WORK/$name" >/dev/null
  mv "$WORK/$name" "${INTO:-$OUT}/$name"
  # A picture that part() will cut from is shrunk there, once cut.
  case "${INTO:-$OUT}" in "$WORK"/*) ;; *) "$ROOT/tools/shrink-png.py" "${INTO:-$OUT}/$name" > /dev/null ;; esac
  echo "drew ${INTO:-$OUT}/$name"
  # The port is free again before the next one starts.
  while curl -sf -o /dev/null "$BUS/api/health"; do sleep 0.1; done
}

SETTINGS='window.wingmirror.editLayout(); "open"'
LOOK='window.wingmirror.editLayout(); document.querySelectorAll(".edit-sec")[2].click(); "look"'

shot shopify-agents.png  2560x720 shopagents asking
shot shopify.png         2560x720 shop working
shot panel-attention.png 2560x720 plain attention
shot agents-working.png  2560x720 plain working
shot edit-card.png       2560x720 plain edit
# Read change, on the card of the second session, opens the change in the reader.
shot reader.png          2560x720 plain reading --inject-tap 1060,470
shot usage.png           2560x720 plain attention --page 1
shot look-cards.png      2560x720 cards twelve
shot look-own.png        1920x540 own attention
shot look-guildhall.png  2560x720 guildhall hall
shot look-sheet.png      2560x720 plain working --eval "$LOOK"
# A tap on the Agents tile opens its panel over the board.
shot editor.png          2560x720 editor working --eval "$SETTINGS" --inject-tap 900,320
shot own-widget.png      2560x720 widget waiting
shot desk.png            2560x720 desk working --page 1
shot figures.png         2560x720 figures working
shot decision.png        2560x720 plain decided
shot empty-space.png     2560x720 starry two
# A tap on the second card opens that session across the widget.
shot session.png         2560x720 plain working --inject-tap 950,300
AMBIENT='window.wingmirror.showAmbient(true); "ambient"'
shot ambient.png         2560x720 quiet resting --eval "$AMBIENT"
shot ambient-arranged.png 2560x720 arranged resting --eval "$AMBIENT"
shot editor-ambient.png  2560x720 arranged working --eval 'window.wingmirror.editLayout(); setTimeout(() => document.querySelector(".edit-tab.ambient").click(), 400); "ambient tab"'

window() {   # a picture of a window as the tests drew it, and where it is kept
  cp "$1" "$2"
  "$ROOT/tools/shrink-png.py" "$2" > /dev/null
}

# The setup window, from the first run the tests draw.
if wanted setup.png; then
  (cd "$ROOT" && WINGMIRROR_TEST_PICTURES="$WORK/setup" swift test --filter SetupWindowTests/testDrawsTheWindowForLookingAt > "$WORK/setup.log" 2>&1) || { echo "the setup window was not drawn" >&2; cat "$WORK/setup.log" >&2; exit 1; }
  window "$WORK/setup/setup-first-run.png" "$OUT/setup.png"
  echo "drew $OUT/setup.png"
fi

# The window that connects a store, checked against the made-up one.
if wanted shopify-connect.png; then
  (cd "$ROOT" && WINGMIRROR_TEST_PICTURES="$WORK/connect" swift test --filter ShopifyConnectTests/testDrawsTheWindowForLookingAt > "$WORK/connect.log" 2>&1) || { echo "the connect window was not drawn" >&2; cat "$WORK/connect.log" >&2; exit 1; }
  window "$WORK/connect/shopify-connect-checked.png" "$OUT/shopify-connect.png"
  echo "drew $OUT/shopify-connect.png"
fi

# ---- the website's own pictures ------------------------------------------------------------------

part() {   # picture, the part of the panel kept (width, height, from the left, from the top), then as for shot
  wanted "$1" || return 0
  name="$1"; width="$2"; height="$3"; left="$4"; top="$5"; shift 5
  mkdir -p "$WORK/whole"
  INTO="$WORK/whole"
  shot "$name" 2560x720 "$@" > /dev/null
  INTO=""
  # sips reads an offset of 0 as none given and cuts from the middle, so the least is 1.
  sips --cropOffset "$top" "$left" -c "$height" "$width" "$WORK/whole/$name" --out "$SITE/$name" > /dev/null
  "$ROOT/tools/shrink-png.py" "$SITE/$name" > /dev/null
  echo "drew $SITE/$name"
}

# The Shopify widget at a third of the panel's width, with its four figures switched off so that
# the chart has the room: sales, the line through the day and the three periods.
layout narrowshop "{\"grid\":24,\"pages\":[{\"id\":\"desk\",\"name\":\"Desk\",\"widgets\":[{\"widget\":\"shopify\",\"col\":0,\"row\":0,\"cols\":8,\"rows\":8,\"settings\":{\"orders\":false,\"sessions\":false,\"conversion\":false,\"average\":false}},{\"widget\":\"agents\",\"col\":8,\"row\":0,\"cols\":16,\"rows\":8,\"settings\":{\"empty_space\":\"Off\"}}]},$USAGE]}"
# Three cards on half the panel, of which the last two are kept: one at work, one asking.
layout narrowagents "{\"grid\":24,\"look\":{\"density\":\"standard\"},\"pages\":[{\"id\":\"desk\",\"name\":\"Desk\",\"widgets\":[{\"widget\":\"agents\",\"col\":0,\"row\":0,\"cols\":12,\"rows\":8,\"settings\":{\"empty_space\":\"Off\",\"columns\":3}},{\"widget\":\"shopify\",\"col\":12,\"row\":0,\"cols\":12,\"rows\":8,\"settings\":{}}]},$USAGE]}"
# A page with a gap four cells square at its top left, for a widget to be added into.
layout room "{\"grid\":24,\"pages\":[{\"id\":\"desk\",\"name\":\"Desk\",\"widgets\":[{\"widget\":\"tokens\",\"col\":0,\"row\":4,\"cols\":4,\"rows\":4,\"settings\":{}},{\"widget\":\"shopify\",\"col\":4,\"row\":0,\"cols\":8,\"rows\":8,\"settings\":{}},{\"widget\":\"agents\",\"col\":12,\"row\":0,\"cols\":12,\"rows\":8,\"settings\":{\"empty_space\":\"Off\"}}]},$USAGE]}"

change() {   # two at work and a third asking to change a file
  session demo-1 orders-api Opus 41 Edit '{"file_path":"Sources/OrderCard.swift"}' 2832000
  session demo-3 mobile-app Opus 87 Write '{"file_path":"Tests/CartStore.swift"}' 10971000
  post /hooks/claude/tool-start '{"session_id":"demo-3","hook_event_name":"PreToolUse","tool_name":"Edit","tool_use_id":"demo-run-3","tool_input":{"file_path":"Tests/CartStoreTests.swift"}}'
  post /hooks/claude/statusline "{\"session_id\":\"demo-5\",\"workspace\":{\"current_dir\":\"$CODE/gift-cards\"}}"
  held /hooks/claude/permission "{\"session_id\":\"demo-5\",\"cwd\":\"$CODE/gift-cards\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Edit\",\"tool_input\":$(printf '%s' "$EDIT" | sed 's#checkout-theme#gift-cards#')}"
}

# Widgets in the settings area, and a tap on Clock in its list: the dashed outline on the board
# is where the clock will go, and can be dragged elsewhere before it is added.
ADDING='window.wingmirror.editLayout(); document.querySelectorAll(".edit-sec")[1].click(); setTimeout(() => Array.from(document.querySelectorAll(".edit-choice")).find((choice) => choice.textContent.startsWith("Clock")).click(), 400); "adding"'

INTO="$SITE"
shot arranging.png        2560x720 room working --eval "$ADDING"
INTO=""
part store-narrow.png     853 624 1 1 narrowshop working
part agents-narrow.png    853 624 427 1 narrowagents change
part arranging-narrow.png 1100 720 1 1 room working --eval "$ADDING"
