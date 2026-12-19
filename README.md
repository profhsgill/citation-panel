# Citation Panel for Word

A citation side panel for Microsoft Word 365 (Windows and Mac), built as an Office Add-in.
It replaces EndNote's Cite While You Write for numbered styles such as ACS and RSC.

## What it does (version 0.5.5)
- **Import** .ris (publishers), .nbib (PubMed), .bib (BibTeX), .enw and EndNote .xml files:
  use *Add citations from → Citation files* or drag files onto the panel. Duplicates (same DOI, PMID or title) are merged.
- **Journal names**: full names are stored properly capitalized (PubMed's lower-case names and
  ' : subtitle' / '(place)' extras are cleaned). The style decides whether the full name or the abbreviation is printed.
  *Edit journal abbreviations* (... menu): one entry per journal, shared by all documents on this computer and copied
  into every document. PubMed's official abbreviation is looked up online once per journal (by ISSN, else title)
  and stored; .nbib files already carry it. When you edit a reference (pencil button), a different abbreviation
  shows PubMed's next to it and asks whether it applies to all references from the journal or only this one. Your most recent decision wins in every document.
  Export / Import journal abbreviations saves or loads the list as a file (backup, or to share with the lab).
- **Add by ID**: PubMed IDs and DOIs (looked up on PubMed / Crossref).
- **Cite**: tick references, put the cursor in the text, click *Insert citation*
  (or double-click a reference). With the cursor inside an existing citation, the references are added to it.
- **Bibliography** inserts the reference list at the cursor; **Update** renumbers everything.
  Numbers follow the order of first citation; ranges are compressed (1-3).
- **Styles**: ACS and RSC built in; add any CSL style (.csl) from https://www.zotero.org/styles via the ... menu.
- **Citation at cursor**: click inside a citation to remove one reference from it (✕), remove the whole citation,
  or jump to every place a reference is cited (*Where cited*). Also works from a bibliography entry.
- **Links**: citation numbers link to their bibliography entry (Ctrl+Click; Alt+Left Arrow to go back).
- **Format** (... menu): font and colour of citations, font/size/colour/spacing of the bibliography.
  These change the Word styles *Citation Panel Citation* and *Citation Panel Bibliography*;
  anything else can be changed in Word's Styles pane and survives Update.
- **Convert citations to plain text** (... menu) for final versions.
- **Editing** (pencil button): the form shows the fields of the reference type (journal, web page, book, chapter,
  report...). Web pages have Website name, URL and *Accessed on* (with a Today button). Save, Cancel or Esc close it.
  For web pages and reports, an author line without a comma is an organisation (e.g. World Health Organization).
- **Library inside the document**: references are stored in the .docx itself (saved when you save the document).
  Use the ... menu to export/import the library (.json) or export it as RIS.

## Folder layout
| Folder | What it is |
|---|---|
| `docs/` | The panel: `index.html` (loader, never changes), `panel.html` (layout), `css/`, `js/`. GitHub Pages publishes this folder; `npm start` serves the same folder locally. |
| `docs/js/` | `parsers.js` (file formats), `format.js` (citation formatting), `word.js` (Word), `app.js` (panel) |
| `docs/csl/` | Citation styles and the English locale (CSL, CC BY-SA 3.0, citationstyles.org) |
| `docs/lib/` | citeproc-js 2.5.0, the citation engine (CPAL / AGPL) |
| `manifests/` | `manifest-local.xml` (testing) and `manifest-github.xml` (published), plus Windows install scripts |

## Test locally
```
npm install          (first time only)
npm start            (keep running)
npm run sideload     (opens Word with the LOCAL panel)
```
After editing files in `docs/`, right-click inside the panel > Reload.

## Publish a new version
1. Change the number in `docs/version.json` (for example `0.3.3`).
2. `git add .`  `git commit -m "message"`  `git push`  - GitHub Pages updates in about a minute.

**Never change `docs/index.html`.** Word may keep an old copy of it. It only reads `version.json` (never cached)
and loads that version's files. The panel's layout is in `docs/panel.html`, which the code loads with the
version number, so layout changes reach Word without clearing any cache.
Always bump `version.json` when publishing.

## Citation Jedi (collecting references, outside Word)

`jedi/` holds Citation Jedi: you start it when you want to collect references, and close it when done.
While open, it watches Downloads; for each citation file it asks which library to add it to (or
creates one), then moves the file into a "Citation records" folder next to that library. The library
is the same .json format the panel's *Add citations from → Library* reads, and importing again only adds new papers.

- `jedi/shared/jedi-core.js`: shared logic (uses the panel's `docs/js/parsers.js`, plain ES5)
- `jedi/windows/`: Windows version (PowerShell + Windows Forms, nothing to install)
- Build the Windows zip: `scripts/build-jedi-windows.sh` (copies parsers.js into it)
- Mac version: to come.
