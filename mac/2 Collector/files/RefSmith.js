// RefSmith for Mac (collector)
// While this app is open, it monitors your Downloads folder. When a citation file arrives
// (.nbib, .ris, .bib, .enw, EndNote .xml, PubMed .txt) it asks which citation library to add it to
// (or adds it to the current library without asking, if chosen), then moves the file into a
// "Citation records" folder next to that library. Click its Dock icon for the RefSmith menu
// (library, references, pause, activity log). Quit from that menu or the Dock to stop.
//
// Built into an app by "Set up RefSmith.command" (macOS's own osacompile, as a stay-open
// applet). Uses the Citation Panel's own reader (parsers.js) and refsmith-core.js, which that command
// copies into the app, so files are read exactly as the panel in Word reads them.

ObjC.import("Foundation");

var APP_NAME = "RefSmith";
var RECORDS_FOLDER = "Citation records";
var EXTENSIONS = [".nbib", ".ris", ".bib", ".enw", ".xml", ".txt"];
var CHOOSE_OTHER = "Choose another library\u2026";
var CREATE_NEW = "Create a new library\u2026";

var app = Application.currentApplication();
app.includeStandardAdditions = true;
var fm = $.NSFileManager.defaultManager;

var home = $.NSHomeDirectory().js;
var settingsDir = home + "/Library/Application Support/RefSmith";
var settingsFile = settingsDir + "/settings.json";
var settings = { recent: [], watch: "", auto: false };
var watchFolder = home + "/Downloads";

var seen = {};      // files already handled or declined while the app is open
var pending = {};   // file -> size at last look (a download is finished when its size stops changing)
var busy = false;
var ready = false;
var paused = false;
var latest = [];   // the last few things RefSmith did, shown in the menu
var logFile = settingsDir + "/activity.log";

// ------------------------------------------------------------------ files
function exists(p) { return fm.fileExistsAtPath(p); }
function isDir(p) { var d = Ref(); return fm.fileExistsAtPathIsDirectory(p, d) && d[0]; }

function readText(p) {
  var s = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null);
  if (s.isNil()) s = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSWindowsCP1252StringEncoding, null);
  if (s.isNil()) throw new Error("could not read " + baseName(p));
  var t = s.js;
  if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
  return t;
}

function writeText(p, text) {
  var ok = $(text).writeToFileAtomicallyEncodingError(p, true, $.NSUTF8StringEncoding, null);
  if (!ok) throw new Error("could not save " + baseName(p));
}

function makeDir(p) { fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError(p, true, $(), null); }
function baseName(p) { return p.replace(/\/+$/, "").split("/").pop(); }
function dirName(p) { return p.replace(/\/+$/, "").split("/").slice(0, -1).join("/") || "/"; }
function extOf(p) { var m = /\.[^.\/]+$/.exec(p); return m ? m[0].toLowerCase() : ""; }

function fileSize(p) {
  var a = fm.attributesOfItemAtPathError(p, null);
  if (a.isNil()) return -1;
  return ObjC.unwrap(a.objectForKey("NSFileSize")) || 0;
}

function listFiles(dir) {
  var arr = fm.contentsOfDirectoryAtPathError(dir, null);
  if (arr.isNil()) return [];
  return ObjC.deepUnwrap(arr).filter(function (n) { return n.charAt(0) !== "."; })
    .map(function (n) { return dir + "/" + n; });
}

function candidateFiles() {
  return listFiles(watchFolder).filter(function (p) { return EXTENSIONS.indexOf(extOf(p)) >= 0 && !isDir(p); });
}

function moveToRecords(file, libraryPath) {
  var dir = dirName(libraryPath) + "/" + RECORDS_FOLDER;
  makeDir(dir);
  var name = baseName(file), ext = extOf(name), stem = ext ? name.slice(0, -ext.length) : name;
  var target = dir + "/" + name, i = 2;
  while (exists(target)) { target = dir + "/" + stem + " (" + i + ")" + ext; i++; }
  if (!fm.moveItemAtPathToPathError(file, target, null)) throw new Error("could not move " + name);
  return target;
}

