/* Copy of docs/js/refsmith-core.js, written by tools/Pack-RefSmith.ps1. Edit the master, not this copy. */
/* RefSmith - shared logic for Windows and Mac.
 * Uses the Citation Panel's own reader (parsers.js, loaded before this file), so a downloaded
 * file is read exactly as the panel in Word would read it.
 * Plain older JavaScript (ES5) on purpose: Windows runs it in its built-in browser engine.
 * Every function takes and returns text, so the Windows and Mac scripts can call it easily.
 */
(function (root) {
  "use strict";
  var P = root.CPParsers;

  // Older engines lack String.normalize (used only to join accents in BibTeX names).
  if (!String.prototype.normalize) String.prototype.normalize = function () { return String(this); };

  function str(v) { return v == null ? "" : String(v); }

  function label(it) {
    var a = (it.author || [])[0] || (it.editor || [])[0] || {};
    var who = a.family || a.literal || "";
    if (who && ((it.author || []).length > 1)) who += " et al.";
    var y = ((it.issued || {})["date-parts"] || [[""]])[0][0] || "";
    var t = str(it.title);
    if (t.length > 90) t = t.slice(0, 88) + "\u2026";
    return (who ? who + (y ? " " + y : "") + ": " : (y ? y + ": " : "")) + t;
  }

  // text of a downloaded file -> {format, count, labels[], items[]}
  var lastItems = [];
  function rsParse(text) {
    var r = { format: "", items: [] };
    try { r = P.parseAny(text); } catch (e) { r = { format: "", items: [] }; }
    lastItems = r.items;
    return JSON.stringify({ format: r.format, count: r.items.length, labels: r.items.map(label) });
  }

  function newLibrary(name) {
    var now = new Date().toISOString();
    return { app: "citation-panel", kind: "library", version: 1, name: str(name) || "Citation library",
      created: now, exported: now, nextId: 1, items: {} };
  }

  function readLibrary(text) {
    var j = JSON.parse(text);
    if (!j || typeof j !== "object" || j.kind === "journal-list" || !j.items || typeof j.items !== "object") return null;
    return j;
  }

  // Number of references in a library file, or -1 if the text is not a library.
  function rsCount(text) {
    try { var j = readLibrary(text); return j ? Object.keys(j.items).length : -1; } catch (e) { return -1; }
  }

  function rsNewLibrary(name) { return JSON.stringify(newLibrary(name), null, 1); }

  // Adds items (JSON array from rsParse) to a library (its text). Duplicates (same DOI, PMID,
  // or same title and year) are merged: the existing record only gains fields it lacked.
  // -> {library: new text, added, already, labelsAdded[], labelsAlready[], total}
  // the items of the last file read, as choices for a PDF (label + item)
  function rsParsedCandidates() {
    return JSON.stringify((lastItems || []).map(function (it) { return { label: label(it), itemJson: JSON.stringify(it), score: 1 }; }));
  }
  function rsAdd(libText, itemsJson) {
    var lib = readLibrary(libText);
    if (!lib) throw new Error("not a library");
    var items = JSON.parse(itemsJson), idx = {}, out = { added: 0, already: 0, labelsAdded: [], labelsAlready: [], ids: [] };
    var maxId = 0;
    Object.keys(lib.items).forEach(function (id) {
      P.keysOf(lib.items[id]).forEach(function (k) { idx[k] = id; });
      var n = /^r(\d+)$/.exec(id); if (n) maxId = Math.max(maxId, +n[1]);
    });
    var next = Math.max(+lib.nextId || 1, maxId + 1);
    items.forEach(function (it) {
      var keys = P.keysOf(it), hit = null;
      keys.forEach(function (k) { if (!hit && idx[k]) hit = idx[k]; });
      if (hit) {
        P.mergeInto(lib.items[hit], it);
        // keep PubMed's journal abbreviation if this copy has one and the stored one does not
        if (it._abbrNLM && !lib.items[hit]._abbrNLM) lib.items[hit]._abbrNLM = it._abbrNLM;
        out.already++; out.labelsAlready.push(label(it)); out.ids.push(hit);
      } else {
        var id = "r" + (next++), rec = {};
        // _abbrNLM (PubMed's official journal abbreviation) is kept: the panel reads it on import.
        Object.keys(it).forEach(function (k) { if (k.charAt(0) !== "_" || k === "_abbrNLM") rec[k] = it[k]; });
        rec.id = id;
        P.stampAdded(rec);
        lib.items[id] = rec;
        keys.forEach(function (k) { idx[k] = id; });
        out.added++; out.labelsAdded.push(label(it)); out.ids.push(id);
      }
    });
    lib.nextId = next;
    lib.exported = new Date().toISOString();
    if (!lib.app) lib.app = "citation-panel";
    if (!lib.kind) lib.kind = "library";
    out.total = Object.keys(lib.items).length;
    out.library = JSON.stringify(lib, null, 1);
    return JSON.stringify(out);
  }

  // Which of these references (JSON array) are already in the library (same DOI, PMID, or title and year,
  // as rsAdd decides) -> JSON array, one per reference: the existing id, or "" for a new one
  function rsExisting(libText, itemsJson) {
    var lib = readLibrary(libText); if (!lib) throw new Error("not a library");
    var idx = {};
    Object.keys(lib.items).forEach(function (id) { P.keysOf(lib.items[id]).forEach(function (k) { idx[k] = id; }); });
    return JSON.stringify(JSON.parse(itemsJson).map(function (it) {
      var hit = ""; P.keysOf(it).forEach(function (k) { if (!hit && idx[k]) hit = idx[k]; }); return hit;
    }));
  }

  // Adds what rsParse read last (saves passing the references back and forth).
  // The new library text is kept apart (rsLastLibrary), so the summary stays small.
  var lastLibrary = "";
  function rsAddParsed(libText) {
    var r = JSON.parse(rsAdd(libText, JSON.stringify(lastItems)));
    lastLibrary = r.library; delete r.library;
    return JSON.stringify(r);
  }
  function rsLastLibrary() { return lastLibrary; }

  // The library's references as short rows for a list, newest first:
  // -> [{id, year, author, title, journal, ..., missing}] (missing: the required fields it lacks, "" when none) (or [] if the text is not a library)
  function rsList(libText) {
    var lib; try { lib = readLibrary(libText); } catch (e) { lib = null; }
    if (!lib) return "[]";
    var ids = Object.keys(lib.items);
    ids.sort(function (a, b) {
      var ca = P.addedTime(lib.items[a]), cb = P.addedTime(lib.items[b]);
      return ca < cb ? 1 : ca > cb ? -1 : (a < b ? -1 : a > b ? 1 : 0);
    });
    return JSON.stringify(ids.map(function (id) {
      var it = lib.items[id], a = (it.author || [])[0] || (it.editor || [])[0] || {};
      var who = a.family || a.literal || "";
      if (who && (it.author || []).length > 1) who += " et al.";
      return { id: id, year: str((((it.issued || {})["date-parts"] || [[""]])[0] || [""])[0]), author: who,
        title: str(it.title), journal: str(it["container-title-short"] || it["container-title"] || it.publisher), pdf: str(it.cpPdf), rec: str(it.cpRecord), added: str(it._collected),
        folders: (it.cpFolders || []).join(", "), supp: suppList(it).length, missing: missingOf(it).join(", "), source: it.cpSource || "" };
    }));
  }

  // Removes references -> {library: new text, removed} or {error: reason}.
  // ids: one per line (or a JSON array of ids).
  function rsDelete(libText, idsText) {
    try {
      var lib = readLibrary(libText);
      if (!lib) return JSON.stringify({ error: "this is not a citation library" });
      var t = str(idsText), ids;
      if (t.charAt(0) === "[") ids = JSON.parse(t);
      else ids = t.split(/[\r\n,]+/);
      var removed = 0;
      for (var i = 0; i < ids.length; i++) {
        var id = str(ids[i]).replace(/^\s+|\s+$/g, "");
        if (id && lib.items.hasOwnProperty(id)) { delete lib.items[id]; removed++; }
      }
      lib.exported = new Date().toISOString();
      return JSON.stringify({ library: JSON.stringify(lib, null, 1), removed: removed });
    } catch (e) {
      return JSON.stringify({ error: (e && (e.message || e.description)) || String(e) });
    }
  }


  // ================================================================ adding by hand, by DOI, from PDFs
  function trim(s) { return str(s).replace(/^\s+|\s+$/g, ""); }

  // A reference typed into the form -> [item] (JSON). Authors and editors: one per line, "Family, Given".
  function rsMakeItem(fieldsJson) {
    var f = JSON.parse(fieldsJson), it = { type: f.type || "article-journal" };
    function names(text) {
      var out = [];
      str(text).split(/\r?\n|;/).forEach(function (l) { var n = P.parseName(l); if (n) out.push(n); });
      return out;
    }
    var a = names(f.author), e = names(f.editor);
    if (a.length) it.author = a;
    if (e.length) it.editor = e;
    ["title", "container-title", "container-title-short", "collection-title", "volume", "issue", "publisher", "publisher-place", "edition", "genre", "number", "URL", "PMID", "ISBN"].forEach(function (k) {
      if (trim(f[k])) it[k] = trim(f[k]);
    });
    if (trim(f.page)) it.page = P.expandPages(trim(f.page));
    if (trim(f.DOI)) it.DOI = P.cleanDOI(f.DOI) || trim(f.DOI);
    var ym = yearMonth(f.year, f.month); if (ym) it.issued = { "date-parts": [ym] };
    if (trim(f.accessed)) { var ad = P.parseDate(trim(f.accessed)); if (ad) it.accessed = ad; }
    if (!it.title) throw new Error("a title is needed");
    return JSON.stringify([it]);
  }

  // The form's Year and Month -> [year] or [year, month] (null without a year)
  function yearMonth(year, month) {
    var y = parseInt(trim(year), 10), m = parseInt(trim(month), 10);
    if (!(y >= 1000 && y <= 9999)) return null;
    return (m >= 1 && m <= 12) ? [y, m] : [y];
  }

  // ================================================================ editing a reference
  // The form's fields for a reference (author and editor one per line "Family, Given"; the date published as Year and
  // Month; accessed as 2005-03-15). Which fields a type has: the shared list (parsers.js refTypes).
  // and the form's fields put back: only a field whose text was changed is changed; every other field of the
  // reference (its PDF, supplements, folders, note, and fields the form does not show) stays as it was.
  function isArr(v) { return Object.prototype.toString.call(v) === "[object Array]"; }
  function nameLines(list) {
    var out = [];
    (isArr(list) ? list : []).forEach(function (a) {
      if (!a) return;
      var t = a.literal ? str(a.literal) : [str(a.family), str(a.given)].filter(function (x) { return x; }).join(", ");
      if (t) out.push(t);
    });
    return out.join("\r\n");
  }
  function dateText(d) {
    if (!d) return "";
    var p = (isArr(d["date-parts"]) && isArr(d["date-parts"][0])) ? d["date-parts"][0] : [], out = [];
    for (var i = 0; i < p.length; i++) {
      if (p[i] === null || p[i] === undefined || p[i] === "") break;
      var n = +p[i]; out.push(i && n < 10 ? "0" + n : String(n));
    }
    return out.length ? out.join("-") : str(d.raw || d.literal);
  }
  var EDIT_TEXT = ["title", "container-title", "container-title-short", "collection-title", "volume", "issue", "page", "publisher", "publisher-place",
    "edition", "genre", "number", "URL", "PMID", "ISBN", "DOI"];
  function datePart(d, i) { var p = (d && isArr(d["date-parts"]) && isArr(d["date-parts"][0])) ? d["date-parts"][0] : []; return p[i] ? String(+p[i]) : ""; }
  function fieldsOf(it) {
    var f = { type: str(it.type) || "article-journal", author: nameLines(it.author), editor: nameLines(it.editor),
      year: datePart(it.issued, 0) || str((it.issued || {}).raw || (it.issued || {}).literal), month: datePart(it.issued, 1), accessed: dateText(it.accessed),
      topics: (isArr(it.cpFolders) ? it.cpFolders : []).join("\r\n") };   // topics: kept in cpFolders, one per line
    EDIT_TEXT.forEach(function (k) { var v = it[k]; if (isArr(v)) v = v[0]; f[k] = str(v); });
    return f;
  }
  function nameList(text) {
    var out = [];
    str(text).split(/\r?\n|;/).forEach(function (l) { var n = P.parseName(l); if (n) out.push(n); });
    return out;
  }
  function applyFields(old, f) {
    var it = JSON.parse(JSON.stringify(old)), was = fieldsOf(old);
    function changed(k) { return f.hasOwnProperty(k) && trim(f[k]) !== trim(was[k]); }
    if (trim(f.type) && trim(f.type) !== str(old.type)) it.type = trim(f.type);
    if (changed("author")) { var a = nameList(f.author); if (a.length) it.author = a; else delete it.author; }
    if (changed("editor")) { var e = nameList(f.editor); if (e.length) it.editor = e; else delete it.editor; }
    // the date published: Year and Month (a day it had is kept while its year and month stay the same)
    if (changed("year") || changed("month")) {
      var ym = yearMonth(f.hasOwnProperty("year") ? f.year : was.year, f.hasOwnProperty("month") ? f.month : was.month);
      if (!ym) delete it.issued;
      else {
        var prev = (old.issued && isArr(old.issued["date-parts"]) && isArr(old.issued["date-parts"][0])) ? old.issued["date-parts"][0] : [];
        if (ym.length === 2 && +prev[0] === ym[0] && +prev[1] === ym[1] && prev[2]) ym.push(+prev[2]);
        it.issued = { "date-parts": [ym] };
      }
    }
    if (changed("topics")) {
      var seen = {}, tl = [];
      str(f.topics).split(/\r?\n/).forEach(function (x) { x = trim(x); if (x && !seen[x.toLowerCase()]) { seen[x.toLowerCase()] = true; tl.push(x); } });
      if (tl.length) it.cpFolders = tl; else delete it.cpFolders;
    }
    if (changed("accessed")) { var ad = trim(f.accessed) ? P.parseDate(trim(f.accessed)) : null; if (ad) it.accessed = ad; else delete it.accessed; }
    EDIT_TEXT.forEach(function (k) {
      if (!changed(k)) return;
      var v = trim(f[k]);
      if (k === "page" && v) v = P.expandPages(v);
      if (k === "DOI" && v) v = P.cleanDOI(v) || v;
      if (v) it[k] = v; else delete it[k];
      // a journal's abbreviation belongs to the old journal
      if (k === "container-title") { delete it._abbrNLM; delete it["container-title-short"]; delete it.journalAbbreviation; }
    });
    if (!trim(isArr(it.title) ? it.title[0] : it.title)) throw new Error("a title is needed");
    return it;
  }
  // a reference of the library -> its form fields (JSON)
  function asError(e) { return JSON.stringify({ error: e && e.message ? e.message : String(e) }); }
  function rsItemFields(libText, id) {
    try {
      var lib = readLibrary(libText);
      if (!lib || !lib.items[id]) throw new Error("reference not found");
      return JSON.stringify(fieldsOf(lib.items[id]));
    } catch (e) { return asError(e); }
  }
  // a reference not yet in the library (a possible paper for a PDF) -> its form fields (JSON)
  function rsFieldsOfItem(itemJson) { try { return JSON.stringify(fieldsOf(JSON.parse(itemJson))); } catch (e) { return asError(e); } }
  // the form's fields put into a reference of the library -> {library, label}
  function rsUpdateItem(libText, id, fieldsJson) {
    try {
      var lib = readLibrary(libText);
      if (!lib || !lib.items[id]) throw new Error("reference not found");
      var it = applyFields(lib.items[id], JSON.parse(fieldsJson));
      it.id = id;
      lib.items[id] = it;
      lib.exported = new Date().toISOString();
      return JSON.stringify({ library: JSON.stringify(lib, null, 1), label: label(it) });
    } catch (e) { return asError(e); }
  }
  // the form's fields put into a possible paper -> {itemJson, label}
  function rsEditItem(itemJson, fieldsJson) {
    try {
      var it = applyFields(JSON.parse(itemJson), JSON.parse(fieldsJson));
      return JSON.stringify({ itemJson: JSON.stringify(it), label: label(it) });
    } catch (e) { return asError(e); }
  }

  // ================================================================ must fields
  // What each type must have: the shared list (parsers.js mustsOf), the same for the Word panel and both collectors.
  // -> [["author|editor", "Authors or Editors"], ...] (form field names; one of them is enough)
  function mustsOf(type) { return P.mustsOf(type).map(function (m) { return [m.keys.join("|"), m.label]; }); }
  // the labels of the must fields a reference lacks
  function missingOf(it) {
    var f = fieldsOf(it), out = [];
    mustsOf(str(it.type)).forEach(function (m) {
      var any = m[0].split("|").some(function (k) { return trim(f[k]); });
      if (!any) out.push(m[1]);
    });
    return out;
  }
  // a reference (JSON) -> the must fields it lacks, as "Journal, Volume, Pages" ("" when none)
  // The way a reference came in, kept with it (RefSmith writes it when it adds one: "PDF · added by you", "DOI" ...)
  function rsWithSource(itemJson, label) { try { var it = JSON.parse(itemJson); if (label) it.cpSource = String(label); return JSON.stringify(it); } catch (e) { return itemJson; } }
  function rsMissing(itemJson) { try { return missingOf(JSON.parse(itemJson)).join(", "); } catch (e) { return ""; } }
  // PubMed's record (MEDLINE text) for a reference that lacks must fields: only its empty fields are filled
  // (Crossref's are never replaced), and only when PubMed's record has the same DOI. -> {itemJson, label, filled}
  var PUBMED_FILL = [["title", "Title"], ["container-title", "Journal"], ["volume", "Volume"], ["issue", "Issue"], ["page", "Pages"],
    ["issued", "Year"], ["PMID", "PMID"], ["_abbrNLM", ""]];
  function rsFillFromPubMed(itemJson, medlineText) {
    try {
      var it = JSON.parse(itemJson), r = P.parseAny(str(medlineText)), pm = r.items[0];
      if (!pm) throw new Error("PubMed's record could not be read");
      if (!it.DOI || str(pm.DOI).toLowerCase() !== str(it.DOI).toLowerCase()) throw new Error("PubMed's record has another DOI (" + (str(pm.DOI) || "none") + ")");
      var filled = [];
      function empty(v) { return v === undefined || v === null || v === "" || (isArr(v) && !v.length); }
      PUBMED_FILL.forEach(function (f) {
        if (empty(it[f[0]]) && !empty(pm[f[0]])) { it[f[0]] = pm[f[0]]; if (f[1]) filled.push(f[1]); }
      });
      if (empty(it.author) && !empty(pm.author)) { it.author = pm.author; filled.push("Authors"); }
      return JSON.stringify({ itemJson: JSON.stringify(it), label: label(it), filled: filled.join(", ") });
    } catch (e) { return asError(e); }
  }
  // a type -> its must fields for the form: [{keys: ["author", "editor"], label}]
  function rsMustFields(type) { return JSON.stringify(P.mustsOf(str(type))); }
  // the shared list of types and their fields (parsers.js refTypes), for the collectors' forms
  function rsRefTypes() { return JSON.stringify(P.refTypes()); }

  // A Crossref record (the whole answer for one DOI) -> [item] (JSON)
  function rsFromCrossref(jsonText) {
    var j = JSON.parse(jsonText);
    return JSON.stringify([P.fromCrossref(j.message || j)]);
  }

  // ---- telling papers apart: titles compared word by word
  function words(t) {
    return str(t).toLowerCase().replace(/<[^>]+>/g, " ").replace(/[^a-z0-9\u00c0-\u024f]+/g, " ").split(" ")
      .filter(function (w) { return w.length > 2; });
  }
  function titleLikeness(a, b) {
    var A = words(a), B = words(b);
    if (!A.length || !B.length) return 0;
    var seen = {}, common = 0;
    A.forEach(function (w) { seen[w] = (seen[w] || 0) + 1; });
    B.forEach(function (w) { if (seen[w]) { seen[w]--; common++; } });
    return 2 * common / (A.length + B.length);
  }
  function yearOf(it) { return str((((it.issued || {})["date-parts"] || [[""]])[0] || [""])[0]); }
  function familyOf(it) { var a = (it.author || [])[0] || {}; return str(a.family || a.literal).toLowerCase(); }

  // ---- what a PDF says about itself.
  // text: the PDF's text, or as much of its inside as could be read; meta: {title, author, subject, keywords, doi}
  // -> {doi, title, year, author}
  var DOI_RE = /\b(10\.\d{4,9}\/[^\s"<>\]\[{}]+)/;
  function cleanFoundDoi(d) {
    d = str(d).replace(/%2F/gi, "/").replace(/[.,;:)\]}>'"]+$/, "");
    // links to supplementary material or to a page of the article, not the article itself
    d = d.replace(/\/-\/DC[\w.-]*$/i, "").replace(/\/(abstract|full|pdf|epdf|fulltext|html|suppl[\w.-]*|figures?[\w.-]*|meta)$/i, "")
      .replace(/\.(pdf|html?)$/i, "").replace(/[.,;:)\]}>'"]+$/, "");
    if ((d.match(/\(/g) || []).length < (d.match(/\)/g) || []).length) d = d.replace(/\)+$/, "");
    return d;
  }
  // a real DOI has a suffix of a few characters at least (10.1016/j is a broken piece of one)
  function goodDoi(d) { var m = /^10\.\d{4,9}\/(.+)$/.exec(str(d)); return !!(m && m[1].length >= 4 && /[0-9]/.test(m[1] + "")); }
  // A DOI read from page text can run into the next words ("10.1038/nri7051.Dennert"): shorter versions to try
  function rsDoiVariants(doi) {
    var out = [], d = cleanFoundDoi(doi);
    function add(x) { x = cleanFoundDoi(x); if (goodDoi(x) && out.indexOf(x) < 0) out.push(x); }
    add(d);
    add(d.replace(/\d*\.?[A-Z][a-z]+[\w.]*$/, ""));            // "...nri7051.Dennert" -> "...nri705"
    add(d.replace(/\d\.?[A-Z][a-z]+[\w.]*$/, ""));
    var cut = d;
    for (var i = 0; i < 3; i++) {
      var k = Math.max(cut.lastIndexOf("."), cut.lastIndexOf("/"), cut.lastIndexOf("-"));
      if (k <= cut.indexOf("/") + 3) break;
      cut = cut.slice(0, k); add(cut);
    }
    return JSON.stringify(out.slice(0, 5));
  }
  // words run together by the PDF ("Three-DimensionalCellCultureSystems") get their spaces back
  function splitRunTogether(t) { return /\S{25,}/.test(t) ? t.replace(/([a-z])([A-Z])/g, "$1 $2").replace(/([a-z]),([A-Za-z])/g, "$1, $2") : t; }
  function plausibleTitle(t) {
    t = splitRunTogether(trim(t).replace(/\s+/g, " "));
    if (t.length < 12 || t.length > 300) return "";
    if (/^(microsoft word|untitled|document|title|pdf|slide|powerpoint)\b/i.test(t)) return "";
    if (/\[converted\]|\blogo\b|_logo/i.test(t)) return "";                     // a picture's name, e.g. "NBT_logo_small [Converted].eps"
    if (/\.(docx?|pdf|tex|indd|qxd|dvi|eps|ai|jpe?g|png|tiff?|gif|bmp|psd|svg|wmf|emf|cdr)$/i.test(t) || /^[\w\-]+$/.test(t) || /^[\w\-. ]+_[\w\-. ]+$/.test(t)) return "";
    if (/\.\.|^[a-z]{1,5}\d{4,}|^(main[_ ]text|root|layer \d+|untitled|es-\w+)$/i.test(t)) return "";   // typesetting codes
    if ((t.match(/\d/g) || []).length > t.length * 0.3) return "";
    if (/\S{32,}/.test(t)) return "";                              // words run together: unreadable
    if (words(t).length < 3) return "";
    return t.replace(/^(chapter|ch\.)\s*\d+\s*[:.\-\u2013]?\s*/i, "")            // "Chapter 10: ..." -> the title itself
            .replace(/^\d{1,3}(?=[A-Z][a-z])/, "");                                // "19New Techniques" (chapter number run in) -> "New Techniques"
  }
  // Every DOI the PDF offers, best first: the page text (whole, with long dashes and line breaks mended),
  // the PDF's raw inside (often broken into pieces: weighed little), and the file name or title field
  // (journals' codes such as pnas.1103113108, adt.2014.573, a publisher's PII). Several are tried and checked.
  var DOI_ALL = /10\.\d{4,9}\/[-._;()\/:A-Za-z0-9]+/g;
  function doiCandidates(text, meta) {
    var score = {}, from = {}, order = [], labelled = {};
    function add(d, pts, src) {
      d = cleanFoundDoi(d).toLowerCase();
      if (!goodDoi(d) || /[.\/-]$/.test(d) || d.split("/").slice(1).join("/").length < 6) return;   // too short: a piece
      if (score[d] === undefined) { score[d] = 0; from[d] = src; order.push(d); }
      score[d] += pts;
    }
    var t = str(text).slice(0, 80000).replace(/[\u2010-\u2015\u2212\u0096\u0097]/g, "-").replace(/\u00ad/g, "");   // long dashes (also as Windows-1252 bytes)
    // a dash inside a DOI written with spaces around it ("10.1007/s10815 - 010 - 9500-x")
    for (var k = 0; k < 4; k++) t = t.replace(/(10\.\d{4,9}\/[-._;()\/:A-Za-z0-9]*[A-Za-z0-9])[ \t]+-[ \t]+(?=[A-Za-z0-9])/g, "$1-");
    // a DOI broken at a line end ("10.1016/j." + "jbiosc...", "10.1089/" + "ten..."), not one that ends a reference
    t = t.replace(/(10\.\d{4,9}\/[-._;()\/:A-Za-z0-9]*[\/-])[ \t]*\r?\n[ \t]*(?=[A-Za-z0-9(])/g, "$1")
      .replace(/(10\.\d{4,9}\/[-._;()\/:A-Za-z0-9]*\.)[ \t]*\r?\n[ \t]*(?=[a-z])/g, "$1");
    t = t.replace(/(\bdoi\s*[:.]?[ \t]*)(10\.\d{4,9}[ \t]*\/(?:[ \t]?[-._;()\/:A-Za-z0-9]+){1,8})/gi, function (m, a, b) {
      return a + b.replace(/[ \t]*([.\/])[ \t]*/g, "$1");                                                    // "10.14800/ scti . 1541"
    });
    var m, seen = {};
    DOI_ALL.lastIndex = 0;
    while ((m = DOI_ALL.exec(t))) {
      var raw = m[0], d = cleanFoundDoi(raw).toLowerCase(), before = t.slice(Math.max(0, m.index - 12), m.index);
      var pts = (seen[d] = (seen[d] || 0) + 1) <= 5 ? 1 : 0;                                // each time it is printed (up to 5)
      var lab = /(doi\s*[:.]?\s*|doi\.org\/|\/doi\/)$/i.test(before);
      if (lab) pts += 2;                                                                     // labelled "DOI ..."
      if (/\.$/.test(raw)) pts -= 1;                                                         // ends a sentence: a reference
      else if (lab) labelled[d] = (labelled[d] || 0) + 1;
      add(d, pts, "text");
    }
    var rawCount = {};
    (meta.dois || []).forEach(function (r) {
      var d = cleanFoundDoi(str(r).replace(/\\([()\\])/g, "$1")).toLowerCase();
      if ((rawCount[d] = (rawCount[d] || 0) + 1) <= 4) add(d, 0.5, "links");
    });
    var prefixes = ["10.1089"];
    order.concat(meta.dois || []).forEach(function (d) { var p = /^(10\.\d{4,9})\//.exec(str(d)); if (p && prefixes.indexOf(p[1]) < 0) prefixes.push(p[1]); });
    [str(meta.file).replace(/\.pdf$/i, ""), str(meta.title)].forEach(function (n) {
      var h;
      if ((h = /pnas\.(\d{9,10})/i.exec(n))) add("10.1073/pnas." + h[1], 2.5, "name");
      if ((h = /\b(S?\d{4}-\d{3}[\dX]\(\d\d\)\d{5}-[\dX])/i.exec(n))) add("10.1016/" + h[1], 2.5, "name");      // PII
      if ((h = /\bscience\.(\d{7})/i.exec(n))) add("10.1126/science." + h[1], 2.5, "name");
      if ((h = /^\s*(\d{6}[a-z])\s*$/i.exec(n))) add("10.1038/" + h[1], 2.5, "name");                           // Nature news
      if ((h = /\b(nature\d{5}|srep\d{5}|ncomms\d{4,5}|nbt\d{3,4}|nmeth\d{3,4}|ncb\d{3,4}|nri\d{3,4})(?![\da-z])/i.exec(n))) add("10.1038/" + h[1], 2.5, "name");
      if ((h = /^\s*((?:[a-z]{2,6}\.){1,2}\d{4}\.\d{3,5})/i.exec(n))) prefixes.slice(0, 3).forEach(function (p) { add(p + "/" + h[1], 2.5, "name"); });
      if ((h = /\b10\.(\d{4,9})_([-.;()A-Za-z0-9]+)(?:@(\w+))?/.exec(n))) add("10." + h[1] + "/" + h[2] + (h[3] ? "_" + h[3] : ""), 2.5, "name");
    });
    order.sort(function (a, b) { return score[b] - score[a] || order.indexOf(a) - order.indexOf(b); });
    // a DOI that is only the start of another one found is a piece of it
    order = order.filter(function (d) { return !order.some(function (o) { return o !== d && o.indexOf(d) === 0 && /^[-.(]/.test(o.slice(d.length)); }); });
    return order.filter(function (d) { return score[d] > 0.4; }).slice(0, 6).map(function (d) { return { doi: d, from: from[d], score: score[d], labelled: labelled[d] || 0 }; });
  }
  // A supplement to a paper ("Supplementary Information"), not the paper itself
  function looksSupplement(text, meta) {
    return /\bsuppl/i.test(str(meta.file)) ||
      /(supplementa(ry|l)\s+(information|data|materials?|methods|figures?|tables?)|supporting\s+information)/i.test(str(text).slice(0, 1500));
  }
  // A title from the file name ("PNAS-2011-Kim-11031Direct reprogramming of mouse fibroblasts.pdf")
  function nameTitle(file) {
    var n = str(file).replace(/\.pdf$/i, "").replace(/[_+]+/g, " ").replace(/(\d)([A-Za-z])/g, "$1 $2").replace(/\b(suppl\w*|review|copy)\b/gi, " ")
      .replace(/\s+\d{1,2}\s*$/, "").replace(/\s+/g, " ");
    return words(n).length >= 3 && (n.match(/[a-z]/gi) || []).length >= 15 ? trim(n) : "";
  }

  // UNUSED (the PDF reader in refsmith-pdf.js gives the clues now): delete after the test.
  function rsPdfClues(text, metaJson) {
    var meta = {}; try { meta = JSON.parse(metaJson || "{}") || {}; } catch (e) { }
    text = str(text);
    var out = { doi: "", title: "", year: "", author: "" };
    // the text, letters and digits only: to confirm that a title Crossref gives is printed as this paper's own
    // (e-mail addresses left out: the author's address often sits just before the title)
    out.head = squash(text.slice(0, 60000).replace(/[^\s@()<>]+@[^\s@()<>]+/g, " "));
    // DOI: the PDF's own details first, then the text (the paper's own DOI comes before those in its references)
    function firstDoi(x) {
      var m = DOI_RE.exec(str(x).replace(/https?:\/\/(dx\.)?doi\.org\//gi, " ").replace(/doi:\s*/gi, " ").replace(/%2F/gi, "/"));
      return m ? cleanFoundDoi(m[1]) : "";
    }
    out.doiSource = "";
    function pick(d, from) { if (!out.doi && goodDoi(d)) { out.doi = d; out.doiSource = from; } }
    // from the PDF's own details, XMP or Crossmark link: reliable
    pick(firstDoi(meta.doi), "details"); pick(firstDoi(meta.markDoi), "crossmark");
    pick(firstDoi(meta.subject), "details"); pick(firstDoi(meta.keywords), "details");
    out.doiCandidates = doiCandidates(text, meta);
    if (!out.doi && out.doiCandidates.length) { out.doi = out.doiCandidates[0].doi; out.doiSource = out.doiCandidates[0].from; }
    out.supplement = looksSupplement(text, meta);
    out.nameTitle = nameTitle(meta.file); out.file = str(meta.file);
    out.title = plausibleTitle(meta.title);
    if (!out.title) {
      // the first long line near the top that reads like a title
      var lines = [], raw = text.slice(0, 6000).split(/\r?\n/), glue = false;
      for (var r = 0; r < raw.length; r++) {
        var t = splitRunTogether(trim(raw[r]).replace(/\s+/g, " "));
        // a piece of 1-3 characters is a raised or lowered part of the line (the H of TH1): it and what follows join the line
        if (lines.length && t && (t.length <= 3 || glue)) { lines[lines.length - 1] += t; glue = t.length <= 3; continue; }
        glue = false; lines.push(t);
      }
      for (var k = 0; k < Math.min(lines.length, 60) && !out.title; k++) {
        var l = lines[k];
        if (l.length < 25 || l.length > 250) continue;
        if (/doi|http|www\.|journal|volume|vol\.|issn|copyright|\u00a9|received|accepted|published|elsevier|springer|wiley|abstract|keywords|university|department|@|contents lists|available (online|at)|sciencedirect|check for updates|open access|research article|original (article|research)|review article|article info|citation:|licen[cs]e|creative commons|downloaded from|preprint|manuscript|correspond|magazines|\bltd\b|publishing|\binc\.|all rights reserved|macmillan|nature publishing|^layer \d/i.test(l)) continue;
        if ((l.match(/[a-z]/gi) || []).length < l.length * 0.7) continue;
        if (/\S{32,}/.test(l)) continue;
        if (!/^["'\u201c\u2018(]?[A-Z0-9]/.test(l)) continue;             // titles start with a capital or a number
        if (/[a-z]\.\s?[A-Z][a-z]/.test(l)) continue;                          // a sentence break inside: body text
        if (words(l).length >= 4) {
          var next = lines[k + 1] || "";
          if (next && /^[a-z(]/.test(next) && next.length < 120 && !/[.?!]$/.test(l)) l += " " + next;   // the title goes on below
          out.title = plausibleTitle(l) || "";
        }
      }
    }
    var ym = /\b(19[5-9]\d|20[0-4]\d)\b/.exec(text.slice(0, 4000));
    if (ym) out.year = ym[1];
    var au = trim(str(meta.author).split(/[;,]| and /)[0]);
    if (au && au.split(" ").length <= 5) {
      var fam = au.split(" ").pop();
      if (fam.length > 1 && text.slice(0, 5000).toLowerCase().replace(/\s+/g, "").indexOf(fam.toLowerCase()) >= 0) out.author = fam;
    }
    return JSON.stringify(out);
  }

  function squash(x) { return str(x).toLowerCase().replace(/<[^>]+>/g, "").replace(/[^a-z0-9]+/g, ""); }
  // is this the paper's own title, printed in the PDF? The title must be long enough not to be found by chance,
  // with the first author's name just after it (as at the top of a paper) and not just before it
  // (as in a list of references, where the authors come first)
  function confirmed(c, it) {
    if (!inHead(c, it)) return false;
    if (it.type === "chapter" && c.nameTitle && words(c.nameTitle).length >= 4 && titleLikeness(c.nameTitle, it.title) < 0.4) return false;
    return true;
  }
  // the first author's (or editor's) family name printed near the start of the PDF
  function authorSeen(c, it) {
    var ed = (it.editor || [])[0] || {}, fam = squash(familyOf(it) || ed.family || ed.literal);
    return fam.length >= 3 && (c.head || "").slice(0, 12000).indexOf(fam) >= 0;
  }
  // the record's first author and year are both in the file name ("Science-2013-Hou-651-4 ...pdf")
  function nameMatch(c, it) {
    var fam = squash(familyOf(it)), n = squash(c.file), y = yearOf(it);
    return fam.length >= 3 && !!y && n.indexOf(fam) >= 0 && n.indexOf(y) >= 0;
  }
  function inHead(c, it) {
    var ed = (it.editor || [])[0] || {};
    var t = squash(it.title), fam = squash(familyOf(it) || ed.family || ed.literal), h = c.head || "";
    if (t.length < 20 || fam.length < 2) return false;
    for (var i = h.indexOf(t); i >= 0; i = h.indexOf(t, i + 1)) {
      if (h.substr(i + t.length, 300).indexOf(fam) >= 0 && h.substring(Math.max(0, i - 150), i).indexOf(fam) < 0) return true;
    }
    return false;
  }

  // ---- is it already in the library? -> {id, how} or {id: ""}
  function rsFindMatch(libText, cluesJson) {
    var lib = readLibrary(libText), c = JSON.parse(cluesJson);
    if (!lib) return JSON.stringify({ id: "" });
    var ids = Object.keys(lib.items), best = "", bestScore = 0;
    var doi = str(c.doi).toLowerCase();
    for (var i = 0; i < ids.length; i++) {
      var it = lib.items[ids[i]];
      if (doi && str(it.DOI).toLowerCase() === doi) return JSON.stringify({ id: ids[i], how: "doi" });
    }
    if (c.title) ids.forEach(function (id) {
      var it = lib.items[id], sc = titleLikeness(c.title, it.title);
      if (c.year && yearOf(it) && yearOf(it) !== str(c.year)) sc -= 0.15;
      if (sc > bestScore) { bestScore = sc; best = id; }
    });
    return JSON.stringify(bestScore >= 0.85 ? { id: best, how: "title" } : { id: "" });
  }

  // ---- Crossref's answers to a title search -> [{item, score, label}] best first, and whether the best is clear
  function rsCrossrefCandidates(jsonText, cluesJson) {
    var j = JSON.parse(jsonText), c = JSON.parse(cluesJson);
    var list = (((j.message || {}).items) || []).map(function (m) {
      var it = P.fromCrossref(m), sc = confirmed(c, it) ? 1 : titleLikeness(c.title, it.title);
      if (c.year && yearOf(it) === str(c.year)) sc += 0.05;
      if (c.author && familyOf(it) && familyOf(it) === str(c.author).toLowerCase()) sc += 0.05;
      return { item: it, itemJson: JSON.stringify(it), score: Math.round(Math.min(sc, 1) * 100) / 100, label: label(it), verified: confirmed(c, it) };
    });
    list.sort(function (a, b) { return (b.verified - a.verified) || (b.score - a.score); });
    // sure: its title is printed in the PDF with its author after it, or it is clearly the best match
    var sure = list.length > 0 && (list[0].verified || (list[0].score >= 0.9 && (list.length < 2 || list[0].score - list[1].score >= 0.1)));
    return JSON.stringify({ candidates: list.slice(0, 5), sure: sure });
  }

  // ---- one Crossref record (looked up by the DOI found in a PDF), checked against the PDF's title
  // -> {itemJson, label, score}: score 1 when the PDF gave no title to compare
  function rsFromCrossrefChecked(jsonText, cluesJson) {
    var j = JSON.parse(jsonText), c = JSON.parse(cluesJson), it = P.fromCrossref(j.message || j);
    // score: 1 when confirmed in the PDF; else how well it fits the PDF's title or file name (1 when neither is known)
    var ok = confirmed(c, it), sc = ok ? 1 : (c.title || c.nameTitle) ? Math.max(c.title ? titleLikeness(c.title, it.title) : 0, c.nameTitle ? titleLikeness(c.nameTitle, it.title) : 0) : 1;
    return JSON.stringify({ itemJson: JSON.stringify(it), label: label(it), score: Math.round(sc * 100) / 100, verified: ok, authorSeen: authorSeen(c, it), nameMatch: nameMatch(c, it) });
  }

  // ---- PDFs kept with the library: path relative to the library's folder, and a fingerprint to spot copies
  function rsSetPdf(libText, id, relPath, hash) {
    var lib = readLibrary(libText);
    if (!lib || !lib.items[id]) throw new Error("reference not found");
    lib.items[id].cpPdf = str(relPath).replace(/\\/g, "/");
    if (hash) lib.items[id].cpPdfHash = str(hash).toLowerCase();
    lib.exported = new Date().toISOString();
    return JSON.stringify(lib, null, 1);
  }
  // ---- the folders a reference's PDF came from (added to any it has; the same name is not added twice)
  // foldersText: one folder name per line (a JSON list is also accepted). On any problem the library comes back unchanged.
  function rsAddFolders(libText, id, foldersText) {
    var lib = readLibrary(libText);
    if (!lib || !lib.items[id]) return str(libText);
    var names = [], t = trim(foldersText);
    if (t.charAt(0) === "[") { try { names = JSON.parse(t) || []; } catch (e) { names = []; } }
    else names = t.split(/\r?\n/);
    if (Object.prototype.toString.call(names) !== "[object Array]") names = [names];
    var it = lib.items[id], have = (Object.prototype.toString.call(it.cpFolders) === "[object Array]") ? it.cpFolders : [], low = [];
    for (var i = 0; i < have.length; i++) low.push(str(have[i]).toLowerCase());
    for (var j = 0; j < names.length; j++) {
      var f = trim(str(names[j]));
      if (f && low.indexOf(f.toLowerCase()) < 0) { have.push(f); low.push(f.toLowerCase()); }
    }
    if (have.length) it.cpFolders = have;
    return JSON.stringify(lib, null, 1);
  }
  // ---- supplements kept with a reference: [{file, hash}] (the paper's own PDF stays in cpPdf)
  function suppList(it) { return Object.prototype.toString.call(it.cpSupp) === "[object Array]" ? it.cpSupp : []; }
  function rsAddSupp(libText, id, relPath, hash) {
    var lib = readLibrary(libText);
    if (!lib || !lib.items[id]) throw new Error("reference not found");
    var list = suppList(lib.items[id]);
    list.push({ file: str(relPath).replace(/\\/g, "/"), hash: str(hash).toLowerCase() });
    lib.items[id].cpSupp = list;
    lib.exported = new Date().toISOString();
    return JSON.stringify(lib, null, 1);
  }
  // the reference with this DOI, if the library has it: {id, label, pdf, supp}
  function rsItemByDoi(libText, doi) {
    var lib = readLibrary(libText), d = str(doi).toLowerCase();
    if (lib && d) {
      var ids = Object.keys(lib.items);
      for (var i = 0; i < ids.length; i++) {
        var it = lib.items[ids[i]];
        if (str(it.DOI).toLowerCase() === d) return JSON.stringify({ id: ids[i], label: label(it), pdf: str(it.cpPdf), supp: suppList(it).length });
      }
    }
    return JSON.stringify({ id: "" });
  }
  function rsFindPdf(libText, hash) {
    var lib = readLibrary(libText), h = str(hash).toLowerCase(), found = "", asSupp = false;
    if (lib && h) Object.keys(lib.items).forEach(function (id) {
      var it = lib.items[id];
      if (str(it.cpPdfHash) === h) found = id;
      suppList(it).forEach(function (s) { if (str(s.hash) === h) { found = id; asSupp = true; } });
    });
    return found ? JSON.stringify({ id: found, label: label(lib.items[found]), pdf: str(lib.items[found].cpPdf), supp: asSupp }) : JSON.stringify({ id: "" });
  }
  // the name a kept file is given from: first author, or (a book with editors only) first editor
  function nameWho(it) {
    var a = (it.author || [])[0] || (it.editor || [])[0] || {};
    return a.family || a.literal || "";
  }
  function rsItemInfo(libText, id) {
    var lib = readLibrary(libText), it = lib && lib.items[id];
    return it ? JSON.stringify({ id: id, label: label(it), pdf: str(it.cpPdf), rec: str(it.cpRecord), supp: suppList(it).length, year: yearOf(it), author: nameWho(it), title: str(it.title) }) : JSON.stringify({ id: "" });
  }
  // What the Preview shows for one reference (Show / edit references): the same layout for every type, no citation style.
  // -> {title, who, container, rest, links:[{label, url}], topics:[], pdf, rec}
  //    who: authors as "P. Hou, Y. Li, ..." (6, then "et al."), or editors with "(Ed.)"/"(Eds.)" when there are no authors;
  //    container (shown in italics) and rest are one line: journal or book, then year, volume, issue, pages, publisher...
  function initialsOf(given) {
    return str(given).split(/\s+/).filter(function (w) { return w; }).map(function (w) {
      return w.split("-").map(function (p) { p = p.replace(/\./g, ""); return p ? p.charAt(0).toUpperCase() + "." : ""; }).join("-");
    }).join(" ");
  }
  function previewNames(list) {
    var out = [];
    for (var i = 0; i < list.length && i < 6; i++) {
      var a = list[i] || {}, n = a.literal ? str(a.literal) : [initialsOf(a.given), str(a.family)].filter(function (x) { return x; }).join(" ");
      if (n) out.push(n);
    }
    return out.join(", ") + (list.length > 6 ? ", et al." : "");
  }
  function rsPreview(libText, id) {
    try {
      var lib = readLibrary(libText), it = lib && lib.items[id];
      if (!it) throw new Error("reference not found");
      var au = isArr(it.author) ? it.author : [], ed = isArr(it.editor) ? it.editor : [], who = previewNames(au);
      if (!who && ed.length) who = previewNames(ed) + (ed.length > 1 ? " (Eds.)" : " (Ed.)");
      var one = function (k) { var v = it[k]; if (isArr(v)) v = v[0]; return str(v); };
      var t = str(it.type), rest = [], links = [];
      var y = yearOf(it); if (y) rest.push(y);
      if (one("volume")) rest.push("Vol. " + one("volume"));
      if (one("issue")) rest.push("Issue " + one("issue"));
      if (one("page")) rest.push("Pages " + one("page"));
      var more = [];                       // after year, volume, issue, pages: each part set off by "; "
      if (one("collection-title")) more.push(one("collection-title"));
      if (one("number")) more.push("No. " + one("number"));
      if (one("edition")) more.push(one("edition") + " ed.");
      if (one("genre")) more.push(one("genre"));
      if (one("publisher")) more.push(one("publisher") + (one("publisher-place") ? ", " + one("publisher-place") : ""));
      if (t === "webpage" && it.accessed) more.push("Accessed " + dateText(it.accessed));
      rest = [rest.join(" ")].concat(more).filter(function (x) { return x; });
      var doi = one("DOI"), pmid = one("PMID"), url = one("URL");
      if (doi) links.push({ label: "DOI: " + doi, url: "https://doi.org/" + doi });
      if (pmid) links.push({ label: "PMID: " + pmid, url: "https://pubmed.ncbi.nlm.nih.gov/" + pmid + "/" });
      if (url && (!doi || url.toLowerCase().indexOf(doi.toLowerCase()) < 0)) links.push({ label: url, url: url });
      if (one("ISBN")) links.push({ label: "ISBN: " + one("ISBN"), url: "" });
      return JSON.stringify({ title: str(it.title), who: who, container: (t === "chapter" && one("container-title") ? "In: " : "") + one("container-title"),
        rest: rest.join("; "), links: links, topics: isArr(it.cpFolders) ? it.cpFolders : [], pdf: str(it.cpPdf), rec: str(it.cpRecord) });
    } catch (e) { return asError(e); }
  }
  // the same, for a reference not in a library yet (its JSON)
  function rsNameParts(itemJson) {
    var it = JSON.parse(itemJson);
    return JSON.stringify({ author: nameWho(it), year: yearOf(it), title: str(it.title) });
  }
  // ---- a citation file cut into its records, each copied as it is (one citation file per reference)
  // -> {ok, format, pieces: [{text, itemJson}]}. ok is false when it cannot be cut cleanly (every piece must read as
  // exactly one reference, and the pieces must add up to what the whole file reads as): the file is then kept whole.
  function rsSplitRecords(text) {
    var t0 = str(text).replace(/^\uFEFF/, ""), nl = /\r\n/.test(t0) ? "\r\n" : "\n";
    var u = t0.replace(/\r\n?/g, "\n"), f = P.detect(u), parts = [], m;
    function cutAt(re) {
      var idx = [];
      while ((m = re.exec(u))) { idx.push(m.index); if (re.lastIndex === m.index) re.lastIndex++; }
      for (var i = 0; i < idx.length; i++) parts.push(u.slice(idx[i], i + 1 < idx.length ? idx[i + 1] : u.length));
    }
    if (f === "ris") { var rr = /^TY  -[\s\S]*?^ER  -.*$/gm; while ((m = rr.exec(u))) parts.push(m[0] + "\n"); }
    else if (f === "medline") cutAt(/^PMID- /gm);
    else if (f === "enw") cutAt(/^%0 /gm);
    else if (f === "bibtex") cutAt(/^[ \t]*@(?!comment\b|string\b|preamble\b)\w+\s*[{(]/gim);
    else if (f === "endnote-xml") {
      // a record needs the file's opening and closing lines around it to stay a valid file
      var a = u.indexOf("<record>"), b = u.lastIndexOf("</record>");
      if (a >= 0 && b > a) { var head = u.slice(0, a), foot = u.slice(b + 9), rx = /<record>[\s\S]*?<\/record>/g; while ((m = rx.exec(u))) parts.push(head + m[0] + foot); }
    }
    var pieces = [], ok = parts.length > 0;
    for (var i = 0; ok && i < parts.length; i++) {
      var r = P.parseAny(parts[i]);
      if (r.items.length !== 1) ok = false;
      else pieces.push({ text: parts[i].replace(/\n/g, nl), itemJson: JSON.stringify(r.items[0]) });
    }
    if (ok && P.parseAny(u).items.length !== pieces.length) ok = false;
    return JSON.stringify({ ok: ok, format: f, pieces: ok ? pieces : [] });
  }
  // a reference (JSON) carrying its own record's text, kept when it goes into the library
  function rsAttachRecordText(itemJson, text, ext) { var it = JSON.parse(itemJson); it._recordText = str(text); it._recordExt = str(ext); return JSON.stringify(it); }
  // of references being added (JSON list): the records they carry -> [{i, text, ext}]
  function rsRecordTexts(itemsJson) {
    var out = [];
    JSON.parse(itemsJson).forEach(function (it, i) { if (it && it._recordText) out.push({ i: i, text: it._recordText, ext: it._recordExt || ".txt" }); });
    return JSON.stringify(out);
  }
  // a reference (JSON) with its kept citation file's place (CitationFiles/...)
  function rsStampRecord(itemJson, rel) { var it = JSON.parse(itemJson); it.cpRecord = str(rel).replace(/\\/g, "/"); return JSON.stringify(it); }
  // gives a library reference its citation file -> new library text
  function rsSetRecord(libText, id, rel) {
    var lib = readLibrary(libText);
    if (!lib || !lib.items[id]) throw new Error("reference not found");
    lib.items[id].cpRecord = str(rel).replace(/\\/g, "/");
    lib.exported = new Date().toISOString();
    return JSON.stringify(lib, null, 1);
  }
  function rsLabel(itemJson) { return label(JSON.parse(itemJson)); }

  // Quick self-check for the Windows script: "ok" when this engine can run the reader.
  function rsSelfTest() {
    var r = JSON.parse(rsParse("TY  - JOUR\nTI  - A test title for the self check\nPY  - 2020\nER  - \n"));
    return r.count === 1 && rsCount(rsNewLibrary("t")) === 0 ? "ok" : "failed";
  }

  root.rsParse = rsParse;
  root.rsAddParsed = rsAddParsed;
  root.rsLastLibrary = rsLastLibrary;
  root.rsSelfTest = rsSelfTest;
  root.rsCount = rsCount;
  root.rsNewLibrary = rsNewLibrary;
  root.rsAdd = rsAdd;
  root.rsList = rsList;
  root.rsMakeItem = rsMakeItem; root.rsFromCrossref = rsFromCrossref; root.rsPdfClues = rsPdfClues;
  root.rsFindMatch = rsFindMatch; root.rsCrossrefCandidates = rsCrossrefCandidates; root.rsSetPdf = rsSetPdf;
  root.rsDoiVariants = rsDoiVariants; root.rsFindPdf = rsFindPdf; root.rsItemInfo = rsItemInfo; root.rsLabel = rsLabel; root.rsFromCrossrefChecked = rsFromCrossrefChecked;
  root.rsDelete = rsDelete; root.rsAddFolders = rsAddFolders; root.rsParsedCandidates = rsParsedCandidates; root.rsAddSupp = rsAddSupp; root.rsItemByDoi = rsItemByDoi;
  root.rsPreview = rsPreview; root.rsItemFields = rsItemFields; root.rsFieldsOfItem = rsFieldsOfItem; root.rsUpdateItem = rsUpdateItem; root.rsEditItem = rsEditItem; root.rsMissing = rsMissing; root.rsWithSource = rsWithSource; root.rsSplitRecords = rsSplitRecords; root.rsAttachRecordText = rsAttachRecordText; root.rsRecordTexts = rsRecordTexts; root.rsNameParts = rsNameParts; root.rsStampRecord = rsStampRecord; root.rsSetRecord = rsSetRecord; root.rsExisting = rsExisting; root.rsFillFromPubMed = rsFillFromPubMed; root.rsRefTypes = rsRefTypes; root.rsMustFields = rsMustFields; root.rsRefTypes = rsRefTypes;
  if (typeof module !== "undefined" && module.exports)
    module.exports = { rsParse: rsParse, rsAddParsed: rsAddParsed, rsLastLibrary: rsLastLibrary, rsSelfTest: rsSelfTest, rsCount: rsCount, rsNewLibrary: rsNewLibrary, rsAdd: rsAdd, rsList: rsList, rsDelete: rsDelete,
      rsMakeItem: rsMakeItem, rsFromCrossref: rsFromCrossref, rsPdfClues: rsPdfClues, rsFindMatch: rsFindMatch,
      rsCrossrefCandidates: rsCrossrefCandidates, rsSetPdf: rsSetPdf, rsDoiVariants: rsDoiVariants, rsFindPdf: rsFindPdf, rsItemInfo: rsItemInfo, rsLabel: rsLabel, rsFromCrossrefChecked: rsFromCrossrefChecked, rsAddFolders: rsAddFolders, rsParsedCandidates: rsParsedCandidates, rsAddSupp: rsAddSupp, rsItemByDoi: rsItemByDoi,
      rsPreview: rsPreview, rsItemFields: rsItemFields, rsFieldsOfItem: rsFieldsOfItem, rsUpdateItem: rsUpdateItem, rsEditItem: rsEditItem, rsMissing: rsMissing, rsWithSource: rsWithSource, rsSplitRecords: rsSplitRecords, rsAttachRecordText: rsAttachRecordText, rsRecordTexts: rsRecordTexts, rsNameParts: rsNameParts, rsStampRecord: rsStampRecord, rsSetRecord: rsSetRecord, rsExisting: rsExisting, rsFillFromPubMed: rsFillFromPubMed, rsMustFields: rsMustFields, rsRefTypes: rsRefTypes };
})(typeof window !== "undefined" ? window : this);
