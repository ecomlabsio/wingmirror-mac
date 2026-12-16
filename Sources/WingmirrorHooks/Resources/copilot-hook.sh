#!/bin/sh
# Wingmirror hook for GitHub Copilot.
#
# Copilot runs this for each event listed in ~/.copilot/hooks/wingmirror.json, with the event as
# JSON on standard input and the bus path for that event as the only argument. It forwards the
# event to the Wingmirror bus. If the bus is not running the forward fails quietly.
#
# Every event but one is only reported, and nothing is printed for it, because Copilot reads
# what a hook prints as its answer. The one is a permission request, further down, which is
# there only if the owner asked for it. The exit status is always 0, so a session is never
# warned about the panel.

# Only the paths the installer writes are accepted, so the argument cannot name another address.
case $1 in
  session-start | session-end | turn | tool-done | helper-done | notification | permission) ;;
  *) exit 0 ;;
esac

# The port goes into the address too, so it has to be a number.
port=${WINGMIRROR_PORT:-7317}
case $port in
  '' | *[!0123456789]*) exit 0 ;;
esac

if [ "$1" = permission ]; then
  # The one event Copilot waits on, registered only when the owner asked for it. The bus answers
  # at once unless the command looks destructive; then it holds the request until it is answered
  # on the panel. What it sends back is printed as it arrived: an answer decides the request, and
  # an empty object, or nothing at all, leaves it to Copilot. --fail keeps an error page off
  # standard output. A little less than the time Copilot allows, so this ends first.
  curl -s --fail --max-time 295 \
    -H 'Content-Type: application/json' --data-binary @- \
    "http://127.0.0.1:$port/hooks/copilot/permission" 2>/dev/null
  exit 0
fi

curl -s -o /dev/null --max-time 1 \
  -H 'Content-Type: application/json' --data-binary @- \
  "http://127.0.0.1:$port/hooks/copilot/$1" >/dev/null 2>&1
exit 0
