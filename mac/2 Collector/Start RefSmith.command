#!/bin/bash
# Starts RefSmith (made by "Set up RefSmith.command"). Quit it from the Dock to stop.
APP="$HOME/Applications/RefSmith.app"
if [ ! -d "$APP" ]; then
  echo "RefSmith is not set up yet. Double-click \"Set up RefSmith.command\" first."
  read -n 1 -s -r -p "Press any key to close."; exit 1
fi
open "$APP"
osascript -e 'tell application "Terminal" to close (every window whose name contains "Start RefSmith")' >/dev/null 2>&1 &
exit 0
