// RefSmith for Mac (collector)
// While this app is open, it watches your Downloads folder. When a citation file arrives
// (.nbib, .ris, .bib, .enw, EndNote .xml, PubMed .txt) it asks whether to add it to a citation
// library, then moves the file into a "Citation records" folder next to that library.
// Quit it from the Dock (right-click its icon > Quit) to stop. Nothing keeps running after that.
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
var settings = { recent: [], watch: "" };
var watchFolder = home + "/Downloads";

var seen = {};      // files already handled or declined while the app is open
var pending = {};   // file -> size at last look (a download is finished when its size stops changing)
var busy = false;
var ready = false;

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
    if (pick[0] === CHOOSE_OTHER) {
      var f;
      try { f = app.chooseFile({ withPrompt: "Choose a citation library (.json)", ofType: ["public.json"] }).toString(); }
      catch (e) { continue; }                                   // cancelled: back to the question
      if (rsCount(readText(f)) < 0) { say("That file is not a citation library. Choose a library file, or create a new library."); continue; }
      return f;
    }
    var n;
    try {
      n = app.chooseFileName({ withPrompt: "Create a new citation library: choose its folder and name",
        defaultName: "My project - citation library.json", defaultLocation: Path(home + "/Documents") }).toString();
    } catch (e) { continue; }
    if (!/\.json$/i.test(n)) n += ".json";
    writeText(n, rsNewLibrary(libraryName(n)));
    note("Created library \u201C" + libraryName(n) + "\u201D");
    return n;
  }
}

// ------------------------------------------------------------------ handling one file
function handleFile(path, manual) {
  var name = baseName(path);
  var p = JSON.parse(rsParse(readText(path)));
  if (p.count < 1) {
    if (manual || /\.(nbib|ris|bib|enw)$/i.test(name)) note("Not a citation file I can read: " + name);
    return;
  }
  var lib = askLibrary(name, p.labels, p.count);
  if (!lib) return;
  var r = JSON.parse(rsAddParsed(readText(lib)));
  writeText(lib, rsLastLibrary());
  rememberLibrary(lib);
  var msg = r.added ? "Added to \u201C" + libraryName(lib) + "\u201D: " + r.labelsAdded.join("; ") : "";
  if (r.already) msg += (msg ? "\n" : "") + "Already in \u201C" + libraryName(lib) + "\u201D (details merged): " + r.labelsAlready.join("; ");
  try { moveToRecords(path, lib); } catch (e) { msg += "\nCould not move " + name + ": " + e.message; }
  note(msg);
}

function safeHandle(path, manual) {
  try { handleFile(path, manual); }
  catch (e) { note("Problem with " + baseName(path) + ": " + e.message); }
}

function markExistingAsSeen() {
  seen = {}; pending = {};
  candidateFiles().forEach(function (p) { seen[p] = true; });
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
  var b = say("RefSmith is watching for downloaded citation files in:\n" + watchFolder +
    "\n\nDownload citations from PubMed or a publisher as usual." +
    "\nTo stop: right-click RefSmith in the Dock and choose Quit." +
    (recent.length ? "\n\nLast library: \u201C" + libraryName(recent[0]) + "\u201D" : ""),
    ["Change folder\u2026", "Add files\u2026", "OK"]);
  if (b === "Add files\u2026") addFiles();
  else if (b === "Change folder\u2026") changeFolder();
}

// Clicking the Dock icon while running brings back the same choices.
function reopen() { run(); }

function addFiles() {
  var files;
  try { files = app.chooseFile({ withPrompt: "Choose citation files to add", multipleSelectionsAllowed: true, defaultLocation: Path(watchFolder) }); }
  catch (e) { return; }
  busy = true;
  try { files.forEach(function (f) { var p = f.toString(); seen[p] = true; safeHandle(p, true); }); }
  finally { busy = false; }
}

function changeFolder() {
  var f;
  try { f = app.chooseFolder({ withPrompt: "Choose the folder your browser saves downloads to", defaultLocation: Path(watchFolder) }).toString(); }
  catch (e) { return; }
  watchFolder = f.replace(/\/+$/, "");
  settings.watch = watchFolder; saveSettings();
  markExistingAsSeen();
  note("Now watching " + watchFolder);
}

// Called by macOS about once a second while the app is open.
function idle() {
  if (!ready || busy) return 1;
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
