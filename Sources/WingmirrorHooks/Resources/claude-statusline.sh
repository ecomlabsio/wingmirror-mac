#!/bin/sh
# Wingmirror status line for Claude Code.
#
# Claude Code pipes the session's status JSON to this script. It forwards a copy
# to the Wingmirror bus, then runs whatever status line command was configured
# before Wingmirror was installed, with the same input, so the status line on
# screen is unchanged. If the bus is not running the forward fails quietly.
#
# The forward also says which terminal the session is in (the program, the
# terminal's own name for the window or tab where it has one, and the tty), so
# the Terminal button on the panel can bring that window forward.

input="$(cat)"

# These values go into request headers, so they are kept to a conservative set
# of characters. The set is spelled out so the check does not depend on the
# locale, and a value that is already clean costs no extra process.
clean() {
  cleaned=$1
  case $cleaned in
    *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:/=@-]*)
      cleaned="$(printf '%s' "$cleaned" | LC_ALL=C tr -cd 'A-Za-z0-9._:/=@-')" ;;
  esac
}

clean "$TERM_PROGRAM"
program=$cleaned
# Only the identifier the running terminal set: one inherited from another
# terminal, as when an editor is opened from a shell, names the wrong window.
case $program in
  iTerm.app) clean "$ITERM_SESSION_ID" ;;
  Apple_Terminal) clean "$TERM_SESSION_ID" ;;
  *) clean "${WEZTERM_PANE:-$KITTY_WINDOW_ID}" ;;
esac
session=$cleaned
# kitty does not set TERM_PROGRAM.
if [ -z "$program" ] && [ -n "$KITTY_WINDOW_ID" ]; then program=kitty; fi

# The tty. This script's input is a pipe and it has no terminal of its own, so
# the answer is the tty of the process that started it, Claude Code, or of one
# a level or two above. That takes a ps, and the status line is redrawn several
# times a second, so it is looked up once and kept in a small file named for
# the parent process. The file also holds the terminal's identifier: if that
# has changed, the process number has been reused and the file is out of date.
tty=
cache="${TMPDIR:-/tmp}/wingmirror-tty-$PPID"
known=
known_session=
if [ -r "$cache" ] && read -r known known_session < "$cache" 2>/dev/null && [ "$known_session" = "$session" ]; then
  # "none" is kept as well, so a session without a terminal does not ask again.
  case ${known#/dev/ttys} in
    "$known" | '' | *[!0123456789]*) ;;
    *) tty=$known ;;
  esac
else
  pid=$PPID
  for level in 1 2 3; do
    found="$(ps -o tty= -o ppid= -p "$pid" 2>/dev/null)" || break
    name=
    read -r name pid <<LINE
$found
LINE
    case ${name#ttys} in
      "$name" | '' | *[!0123456789]*) ;;
      *) tty="/dev/$name"; break ;;
    esac
    case $pid in
      '' | 0 | 1 | *[!0123456789]*) break ;;
    esac
  done
  # Written only if the name is free, so a link left in a shared /tmp is never
  # followed.
  [ -e "$cache" ] && rm -f "$cache" 2>/dev/null
  ( set -C; printf '%s %s\n' "${tty:-none}" "$session" > "$cache" ) 2>/dev/null
fi

set --
[ -n "$program" ] && set -- "$@" -H "X-Wingmirror-Term-Program: $program"
[ -n "$tty" ] && set -- "$@" -H "X-Wingmirror-Tty: $tty"
[ -n "$session" ] && set -- "$@" -H "X-Wingmirror-Term-Session: $session"

printf '%s' "$input" | curl -s -o /dev/null --max-time 0.2 \
  -H 'Content-Type: application/json' "$@" --data-binary @- \
  "http://127.0.0.1:${WINGMIRROR_PORT:-7317}/hooks/claude/statusline" 2>/dev/null

# The command that was there before, saved by the installer on this machine.
# The folder is taken from the script's own path by the shell itself: this runs on every
# redraw, and asking `dirname` was one more process each time.
case $0 in
  */*) folder=${0%/*} ;;
  *) folder=. ;;
esac
previous="$folder/previous-statusline-command"
if [ -s "$previous" ]; then
  previous_command="$(cat "$previous")"
  printf '%s' "$input" | /bin/sh -c "$previous_command"
fi
exit 0
