#!/bin/bash
# Starts Citation Jedi (made by "Set up Citation Jedi.command"). Quit it from the Dock to stop.
APP="$HOME/Applications/Citation Jedi.app"
if [ ! -d "$APP" ]; then
  echo "Citation Jedi is not set up yet. Double-click \"Set up Citation Jedi.command\" first."
  read -n 1 -s -r -p "Press any key to close."; exit 1
fi
open "$APP"
osascript -e 'tell application "Terminal" to close (every window whose name contains "Start Citation Jedi")' >/dev/null 2>&1 &
exit 0
