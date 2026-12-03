// Fails if any Persian text in src/ has no English translation, or a {placeholder} differs between the two.
const ts = require("typescript");
const fs = require("fs");
const path = require("path");
const dir = path.join(__dirname, "..", "src");
const LETTER = /[\u0621-\u064A\u067E\u0686\u0698\u06A9\u06AF\u06CC\u06C0\u0654]/; // Persian/Arabic letters (not digits)
const enSrc = fs.readFileSync(path.join(dir, "en.ts"), "utf8");
const en = JSON.parse(enSrc.slice(enSrc.indexOf("= {") + 2, enSrc.lastIndexOf("};") + 1));
const ALLOW = new Set(["فارسی"]); // the language's own name is shown as-is
const used = new Set();
const normalise = (s) => s.trim().replace(/\s+/g, " ");
for (const f of fs.readdirSync(dir)) {
  if (!/\.(ts|tsx)$/.test(f) || f === "en.ts" || f === "search.ts" || /\.test\.ts$/.test(f)) continue;
  const sf = ts.createSourceFile(f, fs.readFileSync(path.join(dir, f), "utf8"), ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
  const visit = (n) => {
    let text = null;
    if (ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) text = n.text;
    else if (ts.isJsxText(n)) text = normalise(n.text);
    else if (ts.isTemplateHead(n) || ts.isTemplateMiddle(n) || ts.isTemplateTail(n)) text = n.text;
    if (text && LETTER.test(text) && !ALLOW.has(text)) used.add(normalise(text));
    ts.forEachChild(n, visit);
  };
  visit(sf);
}
const missing = [...used].filter((k) => !(k in en));
const badPlaceholders = Object.entries(en).filter(([k, v]) => (k.match(/\{\w+\}/g) || []).sort().join() !== (v.match(/\{\w+\}/g) || []).sort().join());
const unused = Object.keys(en).filter((k) => !used.has(k) && LETTER.test(k));
if (unused.length) console.log(`note: ${unused.length} English entries not found as literals (fine if built dynamically):\n  ` + unused.join("\n  "));
if (missing.length || badPlaceholders.length) {
  if (missing.length) console.error("MISSING ENGLISH:\n  " + missing.join("\n  "));
  if (badPlaceholders.length) console.error("PLACEHOLDER MISMATCH:\n  " + badPlaceholders.map(([k]) => k).join("\n  "));
  process.exit(1);
}
console.log(`i18n: all ${used.size} Persian strings have English translations`);
