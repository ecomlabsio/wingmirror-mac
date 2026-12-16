#!/bin/sh
# Wingmirror hook for Cursor.
#
# Cursor runs this for each of Wingmirror's entries in ~/.cursor/hooks.json, with the event as
# JSON on standard input and the bus path for that event as the only argument. It forwards the
# event to the Wingmirror bus. If the bus is not running the forward fails quietly.
#
# Cursor reads what a hook prints as its answer: nothing printed is no answer, and the session
# goes on as if the hook were not there, while output that is not the JSON it expects can
# refuse a tool. So every event but one is only reported and nothing is printed for it, and the
# exit status is always 0, never the 2 that Cursor takes as a refusal. The one is a shell
# command about to run, further down, which is there only if the owner asked for it.

# Only the paths the installer writes are accepted, so the argument cannot name another address.
case $1 in
  session-start | session-end | prompt | stop | tool-start | tool-done | permission) ;;
  *) exit 0 ;;
esac

# The port goes into the address too, so it has to be a number.
port=${WINGMIRROR_PORT:-7317}
case $port in
  '' | *[!0123456789]*) exit 0 ;;
esac

if [ "$1" = permission ]; then
  # The one event whose answer is used, registered only when the owner asked for it. Cursor
  # runs it before every shell command. The bus answers at once with nothing unless the
  # command looks destructive; then it holds the request until it is answered on the panel.
  # An answer is printed only if the bus gave one and it is a decision in Cursor's own form.
  # With the bus not running, out of time or saying anything else, nothing is printed and
  # Cursor decides by its own rules. --fail keeps an error page out of the answer. A little
  # less than the time Cursor allows, so this ends first.
  answer=$(curl -s --fail --max-time 295 \
    -H 'Content-Type: application/json' --data-binary @- \
    "http://127.0.0.1:$port/hooks/cursor/permission" 2>/dev/null) || exit 0
  case $answer in
    '{'*'"permission":"allow"'*'}' | '{'*'"permission":"deny"'*'}') printf '%s\n' "$answer" ;;
  esac
  exit 0
fi

curl -s -o /dev/null --max-time 1 \
  -H 'Content-Type: application/json' --data-binary @- \
  "http://127.0.0.1:$port/hooks/cursor/$1" >/dev/null 2>&1
exit 0
