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
reference; topics on each card, editable; a PDF link that opens the kept PDF through the Windows collector), **In text** (the citation at the cursor, all citations in the document), **Style** (citation style,
format, journal abbreviations) and **Review** (checks before submitting, convert to plain text, export).
Styles included: ACS, RSC, APA 7th, Chicago author-date, IEEE, MLA 9th, Vancouver (NLM); any other .csl can be added.

## Notes

- Publishing a new panel version: change the number in `docs/version.json`. Never change
  `docs/index.html` (Word keeps an old copy of it; it only loads the current version).
- Shared JavaScript has one master copy, in `docs/js`: `parsers.js` (the file reader shared with the panel) and
  `refsmith-core.js` (the collectors' library logic). Edit only the masters. `tools/Pack-RefSmith.ps1` copies them into
  `windows/2 Collector/files` and `mac/2 Collector/files` (first line says it is a copy), refuses to pack if any copy
  differs from its master, and makes `RefSmith-<version>.zip`. The Windows collector also holds `refsmith-pdf.js`, the PDF reader
  (the DOI, title and authors read from inside a PDF), tested with PdfTest-JS-11.
- The panel's PDF link goes to `docs/open-pdf.html`, which hands it to `refsmith:open?h=<PDF fingerprint>&p=<place in Papers>`.
  "Set up RefSmith" registers `refsmith:` for the Windows user (HKCU, no admin rights); `files/OpenPdf.ps1` finds the
  PDF in RefSmith's recent libraries and opens only a .pdf inside that library's Papers folder.
- Crossref types map to RefSmith's (journal article, book, book chapter, conference paper, thesis, report); anything else is Other.
  Editors, ISBN, series (`collection-title`) and a thesis's degree (`genre`) and university come from Crossref too. A PDF found by a
  Crossref title or ISBN search gets its full record by DOI before the reference is made.
- One way in (`Submit-References` in RefSmith.ps1): every source (PMID / DOI, citation files, typed in; PDFs through their
  review) goes through it: already in the library -> merged; must field empty and a DOI -> PubMed fills only empty fields;
  complete -> added (notice); still incomplete -> waits in Need verification (To check list, entries without a PDF are
  "ref:...") and the review opens. Must fields per type: refsmith-core.js `MUSTS`.
- The gate's verdict (`Set-Verdict`: status ok / attention / skip, and the missing fields) is set once and kept with each
  item (also in the To check list); windows only read it; a changed item goes through `Invoke-Gate` again.
- Citation files: cut into one record per reference (`rsSplitRecords`, text copied as it is); each record travels with its
  reference (`_recordText`) and is written to CitationFiles by `Add-ToLibrary` when the reference goes in, recorded as
  `cpRecord`; a reference that already has one keeps it. A file that cannot be cut cleanly is kept whole.
  Kept files are named from the first author, or the first editor when there are no authors (refsmith-core.js `nameWho`).
- Crossref text is cleaned of web marks and codes (`crText` in parsers.js); abbreviation dots are not added after "&".
- Each place has its own choice (settings `dlCiteMode`, `dlPdfMode`, `addMode`: auto = Add without asking, review = Review
  before adding); one reference under Review before adding opens `Show-HandForm -ReviewItemJson` (with a Library choice).
- Reference types and their fields (labels, hints, must fields): ONE list, `refTypes` / `mustsOf` in parsers.js. The Word
  panel's edit form and New menu, the Windows collector's forms and must checks (refsmith-core.js), and the Mac
  collector all use it. The date published is kept as Year and Month (a day it came with stays while those are unchanged).
- When a reference went into a library: `_collected` (ISO time), set and read only through `stampAdded` / `addedTime` in
  parsers.js, by the panel and both collectors.
- One look for every window of the Windows collector, in one file: `windows/2 Collector/files/RefSmith-theme.ps1`
  (loaded first by RefSmith.ps1). It holds every colour, font and size (`$Ui`) and every drawing part: `$PaintBtn`
  (buttons, bar items, tabs: hover grey with a gold line that follows the rounded corners, click darker grey, open tab
  pale gold), `New-Btn`, `New-Bar` / `New-BarItem`, `New-HeadBand` / `$PaintNavyBand` (navy band, gold line), `New-Footer`,
  `New-Card` / `New-Step`, `New-Link` / `New-IconLink`, `Add-BoxHint`, `Set-MenuTheme` (menus) and `Show-Message` (in
  place of Windows' message box). RefSmith.ps1 uses these names and has no colours or fonts of its own.
  C# only where PowerShell cannot do it (scaled screens, the Windows hand cursor and taskbar identity, the list that does
  not jump, the column headings' sort arrow, hand and tip); shared logic in the JavaScript files, so the Mac has it too.
- Topics are kept in each reference's `cpFolders` field (name kept so libraries and documents keep working).
- Word styles created in documents: "Citation Panel Citation" and "Citation Panel Bibliography"
  (names kept so existing documents keep working).
