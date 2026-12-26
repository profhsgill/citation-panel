#!/bin/bash
# Adds the RefSmith add-in to Microsoft Word for Mac.
# Word for Mac loads add-ins whose description file (manifest) is in this folder:
#   ~/Library/Containers/com.microsoft.Word/Data/Documents/wef
cd "$(dirname "$0")"
WEF="$HOME/Library/Containers/com.microsoft.Word/Data/Documents/wef"
if [ ! -f manifest-github.xml ]; then
  echo "manifest-github.xml was not found next to this file. Unzip the whole folder again."
  read -n 1 -s -r -p "Press any key to close."; exit 1
fi
mkdir -p "$WEF"
rm -f "$WEF/CiteSmith.xml" "$WEF/CitationJedi.xml"                   # earlier names
cp manifest-github.xml "$WEF/RefSmith.xml"
echo "RefSmith is added to Word."
echo
echo "Next: quit Word completely (Word > Quit Word) and open it again."
echo "Then: Home > Add-ins (or Insert > Add-ins > My Add-ins) > RefSmith."
echo "After that, the Citations button is on the References tab."
read -n 1 -s -r -p "Press any key to close this window."
