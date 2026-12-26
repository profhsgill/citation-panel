# RefSmith

Citations and bibliographies in Microsoft Word (ACS, RSC and other CSL styles), plus a collector
that gathers downloaded citation files (PubMed, publishers) into a library for each project.

Website (the Word panel): https://profhsgill.github.io/citation-panel/

## Folders

| Folder | What it is |
|---|---|
| `docs/` | The Word panel. GitHub Pages serves it from here. |
| `windows/1 Word add-in/` | Adds the RefSmith button (References tab) to Word on Windows. |
| `windows/2 Collector/` | RefSmith collector for Windows. |
| `mac/1 Word add-in/` | Adds the RefSmith button (References tab) to Word on Mac. |
| `mac/2 Collector/` | RefSmith collector for Mac. |

`windows/` and `mac/` are ready to hand out as they are; each has its own instructions (.txt).

## The panel (v0.9)

Tabs: **Library** (add citations from a library, citation files, PMID/DOI or typed in; Cite and Edit on each
reference), **In text** (the citation at the cursor, all citations in the document), **Style** (citation style,
format, journal abbreviations) and **Review** (checks before submitting, convert to plain text, export).
Styles included: ACS, RSC, APA 7th, Chicago author-date, IEEE, MLA 9th, Vancouver (NLM); any other .csl can be added.

## The web collector (v0.9.14, being tried out)

Open **https://profhsgill.github.io/citation-panel/collector/** in Chrome or Edge (Windows or Mac).
It does what the Windows and Mac collectors do, in one version for both: it watches the downloads
folder, asks which library to add each citation file to (or adds it straight away), skips papers
already in the library, and moves added files into a `Citation records` folder inside Downloads.
It also lists the library (search, delete) and keeps an activity log.
Install it as an app from the browser's address bar so it opens in its own window.
Its files are `docs/collector/`; it uses the panel's own reader (`docs/js/parsers.js`, `docs/js/refsmith-core.js`).

## Notes

- Publishing a new panel version: change the number in `docs/version.json`. Never change
  `docs/index.html` (Word keeps an old copy of it; it only loads the current version).
- The collectors' `files/` folders hold copies of `docs/js/parsers.js` (the file reader shared
  with the panel) and `refsmith-core.js`.
- Word styles created in documents: "Citation Panel Citation" and "Citation Panel Bibliography"
  (names kept so existing documents keep working).
