// Lists every string passed to t("...") in src/ (AST based). Used by the i18n coverage test.
const ts = require("typescript");
const fs = require("fs");
const path = require("path");
function keys(dir = path.join(__dirname, "..", "src")) {
  const out = new Set();
  for (const f of fs.readdirSync(dir)) {
    if (!/\.(ts|tsx)$/.test(f) || /\.test\.ts$/.test(f) || f === "en.ts") continue;
    const src = fs.readFileSync(path.join(dir, f), "utf8");
    const sf = ts.createSourceFile(f, src, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
    const visit = (n) => {
      if (ts.isCallExpression(n) && n.expression.getText() === "t" && n.arguments[0] &&
          (ts.isStringLiteral(n.arguments[0]) || ts.isNoSubstitutionTemplateLiteral(n.arguments[0]))) out.add(n.arguments[0].text);
      ts.forEachChild(n, visit);
    };
    visit(sf);
  }
  return [...out].sort();
}
module.exports = { keys };
if (require.main === module) console.log(JSON.stringify(keys(), null, 1));
