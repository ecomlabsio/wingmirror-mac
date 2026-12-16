#!/bin/sh
# A status message only. No transcripts, agent sessions or permission requests.
set -eu
export LC_ALL=C
usage() {
    echo 'Usage: progress.sh dot|grok-bot|duet JOB working [1-99] | needs-input | done | stopped | clear' >&2
    exit 2
}
[ "$#" -eq 3 ] || [ "$#" -eq 4 ] || usage
case "$1" in
    dot) app='ChatGPT' ;;
    grok-bot) app='Grok Bot' ;;
    duet) app='Claude Duet' ;;
    *) usage ;;
esac
job=$2
case "$job" in ''|[!a-z0-9]*|*[!a-z0-9-]*) usage ;; esac
[ "${#job}" -le 32 ] || usage
id=wm-$job
progress=null
if [ "$#" -eq 4 ]; then
    [ "$3" = working ] || usage
    case "$4" in [1-9]|[1-9][0-9]) progress=$4 ;; *) usage ;; esac
fi
ttl=600
case "$3" in
    working) state='Working' ;;
    needs-input) state='Needs input' ;;
    done) state='Done'; progress=100; ttl=300 ;;
    stopped) state='Stopped'; ttl=300 ;;
    clear) state='' ;;
    sample) [ "$1/$job" = dot/panel-test ] || usage ;;
    *) usage ;;
esac
if [ "$3" = clear ]; then
    body=$(printf '{"id":"%s","remove":true}' "$id")
elif [ "$3" = sample ]; then
    body='{"id":"wm-panel-test","title":"Sample update","text":"Sent by Wingmirror to test the Messages widget.","progress":50,"ttl_seconds":30}'
else
    # Only fixed strings, a validated label and a decimal number enter this payload.
    body=$(printf '{"id":"%s","title":"%s · %s","text":"Reported update. Open %s for details.","progress":%s,"ttl_seconds":%s}' \
        "$id" "$state" "$job" "$app" "$progress" "$ttl")
fi

# Use a numeric loopback port even for tests. Ignore proxy settings and curl defaults.
port=${WINGMIRROR_PORT-7317}
case "$port" in ''|0*|*[!0-9]*) usage ;; esac
[ "${#port}" -le 5 ] && [ "$port" -le 65535 ] || usage
failed() {
    echo 'Wingmirror did not confirm this update. Check that it is running on this Mac.' >&2
    exit 1
}
reply=$(/usr/bin/curl -q --silent --noproxy '*' --proto '=http' --connect-timeout 1 --max-time 2 \
    --max-filesize 2048 -H 'Content-Type: application/json' --data-binary "$body" \
    --write-out '%{http_code}' "http://127.0.0.1:$port/hooks/agent/$1/card") || failed
case "$reply" in *200) ;; *) failed ;; esac
actual=$(printf '%s' "${reply%200}" | /usr/bin/plutil -extract id raw -o - - 2>/dev/null) || failed
[ "$actual" = "$id" ] || failed
echo 'Wingmirror received the update.'