// ------------------------------------------------------------------ settings (recent libraries)
function loadSettings() {
  // keep the recent libraries from before the rename (earlier names: CiteSmith, Citation Jedi)
  var old = ["CiteSmith", "CitationJedi"].map(function (n) { return home + "/Library/Application Support/" + n + "/settings.json"; })
    .filter(exists)[0];
  if (!exists(settingsFile) && old) { makeDir(settingsDir); fm.copyItemAtPathToPathError(old, settingsFile, null); }
  try {
    if (exists(settingsFile)) {
      var s = JSON.parse(readText(settingsFile));
      if (s.recent) settings.recent = s.recent;
      if (s.watch) settings.watch = s.watch;
      if (s.auto) settings.auto = true;
    }
  } catch (e) { }
  if (settings.watch && isDir(settings.watch)) watchFolder = settings.watch;
}
function saveSettings() { try { makeDir(settingsDir); writeText(settingsFile, JSON.stringify(settings, null, 1)); } catch (e) { } }
function recentLibraries() { return settings.recent.filter(function (p) { return p && exists(p); }); }
function rememberLibrary(p) {
  settings.recent = [p].concat(recentLibraries().filter(function (x) { return x !== p; })).slice(0, 8);
  saveSettings();
}
function libraryName(p) { return baseName(p).replace(/\.json$/i, "").replace(/\s*-\s*citation library$/i, ""); }
function shortFolder(p) { var parts = dirName(p).split("/"); return (parts.length > 3 ? "\u2026/" : "") + parts.slice(-2).join("/"); }
function niceFolder(p) { return p.indexOf(home) === 0 ? "~" + p.slice(home.length) : p; }
function plural(n, w) { return n + " " + w + (n === 1 ? "" : "s"); }

// ------------------------------------------------------------------ activity log (menu + file)
function two(n) { return (n < 10 ? "0" : "") + n; }
function logLine(msg) {
  var d = new Date();
  latest.unshift(two(d.getHours()) + ":" + two(d.getMinutes()) + "  " + msg);
  if (latest.length > 5) latest.length = 5;
  try {
    makeDir(settingsDir);
    var old = exists(logFile) ? readText(logFile) : "";
    if (old.length > 1000000) { fm.removeItemAtPathError(logFile + ".old", null); fm.moveItemAtPathToPathError(logFile, logFile + ".old", null); old = ""; }
    var stamp = d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate()) + " " + two(d.getHours()) + ":" + two(d.getMinutes()) + ":" + two(d.getSeconds());
    writeText(logFile, old + stamp + "  " + msg + "\n");
  } catch (e) { }
}

// ------------------------------------------------------------------ file reader (shared with the Word panel)
function loadReader() {
  var res = $.NSBundle.mainBundle.resourcePath.js;
  var code = readText(res + "/parsers.js") + "\n" + readText(res + "/refsmith-core.js");
  (0, eval)(code);                       // global scope, so the reader's functions become global
  return rsSelfTest() === "ok";
}

// ------------------------------------------------------------------ talking to the user
function say(text, buttons) {
  app.activate();
  return app.displayDialog(text, { withTitle: APP_NAME, buttons: buttons || ["OK"], defaultButton: (buttons || ["OK"]).slice(-1)[0] }).buttonReturned;
}
function note(text) { try { app.displayNotification(text, { withTitle: APP_NAME }); } catch (e) { } }
function noteAndLog(text) { logLine(text.replace(/\n/g, "  ")); note(text); }

// Returns the library path to add to, or null for "Don't add".
function askLibrary(fileName, labels, count) {
  var recent = recentLibraries();
  var items = recent.map(function (p) { return libraryName(p) + "   (" + shortFolder(p) + ")"; });
  items.push(CHOOSE_OTHER, CREATE_NEW);
  var shown = labels.slice(0, 3).map(function (l) { return "\u2022 " + l; }).join("\n");
  if (count > 3) shown += "\n  and " + (count - 3) + " more";
  var prompt = "Add this to a citation library?\n\n" + shown + "\n\nFile: " + fileName + "\n\nLibrary:";
  while (true) {
    app.activate();
    var pick = app.chooseFromList(items, { withTitle: APP_NAME, withPrompt: prompt, defaultItems: [items[0]],
      okButtonName: "Add", cancelButtonName: "Don\u2019t add" });
    if (!pick) return null;
    var i = items.indexOf(pick[0]);
    if (i < recent.length) return recent[i];
    var chosen = pick[0] === CHOOSE_OTHER ? chooseExistingLibrary() : createNewLibrary();
    if (chosen) return chosen;                                  // cancelled: back to the question
  }
}

