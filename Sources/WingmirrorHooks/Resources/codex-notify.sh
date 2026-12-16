#!/bin/sh
# Wingmirror notify shim for Codex.
#
# Codex runs its `notify` program with the event as JSON in the last argument. This forwards a
# copy to the Wingmirror bus, then runs whatever notify program was configured before Wingmirror
# was installed: the installer puts this script first in the `notify` list and leaves the
# original program and its arguments after it, so they arrive here as "$@".
# If the bus is not running the forward fails quietly.

for event; do :; done

printf '%s' "$event" | curl -s -o /dev/null --max-time 0.2 \
  -H 'Content-Type: application/json' --data-binary @- \
  "http://127.0.0.1:${WINGMIRROR_PORT:-7317}/hooks/codex/notify" 2>/dev/null

# More than the event alone means there is an original program to hand over to.
if [ "$#" -gt 1 ]; then
  exec "$@"
fi
exit 0
