/* Citation Jedi - shared logic for Windows and Mac.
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
  function jediParse(text) {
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
  function jediCount(text) {
    try { var j = readLibrary(text); return j ? Object.keys(j.items).length : -1; } catch (e) { return -1; }
  }

  function jediNewLibrary(name) { return JSON.stringify(newLibrary(name), null, 1); }

  // Adds items (JSON array from jediParse) to a library (its text). Duplicates (same DOI, PMID,
  // or same title and year) are merged: the existing record only gains fields it lacked.
  // -> {library: new text, added, already, labelsAdded[], labelsAlready[], total}
  function jediAdd(libText, itemsJson) {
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

  // Adds what jediParse read last (saves passing the references back and forth).
  // The new library text is kept apart (jediLastLibrary), so the summary stays small.
  var lastLibrary = "";
  function jediAddParsed(libText) {
    var r = JSON.parse(jediAdd(libText, JSON.stringify(lastItems)));
    lastLibrary = r.library; delete r.library;
    return JSON.stringify(r);
  }
  function jediLastLibrary() { return lastLibrary; }

  // Quick self-check for the Windows script: "ok" when this engine can run the reader.
  function jediSelfTest() {
    var r = JSON.parse(jediParse("TY  - JOUR\nTI  - A test title for the self check\nPY  - 2020\nER  - \n"));
    return r.count === 1 && jediCount(jediNewLibrary("t")) === 0 ? "ok" : "failed";
  }

  root.jediParse = jediParse;
  root.jediAddParsed = jediAddParsed;
  root.jediLastLibrary = jediLastLibrary;
  root.jediSelfTest = jediSelfTest;
  root.jediCount = jediCount;
  root.jediNewLibrary = jediNewLibrary;
  root.jediAdd = jediAdd;
  if (typeof module !== "undefined" && module.exports)
    module.exports = { jediParse: jediParse, jediAddParsed: jediAddParsed, jediLastLibrary: jediLastLibrary, jediSelfTest: jediSelfTest, jediCount: jediCount, jediNewLibrary: jediNewLibrary, jediAdd: jediAdd };
})(typeof window !== "undefined" ? window : this);
