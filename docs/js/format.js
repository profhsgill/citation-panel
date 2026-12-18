/* Citation Panel - formatting.
 * Uses citeproc-js (the CSL engine also used by Zotero and Mendeley) to number citations
 * and build the reference list, then converts its HTML output into simple text "runs"
 * (text + italic/bold/superscript...) that Word can insert directly.
 */
(function (root) {
  "use strict";

  // clusters: array of arrays of item ids, in document order.
  // Returns { citations: [runs per cluster], bibliography: [runs per entry], order: [ids] }
  function render(styleXml, localeXml, items, clusters) {
    var CSL = root.CSL;
    var sys = {
      retrieveLocale: function () { return localeXml; },
      retrieveItem: function (id) { return items[id]; }
    };
    var engine = new CSL.Engine(sys, styleXml, "en-US");
    var order = [];
    clusters.forEach(function (ids) {
      ids.forEach(function (id) { if (items[id] && order.indexOf(id) < 0) order.push(id); });
    });
    engine.updateItems(order);
    var citations = clusters.map(function (ids) {
      var valid = ids.filter(function (id) { return items[id]; });
      if (!valid.length) return [{ text: "[missing reference]" }];
      return htmlToRuns(engine.makeCitationCluster(valid.map(function (id) { return { id: id }; })));
    });
    var bibliography = [], entryIds = [];
    if (order.length) {
      var bib = engine.makeBibliography();
      if (bib && bib[1]) {
        bibliography = bib[1].map(htmlToRuns);
        entryIds = (bib[0].entry_ids || []).map(function (e) { return e[0]; });
      }
    }
    // citation number -> reference id (numeric styles), used to link each number to its entry
    var seqToId = {};
    order.forEach(function (id) { var r = engine.registry.registry[id]; if (r && r.seq) seqToId[r.seq] = id; });
    var numeric = /citation-format="numeric"/.test(styleXml);
    var clusterIds = clusters.map(function (ids) { return ids.filter(function (id) { return items[id]; }); });
    return { citations: citations, bibliography: bibliography, order: order, entryIds: entryIds,
             seqToId: seqToId, numeric: numeric, clusterIds: clusterIds };
  }

  // One-line plain-text preview of a reference for the panel list.
  function preview(item) {
    var a = (item.author || []).map(function (n) { return n.literal || n.family; });
    var who = a.length > 2 ? a[0] + " et al." : a.join(" & ");
    var y = ((item.issued || {})["date-parts"] || [[""]])[0][0] || "n.d.";
    var j = item["container-title-short"] || item["container-title"] || "";
    return { title: item.title || "(no title)", meta: [who, j, y].filter(Boolean).join(" \u00B7 ") };
  }

  function decode(s) {
    return s.replace(/&#x([0-9a-f]+);/gi, function (_, h) { return String.fromCodePoint(parseInt(h, 16)); })
            .replace(/&#(\d+);/g, function (_, d) { return String.fromCodePoint(parseInt(d, 10)); })
            .replace(/&nbsp;/g, "\u00A0").replace(/&quot;/g, '"').replace(/&apos;/g, "'")
            .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
  }

  // Minimal HTML -> runs converter for citeproc output (<i>, <b>, <sup>, <sub>, small-caps spans, entry divs).
  function htmlToRuns(html) {
    var runs = [], stack = [], re = /<(\/?)([a-z]+)([^>]*)>|([^<]+)/gi, m;
    function state() {
      var s = { italic: false, bold: false, sup: false, sub: false, smallCaps: false };
      stack.forEach(function (f) { Object.keys(f.fmt).forEach(function (k) { s[k] = f.fmt[k]; }); });
      return s;
    }
    while ((m = re.exec(String(html)))) {
      if (m[4] != null) {
        var text = decode(m[4]).replace(/\s*\n\s*/g, "");
        if (!text) continue;
        var s = state(); s.text = text;
        var last = runs[runs.length - 1];
        if (last && ["italic", "bold", "sup", "sub", "smallCaps"].every(function (k) { return last[k] === s[k]; })) last.text += text;
        else runs.push(s);
        continue;
      }
      var closing = m[1] === "/", tag = m[2].toLowerCase(), attrs = m[3] || "";
      if (closing) {
        for (var i = stack.length - 1; i >= 0; i--) if (stack[i].tag === tag) {
          var f = stack.splice(i, 1)[0];
          if (f.tabAfter) runs.push({ text: "\t", italic: false, bold: false, sup: false, sub: false, smallCaps: false });
          break;
        }
        continue;
      }
      if (tag === "br") continue;
      var fmt = {};
      if (tag === "i" || tag === "em") fmt.italic = true;
      if (tag === "b" || tag === "strong") fmt.bold = true;
      if (tag === "sup") fmt.sup = true;
      if (tag === "sub") fmt.sub = true;
      if (/font-style:\s*italic/.test(attrs)) fmt.italic = true;
      if (/font-style:\s*normal/.test(attrs)) fmt.italic = false;
      if (/font-weight:\s*bold/.test(attrs)) fmt.bold = true;
      if (/font-weight:\s*normal/.test(attrs)) fmt.bold = false;
      if (/font-variant:\s*small-caps/.test(attrs)) fmt.smallCaps = true;
      if (/vertical-align:\s*sup/.test(attrs)) fmt.sup = true;
      if (/vertical-align:\s*sub/.test(attrs)) fmt.sub = true;
      stack.push({ tag: tag, fmt: fmt, tabAfter: /csl-left-margin/.test(attrs) });
    }
    // trim leading/trailing spaces of the whole entry, and the space before a tab
    if (runs.length) {
      runs[0].text = runs[0].text.replace(/^\s+/, "");
      runs[runs.length - 1].text = runs[runs.length - 1].text.replace(/\s+$/, "");
      runs.forEach(function (r, i) { if (runs[i + 1] && runs[i + 1].text === "\t") r.text = r.text.replace(/\s+$/, ""); });
    }
    return runs.filter(function (r) { return r.text !== ""; });
  }

  function runsToText(runs) { return runs.map(function (r) { return r.text; }).join(""); }

  var api = { render: render, preview: preview, htmlToRuns: htmlToRuns, runsToText: runsToText };
  root.CPFormat = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof window !== "undefined" ? window : globalThis);
