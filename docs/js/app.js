/* Citation Panel - the panel's user interface. */
(function () {
  "use strict";
  var P = window.CPParsers, F = window.CPFormat, W = window.CPWord;
  var VERSION = window.CP_VERSION || "dev";

  var BUILTIN_STYLES = [
    { id: "american-chemical-society", name: "ACS", file: "csl/american-chemical-society.csl" },
    { id: "royal-society-of-chemistry", name: "RSC", file: "csl/royal-society-of-chemistry.csl" },
    { id: "apa", name: "APA (7th)", file: "csl/apa.csl" },
    { id: "chicago-author-date", name: "Chicago (author-date)", file: "csl/chicago-author-date.csl" },
    { id: "ieee", name: "IEEE", file: "csl/ieee.csl" },
    { id: "modern-language-association", name: "MLA (9th)", file: "csl/modern-language-association.csl" },
    { id: "vancouver", name: "Vancouver (NLM)", file: "csl/vancouver.csl" }
  ];
  var TYPES = [["article-journal", "Journal article"], ["book", "Book"], ["chapter", "Book chapter"],
    ["paper-conference", "Conference paper"], ["report", "Report"], ["thesis", "Thesis"],
    ["webpage", "Web page"], ["patent", "Patent"], ["dataset", "Dataset"], ["document", "Other"]];

  var S = {
    lib: emptyLibrary(), locale: null, styleCache: {}, selected: {}, open: {}, editing: null,
    cited: {}, citationCount: 0, hasBib: false, query: "", inWord: false, confirmDelete: null,
    tags: [], order: [], ctx: { kind: "none" }, whereIdx: {}, confirmConvert: false, numeric: true, tab: "library", scrollPos: {}, newRef: null, lookupFailed: {}, notInPubMed: {}, sort: loadSort(), more: null, noteEdit: null
  };

  function emptyLibrary() {
    return { version: 1, style: "american-chemical-society", items: {}, citations: {}, nextId: 1, customStyles: {},
             format: { link: true } };
  }

  function $(id) { return document.getElementById(id); }
  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; });
  }
  function toast(msg, ms) {
    var t = $("toast"); t.textContent = msg; t.className = "show";
    clearTimeout(t._h); t._h = setTimeout(function () { t.className = ""; }, ms || 3500);
  }
  function setStatus(msg, warn) { $("status").textContent = msg; $("statusBar").className = "status-bar" + (warn ? " warn" : ""); }
  function updateSub() {
    var sel = $("style"), o = sel && sel.options[sel.selectedIndex];
    $("sub").textContent = "Style: " + (o ? o.text : "") + " \u00B7 v" + VERSION;
  }

  // ------------------------------------------------------------- styles
  function styleXml(id) {
    if (S.lib.customStyles && S.lib.customStyles[id]) return Promise.resolve(S.lib.customStyles[id].xml);
    if (S.styleCache[id]) return Promise.resolve(S.styleCache[id]);
    var b = BUILTIN_STYLES.filter(function (s) { return s.id === id; })[0] || BUILTIN_STYLES[0];
    return fetch(b.file).then(function (r) { return r.text(); }).then(function (x) { S.styleCache[b.id] = x; return x; });
  }
  function loadLocale() {
    if (S.locale) return Promise.resolve(S.locale);
    return fetch("csl/locales-en-US.xml").then(function (r) { return r.text(); }).then(function (x) { S.locale = x; return x; });
  }
  function fillStyleMenu() {
    var sel = $("style"), html = "";
    BUILTIN_STYLES.forEach(function (s) { html += '<option value="' + s.id + '">' + s.name + "</option>"; });
    Object.keys(S.lib.customStyles || {}).forEach(function (id) {
      html += '<option value="' + esc(id) + '">' + esc(S.lib.customStyles[id].name) + "</option>";
    });
    sel.innerHTML = html;
    sel.value = S.lib.style;
    if (!sel.value) { sel.value = BUILTIN_STYLES[0].id; S.lib.style = sel.value; }
    updateSub(); checkNumeric();
  }
  // Numbered styles (ACS, IEEE...) show numbers in the panel; author-year styles (APA...) do not.
  function checkNumeric() {
    styleXml(S.lib.style).then(function (x) {
      var n = /citation-format="numeric"/.test(x);
      if (n !== S.numeric) { S.numeric = n; render(); renderCtx(); renderCiteList(); }
    }, function () {});
  }

  // ------------------------------------------------------------ library
  function save() {
    return W.saveLibrary(S.lib).catch(function (e) { toast("Could not save the library in the document: " + e.message, 6000); });
  }

  function keyIndex() {
    var idx = {};
    Object.keys(S.lib.items).forEach(function (id) { P.keysOf(S.lib.items[id]).forEach(function (k) { idx[k] = id; }); });
    return idx;
  }

  // Adds parsed items to the library, merging duplicates. Returns {added, merged, ids}.
  function addItems(items) {
    var idx = keyIndex(), added = 0, merged = 0, ids = [], officials = [];
    items.forEach(function (it) {
      if (it._abbrNLM && it["container-title"] && JOURNAL_TYPES.test(it.type))
        officials.push([it["container-title"], P.dotAbbrev(it._abbrNLM, it["container-title"]), issnOf(it)]);
      var keys = P.keysOf(it), hit = null;
      keys.forEach(function (k) { if (!hit && idx[k]) hit = idx[k]; });
      if (hit) {
        P.mergeInto(S.lib.items[hit], it);
        P.keysOf(S.lib.items[hit]).forEach(function (k) { idx[k] = hit; });
        merged++; ids.push(hit);
      } else {
        var id = "r" + (S.lib.nextId++);
        var clean = {};
        Object.keys(it).forEach(function (k) { if (k.charAt(0) !== "_") clean[k] = it[k]; });
        clean.id = id;
        clean._added = Date.now();
        S.lib.items[id] = clean;
        keys.forEach(function (k) { idx[k] = id; });
        added++; ids.push(id);
      }
    });
    officials.forEach(function (o) { recordOfficial(o[0], o[1], o[2]); });
    var fromMemory = learnAll();
    return { added: added, merged: merged, ids: ids, fromMemory: fromMemory.length };
  }

  // ------------------------------------------------------ journal memory
  // One entry per journal, shared by all documents (panel storage on this computer) and copied in
  // full into every document's library, so opening any document restores it after a cache clear.
  //   { full, short: abbreviation in use, official: PubMed's abbreviation (with periods),
  //     source: "pubmed" | "crossref" | "file" | "you", manual: you chose a different one,
  //     issn: [..], noPubMed: time PubMed was asked and did not know the journal, t: time }
  // The official form is looked up ONLINE in PubMed's journal catalog, once per journal, then stored.
  var JOURNAL_TYPES = /^article-(journal|magazine|newspaper)$/;
  var STORE_KEY = "cp.journals.v1";
  function jkey(s) { return String(s || "").toLowerCase().replace(/[^a-z0-9]/g, ""); }

  function storeKey() {
    var pk = "";
    try { pk = (window.Office && Office.context && Office.context.partitionKey) || ""; } catch (e) {}
    return pk + STORE_KEY;
  }
  function readShared() {
    try { return JSON.parse(window.localStorage.getItem(storeKey()) || "{}") || {}; } catch (e) { return {}; }
  }
  function writeShared(mem) {
    try { window.localStorage.setItem(storeKey(), JSON.stringify(mem)); } catch (e) {}
  }

  // Which entry wins when two copies disagree: your most recent decision (typing your own OR going back
  // to PubMed's); without any decision, the one with PubMed's form; otherwise the newer.
  function decidedAt(e) { return e.chosen || (e.manual ? (e.t || 1) : 0); }   // older entries: "manual" counts as a decision
  function better(a, b) {
    if (!a) return b;
    if (!b) return a;
    if (decidedAt(a) !== decidedAt(b)) return decidedAt(a) > decidedAt(b) ? a : b;
    if (!!a.official !== !!b.official) return a.official ? a : b;
    return (b.t || 0) > (a.t || 0) ? b : a;
  }
  function mergeEntry(a, b) {
    var w = better(a, b), o = w === a ? b : a, out = {};
    Object.keys(w).forEach(function (k) { out[k] = w[k]; });
    if (o) {
      if (!out.official && o.official) out.official = o.official;
      var issn = (out.issn || []).slice();
      (o.issn || []).forEach(function (x) { if (issn.indexOf(x) < 0) issn.push(x); });
      if (issn.length) out.issn = issn;
      if (!out.official && o.noPubMed && !out.noPubMed) out.noPubMed = o.noPubMed;
    }
    if (out.official) delete out.noPubMed;
    return out;
  }
  function mergeMemories(a, b) {
    var out = {};
    Object.keys(a || {}).forEach(function (k) { out[k] = a[k]; });
    Object.keys(b || {}).forEach(function (k) {
      var e = b[k];
      if (e && typeof e.full === "string" && typeof e.short === "string" && e.full && e.short)
        out[k] = out[k] ? mergeEntry(out[k], e) : e;
    });
    return out;
  }

  // Combines this document's memory with the shared one; both end up holding the full memory.
  function syncMemory() {
    var before = JSON.stringify(S.lib.journals || {});
    var merged = mergeMemories(readShared(), S.lib.journals || {});
    writeShared(merged);
    S.lib.journals = merged;
    if (JSON.stringify(merged) !== before) S.memDirty = true;
  }

  function mem() { return (S.lib.journals = S.lib.journals || {}); }
  function issnOf(it) {
    var m = String(it.ISSN || "").match(/\d{4}-?\d{3}[\dX]/i);
    return m ? m[0].toUpperCase().replace(/^(\d{4})(\d{3}[\dX])$/, "$1-$2") : "";
  }
  function addIssn(e, issn) {
    if (!issn) return;
    e.issn = e.issn || [];
    if (e.issn.indexOf(issn) < 0) e.issn.push(issn);
  }

  // A reference teaches the memory only about journals it does not know yet (source "file").
  function learnJournal(it) {
    if (!it || !JOURNAL_TYPES.test(it.type)) return false;
    var full = it["container-title"], short = it["container-title-short"];
    if (!full) return false;
    var m = mem(), k = jkey(full);
    if (m[k]) { addIssn(m[k], issnOf(it)); return false; }
    if (!short || it.cpAbbrLocal) return false;
    m[k] = { full: full, short: short, source: "file", t: Date.now() };
    addIssn(m[k], issnOf(it));
    S.memDirty = true;
    return true;
  }

  // PubMed's abbreviation for a journal (from a .nbib file or from the online lookup).
  function recordOfficial(full, official, issn) {
    if (!full || !official) return;
    var m = mem(), k = jkey(full), e = m[k];
    if (!e) e = m[k] = { full: full, short: official };
    e.official = official;
    delete e.noPubMed;
    if (!e.manual) { e.short = official; e.source = "pubmed"; }
    addIssn(e, issn);
    e.t = Date.now();
    S.memDirty = true;
  }

  // Your choice for a journal's abbreviation (from the editor or the Journal abbreviations list).
  function setJournalAbbr(full, value) {
    var m = mem(), k = jkey(full), e = m[k] || (m[k] = { full: full });
    e.short = value;
    e.manual = !!e.official ? value !== e.official : true;
    e.source = e.manual ? "you" : (e.official ? "pubmed" : "you");
    e.t = e.chosen = Date.now();
    S.memDirty = true;
  }

  // Puts each journal's abbreviation into its references (except "only this reference" ones).
  // Also fills a missing full name from a known abbreviation. Returns the ids that changed.
  function applyJournalMemory() {
    var m = mem(), byShort = {}, changed = [];
    Object.keys(m).forEach(function (k) { byShort[jkey(m[k].short)] = m[k]; });
    Object.keys(S.lib.items).forEach(function (id) {
      var it = S.lib.items[id];
      if (!JOURNAL_TYPES.test(it.type)) return;
      var e = m[jkey(it["container-title"])];
      if (it["container-title"] && e && !it.cpAbbrLocal && it["container-title-short"] !== e.short) {
        it["container-title-short"] = e.short; changed.push(id);
      } else if (!it["container-title"] && it["container-title-short"] && byShort[jkey(it["container-title-short"])]) {
        it["container-title"] = byShort[jkey(it["container-title-short"])].full; changed.push(id);
      }
    });
    return changed;
  }

  function learnAll() {
    Object.keys(S.lib.items).forEach(function (id) { learnJournal(S.lib.items[id]); });
    syncMemory();
    return applyJournalMemory();
  }

  function journalCount() { return Object.keys(mem()).length; }

  // ---------------------------------------- online lookup in PubMed's journal catalog
  var EUTILS = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/";
  // PubMed allows 3 requests a second per internet address (shared by everyone on a campus network).
  // A refused request arrives without CORS headers, so the browser only says "Failed to fetch".
  // So: start PubMed requests at least 0.5 s apart, and retry a failed one after a pause.
  var pubmedNext = 0;
  function pubmedFetch(url, attempt) {
    attempt = attempt || 0;
    var now = Date.now(), wait = Math.max(0, pubmedNext - now);
    pubmedNext = now + wait + 500;
    return sleep(wait).then(function () { return fetch(url); }).then(function (r) {
      if (r.status === 429 || r.status >= 500) throw new Error("PubMed " + r.status);
      return r;
    }).catch(function (err) {
      if (attempt >= 3) throw err;
      return sleep(1500 * (attempt + 1)).then(function () { return pubmedFetch(url, attempt + 1); });
    });
  }
  function nlmSearch(term) {
    return pubmedFetch(EUTILS + "esearch.fcgi?db=nlmcatalog&retmode=json&retmax=10&tool=citation-panel&term=" + encodeURIComponent(term))
      .then(function (r) { if (!r.ok) throw new Error("PubMed " + r.status); return r.json(); })
      .then(function (j) { return (j.esearchresult && j.esearchresult.idlist) || []; });
  }
  function nlmSummaries(ids) {
    if (!ids.length) return Promise.resolve([]);
    return pubmedFetch(EUTILS + "esummary.fcgi?db=nlmcatalog&retmode=json&tool=citation-panel&id=" + ids.join(","))
      .then(function (r) { if (!r.ok) throw new Error("PubMed " + r.status); return r.json(); })
      .then(function (j) {
        var res = j.result || {};
        return (res.uids || []).map(function (u) {
          var r = res[u] || {}, t = (r.titlemainlist && r.titlemainlist[0] && r.titlemainlist[0].title) || r.titlemain || "";
          return { title: t, ta: r.medlineta || "" };
        });
      });
  }
  // Resolves to PubMed's abbreviation (NLM form, no periods), "" if PubMed does not know the journal.
  // Rejects on network trouble (then nothing is stored and it is tried again later).
  function lookupJournal(full, issns) {
    var byIssn = (issns || []).length
      ? nlmSearch(issns.map(function (x) { return x + "[issn]"; }).join(" OR ")).then(nlmSummaries)
      : Promise.resolve([]);
    return byIssn.then(function (list) {
      var hit = list.filter(function (s) { return s.ta; })[0];
      if (hit) return hit.ta;
      return sleep(350).then(function () { return nlmSearch('"' + full + '"[Title]'); }).then(nlmSummaries).then(function (l2) {
        var want = jkey(P.nlmJournal(full));
        var exact = l2.filter(function (s) { return s.ta && jkey(P.nlmJournal(s.title.replace(/\.$/, ""))) === want; })[0];
        return exact ? exact.ta : "";
      });
    });
  }

  // Checks every journal in this document that has no official form yet (once per journal).
  var verifying = null, triedThisSession = {};
  function verifyJournals() {
    if (verifying) return verifying;
    var m = mem(), todo = {};
    Object.keys(S.lib.items).forEach(function (id) {
      var it = S.lib.items[id], full = it["container-title"];
      if (!JOURNAL_TYPES.test(it.type) || !full) return;
      var k = jkey(full), e = m[k];
      if ((e && (e.official || e.noPubMed)) || triedThisSession[k]) return;
      var t = todo[k] || (todo[k] = { full: full, issn: [] });
      (e && e.issn || []).concat(issnOf(it) ? [issnOf(it)] : []).forEach(function (x) { if (t.issn.indexOf(x) < 0) t.issn.push(x); });
    });
    var keys = Object.keys(todo);
    if (!keys.length) return Promise.resolve(0);
    var found = 0, failed = 0, chain = Promise.resolve();
    keys.forEach(function (k) {
      chain = chain.then(function () {
        triedThisSession[k] = true;
        return lookupJournal(todo[k].full, todo[k].issn).then(function (ta) {
          delete S.lookupFailed[k];
          if (ta) { recordOfficial(todo[k].full, P.dotAbbrev(ta, todo[k].full), todo[k].issn[0]); found++; delete S.notInPubMed[k]; }
          else {
            S.notInPubMed[k] = true;
            if (mem()[k]) { mem()[k].noPubMed = Date.now(); S.memDirty = true; }   // remembered: not asked again
          }
        }, function (err) {
          delete triedThisSession[k]; failed++;
          // keep the browser's own reason, so a blocked connection can be told from PubMed refusing
          S.lookupFailed[k] = (err && err.message) ? String(err.message) : String(err || "unknown error");
        }).then(function () { return sleep(350); });
      });
    });
    verifying = chain.then(function () {
      verifying = null;
      syncMemory();
      var changed = applyJournalMemory();
      if (S.memDirty || changed.length) { render(); save(); refreshIfCited(changed); }
      renderJournals();
      if (failed) {
        var why = S.lookupFailed[Object.keys(S.lookupFailed)[0]];
        toast("PubMed could not be reached to look up " + failed + " journal abbreviation" + (failed > 1 ? "s" : "") +
          " (" + why + "). Check the internet connection, then use Style \u2192 Journal abbreviations \u2192 Fill missing.", 9000);
      }
      return found;
    });
    return verifying;
  }

  // ---------------------------------------- export / import of the journal abbreviations
  function exportJournals() {
    syncMemory();
    var out = { app: "citation-panel", kind: "journal-list", version: 2, exported: new Date().toISOString(),
                count: journalCount(), journals: mem() };
    download("journal-abbreviations.json", JSON.stringify(out, null, 1), "application/json");
    refocus();
  }

  function importJournals(file) {
    readFile(file).then(function (t) {
      var j;
      try { j = JSON.parse(t); } catch (e) { j = null; }
      if (!j || j.kind !== "journal-list" || !j.journals) { toast("That file is not a Citation Panel journal abbreviations file (.json).", 5000); return; }
      var before = journalCount();
      S.lib.journals = mergeMemories(mem(), j.journals);
      syncMemory();
      var changed = applyJournalMemory();
      render(); save(); renderJournals(); refreshIfCited(changed);
      toast("Journal abbreviations imported: " + Object.keys(j.journals).length + " journals (" + (journalCount() - before) + " new). " +
        changed.length + " reference" + (changed.length === 1 ? "" : "s") + " updated.", 6000);
      refocus();
    });
  }

  // ---------------------------------------- the "Journal abbreviations" list
  var SOURCE_LABEL = { pubmed: "PubMed", crossref: "Crossref", file: "from file", you: "yours" };
  function refsPerJournal() {
    var n = {};
    Object.keys(S.lib.items).forEach(function (id) { var k = jkey(S.lib.items[id]["container-title"]); if (k) n[k] = (n[k] || 0) + 1; });
    return n;
  }
  function renderJournals() {
    var box = $("jmList");
    if (!box) return;
    var m = mem(), n = refsPerJournal(), q = jkey($("jmSearch").value);
    // journals in this document that have no abbreviation anywhere yet are listed too, with an empty box
    var all = {};
    Object.keys(m).forEach(function (k) { all[k] = m[k]; });
    Object.keys(S.lib.items).forEach(function (id) {
      var it = S.lib.items[id], full = it["container-title"];
      if (JOURNAL_TYPES.test(it.type) && full && !all[jkey(full)]) all[jkey(full)] = { full: full, short: "", missing: true };
    });
    var keys = Object.keys(all).filter(function (k) { return !q || k.indexOf(q) >= 0 || jkey(all[k].short).indexOf(q) >= 0; })
      .sort(function (a, b) {
        return (all[b].missing ? 1 : 0) - (all[a].missing ? 1 : 0) || (n[b] ? 1 : 0) - (n[a] ? 1 : 0) || all[a].full.localeCompare(all[b].full);
      });
    if (!keys.length) { box.innerHTML = '<div class="muted">' + (q ? "No journal matches." : "No journals yet.") + "</div>"; return; }
    box.innerHTML = keys.map(function (k) {
      var e = all[k], differs = e.official && e.short !== e.official;
      var src = e.missing ? (S.lookupFailed[k] ? "PubMed could not be reached (" + S.lookupFailed[k] + ")" : S.notInPubMed[k] ? "no abbreviation \u00B7 not found in PubMed" : "no abbreviation yet") :
        e.official ? (differs ? "yours (PubMed differs)" : "PubMed") : (SOURCE_LABEL[e.source] || "from file") +
        (e.noPubMed ? " \u00B7 not in PubMed" : "");
      return '<div class="jm-row" data-k="' + esc(k) + '"><div class="jm-full">' + esc(e.full) +
        (n[k] ? ' <span class="jm-n">' + n[k] + " ref" + (n[k] > 1 ? "s" : "") + " here</span>" : "") + "</div>" +
        '<div class="jm-line"><input type="text" data-jm="abbr" value="' + esc(e.short) + '"' + (e.missing ? ' placeholder="Type the abbreviation"' : "") + ">" +
        '<span class="jm-src' + (differs || e.missing ? " warn" : "") + '">' + esc(src) + "</span></div>" +
        (differs ? '<div class="jm-line"><span class="jm-off">PubMed: ' + esc(e.official) + '</span>' +
          '<button class="link" data-jm="reset">Use PubMed\u2019s</button></div>' : "") + "</div>";
    }).join("");
  }
  function openJournals() { switchTab("style"); $("jmSearch").value = ""; renderJournals(); $("jm").scrollIntoView({ block: "nearest" }); }
  function changeJournal(k, value) {
    var e = mem()[k];
    if (!e) {                                    // a journal of this document that was not remembered yet
      Object.keys(S.lib.items).some(function (id) {
        var it = S.lib.items[id];
        if (it["container-title"] && jkey(it["container-title"]) === k) { e = { full: it["container-title"], short: "" }; return true; }
      });
    }
    if (!e || !value || value === e.short) { renderJournals(); return; }
    setJournalAbbr(e.full, value);
    syncMemory();
    var changed = applyJournalMemory();
    render(); save(); renderJournals(); refreshIfCited(changed);
    toast(e.full + ": now \u201C" + value + "\u201D" + (changed.length ? " in " + changed.length + " reference" + (changed.length > 1 ? "s" : "") + " here." : "."));
  }

  function reportImport(r, label) {
    var msg = (label ? label + ": " : "") + r.added + " added";
    if (r.merged) msg += ", " + r.merged + " duplicate" + (r.merged > 1 ? "s" : "") + " merged";
    if (r.fromMemory) msg += ", " + r.fromMemory + " journal name" + (r.fromMemory > 1 ? "s" : "") + " filled from earlier references";
    toast(msg + ".");
  }

  // --------------------------------------------------------------- import
  function readFile(file) {
    return new Promise(function (resolve) {
      var fr = new FileReader();
      fr.onload = function () {
        var buf = new Uint8Array(fr.result), text;
        try { text = new TextDecoder("utf-8", { fatal: true }).decode(buf); }
        catch (e) { text = new TextDecoder("windows-1252").decode(buf); }
        resolve(text);
      };
      fr.onerror = function () { resolve(""); };
      fr.readAsArrayBuffer(file);
    });
  }

  function importFiles(files) {
    files = Array.prototype.slice.call(files || []);
    if (!files.length) return;
    Promise.all(files.map(readFile)).then(function (texts) {
      var all = [], unreadable = [];
      texts.forEach(function (t, i) {
        var r = P.parseAny(t);
        if (!r.items.length) unreadable.push(files[i].name);
        all = all.concat(r.items);
      });
      var res = addItems(all);
      reportImport(res, files.length + " file" + (files.length > 1 ? "s" : ""));
      if (unreadable.length) setTimeout(function () { toast("No references found in: " + unreadable.join(", "), 5000); }, 3600);
      render(); save();
      refocus();
      verifyJournals().then(function () { return fillAbbreviations(res.ids, true); }).then(checkOpenAccess);
    });
  }

  function fetchPubMed(pmids) {
    var url = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&rettype=medline&retmode=text&tool=citation-panel&id=" + pmids.join(",");
    return pubmedFetch(url).then(function (r) { if (!r.ok) throw new Error("PubMed " + r.status); return r.text(); })
      .then(function (t) { return P.parseAny(t).items; });
  }
  function fetchCrossref(doi) {
    return fetch("https://api.crossref.org/works/" + encodeURIComponent(doi).replace(/%2F/g, "/"))
      .then(function (r) { if (!r.ok) throw new Error("not found"); return r.json(); })
      .then(function (j) { return P.fromCrossref(j.message); });
  }
  function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

  function addByIds() {
    var raw = $("idInput").value.trim();
    if (!raw) return;
    var toks = raw.replace(/pmid:/gi, " ").split(/[\s,;]+/).filter(Boolean);
    var pmids = [], dois = [], bad = [];
    toks.forEach(function (t) {
      if (/^\d{4,9}$/.test(t)) pmids.push(t);
      else if (P.cleanDOI(t)) dois.push(P.cleanDOI(t));
      else bad.push(t);
    });
    setStatus("Looking up " + (pmids.length + dois.length) + " reference(s)\u2026");
    var found = [], failed = bad.slice();
    var chain = pmids.length ? fetchPubMed(pmids).then(function (items) {
      found = found.concat(items);
      pmids.forEach(function (p) { if (!items.some(function (i) { return i.PMID === p; })) failed.push("PMID " + p); });
    }, function () { failed = failed.concat(pmids.map(function (p) { return "PMID " + p; })); }) : Promise.resolve();
    dois.forEach(function (d) {
      chain = chain.then(function () {
        return fetchCrossref(d).then(function (it) { found.push(it); }, function () { failed.push(d); });
      });
    });
    chain.then(function () {
      var res = addItems(found);
      reportImport(res, "Lookup");
      if (failed.length) setTimeout(function () { toast("Not found: " + failed.join(", "), 6000); }, 3600);
      $("idInput").value = "";
      render(); save(); updateStatus();
      verifyJournals().then(checkOpenAccess);
      refocus();
    });
  }

  // Missing journal abbreviations: ask Crossref (by DOI), then PubMed (by PMID).
  function fillAbbreviations(ids, quiet) {
    ids = (ids || Object.keys(S.lib.items)).filter(function (id) {
      var it = S.lib.items[id];
      return it && it.type === "article-journal" && !it["container-title-short"] && (it.DOI || it.PMID);
    });
    if (!ids.length) { if (!quiet) toast("Every journal article already has an abbreviation."); return Promise.resolve(); }
    var filled = 0;
    var chain = Promise.resolve();
    ids.forEach(function (id) {
      chain = chain.then(function () {
        var it = S.lib.items[id];
        var get = it.DOI ? fetchCrossref(it.DOI) : fetchPubMed([it.PMID]).then(function (a) { return a[0]; });
        return get.then(function (found) {
          if (found && found["container-title-short"] && !it["container-title-short"]) {
            it["container-title-short"] = P.dotAbbrev(found["container-title-short"], it["container-title"] || found["container-title"]);
            var ck = jkey(it["container-title"]);
            if (it["container-title"] && !mem()[ck]) {
              mem()[ck] = { full: it["container-title"], short: it["container-title-short"], source: "crossref", t: Date.now() };
              S.memDirty = true;
            }
            filled++;
          }
        }, function () {}).then(function () { return sleep(350); });
      });
    });
    return chain.then(function () {
      if (filled) {
        var more = learnAll();
        render(); save(); refreshIfCited(ids.concat(more));
      }
      if (!quiet || filled) toast(filled + " journal abbreviation" + (filled === 1 ? "" : "s") + " added.");
    });
  }

  // ---------------------------------------------------------------- Word
  function withStyle(fn) {
    return Promise.all([styleXml(S.lib.style), loadLocale()]).then(function (r) { return fn(r[0], r[1]); });
  }

  var docQueue = Promise.resolve();
  function queued(fn) {
    var p = docQueue.then(fn, fn);
    docQueue = p.catch(function () {});
    return p;
  }

  function updateDocument(quietly) {
    return queued(function () { return refreshNow(quietly); });
  }

  function refreshNow(quietly) {
    if (!S.inWord) { if (!quietly) toast("Preview mode: open the panel inside Word to update citations."); return Promise.resolve(); }
    setStatus("Updating citations\u2026");
    var merged = 0;
    // Sync Doc (not the quiet updates) also joins citations that touch, e.g. "1" + "1" with the space deleted.
    var first = quietly ? Promise.resolve(0) : W.mergeTouching(S.lib);
    return first.then(function (n) {
      merged = n || 0;
      return withStyle(function (sx, lx) { return W.refreshDocument(S.lib, sx, lx); });
    }).then(function (info) {
      applyScan(info);
      render(); save();
      if (info.warning) toast(info.warning, 8000);
      if (!quietly) toast((merged ? "Joined " + merged + " pair" + (merged === 1 ? "" : "s") + " of touching citations.\n" : "") +
        "Updated " + info.citationCount + " citation" + (info.citationCount === 1 ? "" : "s") +
        (info.hasBibliography ? " and the bibliography." : ". (No bibliography yet: use Bibliography to add one.)"));
    }).catch(function (e) { showError("Sync failed", e); });
  }

  function refreshIfCited(ids) {
    if (ids.some(function (id) { return S.cited[id]; })) updateDocument(true);
  }

  function applyScan(info) {
    S.cited = {};
    info.order.forEach(function (id, i) { S.cited[id] = i + 1; });
    S.citationCount = info.citationCount;
    S.hasBib = info.hasBibliography;
    S.tags = info.tags || [];
    S.order = info.order || [];
    updateStatus();
    renderCtx();
    renderCiteList();
    if (S.tab === "review") renderAudit();
  }

  function updateStatus() {
    var n = Object.keys(S.lib.items).length;
    if (!S.inWord) { setStatus("Preview mode (not inside Word): nothing is saved. " + n + " references.", true); return; }
    setStatus(n + " reference" + (n === 1 ? "" : "s") + " in the library \u00B7 " +
      S.citationCount + " citation" + (S.citationCount === 1 ? "" : "s") + " in the text");
    var cited = Object.keys(S.cited).length;
    $("libCount").textContent = n + (n === 1 ? " reference" : " references");
    $("libCited").textContent = "\u00B7 " + cited + " cited";
    $("statusBar").title = "This document's library holds " + n + " reference" + (n === 1 ? "" : "s") + "; the text has " +
      S.citationCount + " citation" + (S.citationCount === 1 ? "" : "s") + ".";
  }

  // After an action finishes, give the keyboard back to the document (no effect outside Word).
  function refocus() { if (S.inWord) return W.focusDocument(); return Promise.resolve(); }

  function selectedIds() { return Object.keys(S.selected).filter(function (id) { return S.selected[id] && S.lib.items[id]; }); }

  function showError(prefix, e) {
    var msg = prefix + ": " + (e && e.message ? e.message : e);
    if (e && e.debugInfo && e.debugInfo.errorLocation) msg += " (" + e.debugInfo.errorLocation + ")";
    setStatus(msg, true);
    toast(msg, 10000);
  }

  function insertCitation(only) {
    var ids = only || selectedIds();
    if (!ids.length) { toast("Tick one or more references first."); return; }
    if (!S.inWord) { toast("Preview mode: in Word this inserts a citation at the cursor."); return; }
    setStatus("Inserting citation\u2026");
    queued(function () {
      return W.insertCitation(S.lib, ids).then(function (res) {
        S.selected = {};                 // any insert clears the ticks, so they never carry over
        return refreshNow(true).then(function () { return res; });
      });
    }).then(function (res) {
      W.resetCursorFormat().then(W.focusDocument);
      if (res.mode === "new") toast("Citation inserted.");
      else if (res.added) toast("Added " + res.added + " reference" + (res.added > 1 ? "s" : "") + " to the citation next to the cursor.");
      else toast("Already in the citation at the cursor, so nothing changed.\nTo cite it again elsewhere, put the cursor somewhere else in the text first.", 6000);
    }).catch(function (e) { showError("Could not insert the citation", e); });
  }

  function insertBibliography() {
    if (!S.inWord) { toast("Preview mode: in Word this inserts the reference list at the cursor."); return; }
    queued(function () {
      return W.insertBibliography().then(function (made) {
        if (!made) toast("This document already has a bibliography (now selected). Use Sync Doc to refresh it.");
        return refreshNow(true);
      });
    }).then(W.focusDocument).catch(function (e) { showError("Could not insert the bibliography", e); });
  }

  // --------------------------------------------------- citation at the cursor
  var ctxTimer = null;
  function onSelectionChanged() {
    clearTimeout(ctxTimer);
    ctxTimer = setTimeout(function () {
      W.cursorContext().then(function (c) { S.ctx = c; renderCtx(); }, function () {});
    }, 250);
  }

  function shortRef(id) {
    var it = S.lib.items[id];
    if (!it) return "(reference no longer in the library)";
    var p = F.preview(it);
    return p.meta + " \u2014 " + p.title;
  }
  function refCell(id) {
    var it = S.lib.items[id], p = it ? F.preview(it) : { meta: "(not in library)", title: "" };
    return '<span class="t" title="' + esc(shortRef(id)) + '"><span class="m1">' + esc(p.meta) +
      '</span><span class="m2">' + esc(p.title) + "</span></span>";
  }

  function tagsCiting(id) {
    return S.tags.filter(function (t) { return (S.lib.citations[t] || []).indexOf(id) >= 0; });
  }

  function whereButton(id) {
    var n = tagsCiting(id).length;
    return n ? '<button data-ctx="where" data-id="' + id + '" title="Jump to each place this reference is cited">Where cited (' + n + ")</button>" : "";
  }

  function renderCtx() {
    var box = $("ctx"), c = S.ctx, html = "";
    if (c.kind === "cite" && S.lib.citations[c.tag]) {
      var ids = S.lib.citations[c.tag].slice().sort(function (a, b) { return (S.cited[a] || 1e9) - (S.cited[b] || 1e9); });
      html = '<div class="ctx-head"><b>Citation at cursor</b><span class="sp"></span>' +
        '<button class="link danger" data-ctx="delcite">Remove whole citation</button></div>';
      ids.forEach(function (id) {
        html += '<div class="ctx-row">' + (S.numeric ? '<span class="n">[' + (S.cited[id] || "?") + "]</span>" : "") + refCell(id) + whereButton(id) +
          '<button class="x" data-ctx="remove" data-id="' + id + '" title="Remove this reference from this citation only">\u2715</button></div>';
      });
    } else if (c.kind === "bib" && c.index >= 0 && S.order[c.index]) {
      var id = S.order[c.index];
      html = '<div class="ctx-head"><b>Bibliography entry at cursor</b></div>' +
        '<div class="ctx-row">' + (S.numeric ? '<span class="n">[' + (c.index + 1) + "]</span>" : "") + refCell(id) + whereButton(id) + "</div>";
    }
    box.innerHTML = html || '<strong>Citation at the cursor</strong><p class="muted">Click inside a citation (or a bibliography entry) in your document to see it here: remove a reference from it, or find where else a reference is cited.</p>';
    $("tabText").classList.toggle("has", !!html);
    $("tabText").title = html ? "The cursor is in a citation" : "";
    updateButtons();
  }

  function ctxAction(act, id) {
    var tag = S.ctx.tag;
    if (act === "where") {
      var tags = tagsCiting(id);
      if (!tags.length) return;
      var i = ((S.whereIdx[id] == null ? -1 : S.whereIdx[id]) + 1) % tags.length;
      if (S.ctx.kind === "cite" && tags[i] === tag && tags.length > 1) i = (i + 1) % tags.length;
      S.whereIdx[id] = i;
      W.selectCitation(tags[i]).then(W.focusDocument).then(function () {
        toast("[" + (S.cited[id] || "?") + "] cited here: " + (i + 1) + " of " + tags.length + ". Click again for the next place.");
      });
    } else if (act === "remove") {
      var left = (S.lib.citations[tag] || []).filter(function (x) { return x !== id; });
      if (left.length) { S.lib.citations[tag] = left; updateDocument(true).then(W.focusDocument); }
      else removeWholeCitation(tag);
    } else if (act === "delcite") removeWholeCitation(tag);
  }

  function removeWholeCitation(tag) {
    queued(function () {
      return W.deleteCitation(tag).then(function () {
        delete S.lib.citations[tag];
        S.ctx = { kind: "none" }; renderCtx();
        return refreshNow(true);
      });
    }).then(function () { toast("Citation removed. Numbers updated."); W.focusDocument(); })
      .catch(function (e) { showError("Could not remove the citation", e); });
  }

  function convertPlain() {
    if (!S.inWord) { toast("Preview mode: open the panel inside Word."); return; }
    queued(function () { return W.convertToPlainText(); }).then(function (n) {
      S.lib.citations = {};
      S.ctx = { kind: "none" };
      save();
      applyScan({ order: [], citationCount: 0, hasBibliography: false, tags: [] });
      render(); refocus();
      toast(n ? "Done: citations and bibliography are now plain text. The references stay in the library." :
        "There were no citations to convert.", 6000);
    }).catch(function (e) { showError("Could not convert", e); });
  }

  // ---------------------------------------------------------------- links, notes, copy, refresh, free full text
  function loadSort() { try { return window.localStorage.getItem("refsmith-sort") || "recent"; } catch (e) { return "recent"; } }
  function styleLabel() { var sel = $("style"), o = sel && sel.options[sel.selectedIndex]; return o ? o.text : "this style"; }
  function yearOf(it) { return ((it.issued || {})["date-parts"] || [[""]])[0][0] || ""; }
  function firstAuthor(it) { var a = (it.author || it.editor || [])[0] || {}; return a.family || a.literal || ""; }

  // Opens a web page in the person's browser (Word's own way when it has one).
  function openUrl(url) {
    try {
      if (S.inWord && Office.context.ui && Office.context.ui.openBrowserWindow) { Office.context.ui.openBrowserWindow(url); return; }
    } catch (e) { }
    window.open(url, "_blank", "noopener");
  }
  // Library access: DOIs open through the library proxy when a prefix is set (NC State by default).
  var NCSU_PROXY = "https://proxying.lib.ncsu.edu/index.php?url=";
  function proxyPrefix() {
    try { var v = window.localStorage.getItem("refsmith-proxy"); return v === null ? NCSU_PROXY : v; } catch (e) { return NCSU_PROXY; }
  }
  // Same form as NC State's Library Article Linker: dx.doi.org with the DOI encoded (10.1016%2Fj...).
  function libraryUrl(it) { var p = proxyPrefix(); return p && it.DOI ? p + "https://dx.doi.org/" + encodeURIComponent(it.DOI) : ""; }
  function showProxy() { $("proxyPrefix").value = proxyPrefix(); }
  function saveProxy(v) {
    v = (v || "").trim();
    if (v && !/^https?:\/\//i.test(v)) { toast("The prefix should start with https:// (ask your library for its \u201Cproxy prefix\u201D)."); return; }
    try { window.localStorage.setItem("refsmith-proxy", v); } catch (e) { }
    showProxy(); render();
    toast(v ? "Articles with a DOI now open through your library." : "Library access off: articles open with the plain DOI link.");
  }

  function freeTextUrl(it) {
    if (it.PMCID) return "https://pmc.ncbi.nlm.nih.gov/articles/" + it.PMCID + "/";
    return it.cpOA || "";
  }
  function searchQuery(it) { return [it.title, firstAuthor(it), yearOf(it)].filter(Boolean).join(" "); }
  function scholarUrl(it) { return "https://scholar.google.com/scholar?q=" + encodeURIComponent(searchQuery(it)); }
  function googleUrl(it) { return "https://www.google.com/search?q=" + encodeURIComponent(searchQuery(it)); }
  function extLink(label, url, tip) {
    return '<a class="ext" href="#" data-url="' + esc(url) + '" title="' + esc(tip || ("Opens in your browser: " + url)) + '">' + label + " \u2197</a>";
  }
  // The kept PDF: opened by RefSmith on this PC. Word cannot open files, so the link goes through open-pdf.html
  // (next to this panel), which passes the PDF's fingerprint and place in Papers to RefSmith (refsmith: link).
  function pdfUrl(it) {
    var base = String(window.location.href).replace(/[?#].*$/, "").replace(/[^\/]*$/, "");
    var t = String(it.title || "").slice(0, 80);
    return base + "open-pdf.html?h=" + encodeURIComponent(it.cpPdfHash || "") + "&p=" + encodeURIComponent(it.cpPdf) + "&t=" + encodeURIComponent(t);
  }
  function cardLinks(it) {
    var out = "";
    if (it.cpPdf) out += extLink("PDF", pdfUrl(it), "Opens the PDF kept with this reference, with RefSmith on this PC");
    if (it.PMID) out += extLink("PubMed", "https://pubmed.ncbi.nlm.nih.gov/" + it.PMID + "/");
    if (it.DOI) out += libraryUrl(it)
      ? extLink("Library", libraryUrl(it), "Opens the article through your library\u2019s login (DOI " + it.DOI + ")")
      : extLink("DOI", "https://doi.org/" + it.DOI, "Opens the article on the publisher\u2019s site (doi.org/" + it.DOI + ")");
    if (!it.PMID && !it.DOI) out += extLink("Scholar", scholarUrl(it), "Search Google Scholar for this reference") + extLink("Google", googleUrl(it), "Search Google for this reference");
    return out;
  }
  // Topics (kept in cpFolders: the collector fills them from the folders the PDFs sat in): click one to list that
  // topic's papers, again to show all; x takes it off this reference; "+ topic" opens Edit at its Topics line
  var FOLDER_ICON = '<svg viewBox="0 0 16 16" width="11" height="11" aria-hidden="true"><path d="M1.5 4.5v8h13v-6.5h-6.5l-1.5-1.5z" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/></svg>';
  function folderBadges(it) {
    return (it.cpFolders || []).map(function (f) {
      var on = S.query.toLowerCase() === String(f).toLowerCase();
      return '<span class="badge folder' + (on ? " on" : "") + '" data-act="folder" data-folder="' + esc(f) + '" title="' +
        (on ? "Show all references" : "Show the papers on this topic") + '">' + FOLDER_ICON + esc(f) +
        '<span class="tdel" data-act="topicDel" data-topic="' + esc(f) + '" title="Take this topic off this reference">\u00D7</span></span>';
    }).join("") + '<span class="badge topic-add" data-act="topicAdd" title="Add a topic to this reference">+ topic</span>';
  }
  // supplements kept with the reference by the collector (their files are opened from the collector)
  var CLIP_ICON = '<svg viewBox="0 0 16 16" width="11" height="11" aria-hidden="true"><path d="M10.5 4.5 5.8 9.2a1.4 1.4 0 0 0 2 2l5-5a2.8 2.8 0 0 0-4-4l-5.2 5.2a4.2 4.2 0 0 0 6 6l4-4" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/></svg>';
  function suppBadge(it) {
    var n = (it.cpSupp && it.cpSupp.length) || 0;
    if (!n) return "";
    return '<span class="badge supp" title="Supplementary files kept with this reference (open them from the RefSmith collector)">' +
      CLIP_ICON + "+" + n + " supplement" + (n === 1 ? "" : "s") + "</span>";
  }
  function moreMenu(it) {
    var src = it.PMID ? "from PubMed" : it.DOI ? "from Crossref" : "";
    return '<div class="add-menu card-menu">' +
      '<button data-act="copy">Copy reference<small>in ' + esc(styleLabel()) + "</small></button>" +
      '<button data-act="note">' + (it.cpNote ? "Edit the note\u2026" : "Add a note\u2026") + "</button>" +
      (src ? '<button data-act="refresh">Refresh details<small>' + src + "</small></button>" : "") +
      (freeTextUrl(it) ? '<button data-act="free">Free full text \u2197<small>' + (it.PMCID ? "PubMed Central" : "open access") + "</small></button>" : "") +
      (libraryUrl(it) ? '<button data-act="publisher">Open at the publisher \u2197<small>no library login</small></button>' : "") +
      '<button data-act="scholar">Search Google Scholar \u2197</button>' +
      '<button data-act="google">Search Google \u2197</button></div>';
  }
  function noteBox(it) {
    return '<div class="note-edit"><textarea data-note placeholder="A note for yourself, for example: key paper for the methods chapter">' + esc(it.cpNote || "") + "</textarea>" +
      '<div class="row"><button class="primary" data-act="noteSave">Save note</button><button data-act="noteCancel">Cancel</button>' +
      (it.cpNote ? '<button class="link danger" data-act="noteDelete">Remove note</button>' : "") + "</div></div>";
  }

  // Jumps to each place a reference is cited, one after another.
  function goToCited(id) {
    var tags = tagsCiting(id);
    if (!tags.length) { toast("Not cited in the document yet."); return; }
    var i = ((S.whereIdx[id] == null ? -1 : S.whereIdx[id]) + 1) % tags.length;
    S.whereIdx[id] = i;
    W.selectCitation(tags[i]).then(W.focusDocument).then(function () {
      toast((S.numeric && S.cited[id] ? "[" + S.cited[id] + "] " : "") + "cited here: " + (i + 1) + " of " + tags.length + (tags.length > 1 ? ". Click again for the next place." : "."));
    }, function (e) { showError("Could not go to the citation", e); });
  }

  function copyText(text) {
    var fallback = function () {
      var ta = document.createElement("textarea");
      ta.value = text; ta.style.position = "fixed"; ta.style.left = "-9999px";
      document.body.appendChild(ta); ta.select();
      var ok = false; try { ok = document.execCommand("copy"); } catch (e) { }
      document.body.removeChild(ta);
      return ok;
    };
    if (navigator.clipboard && navigator.clipboard.writeText) return navigator.clipboard.writeText(text).then(function () { return true; }, fallback);
    return Promise.resolve(fallback());
  }

  // The reference as it appears in the bibliography (current style), without its number.
  function copyReference(id) {
    var it = S.lib.items[id];
    return withStyle(function (sx, lx) {
      var items = {}; items[id] = it;
      var r = F.render(sx, lx, items, [[id]]);
      var text = F.runsToText(r.bibliography[0] || r.citations[0] || []).replace(/\s+/g, " ").trim();
      if (r.numeric) text = text.replace(/^[\[(]?\d+[\])]?\.?\s*/, "");
      return copyText(text).then(function (ok) {
        toast(ok ? "Copied (" + styleLabel() + "): " + (text.length > 90 ? text.slice(0, 88) + "\u2026" : text) : "Could not copy. Select the text in the bibliography instead.", 5000);
      });
    }).catch(function (e) { showError("Could not copy the reference", e); });
  }

  // Fetches the record again (PubMed by PMID, else Crossref by DOI) and fills what was missing.
  function refreshDetails(id) {
    var it = S.lib.items[id];
    var get = it.PMID ? fetchPubMed([it.PMID]).then(function (a) { return a[0]; }) : fetchCrossref(it.DOI);
    setStatus("Refreshing details\u2026");
    return get.then(function (fresh) {
      if (!fresh) throw new Error("not found");
      var filled = P.mergeInto(it, fresh);
      if (fresh.PMCID && !it.PMCID) { it.PMCID = fresh.PMCID; filled.push("PMCID"); }
      updateStatus();
      if (!filled.length) { toast("Already up to date: nothing new " + (it.PMID ? "in PubMed." : "in Crossref.")); return; }
      save(); render(); refreshIfCited([id]);
      toast("Updated: " + filled.join(", ").replace(/container-title-short/, "journal abbreviation").replace(/container-title/, "journal").replace(/issued/, "date") + ".");
    }).catch(function (e) {
      updateStatus();
      toast("Could not refresh: " + (it.PMID ? "PubMed" : "Crossref") + " could not be reached or has no record (" + (e && e.message || e) + ").", 6000);
    });
  }

  // Free full text: PubMed Central copies come with the record; for other papers with a DOI,
  // OpenAlex (a free scholarly database) is asked once a month for a legal open-access copy.
  var oaRunning = false;
  function checkOpenAccess() {
    if (oaRunning) return;
    var month = 30 * 24 * 3600 * 1000, now = Date.now();
    var todo = Object.keys(S.lib.items).filter(function (id) {
      var it = S.lib.items[id];
      return it.DOI && !it.PMCID && !it.cpOA && !(it.cpOAChecked && now - it.cpOAChecked < month);
    }).slice(0, 40);
    if (!todo.length) return;
    oaRunning = true;
    var found = 0, changed = false, chain = Promise.resolve();
    todo.forEach(function (id) {
      chain = chain.then(function () {
        var it = S.lib.items[id]; if (!it || !it.DOI) return;
        return fetch("https://api.openalex.org/works/https://doi.org/" + encodeURIComponent(it.DOI).replace(/%2F/g, "/") + "?select=open_access,best_oa_location,ids")
          .then(function (r) { if (r.status === 404) return null; if (!r.ok) throw new Error("OpenAlex " + r.status); return r.json(); })
          .then(function (j) {
            var url = "";
            if (j) {
              var loc = j.best_oa_location || {};
              url = (j.open_access && j.open_access.is_oa && (j.open_access.oa_url || loc.landing_page_url || loc.pdf_url)) || "";
              var pmc = j.ids && j.ids.pmcid && /PMC\d+/.exec(j.ids.pmcid);
              if (pmc && !it.PMCID) { it.PMCID = pmc[0]; url = ""; found++; }
            }
            if (url) { it.cpOA = url; found++; }
            it.cpOAChecked = Date.now(); changed = true;
          }, function () { /* not reachable now: asked again next time */ })
          .then(function () { return sleep(150); });
      });
    });
    chain.then(function () {
      oaRunning = false;
      if (changed) save();
      if (found) render();
    });
  }

  function sortIds(ids) {
    var by = S.sort, items = S.lib.items;
    var recent = function (a, b) { return (items[b]._added || 0) - (items[a]._added || 0); };
    var txt = function (x) { return String(x || "").toLowerCase(); };
    ids.sort(function (a, b) {
      var A = items[a], B = items[b], c = 0;
      if (by === "cited") c = (S.cited[a] || 1e9) - (S.cited[b] || 1e9);
      else if (by === "author") c = txt(firstAuthor(A)).localeCompare(txt(firstAuthor(B)));
      else if (by === "year") c = (+yearOf(B) || 0) - (+yearOf(A) || 0);
      else if (by === "title") c = txt(A.title).localeCompare(txt(B.title));
      return c || recent(a, b);
    });
    return ids;
  }

  // ---------------------------------------------------------------- list
  function matches(it, q) {
    if (!q) return true;
    var hay = [it.title, it["container-title"], it["container-title-short"], it.DOI, it.PMID, it.cpNote, (it.cpFolders || []).join(" "),
      (it.cpSupp && it.cpSupp.length ? "supplement supplemental supplementary" : ""),
      ((it.issued || {})["date-parts"] || [[""]])[0][0]].concat((it.author || []).map(function (a) {
        return (a.family || "") + " " + (a.given || "") + " " + (a.literal || "");
      })).join(" ").toLowerCase();
    return q.toLowerCase().split(/\s+/).every(function (w) { return hay.indexOf(w) >= 0; });
  }

  function render() {
    var list = $("list"), ids = Object.keys(S.lib.items);
    if (!ids.length) {
      list.innerHTML = '<div class="empty">No references yet.<br>Add citations from a <b>Library</b>, from <b>Citation files</b> (or drag files here: .ris, .nbib, .bib, .enw, EndNote .xml), by <b>PMID / DOI</b>, or <b>Type in</b> one by hand.</div>';
      updateButtons(); return;
    }
    sortIds(ids);
    var html = "", shown = 0;
    ids.forEach(function (id) {
      var it = S.lib.items[id];
      if (id === S.newRef || !matches(it, S.query)) return;
      shown++;
      var p = F.preview(it), sel = !!S.selected[id];
      html += '<div class="ref-item' + (sel ? " selected" : "") + '" data-id="' + id + '">' +
        '<input type="checkbox"' + (sel ? " checked" : "") + ' tabindex="-1">' +
        '<div><div class="ref-title">' + esc(p.title) + "</div>" +
        '<div class="ref-meta">' + esc(p.meta) + "</div>" +
        '<div class="badges">' + (S.cited[id] ? '<span class="badge cite-go" data-act="goto" title="Go to where it is cited in the document">cited' + (S.numeric ? " [" + S.cited[id] + "]" : "") + " \u2193</span>" : "") +
        (JOURNAL_TYPES.test(it.type) && !it["container-title-short"] ? '<span class="badge gold" title="No journal abbreviation yet">no abbreviation</span>' : "") +
        folderBadges(it) + suppBadge(it) + "</div>" +
        (it.cpNote && S.noteEdit !== id ? '<div class="ref-note" title="Your note">' + esc(it.cpNote) + "</div>" : "") +
        (S.noteEdit === id ? noteBox(it) : "") +
        '<div class="row"><button data-act="cite" title="Insert this reference at the cursor">Cite</button>' +
        '<button data-act="edit">Edit</button>' +
        '<button data-act="more" class="more' + (S.more === id ? " on" : "") + '" title="More: copy, note, refresh, search">\u00B7\u00B7\u00B7</button>' +
        '<span class="links">' + cardLinks(it) + "</span></div>" +
        (S.more === id ? moreMenu(it) : "") + "</div></div>";
    });
    if (!shown) html = '<div class="empty">No references match \u201C' + esc(S.query) + "\u201D.</div>";
    list.innerHTML = html;
    updateButtons();
    if ($("statusBar").className.indexOf("warn") < 0) updateStatus();   // keep the count current; leave error messages visible
  }

  function names(arr) {
    return (arr || []).map(function (a) { return a.literal || (a.family + (a.given ? ", " + a.given : "")); }).join("; ");
  }

  function detailsHtml(it) {
    var y = ((it.issued || {})["date-parts"] || [[]])[0].join("-");
    var web = /^(webpage|post|post-weblog)$/.test(it.type);
    var vol = web ? "" : [it.volume && "vol. " + it.volume, it.issue && "no. " + it.issue, it.page && "pp. " + it.page].filter(Boolean).join(", ");
    return '<div class="details">' +
      "<div><b>Authors:</b> " + esc(names(it.author) || "\u2014") + "</div>" +
      (it.editor ? "<div><b>Editors:</b> " + esc(names(it.editor)) + "</div>" : "") +
      "<div><b>" + (/^(webpage|post|post-weblog)$/.test(it.type) ? "Website" : "Journal/book") + ":</b> " + esc(it["container-title"] || "\u2014") +
      (it["container-title-short"] && !web ? " (" + esc(it["container-title-short"]) + (it.cpAbbrLocal ? ", this reference only" : "") + ")" : "") + "</div>" +
      "<div><b>Date:</b> " + esc(y || "\u2014") + (vol ? " \u00B7 " + esc(vol) : "") + "</div>" +
      (it.DOI ? '<div><b>DOI:</b> ' + esc(it.DOI) + "</div>" : "") +
      (it.URL ? '<div class="url"><b>URL:</b> ' + esc(it.URL) + "</div>" : "") +
      (it.accessed ? "<div><b>Accessed:</b> " + esc(fieldValue(it, "accessed")) + "</div>" : "") +
      (it.PMID ? "<div><b>PMID:</b> " + esc(it.PMID) + (it.PMCID ? " \u00B7 " + esc(it.PMCID) : "") + "</div>" : "") +
      (it.abstract ? '<div class="abs">' + esc(it.abstract) + "</div>" : "") +
      '<div class="actions"><button class="link" data-act="edit">Edit</button>' +
      '<button class="link danger" data-act="delete">' + (S.confirmDelete === it.id ? "Click again to delete" : "Delete") + "</button></div></div>";
  }

  // Which fields the edit form shows for each type of reference (label, field, half = side by side).
  function formFields(type) {
    var J = /^article-(journal|magazine|newspaper)$/.test(type), W = /^(webpage|post|post-weblog)$/.test(type);
    if (J) return { main: [["Journal", "container-title"], ["Journal abbreviation (e.g. J. Am. Chem. Soc.)", "container-title-short"], ["#hint"],
        ["Year", "year", 1], ["Month (1-12)", "month", 1], ["Volume", "volume", 1], ["Issue", "issue", 1],
        ["Pages / article no.", "page", 1], ["DOI", "DOI", 1]],
      more: [["Publisher", "publisher"], ["URL", "URL"]] };
    if (W) return { main: [["Website name (e.g. WHO)", "container-title"], ["URL", "URL"],
        ["Accessed on", "accessed", 1], ["Published (year)", "year", 1]],
      more: [["Published (month 1-12)", "month"], ["DOI", "DOI"]] };
    if (type === "book") return { main: [["Editors (one per line: Family, Given)", "editor", 0, 2],
        ["Publisher", "publisher", 1], ["Place", "publisher-place", 1], ["Year", "year", 1], ["Edition", "edition", 1],
        ["ISBN", "ISBN", 1], ["DOI", "DOI", 1]],
      more: [["URL", "URL"]] };
    if (type === "chapter" || type === "paper-conference") return { main: [
        [type === "chapter" ? "Book title" : "Conference / proceedings title", "container-title"],
        ["Editors (one per line: Family, Given)", "editor", 0, 2],
        ["Publisher", "publisher", 1], ["Place", "publisher-place", 1], ["Year", "year", 1], ["Pages", "page", 1],
        ["DOI", "DOI", 1], ["ISBN", "ISBN", 1]],
      more: [["URL", "URL"]] };
    if (type === "report" || type === "thesis") return { main: [
        [type === "thesis" ? "University" : "Institution", "publisher", 1], ["Place", "publisher-place", 1],
        ["Year", "year", 1], ["Month (1-12)", "month", 1],
        [type === "thesis" ? "Thesis type (e.g. PhD thesis)" : "Report number", type === "thesis" ? "genre" : "number", 1], ["DOI", "DOI", 1],
        ["URL", "URL"]],
      more: [] };
    return { main: [["Year", "year", 1], ["Month (1-12)", "month", 1], ["Publisher", "publisher", 1], ["DOI", "DOI", 1], ["URL", "URL"]],
      more: [["Journal / book / website", "container-title"]] };
  }

  function fieldValue(src, f) {
    var d = ((src.issued || {})["date-parts"] || [[]])[0];
    if (f === "year") return d[0] || "";
    if (f === "month") return d[1] || "";
    if (f === "accessed") {
      var x = ((src.accessed || {})["date-parts"] || [[]])[0];
      return x[0] && x[1] && x[2] ? x[0] + "-" + ("0" + x[1]).slice(-2) + "-" + ("0" + x[2]).slice(-2) : "";
    }
    if (f === "topics") return (src.cpFolders || []).join("\n");
    if (f === "author" || f === "editor") return (src[f] || []).map(function (a) {
      return a.literal ? a.literal : a.family + (a.given ? ", " + a.given : "");
    }).join("\n");
    return src[f] || "";
  }

  function editHtml(it) {
    var draft = S.editDraft && S.editDraft[it.id];          // values typed before switching type
    var type = draft ? draft.type : it.type;
    function val(f) { return draft && f in draft ? draft[f] : fieldValue(it, f); }
    function field(label, f, rows) {
      if (f === "accessed")
        return "<div><label>" + label + ' <button class="link" data-act="accessedToday">today</button></label>' +
          '<input type="date" data-f="accessed" value="' + esc(val(f)) + '"></div>';
      return "<div><label>" + label + "</label>" + (rows
        ? '<textarea rows="' + rows + '" data-f="' + f + '">' + esc(val(f)) + "</textarea>"
        : '<input type="text" data-f="' + f + '" value="' + esc(val(f)) + '">') + "</div>";
    }
    function list(defs) {
      var html = "", half = "";
      defs.forEach(function (d) {
        if (d[0] === "#hint") { html += half ? '<div class="edit-grid">' + half + "</div>" : ""; half = ""; html += '<div class="abbr-hint" hidden></div>'; return; }
        var h = field(d[0], d[1], d[3]);
        if (d[2]) { half += h; return; }
        if (half) { html += '<div class="edit-grid">' + half + "</div>"; half = ""; }
        html += h;
      });
      if (half) html += '<div class="edit-grid">' + half + "</div>";
      return html;
    }
    var spec = formFields(type);
    var typeSel = '<div><label>Type</label><select data-f="type">' + TYPES.map(function (t) {
      return '<option value="' + t[0] + '"' + (t[0] === type ? " selected" : "") + ">" + t[1] + "</option>";
    }).join("") + "</select></div>";
    var isNew = S.newRef === it.id;
    var buttons = '<button data-act="cancelEdit" title="Esc">Cancel</button>' +
      '<button class="primary" data-act="saveEdit" title="Ctrl+Enter">Save</button>';
    var authorLabel = /^(webpage|post|post-weblog|report)$/.test(type)
      ? "Authors (one per line: Family, Given \u2014 or an organisation, e.g. World Health Organization)"
      : "Authors (one per line: Family, Given)";
    // Topics: each a pill with x; type a topic and press Enter to add it (topics other references have are suggested)
    var all = {}; Object.keys(S.lib.items).forEach(function (k) { (S.lib.items[k].cpFolders || []).forEach(function (x) { all[String(x)] = true; }); });
    var topics = '<div><label>Topics</label><div class="topics-edit">' + topicPills(val("topics")) +
      '<input type="text" class="topic-in" list="topicList" placeholder="add a topic\u2026"></div>' +
      '<datalist id="topicList">' + Object.keys(all).sort().map(function (x) { return '<option value="' + esc(x) + '">'; }).join("") + "</datalist>" +
      '<input type="hidden" data-f="topics" value="' + esc(val("topics")) + '"></div>';
    return '<div class="edit-bar"><b>' + (isNew ? "New reference" : "Edit reference") + "</b>" + buttons + "</div>" +
      '<div class="edit">' + typeSel + field("Title", "title", 2) + field(authorLabel, "author", 3) +
      list(spec.main) + topics +
      (spec.more.length ? '<details class="more"><summary>More fields</summary>' + list(spec.more) + "</details>" : "") +
      (isNew ? "" : '<div class="danger-zone"><button class="danger" data-act="delete">Delete reference</button></div>') + "</div>";
  }

  // The Topics line of the edit form: the topics (one per line in its hidden field) as pills
  function topicPills(text) {
    return String(text || "").split("\n").filter(function (x) { return x.trim(); }).map(function (x) {
      return '<span class="badge folder">' + FOLDER_ICON + esc(x.trim()) + '<span class="tdel" data-act="topicDelEdit" data-topic="' + esc(x.trim()) + '" title="Remove this topic">\u00D7</span></span>';
    }).join("");
  }
  function setTopics(box, list) {
    var seen = {}, out = [];
    list.forEach(function (x) { x = String(x).trim(); if (x && !seen[x.toLowerCase()]) { seen[x.toLowerCase()] = true; out.push(x); } });
    box.querySelector('[data-f="topics"]').value = out.join("\n");
    var wrap = box.querySelector(".topics-edit"), inp = wrap.querySelector(".topic-in");
    Array.prototype.forEach.call(wrap.querySelectorAll(".badge"), function (b) { wrap.removeChild(b); });
    var tmp = document.createElement("div"); tmp.innerHTML = topicPills(out.join("\n"));
    while (tmp.firstChild) wrap.insertBefore(tmp.firstChild, inp);
  }
  function topicsOf(box) { return box.querySelector('[data-f="topics"]').value.split("\n"); }
  function addTypedTopic(box) {
    var inp = box && box.querySelector(".topic-in");
    if (!inp || !inp.value.trim()) return false;
    setTopics(box, topicsOf(box).concat([inp.value])); inp.value = ""; return true;
  }

  // Live check of the abbreviation while you type: compare with PubMed's, ask where it applies.
  function updateAbbrHint(box, id) {
    var it = S.lib.items[id], hint = box && box.querySelector(".abbr-hint");
    if (!it || !hint || !box.querySelector('[data-f="container-title-short"]')) return;
    var full = box.querySelector('[data-f="container-title"]').value.trim();
    var val = box.querySelector('[data-f="container-title-short"]').value.trim();
    var e = mem()[jkey(full)], official = e && e.official;
    var original = it["container-title-short"] || "";
    var prev = hint.querySelector('input[name="abbrScope"]:checked');
    var kept = prev && hint.getAttribute("data-touched") ? prev.value : null;
    var changed = val !== original, local = !!it.cpAbbrLocal;
    var show = val && JOURNAL_TYPES.test(box.querySelector('[data-f="type"]').value) &&
      (changed || local || (official && val !== official));
    if (!show) { hint.hidden = true; hint.innerHTML = ""; return; }
    var html = "", scope;
    if (official && val === official) {
      html = "Matches PubMed\u2019s abbreviation. All references from this journal will use it.";
    } else {
      scope = kept || (local && !changed ? "only" : official ? "only" : "all");
      html = (official
        ? 'PubMed: <b>' + esc(official) + '</b> <button class="link" data-act="useOfficial">Use it</button><br>'
        : "") +
        'Apply to: <label><input type="radio" name="abbrScope" value="all"' + (scope === "all" ? " checked" : "") +
        "> all references from this journal</label>" +
        '<label><input type="radio" name="abbrScope" value="only"' + (scope === "only" ? " checked" : "") +
        "> only this reference</label>";
    }
    hint.innerHTML = html;
    if (kept) hint.setAttribute("data-touched", "1");
    hint.hidden = false;
  }

  // The edit form opens in a window over the panel; the list underneath keeps its place.
  function openEditor(id) {
    S.editing = id; S.confirmDelete = null;
    showSheet(id, true);
  }
  function showSheet(id, focusTitle) {
    var it = S.lib.items[id]; if (!it) return;
    var sh = $("sheet");
    sh.setAttribute("data-id", id);
    sh.innerHTML = editHtml(it);
    $("ov").hidden = false;
    updateAbbrHint(sh, id);
    if (focusTitle) { var t = sh.querySelector('[data-f="title"]'); if (t) t.focus(); }
  }
  function closeEditor() {
    var id = S.editing;
    S.editing = null; S.confirmDelete = null;
    if (S.editDraft && id) delete S.editDraft[id];
    if (id && S.newRef === id) { delete S.lib.items[id]; S.newRef = null; }   // a new reference that was not saved
    $("ov").hidden = true; $("sheet").innerHTML = "";
  }
  function openNew(type) {
    var id = "r" + (S.lib.nextId++);
    S.lib.items[id] = { id: id, type: type, _added: Date.now() };
    S.newRef = id;
    openEditor(id);
  }

  function saveEdit(id, box) {
    addTypedTopic(box);                  // a topic typed but not yet added with Enter is kept too
    var it = S.lib.items[id], v = {}, oldShort = it["container-title-short"] || "";
    box.querySelectorAll("[data-f]").forEach(function (el) { v[el.getAttribute("data-f")] = el.value.trim(); });
    var isNew = S.newRef === id;
    if (isNew && !v.title) { toast("Type a title first."); var tt = box.querySelector('[data-f="title"]'); if (tt) tt.focus(); return; }
    if (S.editDraft) delete S.editDraft[id];
    it.type = v.type;
    // only fields that are in the form are changed; fields hidden for this type keep their values
    ["title", "container-title", "container-title-short", "volume", "issue", "page", "publisher", "publisher-place",
     "URL", "edition", "ISBN", "genre", "number"].forEach(function (k) {
      if (!(k in v)) return;
      if (v[k]) it[k] = v[k]; else delete it[k];
    });
    if ("DOI" in v) { if (v.DOI) it.DOI = P.cleanDOI(v.DOI) || v.DOI; else delete it.DOI; }
    if ("topics" in v) { var tl = v.topics.split("\n").map(function (x) { return x.trim(); }).filter(Boolean); if (tl.length) it.cpFolders = tl; else delete it.cpFolders; }
    // a line without a comma is an organisation for web pages and reports, or if it was one before
    var orgType = /^(webpage|post|post-weblog|report)$/.test(v.type);
    ["author", "editor"].forEach(function (k) {
      if (!(k in v)) return;
      var wasOrg = {};
      (it[k] || []).forEach(function (n) { if (n.literal) wasOrg[n.literal.toLowerCase()] = true; });
      var ns = v[k].split("\n").map(function (l) {
        l = l.trim();
        if (!l) return null;
        if (l.charAt(0) === "#") return { literal: l.slice(1).trim() };
        if (l.indexOf(",") < 0 && (orgType || wasOrg[l.toLowerCase()])) return { literal: l };
        return P.parseName(l);
      }).filter(Boolean);
      if (ns.length) it[k] = ns; else delete it[k];
    });
    if ("year" in v && /^\d{4}$/.test(v.year)) {
      var parts = [parseInt(v.year, 10)], mo = parseInt("month" in v ? v.month : fieldValue(it, "month"), 10);
      if (mo >= 1 && mo <= 12) parts.push(mo);
      var oldParts = ((it.issued || {})["date-parts"] || [[]])[0];
      if (parts.length === 2 && oldParts[0] === parts[0] && oldParts[1] === parts[1] && oldParts[2]) parts.push(oldParts[2]);
      it.issued = { "date-parts": [parts] };
    }
    if ("accessed" in v) {
      var ac = v.accessed.match(/^(\d{4})-(\d{2})-(\d{2})$/);
      if (ac) it.accessed = { "date-parts": [[parseInt(ac[1], 10), parseInt(ac[2], 10), parseInt(ac[3], 10)]] };
      else delete it.accessed;
    }
    var also = [], newShort = it["container-title-short"] || "";
    var scopeEl = box.querySelector('input[name="abbrScope"]:checked'), scope = scopeEl ? scopeEl.value : "all";
    if ("container-title-short" in v && newShort !== oldShort && newShort && it["container-title"] && JOURNAL_TYPES.test(it.type)) {
      if (scope === "only") {
        it.cpAbbrLocal = true;
        toast("Only this reference uses \u201C" + newShort + "\u201D.");
      } else {
        delete it.cpAbbrLocal;
        setJournalAbbr(it["container-title"], newShort);
        syncMemory();
        also = applyJournalMemory().filter(function (x) { return x !== id; });
        if (also.length) toast("Abbreviation also updated in " + also.length + " other reference" + (also.length > 1 ? "s" : "") + " from this journal.");
      }
    }
    also = also.concat(learnAll());
    if (isNew) { S.newRef = null; it._added = Date.now(); toast("Reference added to this document's library."); }
    closeEditor();                       // saving closes the window
    render(); save(); refreshIfCited([id].concat(also));
    refocus();
  }

  function deleteRef(id) {
    if (S.confirmDelete !== id) {
      S.confirmDelete = id;
      var b = $("sheet").querySelector('[data-act="delete"]');
      if (b) { b.textContent = S.cited[id] ? "Click again to delete (it is cited: those citations will be updated)" : "Click again to delete this reference"; b.className = "danger confirm"; }
      return;
    }
    closeEditor();
    refocus();
    var wasCited = !!S.cited[id];
    delete S.lib.items[id]; delete S.selected[id]; delete S.open[id];
    Object.keys(S.lib.citations).forEach(function (t) {
      S.lib.citations[t] = S.lib.citations[t].filter(function (x) { return x !== id; });
    });
    render(); save(); renderCtx();
    if (wasCited) { toast("Deleted. It was cited in the text: those citations are being updated."); updateDocument(true); }
  }

  function updateButtons() {
    var n = selectedIds().length, b = $("btnInsert"), k = S.ctx.kind;
    b.disabled = !n || k === "bib";
    b.title = k === "bib" ? "The cursor is in the bibliography. Click in the text where the citation should go." : "";
    var label = k === "cite" ? "Add to this citation" : "Insert citation";
    b.textContent = n > 1 ? label + " (" + n + ")" : label;
  }

  // ------------------------------------------------------- export / menu
  function download(filename, text, mime) {
    try {
      var url = URL.createObjectURL(new Blob([text], { type: mime }));
      var a = document.createElement("a");
      a.href = url; a.download = filename; document.body.appendChild(a); a.click();
      setTimeout(function () { URL.revokeObjectURL(url); a.remove(); }, 2000);
      toast("Saved " + filename + " to your Downloads folder.\nIf nothing appeared, your version of Word blocks downloads from panels.", 6000);
    } catch (e) { toast("Could not save the file: " + e.message, 6000); }
  }

  function toRIS(it) {
    var map = { "article-journal": "JOUR", book: "BOOK", chapter: "CHAP", "paper-conference": "CPAPER", report: "RPRT",
      thesis: "THES", webpage: "ELEC", patent: "PAT", dataset: "DATA" };
    var L = ["TY  - " + (map[it.type] || "GEN")];
    (it.author || []).forEach(function (a) { L.push("AU  - " + (a.literal || a.family + (a.given ? ", " + a.given : ""))); });
    (it.editor || []).forEach(function (a) { L.push("ED  - " + (a.literal || a.family + (a.given ? ", " + a.given : ""))); });
    function add(tag, v) { if (v) L.push(tag + "  - " + v); }
    add("TI", it.title); add(it.type === "chapter" ? "T2" : "JO", it["container-title"]); add("J2", it["container-title-short"]);
    var dp = ((it.issued || {})["date-parts"] || [[]])[0];
    add("PY", dp[0]); if (dp.length > 1) add("DA", dp.join("/"));
    var acc = ((it.accessed || {})["date-parts"] || [[]])[0]; if (acc.length) add("Y2", acc.join("/"));
    add("VL", it.volume); add("IS", it.issue);
    if (it.page) { var pp = it.page.split("-"); add("SP", pp[0]); add("EP", pp[1]); }
    add("DO", it.DOI); add("UR", it.URL); add("PB", it.publisher); add("CY", it["publisher-place"]);
    add("SN", it.ISSN || it.ISBN); add("AN", it.PMID); add("AB", it.abstract);
    L.push("ER  - ");
    return L.join("\r\n");
  }

  // ------------------------------------------------------ format settings
  function openFormat() {
    var f = S.lib.format || {};
    $("fLink").checked = f.link !== false;
    $("fCiteFont").value = f.citeFont || "";
    $("fCiteAuto").checked = !f.citeColor; $("fCiteColor").value = f.citeColor || "#000000";
    $("fCiteBold").checked = !!f.citeBold; $("fCiteItalic").checked = !!f.citeItalic;
    $("fBibFont").value = f.bibFont || "";
    $("fBibSize").value = f.bibSize || "";
    $("fBibAuto").checked = !f.bibColor; $("fBibColor").value = f.bibColor || "#000000";
    $("fBibAfter").value = f.bibSpaceAfter == null ? "" : String(f.bibSpaceAfter);
  }

  function applyFormat() {
    S.lib.format = {
      link: $("fLink").checked,
      citeFont: $("fCiteFont").value, citeColor: $("fCiteAuto").checked ? "" : $("fCiteColor").value,
      citeBold: $("fCiteBold").checked, citeItalic: $("fCiteItalic").checked,
      bibFont: $("fBibFont").value, bibSize: $("fBibSize").value,
      bibColor: $("fBibAuto").checked ? "" : $("fBibColor").value, bibSpaceAfter: $("fBibAfter").value
    };
    save();
    if (!S.inWord) { toast("Preview mode: format settings are applied inside Word."); return; }
    updateDocument(true).then(function () { toast("Format applied."); return refocus(); });
  }

  // Buttons in the Style and Review tabs (data-cmd).
  function menuAction(act) {
    if (act === "convertPlain") {
      if (!S.confirmConvert) {
        S.confirmConvert = true;
        $("mConvert").textContent = "Click again to convert: citations can no longer be updated";
        $("mConvert").className = "danger confirm";
        return;
      }
      resetConvertItem(); convertPlain(); return;
    }
    resetConvertItem();
    if (act === "exportLib") {
      var out = { app: "citation-panel", kind: "library", version: 1, exported: new Date().toISOString(), items: S.lib.items };
      download("citation-library.json", JSON.stringify(out, null, 1), "application/json");
      refocus();
    } else if (act === "exportRis") {
      download("citation-library.ris", Object.keys(S.lib.items).map(function (id) { return toRIS(S.lib.items[id]); }).join("\r\n\r\n") + "\r\n", "application/x-research-info-systems");
      refocus();
    } else if (act === "addStyle") $("fileCsl").click();
    else if (act === "exportJournals") exportJournals();
    else if (act === "importJournals") $("fileJournals").click();
    else if (act === "refreshAbbr") {
      setStatus("Looking up journal abbreviations\u2026");
      Object.keys(triedThisSession).forEach(function (k) { delete triedThisSession[k]; });
      verifyJournals().then(function (found) {
        return fillAbbreviations(null, true).then(function () {
          if (found) toast(found + " journal abbreviation" + (found === 1 ? "" : "s") + " found in PubMed.");
          else if (!Object.keys(S.lookupFailed).length) toast("No more abbreviations found. Type any that are missing in the list.");
        });
      }).then(updateStatus).then(renderJournals).then(refocus);
    }
  }

  function resetConvertItem() {
    S.confirmConvert = false;
    var b = $("mConvert"); if (!b) return;
    b.textContent = "Convert to plain text\u2026";
    b.className = "danger";
  }

  // ---------------------------------------------------------------- tabs
  function switchTab(name) {
    // the part that scrolls: on the Library tab its list under the fixed band, on the others everything under the tabs
    function scroller(t) { return t === "library" ? $("libList") : $("scroll"); }
    if (S.tab) S.scrollPos[S.tab] = scroller(S.tab).scrollTop;
    $("scroll").classList.toggle("lib", name === "library");
    S.tab = name;
    Array.prototype.forEach.call(document.querySelectorAll("#tabs button"), function (b) {
      b.classList.toggle("active", b.getAttribute("data-tab") === name);
    });
    Array.prototype.forEach.call(document.querySelectorAll(".panel"), function (p) { p.classList.toggle("active", p.id === "tab-" + name); });
    if (name === "style") { openFormat(); renderJournals(); }
    else if (name === "review") renderAudit();
    else if (name === "text") renderCiteList();
    scroller(name).scrollTop = S.scrollPos[name] || 0;
  }

  // All citations in the text, in document order.
  function renderCiteList() {
    var box = $("citeList"); if (!box) return;
    if (!S.tags.length) { box.innerHTML = '<div class="muted">No citations in the text yet.</div>'; return; }
    box.innerHTML = S.tags.map(function (t) {
      var ids = (S.lib.citations[t] || []).slice().sort(function (a, b) { return (S.cited[a] || 1e9) - (S.cited[b] || 1e9); });
      var nums = ids.map(function (id) { return S.cited[id] || "?"; }).join(", ");
      var first = ids[0] && S.lib.items[ids[0]] ? F.preview(S.lib.items[ids[0]]).meta : "";
      var label = S.numeric ? "[" + nums + "]" : ids.length + (ids.length > 1 ? " refs" : " ref");
      return '<div class="cite-row" data-sel="' + esc(t) + '" title="Go to this citation"><span class="n">' + esc(label) + "</span>" +
        '<span class="t">' + esc(first) + (ids.length > 1 ? " + " + (ids.length - 1) + " more" : "") + "</span></div>";
    }).join("");
  }

  // Review: what to fix before submitting.
  function missingOf(it) {
    var m = [];
    if (!it.title) m.push("title");
    if (!(it.author || []).length && !(it.editor || []).length) m.push("authors");
    if (!((it.issued || {})["date-parts"] || [[]])[0][0]) m.push("year");
    if (JOURNAL_TYPES.test(it.type) && !it["container-title"]) m.push("journal");
    return m;
  }
  function renderAudit() {
    var box = $("audit"); if (!box) return;
    var ids = Object.keys(S.lib.items).filter(function (id) { return id !== S.newRef; });
    var uncited = ids.filter(function (id) { return !S.cited[id]; });
    var incomplete = ids.filter(function (id) { return missingOf(S.lib.items[id]).length; });
    var noAbbr = ids.filter(function (id) { var it = S.lib.items[id]; return JOURNAL_TYPES.test(it.type) && !it["container-title-short"]; });
    var lost = 0;
    Object.keys(S.lib.citations).forEach(function (t) { (S.lib.citations[t] || []).forEach(function (id) { if (!S.lib.items[id]) lost++; }); });
    function line(label, n, badge) {
      return '<div class="audit-line"><span>' + label + "</span>" + (badge || '<span class="badge' + (n ? "" : " ok") + '">' + n + "</span>") + "</div>";
    }
    function list(arr, why) {
      return arr.length ? '<div class="list-box audit-list">' + arr.map(function (id) {
        return '<div class="cite-row" data-edit="' + id + '" title="Edit"><span class="t">' + esc(shortRef(id)) +
          (why ? ' <span class="badge gold">' + esc(why(id)) + "</span>" : "") + "</span></div>";
      }).join("") + "</div>" : "";
    }
    box.innerHTML =
      line("References cited in the text", S.order.length, '<span class="badge">' + S.order.length + "</span>") +
      line("Bibliography", 0, S.hasBib ? '<span class="badge ok">in the document</span>' :
        (S.order.length ? '<span class="badge err">not inserted yet</span>' : '<span class="badge">none</span>')) +
      (lost ? line("Cited but deleted from the library", lost, '<span class="badge err">' + lost + "</span>") : "") +
      line("Missing details", incomplete.length) +
      list(incomplete, function (id) { return "no " + missingOf(S.lib.items[id]).join(", "); }) +
      line("Journal articles without an abbreviation", noAbbr.length) + list(noAbbr) +
      line("In the library but not cited", uncited.length, '<span class="badge">' + uncited.length + "</span>") + list(uncited) +
      '<p class="muted">Click a reference to edit it.</p>';
  }

  function importLibrary(file) {
    readFile(file).then(function (t) {
      try {
        var j = JSON.parse(t), items = j.items || {};
        if (j.kind === "journal-list") { toast("This is a journal abbreviations file: use Style \u2192 Journal abbreviations \u2192 Import.", 5000); return; }
        var arr = Object.keys(items).map(function (k) { var c = JSON.parse(JSON.stringify(items[k])); delete c.id; return c; });
        var res = addItems(arr);
        reportImport(res, "Library");
        render(); save(); refocus();
        // journal abbreviations: ask PubMed, as after adding citation files (never changes ones marked yours)
        verifyJournals().then(function () { return fillAbbreviations(res.ids, true); });
      } catch (e) { toast("That file is not a Citation Panel library (.json).", 5000); }
    });
  }

  // The x on a card's topic asks first, unless "Don't ask again" was ticked (remembered on this computer).
  var NOASK_TOPIC = "refsmith-topic-noask";
  function askRemoveTopic(topic, remove) {
    var noAsk = false;
    try { noAsk = window.localStorage.getItem(NOASK_TOPIC) === "1"; } catch (e) { }
    if (noAsk) { remove(); return; }
    var ov = document.createElement("div");
    ov.className = "overlay ask-ov";
    ov.innerHTML = '<div class="ask-box" role="dialog" aria-modal="true">' +
      '<div class="ask-q">Remove topic \u201C' + esc(topic) + '\u201D from this reference?</div>' +
      '<div class="ask-note">Other references keep it.</div>' +
      '<label><input type="checkbox" class="ask-no"> Don\u2019t ask again</label>' +
      '<div class="ask-btns"><button type="button" class="ask-cancel">Cancel</button><button type="button" class="ask-yes">Remove</button></div></div>';
    document.body.appendChild(ov);
    function close(yes) {
      document.removeEventListener("keydown", onKey, true);
      if (yes && ov.querySelector(".ask-no").checked) { try { window.localStorage.setItem(NOASK_TOPIC, "1"); } catch (e) { } }
      ov.parentNode.removeChild(ov);
      if (yes) remove();
      refocus();
    }
    function onKey(e) { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(false); } }
    document.addEventListener("keydown", onKey, true);
    ov.querySelector(".ask-yes").onclick = function () { close(true); };
    ov.querySelector(".ask-cancel").onclick = function () { close(false); };
    ov.onclick = function (e) { if (e.target === ov) close(false); };
    ov.querySelector(".ask-yes").focus();
  }

  function addStyle(file) {
    readFile(file).then(function (xml) {
      var title = (xml.match(/<title>([^<]+)<\/title>/) || [])[1];
      var id = ((xml.match(/<id>([^<]+)<\/id>/) || [])[1] || file.name).replace(/^.*\//, "").replace(/\.csl$/, "");
      if (!/<style[\s>]/.test(xml) || !title) { toast("That file is not a CSL citation style.", 5000); return; }
      try { new CSL.Engine({ retrieveLocale: function () { return S.locale; }, retrieveItem: function () { return {}; } }, xml, "en-US"); }
      catch (e) { toast("This style could not be loaded: " + e.message, 6000); return; }
      S.lib.customStyles = S.lib.customStyles || {};
      S.lib.customStyles[id] = { name: title.length > 28 ? title.slice(0, 26) + "\u2026" : title, xml: xml };
      S.lib.style = id;
      fillStyleMenu(); save(); updateDocument(true).then(refocus);
      toast("Added style: " + title);
    });
  }

  // ---------------------------------------------------------------- wiring
  function wire() {
    // "From files" looks pressed while the file window is open; afterwards no focus ring is left on it.
    // "Library" and "Citation files" look pressed while their file window is open; afterwards no focus ring is left.
    var importDone = function () { S.filePending = false; ["btnImport", "btnLib", "btnAdd"].forEach(function (id) { var b = $(id); b.classList.remove("on"); b.blur(); }); };
    // While a file window is open, "+ Add citations" looks pressed.
    $("btnImport").onclick = function () { S.filePending = true; closeAdd(); $("btnAdd").classList.add("on"); $("fileRefs").click(); };
    $("btnLib").onclick = function () { S.filePending = true; closeAdd(); $("btnAdd").classList.add("on"); $("fileLib").click(); };
    $("fileRefs").onchange = function (e) { importDone(); importFiles(e.target.files); e.target.value = ""; };
    ["fileRefs", "fileLib"].forEach(function (id) { $(id).addEventListener("cancel", importDone); });
    // older engines have no "cancel" event: the panel gets focus back when the file window closes
    window.addEventListener("focus", function () { setTimeout(function () { if (!$("fileRefs").files.length && !$("fileLib").files.length) importDone(); }, 300); });
    $("btnId").addEventListener("click", function () { this.blur(); });
    $("fileLib").onchange = function (e) { importDone(); if (e.target.files[0]) importLibrary(e.target.files[0]); e.target.value = ""; };
    $("fileCsl").onchange = function (e) { if (e.target.files[0]) addStyle(e.target.files[0]); e.target.value = ""; };
    $("jmSearch").oninput = renderJournals;
    $("jmList").addEventListener("change", function (e) {
      if (e.target.getAttribute("data-jm") !== "abbr") return;
      changeJournal(e.target.closest(".jm-row").getAttribute("data-k"), e.target.value.trim());
    });
    $("jmList").addEventListener("keydown", function (e) { if (e.key === "Enter" && e.target.getAttribute("data-jm") === "abbr") e.target.blur(); });
    $("jmList").addEventListener("click", function (e) {
      if (e.target.getAttribute("data-jm") !== "reset") return;
      var k = e.target.closest(".jm-row").getAttribute("data-k"), je = mem()[k];
      if (je && je.official) changeJournal(k, je.official);
    });
    $("fileJournals").onchange = function (e) { if (e.target.files[0]) importJournals(e.target.files[0]); e.target.value = ""; };
    // "+ Add citations" opens a short menu; choosing closes it.
    var closeAdd = function () { $("addMenu").hidden = true; };
    $("btnAdd").onclick = function (e) {
      e.stopPropagation(); this.blur();
      var open = !$("addMenu").hidden || !$("idRow").hidden || !$("typeMenu").hidden;
      $("idRow").hidden = true; $("typeMenu").hidden = true; $("sortMenu").hidden = true;
      $("addMenu").hidden = open;
    };
    // The sort menu: opened and closed like the Add menu; a choice sorts the list and is remembered.
    var showSort = function () {
      var name = "";
      Array.prototype.forEach.call(document.querySelectorAll("#sortMenu [data-sort]"), function (b) {
        var on = b.getAttribute("data-sort") === S.sort;
        b.querySelector("small").textContent = on ? "\u2713" : "";
        if (on) name = b.firstChild.textContent;
      });
      if (!name) { S.sort = "recent"; return showSort(); }
      $("sortLabel").textContent = name;
    };
    $("btnSort").onclick = function (e) {
      e.stopPropagation(); this.blur();
      var open = !$("sortMenu").hidden;
      closeAdd(); $("idRow").hidden = true; $("typeMenu").hidden = true;
      $("sortMenu").hidden = open;
    };
    $("sortMenu").onclick = function (e) {
      var t = e.target.closest("[data-sort]"); if (!t) return;
      S.sort = t.getAttribute("data-sort");
      try { window.localStorage.setItem("refsmith-sort", S.sort); } catch (err) { }
      $("sortMenu").hidden = true; showSort(); render();
    };
    $("btnId").onclick = function () { closeAdd(); $("idRow").hidden = false; $("typeMenu").hidden = true; $("idInput").focus(); };
    $("btnNew").onclick = function (e) { e.stopPropagation(); closeAdd(); $("typeMenu").hidden = false; $("idRow").hidden = true; this.blur(); };
    $("typeMenu").onclick = function (e) {
      var t = e.target.closest("[data-new]"); if (!t) return;
      $("typeMenu").hidden = true; openNew(t.getAttribute("data-new"));
    };
    document.addEventListener("click", function (e) {
      if (!e.target.closest("#addMenu, #btnAdd, #typeMenu, #btnNew")) { closeAdd(); $("typeMenu").hidden = true; }
      if (!e.target.closest("#sortMenu, #btnSort")) $("sortMenu").hidden = true;
    });
    // Show "switched on" on buttons whose box or menu is open, however it was opened or closed.
    [["btnAdd", "addMenu"], ["btnSort", "sortMenu"]].forEach(function (pair) {
      var b = $(pair[0]), box = $(pair[1]);
      if (!b || !box || !window.MutationObserver) return;
      var sync = function () { b.classList.toggle("on", !box.hidden || (pair[0] === "btnAdd" && !!S.filePending)); };
      new MutationObserver(sync).observe(box, { attributes: true, attributeFilter: ["hidden"] }); sync();
    });
    $("btnIdAdd").onclick = addByIds;
    $("idInput").onkeydown = function (e) { if (e.key === "Enter") addByIds(); };
    $("search").oninput = function (e) { S.query = e.target.value.trim(); render(); };
    $("style").onchange = function (e) { S.lib.style = e.target.value; updateSub(); checkNumeric(); save(); updateDocument(true).then(refocus); };
    $("btnInsert").onclick = function () { insertCitation(); };
    $("btnBib").onclick = insertBibliography;
    $("btnUpdate").onclick = function () { updateDocument(false).then(W.focusDocument); };
    $("tabs").onclick = function (e) { var t = e.target.closest("[data-tab]"); if (t) { switchTab(t.getAttribute("data-tab")); t.blur(); } };
    $("scroll").addEventListener("click", function (e) {
      var c = e.target.closest("[data-cmd]");
      if (c) { menuAction(c.getAttribute("data-cmd")); return; }
      var sel = e.target.closest("[data-sel]");
      if (sel) { W.selectCitation(sel.getAttribute("data-sel")).then(W.focusDocument); return; }
      var ed = e.target.closest("[data-edit]");
      if (ed) openEditor(ed.getAttribute("data-edit"));
    });
    document.addEventListener("click", function (e) {
      if (e.target !== $("mConvert")) resetConvertItem();
      if (S.more && !e.target.closest(".card-menu") && !e.target.closest('[data-act="more"]')) { S.more = null; render(); }
    });
    showProxy();
    $("proxySave").onclick = function () { saveProxy($("proxyPrefix").value); };
    $("proxyNcsu").onclick = function () { $("proxyPrefix").value = NCSU_PROXY; saveProxy(NCSU_PROXY); };
    $("proxyTest").onclick = function () {
      var v = $("proxyPrefix").value.trim();
      if (!v) { toast("Enter a prefix first."); return; }
      openUrl(v + "https://dx.doi.org/" + encodeURIComponent("10.1038/s41586-020-2649-2"));   // a well-known article, to check the login works
    };
    $("proxyPrefix").onkeydown = function (e) { if (e.key === "Enter") saveProxy($("proxyPrefix").value); };
    showSort();
    $("fSave").onclick = applyFormat;
    $("fCancel").onclick = function () { openFormat(); };
    $("fCiteColor").oninput = function () { $("fCiteAuto").checked = false; };
    $("fBibColor").oninput = function () { $("fBibAuto").checked = false; };
    $("ctx").onclick = function (e) {
      var b = e.target.closest("[data-ctx]"); if (!b) return;
      ctxAction(b.getAttribute("data-ctx"), b.getAttribute("data-id"));
    };

    // Reference cards: Cite, Edit, or click anywhere else to tick it.
    $("list").onclick = function (e) {
      var refEl = e.target.closest(".ref-item"); if (!refEl) return;
      var id = refEl.getAttribute("data-id"), it = S.lib.items[id];
      var link = e.target.closest("a.ext");
      if (link) { e.preventDefault(); openUrl(link.getAttribute("data-url")); return; }
      var actEl = e.target.closest("[data-act]"), act = actEl ? actEl.getAttribute("data-act") : null;
      if (act === "cite") { e.target.blur(); insertCitation([id]); return; }
      if (act === "edit") { e.target.blur(); S.more = null; openEditor(id); return; }
      if (act === "goto") { goToCited(id); return; }
      if (act === "topicDel") {
        var topic = String(actEl.getAttribute("data-topic")), gone = topic.toLowerCase();
        askRemoveTopic(topic, function () {
          it.cpFolders = (it.cpFolders || []).filter(function (x) { return String(x).toLowerCase() !== gone; });
          if (!it.cpFolders.length) delete it.cpFolders;
          render(); save();
        });
        return;
      }
      if (act === "topicAdd") { e.target.blur(); S.more = null; openEditor(id); var ti = $("sheet").querySelector(".topic-in"); if (ti) ti.focus(); return; }
      if (act === "folder") {
        var f = actEl.getAttribute("data-folder");
        S.query = S.query.toLowerCase() === f.toLowerCase() ? "" : f;
        $("search").value = S.query; render(); return;
      }
      if (act === "more") { S.more = S.more === id ? null : id; render(); return; }
      if (act === "copy") { S.more = null; render(); copyReference(id); return; }
      if (act === "note") { S.more = null; S.noteEdit = id; render(); var ta = $("list").querySelector("textarea[data-note]"); if (ta) { ta.focus(); ta.selectionStart = ta.value.length; } return; }
      if (act === "refresh") { S.more = null; render(); refreshDetails(id); return; }
      if (act === "scholar") { S.more = null; render(); openUrl(scholarUrl(it)); return; }
      if (act === "google") { S.more = null; render(); openUrl(googleUrl(it)); return; }
      if (act === "free") { S.more = null; render(); openUrl(freeTextUrl(it)); return; }
      if (act === "publisher") { S.more = null; render(); openUrl("https://doi.org/" + it.DOI); return; }
      if (act === "noteSave" || act === "noteDelete") {
        var box = refEl.querySelector("textarea[data-note]"), v = act === "noteSave" && box ? box.value.trim() : "";
        if (v) it.cpNote = v; else delete it.cpNote;
        S.noteEdit = null; save(); render();
        toast(v ? "Note saved." : "Note removed."); return;
      }
      if (act === "noteCancel") { S.noteEdit = null; render(); return; }
      if (e.target.closest(".note-edit, .card-menu")) return;
      if (S.more) { S.more = null; }
      S.selected[id] = !S.selected[id]; render();
    };
    $("list").ondblclick = function (e) {
      var r = e.target.closest(".ref-item"); if (!r || e.target.closest("button, a, .note-edit, .card-menu, .badge")) return;
      insertCitation([r.getAttribute("data-id")]);
    };

    // The edit window
    var ov = $("ov"), sheetId = function () { return $("sheet").getAttribute("data-id"); };
    ov.onclick = function (e) {
      var act = e.target.getAttribute && e.target.getAttribute("data-act"), sh = $("sheet"), id = sheetId();
      if (act === "topicDelEdit") { var gb = e.target.getAttribute("data-topic").toLowerCase(); setTopics(sh, topicsOf(sh).filter(function (x) { return x.trim().toLowerCase() !== gb; })); return; }
      if (act === "cancelEdit") { closeEditor(); refocus(); }
      else if (act === "saveEdit") saveEdit(id, sh);
      else if (act === "delete") deleteRef(id);
      else if (act === "accessedToday") {
        var dd = new Date(), inp = sh.querySelector('[data-f="accessed"]');
        if (inp) inp.value = dd.getFullYear() + "-" + ("0" + (dd.getMonth() + 1)).slice(-2) + "-" + ("0" + dd.getDate()).slice(-2);
      }
      else if (act === "useOfficial") {
        var je = mem()[jkey(sh.querySelector('[data-f="container-title"]').value.trim())];
        if (je && je.official) { sh.querySelector('[data-f="container-title-short"]').value = je.official; updateAbbrHint(sh, id); }
      }
    };
    ov.addEventListener("input", function (e) {
      var f = e.target.getAttribute && e.target.getAttribute("data-f");
      if (f === "container-title-short" || f === "container-title") updateAbbrHint($("sheet"), sheetId());
    });
    ov.addEventListener("change", function (e) {
      if (e.target.name === "abbrScope") e.target.closest(".abbr-hint").setAttribute("data-touched", "1");
      if (e.target.getAttribute("data-f") === "type") {     // other fields for this type; keep what was typed
        var id = sheetId(), d = {};
        Array.prototype.forEach.call($("sheet").querySelectorAll("[data-f]"), function (el) { d[el.getAttribute("data-f")] = el.value; });
        S.editDraft = S.editDraft || {}; S.editDraft[id] = d;
        showSheet(id, false);
        $("sheet").querySelector('[data-f="type"]').focus();
      }
    });
    ov.addEventListener("keydown", function (e) {
      if (e.key === "Enter" && !e.ctrlKey && !e.metaKey && e.target.classList && e.target.classList.contains("topic-in")) { e.preventDefault(); addTypedTopic($("sheet")); return; }
      if (e.key === "Escape") { e.preventDefault(); closeEditor(); refocus(); }
      else if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) { e.preventDefault(); saveEdit(sheetId(), $("sheet")); }
    });

    var depth = 0;
    document.addEventListener("dragenter", function (e) { e.preventDefault(); depth++; document.body.classList.add("dragging"); });
    document.addEventListener("dragleave", function () { if (--depth <= 0) { depth = 0; document.body.classList.remove("dragging"); } });
    document.addEventListener("dragover", function (e) { e.preventDefault(); });
    document.addEventListener("drop", function (e) {
      e.preventDefault(); depth = 0; document.body.classList.remove("dragging");
      if (e.dataTransfer && e.dataTransfer.files.length) importFiles(e.dataTransfer.files);
    });
  }

  function start(inWordHost) {
    S.inWord = inWordHost;
    $("about").innerHTML = "<b>RefSmith " + esc(VERSION) + "</b><br>Citation formatting: citeproc-js with CSL styles (citationstyles.org). " +
      "The library is stored inside this Word document.";
    wire();
    var load = S.inWord ? W.loadLibrary() : Promise.resolve(null);
    load.then(function (lib) {
      if (lib && lib.items) {
        S.lib = lib;
        if (!S.lib.citations) S.lib.citations = {};
        if (!S.lib.customStyles) S.lib.customStyles = {};
        if (!S.lib.nextId) S.lib.nextId = Object.keys(lib.items).length + 1;
        // older libraries: capitalize full journal names stored before v0.4.4
        var fixed = 0;
        Object.keys(S.lib.items).forEach(function (id) {
          var it = S.lib.items[id], t = it["container-title"];
          if (t && /^article-(journal|magazine|newspaper)$/.test(it.type)) {
            var nt = P.journalTitleCase(t);
            if (nt !== t) { it["container-title"] = nt; fixed++; }
          }
        });
        S.memDirty = false;
        if (learnAll().length || S.memDirty) fixed++;
        if (fixed) save();
        setTimeout(verifyJournals, 800);
      }
      fillStyleMenu();
      render(); updateStatus();
      loadLocale();
      if (S.inWord) {
        try {
          Office.context.document.addHandlerAsync(Office.EventType.DocumentSelectionChanged, onSelectionChanged);
        } catch (e) {}
        return W.scanCitations(S.lib).then(function (info) { applyScan(info); render(); onSelectionChanged(); checkOpenAccess(); });
      }
    }).catch(function (e) { setStatus("Could not read this document's library: " + e.message, true); });
  }

  // The layout lives in panel.html (versioned), not in index.html (which Word may cache).
  // Whatever index.html Word has, the layout is replaced with this version's panel.html.
  function loadLayout() {
    return fetch("panel.html?v=" + encodeURIComponent(VERSION)).then(function (r) {
      if (!r.ok) throw new Error("panel.html " + r.status);
      return r.text();
    }).then(function (html) {
      Array.prototype.slice.call(document.body.childNodes).forEach(function (n) {
        if (n.nodeName !== "SCRIPT") document.body.removeChild(n);
      });
      var holder = document.createElement("div");
      holder.innerHTML = html;
      var first = document.body.firstChild;
      while (holder.firstChild) document.body.insertBefore(holder.firstChild, first);
    });
  }

  function boot(inWordHost) {
    loadLayout().then(function () { start(inWordHost); }, function (e) {
      document.body.insertAdjacentHTML("afterbegin", '<div style="color:#a4262c;padding:12px">Could not load the panel (' +
        esc(e.message) + "). Check the internet connection and reopen the panel.</div>");
    });
  }

  if (typeof Office !== "undefined" && Office.onReady) {
    Office.onReady(function (info) { boot(info.host === Office.HostType.Word); });
  } else if (document.readyState !== "loading") {
    boot(false);
  } else {
    document.addEventListener("DOMContentLoaded", function () { boot(false); });
  }
})();
