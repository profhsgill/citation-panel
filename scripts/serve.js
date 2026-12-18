// Serves the docs/ folder at https://localhost:3000 for testing in Word.
// Uses Microsoft's trusted development certificate (installed on first run).
const https = require("https");
const fs = require("fs");
const path = require("path");
const devCerts = require("office-addin-dev-certs");

const ROOT = path.join(__dirname, "..", "docs");
const PORT = 3000;
const TYPES = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css",
  ".json": "application/json", ".png": "image/png", ".svg": "image/svg+xml", ".xml": "application/xml",
  ".csl": "application/xml", ".ico": "image/x-icon" };

devCerts.getHttpsServerOptions().then((options) => {
  https.createServer(options, (req, res) => {
    let urlPath = decodeURIComponent(req.url.split("?")[0]);
    if (urlPath.endsWith("/")) urlPath += "index.html";
    const file = path.join(ROOT, urlPath);
    if (!file.startsWith(ROOT)) { res.writeHead(403); return res.end(); }
    fs.readFile(file, (err, data) => {
      if (err) { res.writeHead(404); return res.end("Not found: " + urlPath); }
      res.writeHead(200, { "Content-Type": TYPES[path.extname(file).toLowerCase()] || "application/octet-stream",
                           "Cache-Control": "no-store" });   // always serve the latest edit
      res.end(data);
    });
  }).listen(PORT, () => {
    console.log("Panel served from docs/ at https://localhost:" + PORT + "/index.html");
    console.log("Keep this window open while testing. Ctrl+C to stop.");
  });
}).catch((e) => { console.error("Could not get the development certificate:", e.message); process.exit(1); });