// Both return the library's path, or null if cancelled.
function chooseExistingLibrary() {
  var f;
  try { f = app.chooseFile({ withPrompt: "Choose a citation library (.json)", ofType: ["public.json"] }).toString(); }
  catch (e) { return null; }
  if (rsCount(readText(f)) < 0) { say("That file is not a citation library. Choose a library file, or create a new library."); return null; }
  return f;
}
function createNewLibrary() {
  var n;
  try {
    n = app.chooseFileName({ withPrompt: "Create a new citation library: choose its folder and name",
      defaultName: "My project - citation library.json", defaultLocation: Path(home + "/Documents") }).toString();
  } catch (e) { return null; }
  if (!/\.json$/i.test(n)) n += ".json";
  writeText(n, rsNewLibrary(libraryName(n)));
  noteAndLog("Created library \u201C" + libraryName(n) + "\u201D in " + niceFolder(dirName(n)));
  return n;
}

// ------------------------------------------------------------------ handling one file
function handleFile(path, manual) {
  var name = baseName(path);
  var p = JSON.parse(rsParse(readText(path)));
  if (p.count < 1) {
    if (manual || /\.(nbib|ris|bib|enw)$/i.test(name)) noteAndLog("Not a citation file I can read: " + name);
    return;
  }
  var recent = recentLibraries(), lib;
  if (settings.auto && recent.length) lib = recent[0];
  else {
    lib = askLibrary(name, p.labels, p.count);
    if (!lib) { logLine("Not added: " + name); return; }
  }
  var r = JSON.parse(rsAddParsed(readText(lib)));
  writeText(lib, rsLastLibrary());
  rememberLibrary(lib);
  var msg = r.added ? "Added to \u201C" + libraryName(lib) + "\u201D: " + r.labelsAdded.join("; ") : "";
  if (r.already) msg += (msg ? "\n" : "") + "Already in \u201C" + libraryName(lib) + "\u201D, not added again: " + r.labelsAlready.join("; ");
  try { moveToRecords(path, lib); logLine("Moved " + name + " to " + RECORDS_FOLDER); }
  catch (e) { msg += "\nAdded, but could not move " + name + ": " + e.message; }
  noteAndLog(msg);
}

function safeHandle(path, manual) {
  try { handleFile(path, manual); }
  catch (e) { noteAndLog("Problem with " + baseName(path) + ": " + e.message); }
}

function markExistingAsSeen() {
  seen = {}; pending = {};
  candidateFiles().forEach(function (p) { seen[p] = true; });
}

// ------------------------------------------------------------------ the RefSmith menu (click the Dock icon)
// Shows the three steps and their settings, and what can be done. Downloads that arrive while
// the menu is open are picked up as soon as it closes.
var M_FOLDER = "Change folder\u2026", M_SHOW = "Show references\u2026", M_SWITCH = "Switch library\u2026",
  M_NEW = "New library\u2026", M_OPEN = "Open library\u2026", M_ASK = "Ask me which library, from now on",
  M_PAUSE = "Pause", M_RESUME = "Resume monitoring", M_ADD = "Add existing files\u2026",
  M_LOG = "Open the full activity log", M_QUIT = "Quit RefSmith";

function menuPrompt() {
  var lib = recentLibraries()[0], n = -1;
  if (lib) { try { n = rsCount(readText(lib)); } catch (e) { } }
  var name = lib ? libraryName(lib) : "";
  return "RefSmith \u00B7 Citation collector \u00B7 " + (paused ? "PAUSED" : "Monitoring") + "\n\n" +
    "1  Folder to monitor for citation files (typically your browser\u2019s download folder):\n      " + niceFolder(watchFolder) + "\n\n" +
    "2  Library to collect into:\n      " + (lib ? name + (n >= 0 ? "  (" + plural(n, "reference") + ")" : "") + "  \u2013  " + niceFolder(dirName(lib)) : "none yet \u2013 choose New library") + "\n\n" +
    "3  When a citation file arrives:\n      " + (settings.auto && lib ? "Add it to " + name + " without asking" : "Ask me which library") +
    (latest.length ? "\n\nLatest:\n" + latest.slice(0, 3).join("\n") : "");
}

