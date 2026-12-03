import assert from "node:assert/strict";
import { BUILTIN_THEMES, LIGHT, THEME_KEYS, contrastRatio, isHex, parseThemeFile, resolveColors, themeToFile } from "./themes";

// built-in themes define every slot with valid colours
for (const th of BUILTIN_THEMES) for (const k of THEME_KEYS) assert.ok(isHex(th.colors[k]), `${th.id}.${k}`);

// missing / invalid slots fall back to the light theme
const partial = resolveColors({ colors: { bg: "#000000", ink: "red; background:url(x)" as string } });
assert.equal(partial.bg, "#000000");
assert.equal(partial.ink, LIGHT.ink);

// export -> import round trip keeps colours, always creates a fresh id
const file = themeToFile({ name: "Ocean", colors: { ...LIGHT, brand: "#0077aa" } });
const back = parseThemeFile(file)!;
assert.equal(back.name, "Ocean");
assert.equal(back.colors.brand, "#0077aa");
assert.ok(back.id.startsWith("c-"));

// untrusted files: wrong format, junk, injection attempts, nothing usable
assert.equal(parseThemeFile("not json"), null);
assert.equal(parseThemeFile(JSON.stringify({ format: "other", name: "x", colors: { bg: "#000000" } })), null);
assert.equal(parseThemeFile(JSON.stringify({ format: "moxarea-theme", name: "x", colors: { bg: "url(javascript:1)" } })), null);
const inj = parseThemeFile(JSON.stringify({ format: "moxarea-theme", name: "n", colors: { bg: "#112233", ink: "#12", bogus: "#000000" } }))!;
assert.deepEqual(Object.keys(inj.colors), ["bg"]);

// contrast helper: black on white is 21:1, identical colours are 1:1
assert.ok(Math.abs(contrastRatio("#000000", "#ffffff") - 21) < 0.01);
assert.equal(contrastRatio("#336699", "#336699"), 1);
assert.ok(contrastRatio(LIGHT.ink, LIGHT.bg) > 7); // default theme is readable
console.log("themes: all checks passed");
