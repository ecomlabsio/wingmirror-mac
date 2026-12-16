#!/bin/sh
# Wingmirror hook for Codex.
#
# Codex runs this for each event listed in ~/.codex/hooks.json, with the event as JSON on
# standard input and the bus path for that event as the only argument. It forwards the event to
# the Wingmirror bus. If the bus is not running the forward fails quietly.
#
# Every event but one is only reported, and nothing is printed. A permission request is
# different: Codex waits for this script, and what it prints decides the request. The bus holds
# the request until it is answered on the panel and replies with the decision, which is printed
# as it arrived. With no reply nothing is printed, and Codex asks in its own way.

# Only the paths the installer writes are accepted, so the argument cannot name another address.
case $1 in
  session-start | session-end | turn | tool-start | tool-done | helper-done | permission) ;;
  *) exit 0 ;;
esac

# The port goes into the address too, so it has to be a number.
port=${WINGMIRROR_PORT:-7317}
case $port in
  '' | *[!0123456789]*) exit 0 ;;
esac
url="http://127.0.0.1:$port/hooks/codex/$1"

if [ "$1" = permission ]; then
  # A little less than the 600 seconds Codex is told to wait, so this ends first.
  # --fail keeps an error page from a bus that does not know the path off standard output.
  curl -s --fail --max-time 595 \
    -H 'Content-Type: application/json' --data-binary @- \
    "$url" 2>/dev/null
else
  curl -s -o /dev/null --max-time 1 \
    -H 'Content-Type: application/json' --data-binary @- \
    "$url" 2>/dev/null
fi
exit 0
