// Pre-compile the app: transpile preview/app.jsx (JSX source) -> preview/app.js
// (plain JS shipped to the browser). Uses the vendored @babel/standalone in
// Node, so there are NO extra npm dependencies. Run via `npm run build`.
const fs = require("fs");
const path = require("path");
const Babel = require(path.join(__dirname, "babel.min.js"));
const src = fs.readFileSync(path.join(__dirname, "..", "preview", "app.jsx"), "utf8");
const { code } = Babel.transform(src, { presets: ["react"] });
fs.writeFileSync(path.join(__dirname, "..", "preview", "app.js"), code);
console.log("built preview/app.js (" + (code.length / 1024).toFixed(1) + " KB)");

// Serve the game at the site root (rval.typographic.com): the root index.html is a
// copy of preview/index.html with <base href="preview/"> so its relative asset paths
// (app.js, vendor/, assets/) still resolve into preview/. Old /preview/ links keep working.
const html = fs.readFileSync(path.join(__dirname, "..", "preview", "index.html"), "utf8");
if (!/<head>/i.test(html)) throw new Error("preview/index.html has no <head>");
fs.writeFileSync(
  path.join(__dirname, "..", "index.html"),
  html.replace(/<head>/i, '<head>\n  <base href="preview/" />')
);
console.log("built index.html (root copy of preview/index.html)");
