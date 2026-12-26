#!/bin/bash
# Removes the RefSmith add-in from Microsoft Word for Mac.
WEF="$HOME/Library/Containers/com.microsoft.Word/Data/Documents/wef"
rm -f "$WEF/RefSmith.xml" "$WEF/CiteSmith.xml" "$WEF/CitationJedi.xml"
echo "RefSmith is removed from Word. Quit Word and open it again."
echo "Your documents keep their citations as they are; they just cannot be updated without the panel."
read -n 1 -s -r -p "Press any key to close this window."
