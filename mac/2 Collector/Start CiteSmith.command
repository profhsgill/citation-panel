#!/bin/bash
# Starts CiteSmith (made by "Set up CiteSmith.command"). Quit it from the Dock to stop.
APP="$HOME/Applications/CiteSmith.app"
if [ ! -d "$APP" ]; then
  echo "CiteSmith is not set up yet. Double-click \"Set up CiteSmith.command\" first."
  read -n 1 -s -r -p "Press any key to close."; exit 1
fi
open "$APP"
osascript -e 'tell application "Terminal" to close (every window whose name contains "Start CiteSmith")' >/dev/null 2>&1 &
exit 0