function showMenu() {
  while (true) {
    var lib = recentLibraries()[0];
    var items = [M_FOLDER];
    if (lib) items.push(M_SHOW, M_SWITCH, M_NEW); else items.push(M_NEW, M_OPEN);
    if (settings.auto && lib) items.push(M_ASK);
    else if (lib) items.push("Add new files to " + libraryName(lib) + " without asking");
    items.push(paused ? M_RESUME : M_PAUSE, M_ADD, M_LOG, M_QUIT);
    app.activate();
    var pick = app.chooseFromList(items, { withTitle: APP_NAME, withPrompt: menuPrompt(), defaultItems: [lib ? M_SHOW : M_NEW],
      okButtonName: "Choose", cancelButtonName: "Close" });
    if (!pick) return;
    var c = pick[0];
    if (c === M_FOLDER) changeFolder();
    else if (c === M_SHOW) showReferences();
    else if (c === M_SWITCH) switchLibrary();
    else if (c === M_NEW) { var nl = createNewLibrary(); if (nl) rememberLibrary(nl); }
    else if (c === M_OPEN) { var ol = chooseExistingLibrary(); if (ol) { rememberLibrary(ol); logLine("Library: \u201C" + libraryName(ol) + "\u201D"); } }
    else if (c === M_ASK) { settings.auto = false; saveSettings(); logLine("RefSmith will ask before adding."); }
    else if (c.indexOf("Add new files to ") === 0) { settings.auto = true; saveSettings(); logLine("New citation files are now added without asking."); }
    else if (c === M_PAUSE) { paused = true; logLine("Paused. New downloads are left alone."); }
    else if (c === M_RESUME) { paused = false; markExistingAsSeen(); logLine("Monitoring again (files downloaded while paused are left alone)."); }
    else if (c === M_ADD) addFiles();
    else if (c === M_LOG) openLog();
    else if (c === M_QUIT) { quitApp(); return; }
  }
}

function switchLibrary() {
  var recent = recentLibraries();
  var items = recent.map(function (p, i) { return libraryName(p) + "   (" + shortFolder(p) + ")" + (i === 0 ? "   \u2013 in use" : ""); });
  items.push(CHOOSE_OTHER);
  app.activate();
  var pick = app.chooseFromList(items, { withTitle: APP_NAME, withPrompt: "Collect into which library?", defaultItems: [items[0]],
    okButtonName: "Use", cancelButtonName: "Cancel" });
  if (!pick) return;
  var i = items.indexOf(pick[0]), p = i < recent.length ? recent[i] : chooseExistingLibrary();
  if (!p) return;
  if (p !== recent[0]) logLine("Library: \u201C" + libraryName(p) + "\u201D");
  rememberLibrary(p);
}

