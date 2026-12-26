/* Citation Panel - everything that talks to Word.
 *
 * Storage (option a): the library lives INSIDE the .docx as a custom XML part,
 *   so the manuscript carries its own references. It is saved when the document is saved.
 * Citations: each citation is a small content control tagged "cp-cite-<id>".
 *   Which references it holds is recorded in the library ("citations" map).
 * Bibliography: one content control tagged "cp-bib".
 */
(function (root) {
  "use strict";

  var NS = "urn:citation-panel:library:v1";
  var CITE_PREFIX = "cp-cite-";
  var BIB_TAG = "cp-bib";
  var CITE_STYLE = "Citation Panel Citation";          // character style for citations (user can modify it in Word)
  var BIB_STYLE = "Citation Panel Bibliography";       // paragraph style for bibliography entries
  var BIB_STYLE_ID = "CPBibliography";

  function supports(set, ver) {
    try { return Office.context.requirements.isSetSupported(set, ver); } catch (e) { return false; }
  }

  function inWord() {
    return typeof Office !== "undefined" && Office.context && Office.context.host === Office.HostType.Word;
  }

  // ------------------------------------------------------- library storage
  function escapeXml(s) { return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }

  function partsByNamespace() {
    return new Promise(function (resolve) {
      Office.context.document.customXmlParts.getByNamespaceAsync(NS, function (r) {
        resolve(r.status === Office.AsyncResultStatus.Succeeded ? r.value : []);
      });
    });
  }

  function loadLibrary() {
    if (!inWord()) return Promise.resolve(null);
    return partsByNamespace().then(function (parts) {
      if (!parts.length) return null;
      return new Promise(function (resolve) {
        parts[0].getXmlAsync(function (x) {
          if (x.status !== Office.AsyncResultStatus.Succeeded) return resolve(null);
          try {
            var doc = new DOMParser().parseFromString(x.value, "application/xml");
            var data = doc.getElementsByTagNameNS(NS, "data")[0];
            resolve(data ? JSON.parse(data.textContent) : null);
          } catch (e) { resolve(null); }
        });
      });
    });
  }

  var saveChain = Promise.resolve();
  function saveLibrary(lib) {
    if (!inWord()) return Promise.resolve();
    var xml = '<cp:library xmlns:cp="' + NS + '"><cp:data>' + escapeXml(JSON.stringify(lib)) + "</cp:data></cp:library>";
    saveChain = saveChain.then(function () {
      return partsByNamespace().then(function (parts) {
        return Promise.all(parts.map(function (p) {
          return new Promise(function (res) { p.deleteAsync(function () { res(); }); });
        }));
      }).then(function () {
        return new Promise(function (resolve, reject) {
          Office.context.document.customXmlParts.addAsync(xml, function (r) {
            if (r.status === Office.AsyncResultStatus.Succeeded) resolve(); else reject(new Error(r.error.message));
          });
        });
      });
    });
    return saveChain;
  }

  // ------------------------------------------------------------- formatting
  function applyRun(range, run, force) {
    force = force || {};
    range.font.bold = !!(run.bold || force.bold);
    range.font.italic = !!(run.italic || force.italic);
    if (run.sub) range.font.subscript = true;
    else range.font.superscript = !!run.sup;
  }

  // --- bibliography as Office Open XML: one paragraph per entry, hanging indent, tab after the number
  function xmlText(t) { return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }
  function runXml(run) {
    var pr = (run.bold ? "<w:b/>" : "") + (run.italic ? "<w:i/>" : "") +
      (run.sup ? '<w:vertAlign w:val="superscript"/>' : run.sub ? '<w:vertAlign w:val="subscript"/>' : "");
    return run.text.split("\t").map(function (piece, i) {
      var x = i > 0 ? "<w:r>" + (pr ? "<w:rPr>" + pr + "</w:rPr>" : "") + "<w:tab/></w:r>" : "";
      if (piece) x += "<w:r>" + (pr ? "<w:rPr>" + pr + "</w:rPr>" : "") + '<w:t xml:space="preserve">' + xmlText(piece) + "</w:t></w:r>";
      return x;
    }).join("");
  }
  // entries: runs per entry; bookmarks: bookmark name per entry (or null)
  function bibliographyOoxml(entries, bookmarks) {
    var paras = '<w:sdt><w:sdtPr><w:alias w:val="Bibliography"/><w:tag w:val="' + BIB_TAG + '"/>' +
      '<w:lock w:val="contentLocked"/></w:sdtPr><w:sdtContent>' + entries.map(function (runs, i) {
      var bm = bookmarks && bookmarks[i];
      return '<w:p><w:pPr><w:pStyle w:val="' + BIB_STYLE_ID + '"/></w:pPr>' +
        (bm ? '<w:bookmarkStart w:id="' + (90000 + i) + '" w:name="' + bm + '"/>' : "") +
        runs.map(runXml).join("") +
        (bm ? '<w:bookmarkEnd w:id="' + (90000 + i) + '"/>' : "") + "</w:p>";
    }).join("") + "</w:sdtContent></w:sdt>";
    // The style travels with the bibliography. If the document already has it (perhaps modified
    // by the user), Word keeps the document's version, so user changes survive every Update.
    var styles = '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">' +
      '<w:style w:type="paragraph" w:customStyle="1" w:styleId="' + BIB_STYLE_ID + '"><w:name w:val="' + BIB_STYLE + '"/>' +
      '<w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:tabs><w:tab w:val="left" w:pos="567"/></w:tabs>' +
      '<w:ind w:left="567" w:hanging="567"/></w:pPr></w:style></w:styles>';
    return '<pkg:package xmlns:pkg="http://schemas.microsoft.com/office/2006/xmlPackage">' +
      '<pkg:part pkg:name="/_rels/.rels" pkg:contentType="application/vnd.openxmlformats-package.relationships+xml"><pkg:xmlData>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>' +
      "</Relationships></pkg:xmlData></pkg:part>" +
      '<pkg:part pkg:name="/word/_rels/document.xml.rels" pkg:contentType="application/vnd.openxmlformats-package.relationships+xml"><pkg:xmlData>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>' +
      "</Relationships></pkg:xmlData></pkg:part>" +
      '<pkg:part pkg:name="/word/document.xml" pkg:contentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"><pkg:xmlData>' +
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' + paras +
      "</w:body></w:document></pkg:xmlData></pkg:part>" +
      '<pkg:part pkg:name="/word/styles.xml" pkg:contentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"><pkg:xmlData>' +
      styles + "</pkg:xmlData></pkg:part></pkg:package>";
  }

  // Applies the panel's quick format settings to a Word style, but only the settings that changed
  // since last time (recorded in "applied"), so changes made in Word's Styles pane are kept.
  function setStyleFormat(style, want, applied, normal) {
    if (!style) return;   // callers pass only real styles (a new style has no loaded isNullObject)
    ["font", "size", "color", "spaceAfter"].forEach(function (k) {
      var w = want[k] == null ? "" : String(want[k]), had = applied[k] == null ? "" : String(applied[k]);
      if (w === had) return;
      if (k === "font") style.font.name = w || (normal ? normal.font.name : "Calibri");
      if (k === "size") style.font.size = w ? parseFloat(w) : (normal ? normal.font.size : 11);
      if (k === "color") style.font.color = w || "#000000";
      if (k === "spaceAfter") style.paragraphFormat.spaceAfter = w ? parseFloat(w) : (normal ? normal.paragraphFormat.spaceAfter : 8);
      applied[k] = w;
    });
  }

  function newTag() { return CITE_PREFIX + Date.now().toString(36) + Math.random().toString(36).slice(2, 6); }

  // Inserts a citation at the cursor. If the cursor is inside an existing citation,
  // the references are added to that citation instead. Returns the citation's tag.
  function insertCitation(lib, ids) {
    return Word.run(function (ctx) {
      var sel = ctx.document.getSelection();
      var parent = sel.parentContentControlOrNullObject;
      parent.load("tag");
      return ctx.sync().then(function () {
        if (!parent.isNullObject && parent.tag === BIB_TAG) {
          throw new Error("the cursor is inside the bibliography. Click in the text where the citation should go");
        }
        function mergeInto(tag) {
          var cur = lib.citations[tag] || [], added = 0;
          ids.forEach(function (id) { if (cur.indexOf(id) < 0) { cur.push(id); added++; } });
          lib.citations[tag] = cur;
          return { mode: "merge", tag: tag, added: added };
        }
        if (!parent.isNullObject && parent.tag && parent.tag.indexOf(CITE_PREFIX) === 0) return mergeInto(parent.tag);

        // A citation touching the cursor (right before or right after it) is extended too, instead of
        // putting a second citation next to it (two citations "1" side by side read as "11").
        var all = ctx.document.body.contentControls;
        all.load("items/tag");
        return ctx.sync().then(function () {
          var cites = all.items.filter(function (c) { return c.tag && c.tag.indexOf(CITE_PREFIX) === 0; });
          // three ways of asking Word whether a citation touches the cursor
          var rels = cites.map(function (c) {
            return { whole: c.getRange("Whole").compareLocationWith(sel),
                     after: c.getRange("After").compareLocationWith(sel),
                     before: c.getRange("Before").compareLocationWith(sel) };
          });
          return ctx.sync().then(function () {
            // for the diagnostic line: the citation just before the cursor and the one just after
            var prev = -1;
            rels.forEach(function (r, i) { if (r.whole.value === "Before" || r.whole.value === "AdjacentBefore") prev = i; });
            var debug = [prev, prev + 1].filter(function (i) { return i >= 0 && i < cites.length; }).map(function (i) {
              return "#" + (i + 1) + " whole=" + rels[i].whole.value + " after=" + rels[i].after.value + " before=" + rels[i].before.value;
            });
            for (var i = 0; i < cites.length; i++) {
              var w = rels[i].whole.value, a = rels[i].after.value, b = rels[i].before.value;
              if (w === "AdjacentBefore" || w === "AdjacentAfter" || a === "Equal" || b === "Equal") {
                var r = mergeInto(cites[i].tag); r.debug = debug.join("; "); return r;
              }
            }
            var n = insertNew();
            return n.then(function (res) { res.debug = debug.join("; ") || "no citations yet"; return res; });
          });
        });
      });

      function insertNew() {
        var tag = newTag();
        var range = sel.insertText("\u2026", "End");
        var cc = range.insertContentControl();
        cc.tag = tag;
        cc.title = "Citation";
        cc.appearance = "BoundingBox";
        lib.citations[tag] = ids.slice();
        return ctx.sync().then(function () {
          cc.getRange("After").select();
          return ctx.sync();
        }).then(function () { return { mode: "new", tag: tag }; }, function () { return { mode: "new", tag: tag }; });
      }
    });
  }

  // Sync Doc: citations that touch (nothing at all between them, e.g. "1" and "1" after a space was deleted)
  // become one citation. Checked by reading the text between the end of one citation and the start of the next:
  // empty means they touch. Never blocks Sync Doc: any problem simply merges nothing.
  function mergeTouching(lib) {
    return Word.run(function (ctx) {
      var all = ctx.document.body.contentControls;
      all.load("items/tag");
      return ctx.sync().then(function () {
        var cites = all.items.filter(function (c) { return c.tag && c.tag.indexOf(CITE_PREFIX) === 0; });
        if (cites.length < 2) return 0;
        var gaps = [];
        for (var i = 0; i < cites.length - 1; i++) {
          var g = cites[i].getRange("After").expandTo(cites[i + 1].getRange("Before"));
          g.load("text"); gaps.push(g);
        }
        return ctx.sync().then(function () {
          var merged = 0, head = 0;
          for (var i = 0; i < gaps.length; i++) {
            var between = (gaps[i].text || "").replace(/[\u200B\uFEFF]/g, "");
            if (between === "") {
              var keep = cites[head].tag, gone = cites[i + 1].tag;
              var ids = lib.citations[keep] || [];
              (lib.citations[gone] || []).forEach(function (id) { if (ids.indexOf(id) < 0) ids.push(id); });
              lib.citations[keep] = ids;
              delete lib.citations[gone];
              cites[i + 1].cannotDelete = false; cites[i + 1].cannotEdit = false;
              cites[i + 1].delete(false);
              merged++;
            } else head = i + 1;
          }
          return ctx.sync().then(function () { return merged; });
        });
      });
    }).catch(function () { return 0; });
  }

  // Inserts the bibliography placeholder after the paragraph holding the cursor.
  function insertBibliography() {
    return Word.run(function (ctx) {
      var ccs = ctx.document.body.contentControls;
      ccs.load("items/tag");
      return ctx.sync().then(function () {
        var existing = ccs.items.filter(function (c) { return c.tag === BIB_TAG; });
        if (existing.length) { existing[0].select(); return ctx.sync().then(function () { return false; }); }
        ctx.document.getSelection().paragraphs.getLast().getRange("Whole")
          .insertOoxml(bibliographyOoxml([[{ text: "Bibliography (updating\u2026)" }]]), "After");
        return ctx.sync().then(function () { return true; });
      });
    });
  }

  // Renumbers every citation and rebuilds the bibliography. Returns render info.
  function refreshDocument(lib, styleXml, localeXml) {
    var fmt = lib.format || {};
    var useStyles = supports("WordApi", "1.5");
    var warning = "";
    return Word.run(function (ctx) {
      var ccs = ctx.document.body.contentControls;
      ccs.load("items/tag");
      var styles = null, citeStyle = null, normal = null;
      if (useStyles) {
        styles = ctx.document.getStyles();
        citeStyle = styles.getByNameOrNullObject(CITE_STYLE);
        var bibBefore = styles.getByNameOrNullObject(BIB_STYLE);
        normal = styles.getByNameOrNullObject("Normal");
        citeStyle.load("nameLocal");
        bibBefore.load("nameLocal");
        normal.load("font/name,font/size,paragraphFormat/spaceAfter");
      }
      return ctx.sync().then(function () {
        lib.formatApplied = lib.formatApplied || { cite: {}, bib: {} };
        var applied = lib.formatApplied;
        if (useStyles) {
          if (citeStyle.isNullObject) { citeStyle = ctx.document.addStyle(CITE_STYLE, "Character"); applied.cite = {}; }
          if (bibBefore.isNullObject) {
            applied.bib = {};
            // Create the bibliography style if the document does not have it. (Word does not always take
            // the style sent along with the reference list.) Hanging indent of 1 cm, like before.
            var nbs = ctx.document.addStyle(BIB_STYLE, "Paragraph");
            nbs.paragraphFormat.leftIndent = 28.35;
            nbs.paragraphFormat.firstLineIndent = -28.35;
          }
          setStyleFormat(citeStyle, { font: fmt.citeFont, color: fmt.citeColor }, applied.cite, normal.isNullObject ? null : normal);
        }

        var cites = ccs.items.filter(function (c) { return c.tag && c.tag.indexOf(CITE_PREFIX) === 0; });
        var bibs = ccs.items.filter(function (c) { return c.tag === BIB_TAG; });
        var clusters = cites.map(function (c) { return lib.citations[c.tag] || []; });
        var out = root.CPFormat.render(styleXml, localeXml, lib.items, clusters);

        // bookmarks get a new generation number each update, so links never point at an old copy
        var link = fmt.link !== false && bibs.length > 0 && out.bibliography.length > 0;
        var gen = (lib.bibGen || 0) + 1;
        lib.bibGen = gen;
        function bm(id) { return "_CP" + gen + "_" + String(id).replace(/[^A-Za-z0-9]/g, ""); }
        var force = { bold: !!fmt.citeBold, italic: !!fmt.citeItalic };

        cites.forEach(function (cc, i) {
          cc.cannotEdit = false;
          var pieces = [];
          out.citations[i].forEach(function (run) {
            if (link && out.numeric) {
              run.text.split(/(\d+)/).forEach(function (t) {
                if (t) pieces.push({ run: run, text: t, to: /^\d+$/.test(t) ? out.seqToId[parseInt(t, 10)] : null });
              });
            } else {
              pieces.push({ run: run, text: run.text, to: link ? out.clusterIds[i][0] : null });
            }
          });
          pieces.forEach(function (p, k) {
            var r = cc.insertText(p.text, k === 0 ? "Replace" : "End");
            if (p.to) r.hyperlink = "#" + bm(p.to);
            if (useStyles) r.style = CITE_STYLE;        // replaces Word's blue "Hyperlink" look
            else if (p.to) { r.font.underline = "None"; r.font.color = fmt.citeColor || "#000000"; }
            applyRun(r, p.run, force);
          });
          cc.cannotEdit = true;
        });

        var entries = out.bibliography.length ? out.bibliography : [[{ text: "(No citations in this document yet.)" }]];
        var marks = out.bibliography.length ? out.entryIds.map(bm) : null;
        var ooxml = bibliographyOoxml(entries, marks);
        bibs.forEach(function (cc) {
          cc.cannotEdit = false;
          cc.cannotDelete = false;
          cc.getRange("Whole").insertOoxml(ooxml, "Before");   // a complete new bibliography...
          cc.delete(false);                                      // ...replaces the old one entirely
        });

        // forget citations that were deleted from the document
        var live = {};
        cites.forEach(function (c) { live[c.tag] = true; });
        Object.keys(lib.citations).forEach(function (t) { if (!live[t]) delete lib.citations[t]; });

        return ctx.sync().then(function () {
          if (!bibs.length) return;
          // Make sure every entry carries the bibliography style. (Word may drop the formatting of the
          // last paragraph of inserted content, which showed as a wrongly indented last entry.)
          var nb = ctx.document.contentControls.getByTag(BIB_TAG);
          nb.load("items/tag");
          return ctx.sync().then(function () {
            nb.items.forEach(function (c) { c.paragraphs.load("items/text"); });
            return ctx.sync();
          }).then(function () {
            nb.items.forEach(function (c) {
              c.cannotEdit = false;
              c.paragraphs.items.forEach(function (p) {
                if (useStyles) p.style = BIB_STYLE;
                else { p.leftIndent = 28.35; p.firstLineIndent = -28.35; }   // older Word: indent directly
              });
              c.cannotEdit = true;
            });
            return ctx.sync();
          }).catch(function (e) {
            // the reference list is already updated; a styling problem must not stop the update
            warning = "The reference list was updated, but its style could not be applied (" + e.message + ").";
          });
        }).then(function () {
          if (!useStyles || !bibs.length) return;
          // the bibliography style now exists in the document: apply the quick format settings to it
          var bibStyle = ctx.document.getStyles().getByNameOrNullObject(BIB_STYLE);
          bibStyle.load("nameLocal");
          return ctx.sync().then(function () {
            if (bibStyle.isNullObject) return;   // loaded above, so safe to read here
            setStyleFormat(bibStyle, { font: fmt.bibFont, size: fmt.bibSize, color: fmt.bibColor, spaceAfter: fmt.bibSpaceAfter },
              lib.formatApplied.bib, normal.isNullObject ? null : normal);
            return ctx.sync();
          });
        }).then(function () {
          return { order: out.order, citationCount: cites.length, hasBibliography: bibs.length > 0,
                   tags: cites.map(function (c) { return c.tag; }), warning: warning };
        });
      });
    });
  }

  // After a superscript citation, make sure the next typed text is not superscript.
  function resetCursorFormat() {
    return Word.run(function (ctx) {
      var s = ctx.document.getSelection();
      s.font.superscript = false;
      s.font.subscript = false;
      return ctx.sync();
    }).catch(function () {});
  }

  // Gives keyboard focus back to the document, so typing continues there (Word 365 desktop, WordApiDesktop 1.4).
  function focusDocument() {
    try {
      if (!Office.context.requirements.isSetSupported("WordApiDesktop", "1.4")) return Promise.resolve(false);
    } catch (e) { return Promise.resolve(false); }
    return Word.run(function (ctx) {
      ctx.document.activeWindow.setFocus();
      return ctx.sync();
    }).then(function () { return true; }, function () { return false; });
  }

  // Reads (without changing anything) which references are cited, in document order.
  function scanCitations(lib) {
    return Word.run(function (ctx) {
      var ccs = ctx.document.body.contentControls;
      ccs.load("items/tag");
      return ctx.sync().then(function () {
        var order = [], count = 0, bib = false, tags = [];
        ccs.items.forEach(function (c) {
          if (c.tag === BIB_TAG) bib = true;
          if (!c.tag || c.tag.indexOf(CITE_PREFIX) !== 0) return;
          count++; tags.push(c.tag);
          (lib.citations[c.tag] || []).forEach(function (id) { if (lib.items[id] && order.indexOf(id) < 0) order.push(id); });
        });
        return { order: order, citationCount: count, hasBibliography: bib, tags: tags };
      });
    });
  }

  // What is at the cursor: a citation, a bibliography entry, or nothing of ours.
  function cursorContext() {
    return Word.run(function (ctx) {
      var sel = ctx.document.getSelection();
      var parent = sel.parentContentControlOrNullObject;
      parent.load("tag");
      return ctx.sync().then(function () {
        if (parent.isNullObject || !parent.tag) return { kind: "none" };
        if (parent.tag.indexOf(CITE_PREFIX) === 0) return { kind: "cite", tag: parent.tag };
        if (parent.tag !== BIB_TAG) return { kind: "none" };
        var sp = sel.paragraphs.getFirst();
        sp.load("text");
        var ps = parent.paragraphs;
        ps.load("items/text");
        return ctx.sync().then(function () {
          var idx = -1;
          ps.items.forEach(function (p, i) { if (idx < 0 && p.text === sp.text) idx = i; });
          return { kind: "bib", index: idx };
        });
      });
    });
  }

  // Moves the cursor into (selects) the citation with this tag.
  function selectCitation(tag) {
    return Word.run(function (ctx) {
      var cs = ctx.document.contentControls.getByTag(tag);
      cs.load("items/tag");
      return ctx.sync().then(function () {
        if (cs.items.length) cs.items[0].select();
        return ctx.sync().then(function () { return cs.items.length > 0; });
      });
    });
  }

  // Deletes a citation (the superscript number and its box) from the text.
  function deleteCitation(tag) {
    return Word.run(function (ctx) {
      var cs = ctx.document.contentControls.getByTag(tag);
      cs.load("items/tag");
      return ctx.sync().then(function () {
        cs.items.forEach(function (c) { c.cannotEdit = false; c.cannotDelete = false; c.delete(false); });
        return ctx.sync();
      });
    });
  }

  // Keeps the text of every citation and the bibliography but removes the live boxes.
  function convertToPlainText() {
    return Word.run(function (ctx) {
      var ccs = ctx.document.body.contentControls;
      ccs.load("items/tag");
      return ctx.sync().then(function () {
        var n = 0;
        ccs.items.forEach(function (c) {
          if (c.tag && (c.tag.indexOf(CITE_PREFIX) === 0 || c.tag === BIB_TAG)) {
            c.cannotEdit = false; c.cannotDelete = false; c.delete(true); n++;
          }
        });
        return ctx.sync().then(function () { return n; });
      });
    });
  }

  root.CPWord = { cursorContext: cursorContext, selectCitation: selectCitation, deleteCitation: deleteCitation,
    convertToPlainText: convertToPlainText, inWord: inWord, loadLibrary: loadLibrary, saveLibrary: saveLibrary, scanCitations: scanCitations, resetCursorFormat: resetCursorFormat, focusDocument: focusDocument, _bibliographyOoxml: bibliographyOoxml, CITE_STYLE: CITE_STYLE, BIB_STYLE: BIB_STYLE,
    insertCitation: insertCitation, mergeTouching: mergeTouching, insertBibliography: insertBibliography, refreshDocument: refreshDocument };
})(typeof window !== "undefined" ? window : globalThis);
