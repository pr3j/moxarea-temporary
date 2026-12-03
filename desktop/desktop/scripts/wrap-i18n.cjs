// One-off codemod: wraps Persian UI strings inside functions with t("..."), using the TypeScript AST.
// Module-level strings are only reported (they would be evaluated before the language is known).
const ts = require("typescript");
const fs = require("fs");
const PERS = /[\u0600-\u06FF]/;
const files = process.argv.slice(2);
const report = [];
for (const file of files) {
  const src = fs.readFileSync(file, "utf8");
  const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
  const edits = [];
  const insideFn = (n) => {
    for (let p = n.parent; p; p = p.parent)
      if (ts.isFunctionLike(p)) return true;
    return false;
  };
  const inTCall = (n) => n.parent && ts.isCallExpression(n.parent) && n.parent.expression.getText() === "t";
  const visit = (n) => {
    if (ts.isJsxText(n) && PERS.test(n.text)) {
      const raw = n.getText();
      const lead = raw.match(/^\s*/)[0], trail = raw.match(/\s*$/)[0];
      const key = raw.trim().replace(/\s+/g, " ");
      if (key && insideFn(n)) edits.push([n.getStart(), n.getEnd(), `${lead}{t(${JSON.stringify(key)})}${trail}`]);
      else report.push(`${file}: module-level JSX text: ${key}`);
    } else if ((ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) && PERS.test(n.text) && !inTCall(n)) {
      if (ts.isImportDeclaration(n.parent) || ts.isPropertyAssignment(n.parent) && n.parent.name === n) { /* skip keys/imports */ }
      else if (!insideFn(n)) report.push(`${file}:${sf.getLineAndCharacterOfPosition(n.getStart()).line + 1}: module-level string: ${n.text}`);
      else {
        const call = `t(${JSON.stringify(n.text)})`;
        edits.push([n.getStart(), n.getEnd(), ts.isJsxAttribute(n.parent) ? `{${call}}` : call]);
      }
    } else if (ts.isTemplateExpression(n) && n.getText().split("").some((c) => PERS.test(c))) {
      report.push(`${file}:${sf.getLineAndCharacterOfPosition(n.getStart()).line + 1}: template: ${n.getText().slice(0, 90)}`);
    }
    ts.forEachChild(n, visit);
  };
  visit(sf);
  edits.sort((a, b) => b[0] - a[0]);
  let out = src;
  for (const [s, e, r] of edits) out = out.slice(0, s) + r + out.slice(e);
  if (edits.length && !/from "\.\/i18n"/.test(out)) {
    out = out.replace(/^(import [^\n]*\n)/, `$1import { t, useI18n } from "./i18n";\n`);
  }
  fs.writeFileSync(file, out);
  console.log(`${file}: wrapped ${edits.length}`);
}
console.log("\nNEEDS MANUAL FIX:\n" + report.join("\n"));