// The library's references: search, and select several to delete.
function showReferences() {
  var lib = recentLibraries()[0];
  if (!lib) return;
  var q = "";
  while (true) {
    var rows = JSON.parse(rsList(readText(lib)));
    var needle = q.toLowerCase();
    var shown = rows.filter(function (r) { return !needle || (r.title + " " + r.author + " " + r.journal + " " + r.year).toLowerCase().indexOf(needle) >= 0; });
    var SEARCH = q ? "Search again\u2026   (showing \u201C" + q + "\u201D)" : "Search\u2026";
    var ALL = "Show all " + plural(rows.length, "reference");
    var items = [SEARCH].concat(q ? [ALL] : []).concat(shown.map(function (r, i) {
      var t = r.title.length > 70 ? r.title.slice(0, 68) + "\u2026" : r.title;
      return (i + 1) + ".  " + [r.year, r.author, t, r.journal].filter(Boolean).join("  \u00B7  ");
    }));
    app.activate();
    var pick = app.chooseFromList(items, { withTitle: APP_NAME + " \u2013 " + libraryName(lib),
      withPrompt: libraryName(lib) + ": " + plural(rows.length, "reference") + (q ? " (" + shown.length + " shown)" : "") +
        "\n\nTo delete: select references (Cmd-click for several), then click Delete.",
      multipleSelectionsAllowed: true, okButtonName: "Delete\u2026", cancelButtonName: "Close" });
    if (!pick) return;
    if (pick.indexOf(SEARCH) >= 0) {
      try { q = app.displayDialog("Search title, author, journal or year:", { withTitle: APP_NAME, defaultAnswer: q, buttons: ["Cancel", "Search"], defaultButton: "Search" }).textReturned; }
      catch (e) { }
      continue;
    }
    if (pick.indexOf(ALL) >= 0) { q = ""; continue; }
    var ids = pick.map(function (it) { var m = /^(\d+)\.\s/.exec(it); return m ? shown[+m[1] - 1].id : null; }).filter(Boolean);
    if (!ids.length) continue;
    var what = ids.length === 1 ? "\u201C" + rows.filter(function (r) { return r.id === ids[0]; })[0].title + "\u201D" : "these " + ids.length + " references";
    try {
      app.activate();
      app.displayDialog("Delete " + what + " from the library \u201C" + libraryName(lib) + "\u201D?\n\nThis can\u2019t be undone. Documents that already cite them keep their copy.",
        { withTitle: APP_NAME, buttons: ["Cancel", "Delete"], defaultButton: "Cancel", cancelButton: "Cancel", withIcon: "caution" });
    } catch (e) { continue; }                                     // Cancel
    var r = JSON.parse(rsDelete(readText(lib), ids.join("\n")));
    if (r.error) { say("Could not delete: " + r.error); continue; }
    writeText(lib, r.library);
    logLine("Deleted " + plural(r.removed, "reference") + " from \u201C" + libraryName(lib) + "\u201D");
  }
}

function openLog() {
  if (!exists(logFile)) { say("Nothing has been logged yet."); return; }
  try { app.doShellScript("open -t " + quoted(logFile)); } catch (e) { say("The log is in " + niceFolder(logFile)); }
}
function quoted(p) { return "'" + p.replace(/'/g, "'\\''") + "'"; }

function quitApp() {
  logLine("Closed.");
  try { $.NSApplication.sharedApplication.terminate(null); } catch (e) { try { app.quit(); } catch (x) { } }
}

// ------------------------------------------------------------------ app events (stay-open applet)
function run() {
  loadSettings();
  try { ready = loadReader(); } catch (e) { ready = false; }
  if (!ready) {
    say("The file reader inside RefSmith did not start. Make the app again with \u201CSet up RefSmith.command\u201D.");
    return;
  }
  markExistingAsSeen();
  var recent = recentLibraries();
  logLine("Started. " + (recent.length ? "Library: \u201C" + libraryName(recent[0]) + "\u201D." : "No library yet."));
  showMenu();
}

// Clicking the Dock icon while running brings back the menu.
function reopen() { showMenu(); }

function addFiles() {
  var files;
  try { files = app.chooseFile({ withPrompt: "Choose citation files that are already on your computer", multipleSelectionsAllowed: true, defaultLocation: Path(watchFolder) }); }
  catch (e) { return; }
  busy = true;
  try { files.forEach(function (f) { var p = f.toString(); seen[p] = true; safeHandle(p, true); }); }
  finally { busy = false; }
}

function changeFolder() {
  var f;
  try { f = app.chooseFolder({ withPrompt: "Choose the folder to monitor (typically your browser\u2019s download folder)", defaultLocation: Path(watchFolder) }).toString(); }
  catch (e) { return; }
  watchFolder = f.replace(/\/+$/, "");
  settings.watch = watchFolder; saveSettings();
  markExistingAsSeen();
  logLine("Now monitoring " + niceFolder(watchFolder));
}

// Called by macOS about once a second while the app is open.
function idle() {
  if (!ready || busy || paused) return 1;
  busy = true;
  try {
    candidateFiles().forEach(function (p) {
      if (seen[p]) return;
      var size = fileSize(p);
      // finished = has content and the same size as one second ago (the browser has stopped writing)
      if (size <= 0 || pending[p] !== size) { pending[p] = size; return; }
      delete pending[p]; seen[p] = true;
      safeHandle(p, false);
    });
  } catch (e) { }
  finally { busy = false; }
  return 1;
}
