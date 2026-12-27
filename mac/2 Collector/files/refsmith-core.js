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
  function rsAdd(libText, itemsJson) {
    var lib = readLibrary(libText);
    if (!lib) throw new Error("not a library");
    var items = JSON.parse(itemsJson), idx = {}, out = { added: 0, already: 0, labelsAdded: [], labelsAlready: [] };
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
        out.already++; out.labelsAlready.push(label(it));
      } else {
        var id = "r" + (next++), rec = {};
        // _abbrNLM (PubMed's official journal abbreviation) is kept: the panel reads it on import.
        Object.keys(it).forEach(function (k) { if (k.charAt(0) !== "_" || k === "_abbrNLM") rec[k] = it[k]; });
        rec.id = id;
        rec._collected = new Date().toISOString();
        lib.items[id] = rec;
        keys.forEach(function (k) { idx[k] = id; });
        out.added++; out.labelsAdded.push(label(it));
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
  // -> [{id, year, author, title, journal}] (or [] if the text is not a library)
  function rsList(libText) {
    var lib; try { lib = readLibrary(libText); } catch (e) { lib = null; }
    if (!lib) return "[]";
    var ids = Object.keys(lib.items);
    ids.sort(function (a, b) {
      var ca = str(lib.items[a]._collected), cb = str(lib.items[b]._collected);
      return ca < cb ? 1 : ca > cb ? -1 : (a < b ? -1 : a > b ? 1 : 0);
    });
    return JSON.stringify(ids.map(function (id) {
      var it = lib.items[id], a = (it.author || [])[0] || (it.editor || [])[0] || {};
      var who = a.family || a.literal || "";
      if (who && (it.author || []).length > 1) who += " et al.";
      return { id: id, year: str((((it.issued || {})["date-parts"] || [[""]])[0] || [""])[0]), author: who,
        title: str(it.title), journal: str(it["container-title-short"] || it["container-title"] || it.publisher) };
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
  root.rsDelete = rsDelete;
  if (typeof module !== "undefined" && module.exports)
    module.exports = { rsParse: rsParse, rsAddParsed: rsAddParsed, rsLastLibrary: rsLastLibrary, rsSelfTest: rsSelfTest, rsCount: rsCount, rsNewLibrary: rsNewLibrary, rsAdd: rsAdd, rsList: rsList, rsDelete: rsDelete };
})(typeof window !== "undefined" ? window : this);
