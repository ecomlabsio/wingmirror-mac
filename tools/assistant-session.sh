#!/bin/sh
# Post a single explicit update from this Mac. No conversation or task text.
set -eu
export LC_ALL=C
usage() {
    echo 'Usage: assistant-session.sh dot|grok-bot JOB working|needs-input|done|stopped|clear' >&2
    exit 2
}
[ "$#" -eq 3 ] || usage
case "$1" in
    dot) app=ChatGPT ;;
    grok-bot) app='Grok Bot' ;;
    *) usage ;;
esac
job=$2
case "$job" in ''|[!a-z0-9]*|*[!a-z0-9-]*) usage ;; esac
[ "${#job}" -le 32 ] || usage
port=${WINGMIRROR_PORT-7317}
case "$port" in ''|0*|*[!0-9]*) usage ;; esac
[ "${#port}" -le 5 ] && [ "$port" -le 65535 ] || usage
url=http://127.0.0.1:$port/hooks/agent/$1

post() {
    code=$(/usr/bin/curl -q --silent --noproxy '*' --proto '=http' --connect-timeout 1 --max-time 2 \
        --max-filesize 2048 -H 'Content-Type: application/json' --data-binary "$2" \
        --output /dev/null --write-out '%{http_code}' "$url$1") || return 1
    [ "$code" = "$3" ]
}

# A generic needs_input would wait indefinitely for a terminal reply. Keep
# this session idle and show a temporary Messages notice for that case.
case "$3" in
    working) fields='"state":"running","activity":"Reported working"' ;;
    needs-input|stopped) fields='"state":"idle"' ;;
    done) fields='"state":"completed"' ;;
    clear) fields='"ended":true' ;;
    *) usage ;;
esac
session=$(printf '{"session_id":"Reported · %s",%s}' "$job" "$fields")
post '' "$session" 204 || {
    echo 'Wingmirror did not confirm the session update. Check that it is running on this Mac.' >&2
    exit 1
}

# A separate ID keeps these notices independent of progress.sh updates.
if [ "$3" = needs-input ]; then
    card=$(printf '{"id":"wm.session.%s","title":"Needs input · %s","text":"Reported update. Open %s for details.","ttl_seconds":600}' "$job" "$job" "$app")
else
    card=$(printf '{"id":"wm.session.%s","remove":true}' "$job")
fi
post /card "$card" 200 || {
    echo 'Session updated, but Wingmirror did not confirm the Messages update.' >&2
    exit 1
}
echo 'Wingmirror received the update.'
