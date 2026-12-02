#!/bin/zsh
# Prints what the running (sandboxed) Notchpod logged in the last N minutes (default 10).
/usr/bin/log show --style compact --info --last "${1:-10}m" --predicate 'subsystem == "app.notchpod"' | grep -v '^Timestamp' \
  | sed -E 's/^([0-9-]+ )?([0-9:.]+) +[A-Za-z]+ +Notchpod\[[0-9:a-f]+\] +\[app.notchpod:app\] /\2 /'
