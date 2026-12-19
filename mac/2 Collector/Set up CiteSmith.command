#!/bin/bash
# Makes "CiteSmith.app" in your Applications folder (the one inside your home folder),
# using only what comes with macOS. Run it once, and again after you get a new version.
set -e
cd "$(dirname "$0")"
SRC="$PWD/files"
DEST="$HOME/Applications"
APP="$DEST/CiteSmith.app"

for f in CiteSmith.js parsers.js citesmith-core.js citesmith.icns; do
  if [ ! -f "$SRC/$f" ]; then echo "Missing files/$f. Unzip the whole folder again."; read -n 1 -s -r -p "Press any key to close."; exit 1; fi
done

echo "Making CiteSmith..."
osascript -e 'tell application "CiteSmith" to quit' >/dev/null 2>&1 || true
mkdir -p "$DEST"
rm -rf "$APP"
rm -rf "$DEST/Citation Jedi.app"                                    # earlier name
osacompile -l JavaScript -s -o "$APP" "$SRC/CiteSmith.js"            # -s: stays open until you quit it
cp "$SRC/parsers.js" "$SRC/citesmith-core.js" "$APP/Contents/Resources/"
cp "$SRC/citesmith.icns" "$APP/Contents/Resources/applet.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier edu.citesmith.collector" "$APP/Contents/Info.plist" 2>/dev/null || \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string edu.citesmith.collector" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true          # re-seal after adding the icon
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
touch "$APP"

echo
echo "Done: CiteSmith is in your Applications folder ($DEST)."
echo "Start it from there, from Launchpad, or with Spotlight (Cmd+Space, type CiteSmith)."
echo "Tip: once it is running, right-click its Dock icon > Options > Keep in Dock."
open -R "$APP"
read -n 1 -s -r -p "Press any key to close this window."
