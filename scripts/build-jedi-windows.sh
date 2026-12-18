#!/bin/sh
# Builds "Citation Jedi" for Windows into out/CitationJedi-Windows.zip
# (copies the Citation Panel's parsers.js so both read files the same way).
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd); OUT=${1:-$ROOT/out}
T=$(mktemp -d); D="$T/Citation Jedi"; mkdir -p "$D/files"
cp "$ROOT/jedi/windows/Citation Jedi.cmd" "$ROOT/jedi/windows/Make desktop shortcut.cmd" "$ROOT/jedi/windows/How to use Citation Jedi.txt" "$D/"
cp "$ROOT/jedi/windows/files/"* "$D/files/"
cp "$ROOT/docs/js/parsers.js" "$ROOT/jedi/shared/jedi-core.js" "$D/files/"
for f in "$D"/*.cmd "$D"/*.txt "$D"/files/*.ps1 "$D"/files/*.js; do sed -i 's/\r$//; s/$/\r/' "$f"; done
for f in "$D"/files/*.ps1; do printf '\357\273\277' | cat - "$f" > "$f.b" && mv "$f.b" "$f"; done   # UTF-8 mark for Windows PowerShell
mkdir -p "$OUT"; rm -f "$OUT/CitationJedi-Windows.zip"
(cd "$T" && zip -qr "$OUT/CitationJedi-Windows.zip" "Citation Jedi")
rm -rf "$T"; echo "$OUT/CitationJedi-Windows.zip"
