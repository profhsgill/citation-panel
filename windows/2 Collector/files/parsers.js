/* Copy of docs/js/parsers.js, written by tools/Pack-RefSmith.ps1. Edit the master, not this copy. */
/* Citation Panel - reference file parsers.
 * Turns RIS, PubMed/MEDLINE (.nbib), EndNote XML, BibTeX and EndNote tagged (.enw)
 * text into CSL-JSON items (the format the citation formatter uses).
 * Pure JavaScript: no Word or browser features, so it can be tested on its own.
 */
(function (root) {
  "use strict";

  var MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];

  // ---------------------------------------------------------------- helpers
  function clean(s) { return (s == null ? "" : String(s)).replace(/\s+/g, " ").trim(); }

  function decodeEntities(s) {
    return s.replace(/&#x([0-9a-f]+);/gi, function (_, h) { return String.fromCodePoint(parseInt(h, 16)); })
            .replace(/&#(\d+);/g, function (_, d) { return String.fromCodePoint(parseInt(d, 10)); })
            .replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&lt;/g, "<")
            .replace(/&gt;/g, ">").replace(/&amp;/g, "&");
  }

  function cleanDOI(s) {
    s = clean(s);
    var m = s.match(/10\.\d{4,9}\/\S+/);
    if (!m) return "";
    return m[0].replace(/[.,;]+$/, "");
  }

  function cleanTitle(t) {
    t = clean(t);
    if (/^\[.*\]\.?$/.test(t)) t = t.replace(/^\[/, "").replace(/\]\.?$/, "");   // MEDLINE translated titles
    if (/[^.]\.$/.test(t)) t = t.slice(0, -1);                                     // styles add their own period
    return t;
  }

  function expandPages(p) {
    p = clean(p).replace(/[\u2013\u2014]/g, "-").replace(/--+/g, "-");
    var m = p.match(/^(\d+)\s*-\s*(\d+)$/);
    if (m && m[2].length < m[1].length) p = m[1] + "-" + m[1].slice(0, m[1].length - m[2].length) + m[2];
    else if (m) p = m[1] + "-" + m[2];
    return p;
  }

  function monthIndex(tok) {
    var i = MONTHS.indexOf(String(tok).toLowerCase().slice(0, 3));
    return i >= 0 ? i + 1 : 0;
  }

  // "2007 Mar", "2026 May 5", "2007/03/01/", "2020-03", "March 5, 2020", "Mar" (+ year) -> [y, m, d]
  function parseDate(s, fallbackYear) {
    s = clean(s);
    var ym = s.match(/(^|\D)((1[5-9]|20)\d\d)(?!\d)/);
    var y = ym ? parseInt(ym[2], 10) : (fallbackYear ? parseInt(fallbackYear, 10) : 0);
    if (!y) return null;
    var parts = [y];
    var toks = s.replace(/[\/\-.,]/g, " ").split(/\s+/).filter(Boolean);
    var m = 0, d = 0, i;
    if (ym && toks[0] === ym[2]) {
      if (toks[1]) m = /^\d+$/.test(toks[1]) ? parseInt(toks[1], 10) : monthIndex(toks[1]);
      if (m && toks[2] && /^\d+$/.test(toks[2])) d = parseInt(toks[2], 10);
    } else {
      for (i = 0; i < toks.length; i++) {
        if (!/^\d+$/.test(toks[i])) { if (!m) m = monthIndex(toks[i]); }
        else if (toks[i] !== String(y) && !d && parseInt(toks[i], 10) <= 31) d = parseInt(toks[i], 10);
      }
      if (!m) d = 0;
    }
    if (m >= 1 && m <= 12) { parts.push(m); if (d >= 1 && d <= 31) parts.push(d); }
    return { "date-parts": [parts] };
  }

  // ------------------------------------------------------------------ names
  var CORP_WORDS = /\b(group|consortium|organi[sz]ation|association|society|committee|collaborat\w*|investigators|institute|council|network|agency|ministry|department|cent(er|re)|foundation|university|commission|board|bureau|panel|alliance|federation|academy|trialists)\b/i;
  var PARTICLES = ["van", "von", "de", "der", "den", "del", "della", "di", "da", "du", "la", "le", "dos", "das", "ten", "ter", "bin", "al", "el"];

  function givenFrom(g) {
    g = clean(g);
    if (/^[A-Z]{1,3}$/.test(g)) return g.split("").join(". ") + ".";            // "JA" -> "J. A."
    return g;
  }

  function parseName(raw) {
    var s = clean(raw);
    if (!s) return null;
    if (s.charAt(0) === "#") return { literal: s.slice(1) };
    if (s.indexOf(",") < 0 && (CORP_WORDS.test(s) || s.split(" ").length >= 6)) return { literal: s };
    if (s.indexOf(",") >= 0) {
      var parts = s.split(",").map(clean);
      var given = parts.length >= 3 && parts[2] ? parts[2] : parts[1] || "";
      var n = { family: parts[0], given: givenFrom(given) };
      if (parts.length >= 3 && parts[2]) n.suffix = parts[1];
      if (!n.given) delete n.given;
      return n;
    }
    var toks = s.split(" ");
    if (toks.length === 1) return { family: s };
    var last = toks[toks.length - 1];
    if (/^[A-Z]{1,3}$/.test(last)) return { family: toks.slice(0, -1).join(" "), given: givenFrom(last) };  // "Smith JA"
    var k = toks.length - 1;
    while (k > 1 && PARTICLES.indexOf(toks[k - 1]) >= 0) k--;
    return { family: toks.slice(k).join(" "), given: toks.slice(0, k).join(" ") };
  }

  // ------------------------------------------------------- journal abbreviations
  // NLM abbreviations have no periods ("Nat Biomed Eng"). ACS and RSC want "Nat. Biomed. Eng.".
  // A word gets a period unless it also appears, whole, in the full journal title.
  function dotAbbrev(abbr, full) {
    abbr = clean(abbr).replace(/\s*\((?:[A-Z][a-z]*\.?\s*)+\)$/, "");    // drop NLM place qualifiers like "(Camb)"
    if (!abbr || !full) return abbr;
    var fullWords = {};
    clean(full).toLowerCase().split(/[\s:,&\-\/()]+/).forEach(function (w) { if (w) fullWords[w] = true; });
    return abbr.split(" ").map(function (w) {
      if (!w || /\.$/.test(w) || fullWords[w.toLowerCase()] || !/[a-z]/i.test(w)) return w;   // no dot after "&", "+", numbers
      return w + ".";
    }).join(" ");
  }

  // ---------------------------------------------------- full journal names
  // PubMed stores full journal names in lower case ("Annals of epidemiology"). Store them capitalized
  // as titles ("Annals of Epidemiology"); small words stay lower case; words that already have
  // capitals inside (ACS, PLoS, eLife, mBio) are left alone.
  var SMALL = { a: 1, an: 1, and: 1, as: 1, at: 1, by: 1, de: 1, der: 1, des: 1, di: 1, du: 1, et: 1, "for": 1, from: 1,
    "in": 1, la: 1, le: 1, of: 1, on: 1, or: 1, the: 1, to: 1, und: 1, with: 1, y: 1 };
  var KEEP_LOWER = { npj: 1 };
  function journalTitleCase(name) {
    var words = clean(name).split(" ");
    return words.map(function (w, i) {
      return w.split("-").map(function (part, j) {
        var lead = (part.match(/^[("'\[]*/) || [""])[0], core = part.slice(lead.length);
        if (!core) return part;
        var low = core.toLowerCase();
        if (/[A-Z]/.test(core.slice(1)) || KEEP_LOWER[low]) return part;     // ACS, PLoS, eLife, mBio, npj
        if (i > 0 && j === 0 && SMALL[low.replace(/[^a-z]/g, "")] && !lead) return lead + low;
        return lead + core.charAt(0).toUpperCase() + core.slice(1);
      }).join("-");
    }).join(" ");
  }
  // NLM full names may carry a subtitle (" : official journal of ...") or a place ("(Cambridge, England)")
  function nlmJournal(name) {
    return clean(name).replace(/\s+:\s+.*$/, "")
      .replace(/\s*\(([^()]*)\)\s*$/, function (m, inner) {        // only places: "(Basel)", "(Cambridge, England)"
        return /,/.test(inner) || /^[A-Za-z.]+$/.test(inner) ? "" : m;
      });
  }

  // ------------------------------------------------------------ item builder
  function newItem(type) { return { type: type || "article-journal", author: [] }; }

  function set(item, key, value) {
    value = typeof value === "string" ? clean(value) : value;
    if (value === "" || value == null) return;
    if (item[key] == null || item[key] === "") item[key] = value;
  }

  function finalize(item) {
    if (item._authorsShort && (!item.author || item.author.length < item._authorsShort.length)) item.author = item._authorsShort;
    delete item._authorsShort;
    if (!item.author || !item.author.length) delete item.author;
    if (item.editor && !item.editor.length) delete item.editor;
    if (item.title) item.title = cleanTitle(item.title);
    if (!item.page && item._sp) item.page = item._ep && item._ep !== item._sp ? item._sp + "-" + item._ep : item._sp;
    delete item._sp; delete item._ep;
    if (item.page) item.page = expandPages(item.page);
    if (!item["container-title"] && item._secondary) item["container-title"] = item._secondary;
    if (item["container-title"] && /^article-(journal|magazine|newspaper)$/.test(item.type))
      item["container-title"] = journalTitleCase(item["container-title"]);
    if (!item.title && item._secondary && (item.type === "book" || item.type === "chapter")) {
      item.title = item._secondary; item.type = "book"; delete item["container-title"];
    }
    delete item._secondary;
    if (item.URL && /doi\.org\//i.test(item.URL)) { set(item, "DOI", cleanDOI(item.URL)); delete item.URL; }
    if (item.DOI) item.DOI = cleanDOI(item.DOI) || item.DOI;
    if (item._abbrNLM && !item["container-title-short"]) item["container-title-short"] = dotAbbrev(item._abbrNLM, item["container-title"]);
    if (item["container-title-short"])
      item["container-title-short"] = dotAbbrev(item["container-title-short"], item["container-title"]);
    if (!item["container-title-short"] && item.type === "article-journal" && /^\S+$/.test(item["container-title"] || ""))
      item["container-title-short"] = item["container-title"];          // one-word journals: "Immunology", "Science"
    if (!item.issued && item._year) item.issued = { "date-parts": [[parseInt(item._year, 10)]] };
    delete item._year;
    Object.keys(item).forEach(function (k) { if (item[k] === "" || item[k] == null) delete item[k]; });
    return item;
  }

  // ------------------------------------------------------------------- RIS
  var RIS_TYPES = { JOUR: "article-journal", JFULL: "article-journal", EJOUR: "article-journal", ABST: "article-journal",
    INPR: "article-journal", MGZN: "article-magazine", NEWS: "article-newspaper", BOOK: "book", EBOOK: "book",
    EDBOOK: "book", CHAP: "chapter", ECHAP: "chapter", CONF: "paper-conference", CPAPER: "paper-conference",
    RPRT: "report", THES: "thesis", ELEC: "webpage", WEB: "webpage", BLOG: "post-weblog", PAT: "patent",
    DATA: "dataset", STAND: "standard", GOVDOC: "report" };

  function parseRIS(text) {
    var items = [], item = null, tag = "", val = "";
    function flush() {
      if (!tag) return;
      if (tag === "TY") { if (item) items.push(finalize(item)); item = newItem(RIS_TYPES[val.toUpperCase()] || "document"); }
      else if (tag === "ER") { if (item) items.push(finalize(item)); item = null; }
      else if (item) risField(item, tag, val);
      tag = "";
    }
    text.split("\n").forEach(function (ln) {
      var m = ln.match(/^([A-Z][A-Z0-9])  -\s?(.*)$/);
      if (m) { flush(); tag = m[1]; val = m[2].trim(); }
      else if (tag && ln.trim()) val += (tag === "AB" ? "\n" : " ") + ln.trim();
    });
    flush();
    if (item) items.push(finalize(item));
    return items;
  }

  function risField(it, tag, v) {
    switch (tag) {
      case "AU": case "A1": var n = parseName(v); if (n) it.author.push(n); break;
      case "ED": case "A2":
        if (tag === "ED" || /^(book|chapter|paper-conference)$/.test(it.type)) {
          var e = parseName(v); if (e) (it.editor = it.editor || []).push(e);
        } break;
      case "TI": case "T1": case "CT": set(it, "title", v); break;
      case "T2": case "BT": set(it, "_secondary", v); break;
      case "JF": case "JO": set(it, "container-title", v); break;
      case "JA": case "J2": case "J1": set(it, "container-title-short", v); break;
      case "PY": case "Y1": case "DA":
        var d = parseDate(v);
        if (d && (!it.issued || d["date-parts"][0].length > it.issued["date-parts"][0].length)) it.issued = d;
        break;
      case "Y2": set(it, "accessed", parseDate(v)); break;        // RIS: date accessed
      case "VL": set(it, "volume", v); break;
      case "IS": set(it, "issue", v); break;
      case "SP": set(it, "_sp", v); break;
      case "EP": set(it, "_ep", v); break;
      case "DO": set(it, "DOI", cleanDOI(v)); break;
      case "UR": case "L2": set(it, "URL", v); break;
      case "PB": set(it, "publisher", v); break;
      case "CY": case "PP": set(it, "publisher-place", v); break;
      case "ET": set(it, "edition", v); break;
      case "SN": if (/^\d{4}-?\d{3}[\dX]/i.test(v)) set(it, "ISSN", v.split(/\s/)[0]); else set(it, "ISBN", v); break;
      case "AB": set(it, "abstract", v); break;
      case "KW": (it.keyword = it.keyword ? it.keyword + ", " : "") ; it.keyword += clean(v); break;
    }
  }

  // ------------------------------------------------------- PubMed / MEDLINE
  function parseMedline(text) {
    var items = [], item = null, tag = "", val = "";
    function flush() {
      if (!tag) return;
      if (tag === "PMID") { if (item) items.push(finalize(item)); item = newItem("article-journal"); set(item, "PMID", val); }
      else if (item) medField(item, tag, val);
      tag = "";
    }
    text.split("\n").forEach(function (ln) {
      var m = ln.match(/^([A-Z][A-Z0-9 ]{3})- (.*)$/);
      if (m) { flush(); tag = m[1].trim(); val = m[2].trim(); }
      else if (tag && /^\s{6}/.test(ln)) val += " " + ln.trim();
      else if (!ln.trim()) flush();
    });
    flush();
    if (item) items.push(finalize(item));
    return items;
  }

  function medField(it, tag, v) {
    var p;
    switch (tag) {
      case "TI": set(it, "title", v); break;
      case "BTI": set(it, "_secondary", v); it.type = "chapter"; break;
      case "FAU": var n = parseName(v); if (n) it.author.push(n); break;
      case "AU": var s = parseName(v); if (s) (it._authorsShort = it._authorsShort || []).push(s); break;
      case "CN": it.author.push({ literal: v }); (it._authorsShort = it._authorsShort || []).push({ literal: v }); break;
      case "FED": var e = parseName(v); if (e) (it.editor = it.editor || []).push(e); break;
      case "JT": set(it, "container-title", nlmJournal(v)); break;
      case "TA": set(it, "_abbrNLM", v); break;
      case "DP": set(it, "issued", parseDate(v)); break;
      case "VI": set(it, "volume", v); break;
      case "IP": set(it, "issue", v); break;
      case "PG": set(it, "page", v); break;
      case "LID": case "AID":
        p = v.indexOf("[doi]"); if (p > 0) set(it, "DOI", cleanDOI(v.slice(0, p))); break;
      case "PMC": set(it, "PMCID", v); break;
      case "IS": if (/\((Linking|Print|Electronic)\)/.test(v)) set(it, "ISSN", v.split(" ")[0]); break;
      case "AB": set(it, "abstract", v); break;
      case "PB": set(it, "publisher", v); break;
      case "OT": case "MH": (it.keyword = it.keyword ? it.keyword + ", " : ""); it.keyword += v.replace(/\*/g, ""); break;
    }
  }

  // ---------------------------------------------------------- EndNote XML
  var ENX_TYPES = { "journal article": "article-journal", "electronic article": "article-journal",
    "magazine article": "article-magazine", "newspaper article": "article-newspaper", "book": "book",
    "edited book": "book", "electronic book": "book", "book section": "chapter", "electronic book section": "chapter",
    "conference proceedings": "paper-conference", "conference paper": "paper-conference", "thesis": "thesis",
    "report": "report", "government document": "report", "web page": "webpage", "patent": "patent",
    "dataset": "dataset", "generic": "document" };

  function xmlText(s) { return clean(decodeEntities(String(s || "").replace(/<[^>]+>/g, " "))); }
  function xmlFirst(block, tagName) {
    var m = block.match(new RegExp("<" + tagName + "(?:\\s[^>]*)?>([\\s\\S]*?)</" + tagName + ">"));
    return m ? m[1] : "";
  }
  function xmlAll(block, tagName) {
    var re = new RegExp("<" + tagName + "(?:\\s[^>]*)?>([\\s\\S]*?)</" + tagName + ">", "g"), out = [], m;
    while ((m = re.exec(block))) out.push(m[1]);
    return out;
  }

  function parseEndNoteXML(text) {
    return xmlAll(text, "record").map(function (r) {
      var typeName = (r.match(/<ref-type[^>]*name="([^"]+)"/) || [])[1] || "";
      var it = newItem(ENX_TYPES[typeName.toLowerCase()] || "document");
      xmlAll(xmlFirst(r, "authors"), "author").forEach(function (a) { var n = parseName(xmlText(a)); if (n) it.author.push(n); });
      xmlAll(xmlFirst(r, "secondary-authors"), "author").forEach(function (a) {
        var n = parseName(xmlText(a)); if (n) (it.editor = it.editor || []).push(n);
      });
      var titles = xmlFirst(r, "titles"), per = xmlFirst(r, "periodical");
      set(it, "title", xmlText(xmlFirst(titles, "title")));
      set(it, "container-title", xmlText(xmlFirst(per, "full-title")));
      set(it, "_secondary", xmlText(xmlFirst(titles, "secondary-title")));
      set(it, "container-title-short", xmlText(xmlFirst(per, "abbr-1")) || xmlText(xmlFirst(titles, "alt-title")));
      var dates = xmlFirst(r, "dates"), year = xmlText(xmlFirst(dates, "year"));
      var pub = xmlText(xmlFirst(xmlFirst(dates, "pub-dates"), "date"));
      set(it, "issued", parseDate(pub, year) || parseDate(year));
      set(it, "accessed", parseDate(xmlText(xmlFirst(r, "access-date"))));
      set(it, "volume", xmlText(xmlFirst(r, "volume")));
      set(it, "issue", xmlText(xmlFirst(r, "number")));
      set(it, "page", xmlText(xmlFirst(r, "pages")));
      set(it, "edition", xmlText(xmlFirst(r, "edition")));
      set(it, "publisher", xmlText(xmlFirst(r, "publisher")));
      set(it, "publisher-place", xmlText(xmlFirst(r, "pub-location")));
      set(it, "DOI", cleanDOI(xmlText(xmlFirst(r, "electronic-resource-num"))));
      set(it, "abstract", xmlText(xmlFirst(r, "abstract")));
      var isn = xmlText(xmlFirst(r, "isbn")), issn = isn.match(/\d{4}-\d{3}[\dX]/i);
      if (issn && it.type !== "book") set(it, "ISSN", issn[0]); else set(it, "ISBN", isn.split(" ")[0]);
      var acc = xmlText(xmlFirst(r, "accession-num")), prov = xmlText(xmlFirst(r, "remote-database-provider"));
      if (/^\d{5,9}$/.test(acc) && /nlm|pubmed/i.test(prov + " " + xmlText(xmlFirst(r, "remote-database-name")))) set(it, "PMID", acc);
      ["custom2", "custom1", "custom3"].forEach(function (c) {
        var v = xmlText(xmlFirst(r, c)); if (/^PMC\d+$/.test(v)) set(it, "PMCID", v);
      });
      var url = xmlText(xmlFirst(xmlFirst(r, "related-urls"), "url"));
      set(it, "URL", url);
      var kws = xmlAll(xmlFirst(r, "keywords"), "keyword").map(xmlText).filter(Boolean);
      if (kws.length) it.keyword = kws.join(", ").replace(/\*/g, "");
      return finalize(it);
    });
  }

  // ---------------------------------------------------------------- BibTeX
  var BIB_TYPES = { article: "article-journal", book: "book", booklet: "book", inbook: "chapter",
    incollection: "chapter", inproceedings: "paper-conference", conference: "paper-conference",
    proceedings: "book", techreport: "report", report: "report", phdthesis: "thesis", mastersthesis: "thesis",
    thesis: "thesis", online: "webpage", electronic: "webpage", www: "webpage", patent: "patent", misc: "document" };
  var ACCENTS = { "'": "\u0301", "`": "\u0300", '"': "\u0308", "^": "\u0302", "~": "\u0303", "c": "\u0327", "v": "\u030C", "=": "\u0304", ".": "\u0307" };
  var LETTERS = { ss: "\u00DF", o: "\u00F8", O: "\u00D8", ae: "\u00E6", AE: "\u00C6", aa: "\u00E5", AA: "\u00C5", l: "\u0142", L: "\u0141", i: "i", j: "j" };

  function cleanLatex(s) {
    s = String(s)
      .replace(/\\([`'"^~=.])\s*\{?\\?([A-Za-z])\}?/g, function (_, a, l) { return (l + ACCENTS[a]).normalize("NFC"); })
      .replace(/\\([cv])\s*\{([A-Za-z])\}|\\([cv])\s+([A-Za-z])/g, function (_, a, l, a2, l2) { return ((l || l2) + ACCENTS[a || a2]).normalize("NFC"); })
      .replace(/\\(ss|o|O|ae|AE|aa|AA|l|L|i|j)\b\s?/g, function (_, c) { return LETTERS[c]; })
      .replace(/\\([&%_$#{}])/g, "$1")
      .replace(/\\[a-zA-Z]+\s*/g, "")
      .replace(/[{}]/g, "").replace(/~/g, " ")
      .replace(/---/g, "\u2014").replace(/--/g, "\u2013");
    return clean(s);
  }

  function matchBrace(s, i) {               // s[i] is "{" -> index of matching "}"
    for (var d = 0; i < s.length; i++) {
      if (s[i] === "{") d++;
      else if (s[i] === "}" && --d === 0) return i;
    }
    return -1;
  }

  function parseBibTeX(text) {
    var items = [], re = /@(\w+)\s*([{(])/g, m;
    while ((m = re.exec(text))) {
      var type = m[1].toLowerCase(), start = re.lastIndex - 1, end;
      if (m[2] === "{") end = matchBrace(text, start);
      else { end = text.indexOf(")", start); }
      if (end < 0) end = text.length;
      re.lastIndex = end + 1;
      if (/^(comment|string|preamble)$/.test(type)) continue;
      var body = text.slice(start + 1, end), comma = body.indexOf(",");
      if (comma < 0) continue;
      var it = newItem(BIB_TYPES[type] || "document");
      if (type === "phdthesis") it.genre = "PhD thesis";
      if (type === "mastersthesis") it.genre = "Master's thesis";
      var p = comma + 1;
      while (p < body.length) {
        var eq = body.indexOf("=", p);
        if (eq < 0) break;
        var name = body.slice(p, eq).replace(/[\s,]/g, "").toLowerCase(), v;
        p = eq + 1;
        while (/\s/.test(body[p])) p++;
        if (body[p] === "{") { var e = matchBrace(body, p); if (e < 0) e = body.length; v = body.slice(p + 1, e); p = e + 1; }
        else if (body[p] === '"') {
          var q = p + 1, depth = 0;
          for (; q < body.length; q++) { if (body[q] === "{") depth++; else if (body[q] === "}") depth--; else if (body[q] === '"' && depth <= 0) break; }
          v = body.slice(p + 1, q); p = q + 1;
        } else { var c = body.indexOf(",", p); if (c < 0) c = body.length; v = body.slice(p, c).trim(); p = c; }
        bibField(it, name, v);
        var nc = body.indexOf(",", p);
        if (nc < 0) break;
        p = nc + 1;
      }
      items.push(finalize(it));
    }
    return items;
  }

  function bibNames(raw) {
    var out = [], depth = 0, startAt = 0, s = clean(raw);
    for (var i = 0; i < s.length; i++) {
      if (s[i] === "{") depth++; else if (s[i] === "}") depth--;
      else if (depth === 0 && s.substr(i, 5).toLowerCase() === " and ") { out.push(s.slice(startAt, i)); startAt = i + 5; i += 4; }
    }
    out.push(s.slice(startAt));
    return out.map(function (n) {
      n = n.trim();
      if (!n || n.toLowerCase() === "others") return null;
      if (n[0] === "{" && matchBrace(n, 0) === n.length - 1) return { literal: cleanLatex(n) };
      return parseName(cleanLatex(n));
    }).filter(Boolean);
  }

  function bibField(it, name, raw) {
    if (name === "author") { it.author = it.author.concat(bibNames(raw)); return; }
    if (name === "editor") { it.editor = (it.editor || []).concat(bibNames(raw)); return; }
    var v = name === "pages" ? cleanLatex(raw.replace(/--+/g, "-")) : cleanLatex(raw);
    switch (name) {
      case "title": set(it, "title", v); break;
      case "journal": case "journaltitle": set(it, "container-title", v); break;
      case "shortjournal": set(it, "container-title-short", v); break;
      case "booktitle": case "maintitle": set(it, "_secondary", v); break;
      case "year": set(it, "_year", (v.match(/\d{4}/) || [""])[0]); break;
      case "month":
        var mi = /^\d+$/.test(v) ? parseInt(v, 10) : monthIndex(v);
        if (mi) it._month = mi; break;
      case "date": set(it, "issued", parseDate(v)); break;
      case "volume": set(it, "volume", v); break;
      case "number": case "issue": set(it, "issue", v); break;
      case "pages": set(it, "page", v); break;
      case "doi": set(it, "DOI", cleanDOI(v)); break;
      case "url": set(it, "URL", v); break;
      case "publisher": case "school": case "institution": case "organization": set(it, "publisher", v); break;
      case "address": case "location": set(it, "publisher-place", v); break;
      case "edition": set(it, "edition", v); break;
      case "isbn": set(it, "ISBN", v); break;
      case "issn": set(it, "ISSN", v); break;
      case "pmid": set(it, "PMID", v); break;
      case "abstract": set(it, "abstract", v); break;
    }
    if (it._year && !it.issued) {
      var parts = [parseInt(it._year, 10)];
      if (it._month) parts.push(it._month);
      it.issued = { "date-parts": [parts] }; delete it._year; delete it._month;
    } else if (it._month && it.issued && it.issued["date-parts"][0].length === 1) {
      it.issued["date-parts"][0].push(it._month); delete it._month;
    }
  }

  // ----------------------------------------------------- EndNote tagged (.enw)
  var ENW_TYPES = ENX_TYPES;
  function parseEndNoteTagged(text) {
    var items = [], it = null, tag = "", val = "";
    function close() { if (it) { delete it._month; items.push(finalize(it)); } it = null; }
    function flush() {
      if (!tag) return;
      if (tag === "0") { close(); it = newItem(ENW_TYPES[val.toLowerCase()] || "document"); tag = ""; return; }
      if (!it) it = newItem("article-journal");
      switch (tag) {
        case "A": var n = parseName(val); if (n) it.author.push(n); break;
        case "E": var e = parseName(val); if (e) (it.editor = it.editor || []).push(e); break;
        case "T": set(it, "title", val); break;
        case "J": set(it, "container-title", val); break;
        case "B": set(it, "_secondary", val); break;
        case "D": case "8": set(it, "issued", parseDate(val)); break;
        case "V": set(it, "volume", val); break;
        case "N": set(it, "issue", val); break;
        case "P": set(it, "page", val); break;
        case "R": set(it, "DOI", cleanDOI(val)); break;
        case "U": set(it, "URL", val); break;
        case "I": set(it, "publisher", val); break;
        case "C": set(it, "publisher-place", val); break;
        case "7": set(it, "edition", val); break;
        case "@": set(it, "ISSN", val); break;
        case "X": set(it, "abstract", val); break;
        case "M": if (/^\d{5,9}$/.test(val)) set(it, "PMID", val); break;
      }
      tag = "";
    }
    text.split("\n").forEach(function (ln) {
      var m = ln.match(/^%(.) (.*)$/);
      if (m) { flush(); tag = m[1]; val = m[2].trim(); }
      else if (!ln.trim()) { flush(); close(); }
      else if (tag) val += " " + ln.trim();
    });
    flush(); close();
    return items;
  }

  // ------------------------------------------------------------- detection
  function detect(text) {
    var t = "\n" + text;
    if (/<records>|<record>[\s\S]*<ref-type/.test(text)) return "endnote-xml";
    if (/\nPMID- /.test(t)) return "medline";
    if (/\nTY  -/.test(t)) return "ris";
    if (/\n%0 |\n%T /.test(t)) return "enw";
    if (/@\w+\s*[{(]/.test(text)) return "bibtex";
    return "";
  }

  function parseAny(text) {
    text = String(text || "").replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n");
    var format = detect(text), items = [];
    if (format === "endnote-xml") items = parseEndNoteXML(text);
    else if (format === "medline") items = parseMedline(text);
    else if (format === "ris") items = parseRIS(text);
    else if (format === "enw") items = parseEndNoteTagged(text);
    else if (format === "bibtex") items = parseBibTeX(text);
    items = items.filter(function (it) { return it.title || it.DOI || it.PMID; });
    items.forEach(function (it) { it._format = format; });
    return { format: format, items: items };
  }

  // --------------------------------------------------- Crossref (DOI lookup)
  // Crossref's types -> RefSmith's: anything not listed is Other ("document")
  var CROSSREF_TYPES = {
    "journal-article": "article-journal",
    "book": "book", "edited-book": "book", "monograph": "book", "reference-book": "book",
    "book-chapter": "chapter", "book-section": "chapter", "book-part": "chapter", "reference-entry": "chapter",
    "proceedings-article": "paper-conference", "report": "report", "dissertation": "thesis"
  };
  // Crossref keeps some text with web marks (<i>, <b>, <sup>) and codes ("&amp;" for "&"): taken out here
  var CR_NAMED = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", ndash: "\u2013", mdash: "\u2014" };
  function crText(s) {
    if (s === undefined || s === null) return s;
    s = String(s).replace(/<[^>]*>/g, "");
    for (var n = 0; n < 2; n++) {   // twice: "&amp;amp;" happens
      s = s.replace(/&#(\d+);/g, function (m, d) { return String.fromCharCode(+d); })
           .replace(/&#x([0-9a-f]+);/gi, function (m, h) { return String.fromCharCode(parseInt(h, 16)); })
           .replace(/&([a-z]+);/gi, function (m, w) { var c = CR_NAMED[w.toLowerCase()]; return c === undefined ? m : c; });
    }
    return s.replace(/\s+/g, " ").replace(/^\s+|\s+$/g, "");
  }
  function crossrefPeople(list) {
    var out = [];
    (list || []).forEach(function (a) {
      if (a && a.family) out.push(a.given ? { family: crText(a.family), given: crText(a.given) } : { family: crText(a.family) });
      else if (a && a.name) out.push({ literal: crText(a.name) });
    });
    return out;
  }
  function fromCrossref(msg) {
    var type = CROSSREF_TYPES[msg.type] || "document";
    var it = newItem(type);
    it.author = crossrefPeople(msg.author);
    var eds = crossrefPeople(msg.editor); if (eds.length) it.editor = eds;
    set(it, "title", crText((msg.title || [])[0]));
    var ct = (msg["container-title"] || []).map(crText).filter(function (x) { return clean(x); });
    if (type === "book") {
      set(it, "collection-title", ct[0]);                  // a book's container is its series
    } else if (type === "chapter") {
      set(it, "container-title", ct[ct.length - 1]);       // [series, book title]: the book is the last
      if (ct.length > 1) set(it, "collection-title", ct[0]);
    } else if (type === "paper-conference") {
      set(it, "container-title", ct[0] || (msg.event && crText(msg.event.name)));
    } else if (type !== "thesis" && type !== "report") {
      set(it, "container-title", ct[0]);
    }
    if (type === "article-journal") set(it, "container-title-short", crText((msg["short-container-title"] || [])[0]));
    var ji = msg["journal-issue"] || {};
    // the first date that has a year (a thesis's year is when it was approved)
    [msg["published-print"], ji["published-print"], ji["published-online"], msg.issued, msg.approved].some(function (d) {
      var dp = d && d["date-parts"];
      if (dp && dp[0] && dp[0][0]) { it.issued = { "date-parts": [dp[0]] }; return true; }
      return false;
    });
    set(it, "volume", msg.volume); set(it, "issue", msg.issue);
    set(it, "page", msg.page || msg["article-number"]);
    set(it, "DOI", msg.DOI);
    var inst = (msg.institution || [])[0] || {};
    if (type === "thesis") {
      set(it, "publisher", crText(inst.name || msg.publisher));    // the university
      set(it, "publisher-place", (inst.place || [])[0]);
      var deg = clean(crText((msg.degree || [])[0]));
      if (deg) set(it, "genre", /thesis|dissertation/i.test(deg) ? deg : deg + " Thesis");
    } else {
      set(it, "publisher", crText(msg.publisher));
    }
    set(it, "publisher-place", msg["publisher-location"]);
    if (type === "paper-conference" && msg.event) set(it, "publisher-place", msg.event.location);
    if (type === "book" || type === "chapter") set(it, "ISBN", (msg.ISBN || [])[0]);
    set(it, "ISSN", (msg.ISSN || [])[0]);
    it._format = "crossref";
    return finalize(it);
  }

  // ------------------------------------------------------ duplicate merging
  function normTitle(t) { return clean(t).toLowerCase().replace(/[^a-z0-9]/g, ""); }
  function keysOf(it) {
    var k = [];
    if (it.DOI) k.push("doi:" + it.DOI.toLowerCase());
    if (it.PMID) k.push("pmid:" + it.PMID);
    var nt = normTitle(it.title);
    if (nt.length > 15) k.push("title:" + nt + ":" + (((it.issued || {})["date-parts"] || [[""]])[0][0] || ""));
    return k;
  }
  // Adds whatever the existing record lacks. Returns the list of fields filled in.
  function mergeInto(existing, incoming) {
    var filled = [];
    Object.keys(incoming).forEach(function (k) {
      if (k.charAt(0) === "_" || k === "id") return;
      var cur = existing[k], inc = incoming[k];
      if (cur == null || cur === "" || (Array.isArray(cur) && !cur.length)) { existing[k] = inc; filled.push(k); }
      else if (k === "issued" && inc["date-parts"][0].length > cur["date-parts"][0].length &&
               inc["date-parts"][0][0] === cur["date-parts"][0][0]) { existing[k] = inc; filled.push(k); }
    });
    return filled;
  }

  // ================================================================ reference types and their fields
  // ONE list for every RefSmith form: the Word panel, the Windows collector and the Mac collector. Change it here only.
  // A field: [key, label, options]. Keys are the reference's own field names (author and editor: one per line,
  // "Family, Given"; year and month: the date published; accessed: a full date).
  // options: must (the reference needs it), hint (shown inside the empty box; the Word panel shows it after the label),
  //   lines (a box of several lines), half (the Word panel puts it beside the next one), more (the Word panel puts it
  //   under "More fields"), abbrHint (the Word panel shows its journal-abbreviation hint after it)
  // mustOne: fields of which one is enough (book: authors or editors), with the label the "missing" note uses.
  var NAMES_HINT = "One per line: Family, Given";
  var REF_TYPES = [
    { type: "article-journal", label: "Journal article", fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Authors", { must: 1, lines: 3, hint: NAMES_HINT }],
      ["container-title", "Journal", { must: 1 }], ["container-title-short", "Journal abbreviation", { hint: "e.g. J. Am. Chem. Soc.", abbrHint: 1 }],
      ["year", "Year", { must: 1, half: 1 }], ["month", "Month", { half: 1, hint: "1-12" }], ["volume", "Volume", { must: 1, half: 1 }],
      ["issue", "Issue", { half: 1 }], ["page", "Pages / article no.", { must: 1, half: 1 }], ["DOI", "DOI", { half: 1 }],
      ["PMID", "PMID", { half: 1 }], ["publisher", "Publisher", { more: 1 }], ["URL", "URL", { more: 1 }]] },
    { type: "book", label: "Book", mustOne: [["author|editor", "Authors or Editors"]], fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Authors", { lines: 3, hint: NAMES_HINT }], ["editor", "Editors", { lines: 2, hint: NAMES_HINT }],
      ["publisher", "Publisher", { must: 1, half: 1 }], ["publisher-place", "Place", { half: 1 }], ["year", "Year", { must: 1, half: 1 }],
      ["month", "Month", { half: 1, hint: "1-12" }], ["edition", "Edition", { half: 1 }], ["collection-title", "Series", { half: 1 }],
      ["ISBN", "ISBN", { half: 1 }], ["DOI", "DOI", { half: 1 }], ["URL", "URL", { more: 1 }]] },
    { type: "chapter", label: "Book chapter", fields: [
      ["title", "Chapter title", { must: 1, lines: 2 }], ["author", "Authors", { must: 1, lines: 3, hint: NAMES_HINT }],
      ["editor", "Editors", { lines: 2, hint: NAMES_HINT }], ["container-title", "Book title", { must: 1 }], ["collection-title", "Series", {}],
      ["publisher", "Publisher", { must: 1, half: 1 }], ["publisher-place", "Place", { half: 1 }], ["year", "Year", { must: 1, half: 1 }],
      ["month", "Month", { half: 1, hint: "1-12" }], ["page", "Pages", { half: 1 }], ["edition", "Edition", { half: 1 }],
      ["DOI", "DOI", { half: 1 }], ["ISBN", "ISBN", { half: 1 }], ["URL", "URL", { more: 1 }]] },
    { type: "paper-conference", label: "Conference paper", fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Authors", { must: 1, lines: 3, hint: NAMES_HINT }],
      ["editor", "Editors", { lines: 2, hint: NAMES_HINT }], ["container-title", "Conference or proceedings", { must: 1 }],
      ["publisher", "Publisher", { half: 1 }], ["publisher-place", "Place", { half: 1 }], ["year", "Year", { must: 1, half: 1 }],
      ["month", "Month", { half: 1, hint: "1-12" }], ["page", "Pages", { half: 1 }], ["DOI", "DOI", { half: 1 }],
      ["ISBN", "ISBN", { half: 1 }], ["URL", "URL", { more: 1 }]] },
    { type: "report", label: "Report", fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Authors or organisation", { must: 1, lines: 3, hint: NAMES_HINT + ", or an organisation" }],
      ["publisher", "Institution", { must: 1, half: 1 }], ["publisher-place", "Place", { half: 1 }], ["year", "Year", { must: 1, half: 1 }],
      ["month", "Month", { half: 1, hint: "1-12" }], ["number", "Report number", { half: 1 }], ["DOI", "DOI", { half: 1 }], ["URL", "URL", {}]] },
    { type: "thesis", label: "Thesis", fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Author", { must: 1, lines: 2, hint: NAMES_HINT }],
      ["publisher", "University", { must: 1, half: 1 }], ["publisher-place", "Place", { half: 1 }], ["year", "Year", { must: 1, half: 1 }],
      ["month", "Month", { half: 1, hint: "1-12" }], ["genre", "Thesis type", { must: 1, half: 1, hint: "e.g. Ph.D. Thesis" }],
      ["DOI", "DOI", { half: 1 }], ["URL", "URL", {}]] },
    { type: "webpage", label: "Web page", fields: [
      ["title", "Page title", { must: 1, lines: 2 }], ["author", "Authors or organisation", { lines: 3, hint: NAMES_HINT + ", or an organisation" }],
      ["container-title", "Website", { hint: "e.g. WHO" }], ["URL", "URL", { must: 1 }], ["accessed", "Accessed", { must: 1, half: 1 }],
      ["year", "Year published", { half: 1 }], ["month", "Month published", { more: 1, hint: "1-12" }], ["DOI", "DOI", { more: 1 }]] },
    { type: "patent", label: "Patent", fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Authors", { lines: 3, hint: NAMES_HINT }],
      ["year", "Year", { must: 1, half: 1 }], ["month", "Month", { half: 1, hint: "1-12" }], ["publisher", "Publisher", { half: 1 }],
      ["DOI", "DOI", { half: 1 }], ["URL", "URL", {}], ["container-title", "Journal / book / website", { more: 1 }]] },
    { type: "dataset", label: "Dataset", fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Authors", { lines: 3, hint: NAMES_HINT }],
      ["year", "Year", { must: 1, half: 1 }], ["month", "Month", { half: 1, hint: "1-12" }], ["publisher", "Publisher", { half: 1 }],
      ["DOI", "DOI", { half: 1 }], ["URL", "URL", {}], ["container-title", "Journal / book / website", { more: 1 }]] },
    { type: "document", label: "Other", fields: [
      ["title", "Title", { must: 1, lines: 2 }], ["author", "Authors", { lines: 3, hint: NAMES_HINT }],
      ["container-title", "Published in", {}], ["year", "Year", { must: 1, half: 1 }], ["month", "Month", { half: 1, hint: "1-12" }],
      ["publisher", "Publisher", { half: 1 }], ["DOI", "DOI", { half: 1 }], ["URL", "URL", {}]] }
  ];
  function copy(x) { return JSON.parse(JSON.stringify(x)); }
  // every type: [{type, label, fields: [{key, label, must, hint, lines, half, more, abbrHint}]}]
  function refTypes() {
    return REF_TYPES.map(function (t) {
      return { type: t.type, label: t.label, fields: t.fields.map(function (f) { var o = copy(f[2]); o.key = f[0]; o.label = f[1]; return o; }) };
    });
  }
  // one type (a type the list does not have: Other's fields)
  function refType(type) {
    var all = refTypes();
    for (var i = 0; i < all.length; i++) if (all[i].type === type) return all[i];
    return all[all.length - 1];
  }
  // a type's must fields: [{keys: ["author", "editor"], label}] (one of the keys is enough)
  function mustsOf(type) {
    var t = refType(type), out = [], raw = null;
    for (var i = 0; i < REF_TYPES.length; i++) if (REF_TYPES[i].type === t.type) raw = REF_TYPES[i];
    t.fields.forEach(function (f) { if (f.must) out.push({ keys: [f.key], label: f.label }); });
    (raw.mustOne || []).forEach(function (m) {
      // placed where its first field is
      var at = 0; t.fields.forEach(function (f, i) { if (f.key === m[0].split("|")[0]) at = i; });
      var before = out.filter(function (o) { return t.fields.map(function (f) { return f.key; }).indexOf(o.keys[0]) < at; }).length;
      out.splice(before, 0, { keys: m[0].split("|"), label: m[1] });
    });
    return out;
  }

  // When a reference was added to a library: one field (_collected, ISO time) for the Word panel and both collectors.
  function stampAdded(it) { it._collected = new Date().toISOString(); return it; }
  function addedTime(it) { var t = Date.parse((it && it._collected) || ""); return isNaN(t) ? 0 : t; }

  var api = { parseAny: parseAny, detect: detect, parseName: parseName, parseDate: parseDate,
    dotAbbrev: dotAbbrev, cleanDOI: cleanDOI, fromCrossref: fromCrossref, keysOf: keysOf,
    mergeInto: mergeInto, expandPages: expandPages,
    journalTitleCase: journalTitleCase, nlmJournal: nlmJournal,
    stampAdded: stampAdded, addedTime: addedTime, refTypes: refTypes, refType: refType, mustsOf: mustsOf };
  root.CPParsers = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof window !== "undefined" ? window : globalThis);
