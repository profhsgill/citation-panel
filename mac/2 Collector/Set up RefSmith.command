#!/bin/bash
# Makes "RefSmith.app" in your Applications folder (the one inside your home folder),
# using only what comes with macOS. Run it once, and again after you get a new version.
set -e
cd "$(dirname "$0")"
SRC="$PWD/files"
DEST="$HOME/Applications"
APP="$DEST/RefSmith.app"

for f in RefSmith.js parsers.js refsmith-core.js refsmith.icns; do
  if [ ! -f "$SRC/$f" ]; then echo "Missing files/$f. Unzip the whole folder again."; read -n 1 -s -r -p "Press any key to close."; exit 1; fi
done

echo "Making RefSmith..."
osascript -e 'tell application "RefSmith" to quit' >/dev/null 2>&1 || true
mkdir -p "$DEST"
rm -rf "$APP"
rm -rf "$DEST/CiteSmith.app" "$DEST/Citation Jedi.app"               # earlier names
osacompile -l JavaScript -s -o "$APP" "$SRC/RefSmith.js"            # -s: stays open until you quit it
cp "$SRC/parsers.js" "$SRC/refsmith-core.js" "$APP/Contents/Resources/"
cp "$SRC/refsmith.icns" "$APP/Contents/Resources/applet.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier edu.refsmith.collector" "$APP/Contents/Info.plist" 2>/dev/null || \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string edu.refsmith.collector" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true          # re-seal after adding the icon
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
touch "$APP"

echo
echo "Done: RefSmith is in your Applications folder ($DEST)."
echo "Start it from there, from Launchpad, or with Spotlight (Cmd+Space, type RefSmith)."
echo "Tip: once it is running, right-click its Dock icon > Options > Keep in Dock."
open -R "$APP"
read -n 1 -s -r -p "Press any key to close this window."
