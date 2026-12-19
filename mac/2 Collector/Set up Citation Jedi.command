#!/bin/bash
# Makes "Citation Jedi.app" in your Applications folder (the one inside your home folder),
# using only what comes with macOS. Run it once, and again after you get a new version.
set -e
cd "$(dirname "$0")"
SRC="$PWD/files"
DEST="$HOME/Applications"
APP="$DEST/Citation Jedi.app"

for f in CitationJedi.js parsers.js jedi-core.js jedi.icns; do
  if [ ! -f "$SRC/$f" ]; then echo "Missing files/$f. Unzip the whole folder again."; read -n 1 -s -r -p "Press any key to close."; exit 1; fi
done

echo "Making Citation Jedi..."
osascript -e 'tell application "Citation Jedi" to quit' >/dev/null 2>&1 || true
mkdir -p "$DEST"
rm -rf "$APP"
osacompile -l JavaScript -s -o "$APP" "$SRC/CitationJedi.js"            # -s: stays open until you quit it
cp "$SRC/parsers.js" "$SRC/jedi-core.js" "$APP/Contents/Resources/"
cp "$SRC/jedi.icns" "$APP/Contents/Resources/applet.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier edu.citationjedi.collector" "$APP/Contents/Info.plist" 2>/dev/null || \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string edu.citationjedi.collector" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true          # re-seal after adding the icon
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
touch "$APP"

echo
echo "Done: Citation Jedi is in your Applications folder ($DEST)."
echo "Start it from there, from Launchpad, or with Spotlight (Cmd+Space, type Citation Jedi)."
echo "Tip: once it is running, right-click its Dock icon > Options > Keep in Dock."
open -R "$APP"
read -n 1 -s -r -p "Press any key to close this window."
