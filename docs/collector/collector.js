/* RefSmith Collector (web version, Chrome or Edge on Windows and Mac).
 * Watches the downloads folder for citation files, asks which library to add each to (or adds it
 * straight away), adds it with the panel's own reader and duplicate check (parsers.js +
 * refsmith-core.js), then moves the file into a "Citation records" folder inside the downloads folder.
 * The folder and library files are reached through the browser's File System Access; the browser
 * remembers them (IndexedDB) and asks for permission again when it needs to.
 */
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var EXT = /\.(nbib|ris|bib|enw|xml|txt|medline|ciw)$/i;      // files worth reading
  var SURE = /\.(nbib|ris|bib|enw|medline|ciw)$/i;              // say so when one of these can't be read
  var PARTIAL = /\.(crdownload|part|download|tmp)$/i;          // still downloading
  var RECORDS = "Citation records";
  var LIB_TYPES = [{ description: "RefSmith library", accept: { "application/json": [".json"] } }];
  var CITE_TYPES = [{ description: "Citation files", accept: { "text/plain": [".nbib", ".ris", ".bib", ".enw", ".xml", ".txt", ".medline", ".ciw"] } }];

  var S = {
    folder: null, libs: [], mode: "ask", notify: false,
    watching: false, paused: false, baseline: false,
    seen: new Map(), pending: new Map(), queue: [], busy: false, current: null,
    log: [], tab: "collect", selected: new Set(), libText: null
  };

  // ------------------------------------------------------------------ storage (remembers handles)
  var dbp = null;
  function db() {
    return dbp || (dbp = new Promise(function (res, rej) {
      var r = indexedDB.open("refsmith-collector", 1);
      r.onupgradeneeded = function () { r.result.createObjectStore("kv"); };
      r.onsuccess = function () { res(r.result); };
      r.onerror = function () { rej(r.error); };
    }));
  }
  function kvGet(k) {
    return db().then(function (d) {
      return new Promise(function (res) {
        var q = d.transaction("kv").objectStore("kv").get(k);
        q.onsuccess = function () { res(q.result); }; q.onerror = function () { res(undefined); };
      });
    }).catch(function () { return undefined; });
  }
  function kvPut(k, v) {
    return db().then(function (d) {
      return new Promise(function (res) {
        var t = d.transaction("kv", "readwrite"); t.objectStore("kv").put(v, k);
        t.oncomplete = function () { res(); }; t.onerror = function () { res(); };
      });
    }).catch(function () {});
  }

  // ------------------------------------------------------------------ small helpers
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }
  function libName(h) { return h.name.replace(/\.json$/i, ""); }
  function plural(n, w) { return n + " " + w + (n === 1 ? "" : "s"); }

  var toastTimer = null;
  function toast(msg, ms) {
    var t = $("toast"); t.textContent = msg; t.classList.add("show");
    clearTimeout(toastTimer); toastTimer = setTimeout(function () { t.classList.remove("show"); }, ms || 4000);
  }

  function setStatus(msg, warn) {
    $("status").textContent = msg;
    $("statusBar").classList.toggle("warn", !!warn);
  }
  function updateStatus() {
    if (!S.folder) return setStatus("Not set up yet.");
    if (!S.watching) return setStatus("Not watching. Click Start watching.");
    if (S.paused) return setStatus("Paused. Files downloaded now are left alone.", true);
    setStatus("Watching " + S.folder.name + " \u00B7 " +
      (S.mode === "auto" && S.libs[0] ? "adds to " + S.libs[0].name : "asks before adding"));
  }

  async function perm(h, ask) {
    var o = { mode: "readwrite" };
    try {
      if ((await h.queryPermission(o)) === "granted") return true;
      if (!ask) return false;
      return (await h.requestPermission(o)) === "granted";
    } catch (e) { return false; }
  }

  async function writeText(h, text) {
    if (!(await perm(h, true))) throw new Error("the browser did not allow changing " + h.name);
    var w = await h.createWritable();
    await w.write(text);
    await w.close();
  }

  // ------------------------------------------------------------------ activity log
  var logSave = null;
  function log(kind, msg) {
    S.log.unshift({ t: new Date().toISOString(), k: kind, m: msg });
    if (S.log.length > 300) S.log.length = 300;
    clearTimeout(logSave); logSave = setTimeout(function () { kvPut("log", S.log); }, 300);
    renderLog();
  }
  function renderLog() {
    var box = $("log");
    if (!S.log.length) { box.innerHTML = '<div class="empty">Nothing yet.</div>'; return; }
    box.innerHTML = S.log.map(function (e) {
      var d = new Date(e.t), today = d.toDateString() === new Date().toDateString();
      var t = today ? d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) : d.toLocaleDateString([], { month: "short", day: "numeric" });
      return '<div class="log-line ' + esc(e.k) + '" title="' + esc(d.toLocaleString()) + '"><span class="t">' + esc(t) + '</span><span class="m">' + esc(e.m) + "</span></div>";
    }).join("");
  }

  // ------------------------------------------------------------------ libraries
  async function rememberLib(h, quiet) {
    for (var i = 0; i < S.libs.length; i++) {
      var same = false;
      try { same = await S.libs[i].handle.isSameEntry(h); } catch (e) {}
      if (same) { S.libs.splice(i, 1); break; }
    }
    S.libs.unshift({ name: libName(h), handle: h });
    if (S.libs.length > 8) S.libs.length = 8;
    await kvPut("libs", S.libs);
    S.libText = null; S.selected.clear();
    renderLibs(); refreshLibInfo(); updateStatus();
    if (S.tab === "library") renderLibrary();
    if (!quiet) log("info", "Library: " + libName(h));
  }

  async function openLib() {
    var hs;
    try { hs = await window.showOpenFilePicker({ id: "library", types: LIB_TYPES }); } catch (e) { return false; }
    var h = hs[0], text = "";
    try { text = await (await h.getFile()).text(); } catch (e) {}
    if (rsCount(text) < 0) { toast(h.name + " is not a citation library."); return false; }
    await rememberLib(h);
    return true;
  }

  async function newLib() {
    var h;
    try { h = await window.showSaveFilePicker({ id: "library", suggestedName: "My library.json", types: LIB_TYPES }); } catch (e) { return false; }
    var text = "";
    try { text = await (await h.getFile()).text(); } catch (e) {}
    if (rsCount(text) >= 0 && rsCount(text) > 0) toast("That library already exists, so it was opened, not emptied.");
    else await writeText(h, rsNewLibrary(libName(h)));
    await rememberLib(h, true);
    log("info", "New library: " + libName(h));
    return true;
  }

  function libOptions(sel) {
    sel.innerHTML = S.libs.map(function (l, i) { return '<option value="' + i + '">' + esc(l.name) + "</option>"; }).join("") +
      '<option value="open">Open another library\u2026</option><option value="new">New library\u2026</option>';
    sel.value = S.libs.length ? "0" : "open";
  }
  function renderLibs() { libOptions($("libSelect")); if (S.current) libOptions($("incLib")); }

  async function readLib() {
    if (S.libText != null) return S.libText;
    var l = S.libs[0];
    if (!l) throw new Error("no library chosen");
    S.libText = await (await l.handle.getFile()).text();
    return S.libText;
  }

  async function refreshLibInfo() {
    var box = $("libInfo");
    box.classList.remove("err");
    if (!S.libs[0]) { box.textContent = "No library chosen yet."; return; }
    if (!(await perm(S.libs[0].handle, false)) && (await S.libs[0].handle.queryPermission({ mode: "read" })) !== "granted") {
      box.textContent = "Click Start watching to open it."; return;
    }
    try {
      S.libText = null;
      var n = rsCount(await readLib());
      if (n < 0) throw new Error("not a library");
      box.textContent = plural(n, "reference") + " \u00B7 " + S.libs[0].handle.name;
      $("libCount").textContent = plural(n, "reference");
    } catch (e) {
      box.classList.add("err");
      box.textContent = "Can't open " + S.libs[0].handle.name + ". It may have been moved or renamed: open it again.";
    }
  }

  // a library chosen from a list: an existing one, or open/new
  async function chooseFrom(sel) {
    var v = sel.value;
    if (v === "open" || v === "new") {
      var ok = v === "open" ? await openLib() : await newLib();
      if (!ok) sel.value = S.libs.length ? "0" : "open";
      return ok;
    }
    var i = +v;
    if (i > 0 && S.libs[i]) await rememberLib(S.libs[i].handle);
    return true;
  }

  // ------------------------------------------------------------------ watching
  var timer = null, observer = null, scanning = false;

  async function startWatching() {
    $("setup").hidden = true; $("resume").hidden = true; $("main").hidden = false; $("btnPause").hidden = false;
    S.seen = new Map(); S.pending = new Map();
    S.baseline = true;
    try { await scan(); } catch (e) { return lostFolder(e); }
    S.baseline = false; S.watching = true; S.paused = false;
    $("btnPause").textContent = "Pause";
    clearInterval(timer); timer = setInterval(tick, 2000);
    if ("FileSystemObserver" in window) {   // newer browsers tell us at once, even in the background
      try {
        if (observer) observer.disconnect();
        observer = new window.FileSystemObserver(function () { tick(); });
        await observer.observe(S.folder);
      } catch (e) { observer = null; }
    }
    $("folderName").textContent = S.folder.name;
    renderLibs(); refreshLibInfo(); updateStatus();
    log("info", "Watching " + S.folder.name + " (files already there are left alone)");
  }

  function lostFolder(e) {
    S.watching = false;
    clearInterval(timer); if (observer) { try { observer.disconnect(); } catch (x) {} }
    $("resumeFolder").textContent = S.folder ? S.folder.name : "";
    $("resume").hidden = false;
    log("err", "Lost access to " + (S.folder ? S.folder.name : "the folder") + (e && e.message ? " (" + e.message + ")" : ""));
    updateStatus();
  }

  async function tick() {
    if (!S.watching || S.paused || scanning || !S.folder) return;
    scanning = true;
    try { await scan(); }
    catch (e) { lostFolder(e); }
    finally { scanning = false; }
  }

  async function scan() {
    var now = new Map();
    for await (const entry of S.folder.entries()) {
      var name = entry[0], h = entry[1];
      if (h.kind !== "file" || !EXT.test(name) || PARTIAL.test(name)) continue;
      var f;
      try { f = await h.getFile(); } catch (e) { continue; }
      var sig = f.size + ":" + f.lastModified;
      now.set(name, sig);
      if (S.baseline) { S.seen.set(name, sig); continue; }
      if (S.seen.get(name) === sig) continue;
      if (S.pending.get(name) !== sig) { S.pending.set(name, sig); continue; }   // wait one more check: still being written?
      S.pending.delete(name); S.seen.set(name, sig);
      if (f.size > 0) enqueue({ name: name, handle: h, file: f, fromFolder: true });
    }
    // a file that is gone is forgotten, so the same name downloaded again counts as new
    Array.from(S.seen.keys()).forEach(function (k) { if (!now.has(k)) S.seen.delete(k); });
    Array.from(S.pending.keys()).forEach(function (k) { if (!now.has(k)) S.pending.delete(k); });
  }

  // ------------------------------------------------------------------ handling a file
  function enqueue(job) { S.queue.push(job); showQueue(); pump(); }

  async function pump() {
    if (S.busy || !S.queue.length) return;
    S.busy = true;
    var job = S.queue.shift();
    try { await handleFile(job); }
    catch (e) { log("err", job.name + ": " + (e && e.message ? e.message : e)); toast("Could not add " + job.name + ". See Activity.", 6000); }
    S.busy = false;
    showQueue();
    pump();
  }

  async function handleFile(job) {
    var text = await job.file.text();
    var p = JSON.parse(rsParse(text));
    if (!p.count) {
      if (SURE.test(job.name) || job.manual) log("warn", "Not a citation file I can read: " + job.name);
      return;
    }
    job.text = text; job.count = p.count; job.labels = p.labels;
    if (S.mode === "auto" && S.libs[0] && await perm(S.libs[0].handle, false)) return addTo(job, S.libs[0]);
    var lib = await ask(job);
    if (lib) await addTo(job, lib);
    else log("info", "Not added: " + job.name + " (left in " + (job.fromFolder ? S.folder.name : "place") + ")");
  }

  var answer = null;
  function ask(job) {
    S.current = job;
    $("incFile").textContent = job.name;
    $("incRefs").innerHTML = job.labels.slice(0, 8).map(function (l) { return "<li>" + esc(l) + "</li>"; }).join("") +
      (job.labels.length > 8 ? "<li>\u2026 and " + (job.labels.length - 8) + " more</li>" : "");
    libOptions($("incLib"));
    $("incAdd").textContent = job.count > 1 ? "Add " + job.count + " references" : "Add";
    $("incAdd").disabled = false; $("incSkip").disabled = false;
    $("incoming").hidden = false;
    switchTab("collect");
    showQueue();
    arrivalNotice(job);
    return new Promise(function (res) { answer = res; });
  }
  function finishAsk(lib) {
    $("incoming").hidden = true;
    S.current = null;
    var a = answer; answer = null;
    showQueue();
    if (a) a(lib);
  }

  function showQueue() {
    var waiting = S.queue.length + (S.current ? 1 : 0);
    var b = $("incQueue");
    b.hidden = S.queue.length === 0;
    b.textContent = S.queue.length + " more waiting";
    document.title = (waiting ? "(" + waiting + ") " : "") + "RefSmith Collector";
  }

  function arrivalNotice(job) {
    if (!S.notify || !document.hidden || !window.Notification || Notification.permission !== "granted") return;
    try {
      var n = new Notification("RefSmith: new citation file", {
        body: job.labels[0] || job.name, icon: "../assets/refsmith-cropped-192.png", tag: "refsmith"
      });
      n.onclick = function () { window.focus(); n.close(); };
    } catch (e) {}
  }

  async function addTo(job, lib) {
    if (!(await perm(lib.handle, true))) throw new Error("the browser did not allow changing " + lib.handle.name);
    var libText = await (await lib.handle.getFile()).text();
    if (rsCount(libText) < 0) throw new Error(lib.handle.name + " is not a citation library");
    rsParse(job.text);
    var r = JSON.parse(rsAddParsed(libText));
    await writeText(lib.handle, rsLastLibrary());
    var msg = r.added
      ? job.name + ": " + r.added + " added" + (r.already ? ", " + r.already + " already there" : "") + " \u2192 " + lib.name + " (" + r.total + " in library)"
      : job.name + ": already in " + lib.name + " (not added again)";
    log("ok", msg); toast(msg);
    if (job.fromFolder) await fileAway(job);
    if (lib !== S.libs[0]) await rememberLib(lib.handle, true);
    else { S.libText = null; refreshLibInfo(); if (S.tab === "library") renderLibrary(); }
  }

  // moves the downloaded file into "Citation records", so the downloads folder stays clean
  async function fileAway(job) {
    try {
      var dir = await S.folder.getDirectoryHandle(RECORDS, { create: true });
      var name = await freeName(dir, job.name);
      var moved = false;
      if (typeof job.handle.move === "function") {
        try { await job.handle.move(dir, name); moved = true; } catch (e) {}
      }
      if (!moved) {
        var w = await (await dir.getFileHandle(name, { create: true })).createWritable();
        await w.write(job.file); await w.close();
        await S.folder.removeEntry(job.name);
      }
      S.seen.delete(job.name);
    } catch (e) {
      log("warn", "Added, but could not move " + job.name + " into " + RECORDS + " (" + (e.message || e) + ")");
    }
  }
  async function freeName(dir, name) {
    var m = name.match(/^(.*?)(\.[^.]*)?$/), base = m[1], ext = m[2] || "";
    for (var i = 1; i < 500; i++) {
      var n = i === 1 ? name : base + " (" + i + ")" + ext;
      try { await dir.getFileHandle(n); } catch (e) { return n; }   // not there: free
    }
    return base + " " + Date.now() + ext;
  }

  async function addFiles() {
    var hs;
    try { hs = await window.showOpenFilePicker({ id: "citefiles", multiple: true, types: CITE_TYPES }); } catch (e) { return; }
    for (var i = 0; i < hs.length; i++) {
      try { enqueue({ name: hs[i].name, handle: hs[i], file: await hs[i].getFile(), manual: true, fromFolder: false }); }
      catch (e) { log("err", hs[i].name + ": " + e.message); }
    }
  }

  // ------------------------------------------------------------------ library tab
  function meta(it) {
    var a = (it.author || [])[0] || (it.editor || [])[0] || {};
    var who = a.family || a.literal || "";
    if (who && (it.author || []).length > 2) who += " et al.";
    else if (who && (it.author || []).length === 2) who += " & " + ((it.author[1].family || it.author[1].literal) || "");
    var y = ((it.issued || {})["date-parts"] || [[""]])[0][0] || "n.d.";
    var j = it["container-title-short"] || it["container-title"] || it.publisher || "";
    return [who, j, y].filter(Boolean).join(" \u00B7 ");
  }

  async function renderLibrary() {
    var list = $("list");
    $("libTitle").textContent = S.libs[0] ? S.libs[0].name : "Library";
    if (!S.libs[0]) { list.innerHTML = '<div class="empty">No library chosen yet.</div>'; return; }
    var lib;
    try { lib = JSON.parse(await readLib()); }
    catch (e) { list.innerHTML = '<div class="empty">Can\u2019t open this library. Click Start watching, or open it again.</div>'; return; }
    var q = $("search").value.trim().toLowerCase();
    var ids = Object.keys(lib.items || {});
    $("libCount").textContent = plural(ids.length, "reference");
    ids.sort(function (a, b) { return String(lib.items[b]._collected || "").localeCompare(String(lib.items[a]._collected || "")) || a.localeCompare(b); });
    var shown = ids.filter(function (id) {
      if (!q) return true;
      var it = lib.items[id];
      return (String(it.title || "") + " " + meta(it) + " " + (it["container-title"] || "") + " " + (it.DOI || "") + " " + (it.PMID || "")).toLowerCase().indexOf(q) >= 0;
    });
    Array.from(S.selected).forEach(function (id) { if (!lib.items[id]) S.selected.delete(id); });
    list.innerHTML = shown.length ? shown.map(function (id) {
      var it = lib.items[id];
      return '<label class="ref-item' + (S.selected.has(id) ? " selected" : "") + '" data-id="' + esc(id) + '">' +
        '<input type="checkbox"' + (S.selected.has(id) ? " checked" : "") + '>' +
        '<div><div class="ref-title">' + esc(it.title || "(no title)") + '</div><div class="ref-meta">' + esc(meta(it)) + "</div></div></label>";
    }).join("") : '<div class="empty">' + (q ? "Nothing matches." : "This library is empty. Download a citation file and it will appear here.") + "</div>";
    updateDeleteButton();
  }

  var confirmDel = null;
  function updateDeleteButton() {
    var b = $("btnDelete"), n = S.selected.size;
    b.hidden = S.tab !== "library" || n === 0;
    b.classList.remove("confirm"); clearTimeout(confirmDel); confirmDel = null;
    b.textContent = "Delete " + plural(n, "reference");
  }
  async function deleteSelected() {
    var b = $("btnDelete"), n = S.selected.size;
    if (!n) return;
    if (!confirmDel) {
      b.classList.add("confirm"); b.textContent = "Click again to delete " + plural(n, "reference");
      confirmDel = setTimeout(updateDeleteButton, 4000);
      return;
    }
    clearTimeout(confirmDel); confirmDel = null;
    try {
      var h = S.libs[0].handle;
      S.libText = null;
      var lib = JSON.parse(await readLib());
      S.selected.forEach(function (id) { delete lib.items[id]; });
      lib.exported = new Date().toISOString();
      await writeText(h, JSON.stringify(lib, null, 1));
      log("info", "Deleted " + plural(n, "reference") + " from " + S.libs[0].name);
      toast("Deleted " + plural(n, "reference") + ".");
      S.selected.clear(); S.libText = null;
      renderLibrary(); refreshLibInfo();
    } catch (e) { log("err", "Could not delete: " + e.message); toast("Could not delete. See Activity."); }
  }

  // ------------------------------------------------------------------ set-up screens
  function showSetup() {
    $("setup").hidden = false; $("main").hidden = true; $("resume").hidden = true; $("btnPause").hidden = true;
    $("step1").classList.toggle("done", !!S.folder);
    $("step2").classList.toggle("done", !!S.libs.length);
    setStatus("Not set up yet.");
    if (S.folder && S.libs.length) startWatching();
  }
  function showResume() {
    $("resumeFolder").textContent = S.folder.name;
    $("folderName").textContent = S.folder.name;
    $("resume").hidden = false; $("main").hidden = false; $("setup").hidden = true;
    renderLibs(); refreshLibInfo(); updateStatus();
  }

  async function pickFolder() {
    var h;
    try { h = await window.showDirectoryPicker({ id: "downloads", mode: "readwrite", startIn: "downloads" }); } catch (e) { return false; }
    S.folder = h;
    await kvPut("folder", h);
    $("folderName").textContent = h.name;
    return true;
  }

  function switchTab(t) {
    S.tab = t;
    Array.from($("tabs").children).forEach(function (b) { b.classList.toggle("active", b.getAttribute("data-tab") === t); });
    ["collect", "library", "activity"].forEach(function (x) { $("tab-" + x).classList.toggle("active", x === t); });
    if (t === "library") { S.libText = null; renderLibrary(); }
    updateDeleteButton();
  }

  // ------------------------------------------------------------------ wiring
  function wire() {
    $("tabs").addEventListener("click", function (e) { var t = e.target.getAttribute("data-tab"); if (t) switchTab(t); });

    $("btnPickFolder").onclick = async function () { if (await pickFolder()) showSetup(); };
    $("btnOpenLib2").onclick = async function () { if (await openLib()) showSetup(); };
    $("btnNewLib2").onclick = async function () { if (await newLib()) showSetup(); };

    $("btnResume").onclick = async function () {
      if (!(await perm(S.folder, true))) { toast("The browser needs permission to watch " + S.folder.name + ". Click again and allow it."); return; }
      if (S.libs[0]) await perm(S.libs[0].handle, true);
      if (S.notify && window.Notification && Notification.permission === "default") { try { await Notification.requestPermission(); } catch (e) {} }
      startWatching();
    };
    $("btnChangeFolder").onclick = async function () { if (await pickFolder()) startWatching(); };
    $("btnOpenLib").onclick = openLib;
    $("btnNewLib").onclick = newLib;
    $("libSelect").onchange = function () { chooseFrom($("libSelect")); };
    $("incLib").onchange = function () { chooseFrom($("incLib")).then(function () { libOptions($("incLib")); }); };

    $("incAdd").onclick = async function () {
      var lib = S.libs[+$("incLib").value];
      if (!lib) { toast("Choose a library first."); return; }
      if (!(await perm(lib.handle, true))) { toast("The browser needs permission to change " + lib.handle.name + "."); return; }
      $("incAdd").disabled = true; $("incSkip").disabled = true;
      finishAsk(lib);
    };
    $("incSkip").onclick = function () { finishAsk(null); };

    Array.from(document.querySelectorAll('input[name="mode"]')).forEach(function (r) {
      r.checked = r.value === S.mode;
      r.onchange = function () { if (r.checked) { S.mode = r.value; kvPut("mode", S.mode); updateStatus(); } };
    });
    $("optNotify").checked = S.notify;
    $("optNotify").onchange = async function () {
      var on = $("optNotify").checked;
      if (on && window.Notification && Notification.permission !== "granted") {
        var p = "denied";
        try { p = await Notification.requestPermission(); } catch (e) {}
        if (p !== "granted") { on = false; $("optNotify").checked = false; toast("The browser blocked notices for this page. You can allow them in the site settings (the icon left of the address)."); }
      }
      S.notify = on; kvPut("notify", on);
    };

    $("btnPause").onclick = function () {
      if (!S.watching) return;
      if (!S.paused) { S.paused = true; $("btnPause").textContent = "Resume"; log("info", "Paused"); updateStatus(); }
      else startWatching();   // files that came in while paused are left alone
    };
    $("btnAddFiles").onclick = addFiles;

    $("search").oninput = renderLibrary;
    $("list").addEventListener("change", function (e) {
      var row = e.target.closest(".ref-item"); if (!row) return;
      var id = row.getAttribute("data-id");
      if (e.target.checked) S.selected.add(id); else S.selected.delete(id);
      row.classList.toggle("selected", e.target.checked);
      updateDeleteButton();
    });
    $("btnDelete").onclick = deleteSelected;

    $("btnCopyLog").onclick = function () {
      var text = S.log.map(function (e) { return new Date(e.t).toLocaleString() + "  " + e.k.toUpperCase() + "  " + e.m; }).join("\n");
      navigator.clipboard.writeText(text).then(function () { toast("Activity copied."); }, function () { toast("Could not copy."); });
    };
    $("btnClearLog").onclick = function () { S.log = []; kvPut("log", S.log); renderLog(); };

    document.addEventListener("visibilitychange", function () { if (!document.hidden) { showQueue(); tick(); } });
    window.addEventListener("beforeunload", function (e) {
      if (S.current || S.queue.length) { e.preventDefault(); e.returnValue = ""; }
    });
  }

  // ------------------------------------------------------------------ start
  async function init() {
    $("sub").textContent = "Collector \u00B7 v" + (window.RS_VERSION || "");
    S.mode = (await kvGet("mode")) || "ask";
    S.notify = !!(await kvGet("notify"));
    S.log = (await kvGet("log")) || [];
    wire();
    renderLog();
    try { if (window.matchMedia("(display-mode: standalone)").matches) $("installTip").hidden = true; } catch (e) {}
    if (!window.showDirectoryPicker || !window.showOpenFilePicker) {
      $("unsupported").hidden = false;
      $("btnAddFiles").disabled = true;
      setStatus("This browser can't watch folders. Open this page in Chrome or Edge.", true);
      return;
    }
    S.folder = (await kvGet("folder")) || null;
    S.libs = (await kvGet("libs")) || [];
    if (!S.folder || !S.libs.length) return showSetup();
    if (await perm(S.folder, false)) startWatching();
    else showResume();
  }

  window.RSCollector = { state: S, scan: tick };   // for tests
  init();
})();
