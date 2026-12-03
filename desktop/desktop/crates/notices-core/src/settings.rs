//! App settings, remembered between runs in `settings.json` (plain file, readable before unlock,
//! so it must never hold anything sensitive: language, theme colours, tray/startup behaviour...).

use crate::{Error, Result};
use serde_json::{json, Map, Value};
use std::path::Path;

/// Colour slots of a theme. Values are `#rrggbb` only (imported files are untrusted).
pub const THEME_KEYS: [&str; 12] = [
    "bg", "card", "line", "ink", "muted", "brand", "onBrand", "danger", "dangerBg", "warn", "soon", "hover",
];

/// Editable slots of the optional high-contrast overlay (layered on top of any theme).
pub const HC_KEYS: [&str; 6] = ["line", "ink", "muted", "bg", "card", "brand"];

#[derive(Clone, Debug, PartialEq)]
pub struct Settings {
    pub language: String,        // "fa" | "en"
    pub theme_id: String,        // applied theme: built-in id or a custom theme id
    pub custom_themes: Vec<Value>, // [{id, name, colors:{...}}]
    pub startup: String,         // "off" | "normal" | "tray"  (only one can be active)
    pub close_to_tray: bool,
    pub minimize_to_tray: bool,
    pub page_size: u32,          // case rows per page in the list (5..200)
    pub reminders_while_locked: bool, // keep the tray colour working while the vault is locked
    pub dock_side: String,       // "left" | "right": which edge the vertical dock sits on
    pub panel_side: String,      // "left" | "right": which edge the case list / filters / search panel sits on
    pub high_contrast: bool,     // stronger edges, layered on top of the active theme
    pub hc_colors: Map<String, Value>, // high-contrast colour group (HC_KEYS, #rrggbb)
    pub font_weight: u32,        // Dana variable-font weight for body text (100..900)
    pub font_title: u32,         // Dana weight for titles (100..900)
    pub font_subtitle: u32,      // Dana weight for subtitles and labels (100..900)
    pub font_button: u32,        // Dana weight for buttons (100..900)
    pub search_position: String, // "top" | "bottom": sticky search bar placement in the case panel
    pub panel_width: u32,        // px width of the case list panel (drag handle), 240..760
    pub list_columns: u32,       // columns in the case list / notes grids: 0 = auto, else 1..3
    pub fonts: Vec<Value>,       // imported user fonts [{id, family, file}] (ttf/otf/woff/woff2)
    pub font_title_family: String,  // "" = bundled Dana; else a font id from `fonts`
    pub font_text_family: String,
    pub font_button_family: String,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            language: "fa".into(),
            theme_id: "light".into(),
            custom_themes: vec![],
            startup: "off".into(),
            close_to_tray: false,
            minimize_to_tray: false,
            page_size: 20,
            reminders_while_locked: true,
            dock_side: "right".into(),
            panel_side: "right".into(),
            high_contrast: false,
            hc_colors: Map::new(),
            font_weight: 400,
            font_title: 800,
            font_subtitle: 600,
            font_button: 600,
            search_position: "top".into(),
            panel_width: 340,
            list_columns: 0,
            fonts: vec![],
            font_title_family: String::new(),
            font_text_family: String::new(),
            font_button_family: String::new(),
        }
    }
}

fn valid_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

fn valid_hex(s: &str) -> bool {
    s.len() == 7 && s.starts_with('#') && s[1..].chars().all(|c| c.is_ascii_hexdigit())
}

/// Keeps only well-formed themes: safe id, short name, known colour keys with `#rrggbb` values.
fn clean_theme(v: &Value) -> Option<Value> {
    let id = v.get("id")?.as_str()?;
    let name = v.get("name")?.as_str()?.trim();
    if !valid_id(id) || name.is_empty() || name.chars().count() > 60 {
        return None;
    }
    let mut colors = Map::new();
    for k in THEME_KEYS {
        if let Some(c) = v.get("colors").and_then(|c| c.get(k)).and_then(Value::as_str) {
            if valid_hex(c) {
                colors.insert(k.to_string(), json!(c));
            }
        }
    }
    Some(json!({ "id": id, "name": name, "colors": colors }))
}

fn clean_themes(v: &Value) -> Option<Vec<Value>> {
    let arr = v.as_array()?;
    let mut out: Vec<Value> = Vec::new();
    for t in arr.iter().take(50) {
        if let Some(c) = clean_theme(t) {
            if !out.iter().any(|o| o["id"] == c["id"]) {
                out.push(c);
            }
        }
    }
    Some(out)
}

/// User fonts: safe id, short family name, `id.ext` file name inside the fonts dir.
fn clean_fonts(v: &Value) -> Option<Vec<Value>> {
    let arr = v.as_array()?;
    let mut out: Vec<Value> = Vec::new();
    for f in arr.iter().take(100) {
        let id = f.get("id").and_then(Value::as_str).unwrap_or("");
        let family = f.get("family").and_then(Value::as_str).unwrap_or("").trim();
        let file = f.get("file").and_then(Value::as_str).unwrap_or("");
        let file_ok = ["ttf", "otf", "woff", "woff2"]
            .iter()
            .any(|e| file.ends_with(&format!(".{e}")) && !file.contains(['/', '\\']) && file.len() < 80);
        if !valid_id(id) || family.is_empty() || family.chars().count() > 60 || !file_ok {
            continue;
        }
        if !out.iter().any(|o| o["id"] == id) {
            out.push(json!({ "id": id, "family": family, "file": file }));
        }
    }
    Some(out)
}

fn family_or_empty(v: &Value, fonts: &[Value]) -> Option<String> {
    let s = v.as_str()?;
    if s.is_empty() {
        return Some(String::new());
    }
    if valid_id(s) && fonts.iter().any(|f| f["id"] == s) {
        return Some(s.to_string());
    }
    None
}

impl Settings {
    /// Applies the keys of `patch` that are valid; invalid or unknown keys are ignored.
    pub fn apply_patch(&mut self, patch: &Value) {
        let Some(m) = patch.as_object() else { return };
        for (k, v) in m {
            match (k.as_str(), v) {
                ("language", Value::String(s)) if s == "fa" || s == "en" => self.language = s.clone(),
                ("theme_id", Value::String(s)) if valid_id(s) => self.theme_id = s.clone(),
                ("custom_themes", v) => {
                    if let Some(t) = clean_themes(v) {
                        self.custom_themes = t;
                    }
                }
                ("startup", Value::String(s)) if ["off", "normal", "tray"].contains(&s.as_str()) => {
                    self.startup = s.clone()
                }
                ("close_to_tray", Value::Bool(b)) => self.close_to_tray = *b,
                ("minimize_to_tray", Value::Bool(b)) => self.minimize_to_tray = *b,
                ("page_size", Value::Number(n)) => {
                    if let Some(m) = n.as_u64() {
                        self.page_size = m.clamp(5, 200) as u32;
                    }
                },
                ("reminders_while_locked", Value::Bool(b)) => self.reminders_while_locked = *b,
                ("dock_side", Value::String(s)) if s == "left" || s == "right" => self.dock_side = s.clone(),
                ("panel_side", Value::String(s)) if s == "left" || s == "right" => self.panel_side = s.clone(),
                ("high_contrast", Value::Bool(b)) => self.high_contrast = *b,
                ("hc_colors", v) => {
                    if let Some(m) = v.as_object() {
                        let mut out = Map::new();
                        for k in HC_KEYS {
                            if let Some(c) = m.get(k).and_then(Value::as_str) {
                                if valid_hex(c) {
                                    out.insert(k.to_string(), json!(c));
                                }
                            }
                        }
                        self.hc_colors = out;
                    }
                }
                ("font_weight", Value::Number(n)) => {
                    if let Some(w) = n.as_u64() {
                        self.font_weight = w.clamp(100, 900) as u32;
                    }
                }
                ("font_title", Value::Number(n)) => {
                    if let Some(w) = n.as_u64() {
                        self.font_title = w.clamp(100, 900) as u32;
                    }
                }
                ("font_subtitle", Value::Number(n)) => {
                    if let Some(w) = n.as_u64() {
                        self.font_subtitle = w.clamp(100, 900) as u32;
                    }
                }
                ("font_button", Value::Number(n)) => {
                    if let Some(w) = n.as_u64() {
                        self.font_button = w.clamp(100, 900) as u32;
                    }
                }
                ("search_position", Value::String(s)) if s == "top" || s == "bottom" => {
                    self.search_position = s.clone()
                }
                ("panel_width", Value::Number(n)) => {
                    if let Some(w) = n.as_u64() {
                        self.panel_width = w.clamp(240, 760) as u32;
                    }
                }
                ("list_columns", Value::Number(n)) => {
                    if let Some(c) = n.as_u64() {
                        self.list_columns = (c as u32).min(3);
                    }
                }
                ("fonts", v) => {
                    if let Some(f) = clean_fonts(v) {
                        self.fonts = f;
                    }
                    // a removed font can no longer be selected for an element
                    let ids: Vec<String> = self.fonts.iter().filter_map(|f| f["id"].as_str().map(String::from)).collect();
                    for slot in [&mut self.font_title_family, &mut self.font_text_family, &mut self.font_button_family] {
                        if !slot.is_empty() && !ids.contains(slot) {
                            slot.clear();
                        }
                    }
                    // the same patch may select a font for an element: apply it here
                    // too so the result does not depend on map iteration order
                    for (fk, slot) in [
                        ("font_title_family", &mut self.font_title_family),
                        ("font_text_family", &mut self.font_text_family),
                        ("font_button_family", &mut self.font_button_family),
                    ] {
                        if let Some(val) = m.get(fk) {
                            if let Some(s) = family_or_empty(val, &self.fonts) {
                                *slot = s;
                            }
                        }
                    }
                }
                ("font_title_family", v) => {
                    if let Some(s) = family_or_empty(v, &self.fonts) {
                        self.font_title_family = s;
                    }
                }
                ("font_text_family", v) => {
                    if let Some(s) = family_or_empty(v, &self.fonts) {
                        self.font_text_family = s;
                    }
                }
                ("font_button_family", v) => {
                    if let Some(s) = family_or_empty(v, &self.fonts) {
                        self.font_button_family = s;
                    }
                }
                _ => {}
            }
        }
    }

    pub fn from_value(v: &Value) -> Self {
        let mut s = Self::default();
        s.apply_patch(v);
        s
    }

    pub fn to_value(&self) -> Value {
        json!({
            "language": self.language, "theme_id": self.theme_id, "custom_themes": self.custom_themes,
            "startup": self.startup, "close_to_tray": self.close_to_tray,
            "minimize_to_tray": self.minimize_to_tray, "page_size": self.page_size,
            "reminders_while_locked": self.reminders_while_locked,
            "dock_side": self.dock_side, "panel_side": self.panel_side,
            "high_contrast": self.high_contrast, "hc_colors": self.hc_colors,
            "font_weight": self.font_weight,
            "font_title": self.font_title, "font_subtitle": self.font_subtitle,
            "font_button": self.font_button, "search_position": self.search_position,
            "panel_width": self.panel_width,
            "list_columns": self.list_columns,
            "fonts": self.fonts,
            "font_title_family": self.font_title_family,
            "font_text_family": self.font_text_family,
            "font_button_family": self.font_button_family,
        })
    }

    /// Missing or corrupt file -> defaults.
    pub fn load(dir: &Path) -> Self {
        std::fs::read(dir.join("settings.json"))
            .ok()
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            .map(|v| Self::from_value(&v))
            .unwrap_or_default()
    }

    pub fn save(&self, dir: &Path) -> Result<()> {
        std::fs::create_dir_all(dir)?;
        let tmp = dir.join("settings.json.tmp");
        std::fs::write(&tmp, serde_json::to_vec_pretty(&self.to_value())?)?;
        std::fs::rename(&tmp, dir.join("settings.json")).map_err(Error::from)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp() -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("settings-test-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn defaults_and_roundtrip_are_remembered() {
        let d = tmp();
        assert_eq!(Settings::load(&d), Settings::default());
        let mut s = Settings::default();
        s.apply_patch(&json!({"language":"en","startup":"tray","close_to_tray":true,"page_size":50,"theme_id":"dark"}));
        s.save(&d).unwrap();
        assert_eq!(Settings::load(&d), s);
        assert_eq!(Settings::load(&d).language, "en");
    }

    #[test]
    fn invalid_values_are_ignored_not_applied() {
        let mut s = Settings::default();
        s.apply_patch(&json!({
            "language":"de","startup":"both","page_size":"ten","theme_id":"../evil","close_to_tray":"yes",
            "unknown":1, "dock_side":"up"
        }));
        assert_eq!(s, Settings::default());
        // a corrupt file also falls back to defaults
        let d = tmp();
        std::fs::write(d.join("settings.json"), b"{not json").unwrap();
        assert_eq!(Settings::load(&d), Settings::default());
    }

    #[test]
    fn startup_modes_are_mutually_exclusive_by_construction() {
        let mut s = Settings::default();
        for m in ["normal", "tray", "off"] {
            s.apply_patch(&json!({"startup": m}));
            assert_eq!(s.startup, m); // a single string: two modes can never be active together
        }
    }

    #[test]
    fn imported_themes_are_sanitised() {
        let mut s = Settings::default();
        s.apply_patch(&json!({"custom_themes":[
            {"id":"ok-1","name":"Ocean","colors":{"bg":"#001122","brand":"red; background:url(x)","ink":"#fff","bogus":"#000000"}},
            {"id":"bad id","name":"x","colors":{}},
            {"id":"ok-1","name":"Duplicate","colors":{}},
            {"id":"noname","name":"  ","colors":{}}
        ]}));
        assert_eq!(s.custom_themes.len(), 1);
        let c = &s.custom_themes[0]["colors"];
        assert_eq!(c["bg"], "#001122");
        assert!(c.get("brand").is_none(), "non-hex colour dropped");
        assert!(c.get("ink").is_none(), "short hex dropped");
        assert!(c.get("bogus").is_none(), "unknown key dropped");
    }

    #[test]
    fn user_fonts_are_sanitised_and_selection_survives_patch_order() {
        let mut s = Settings::default();
        assert_eq!(s.panel_width, 340);
        s.apply_patch(&json!({"panel_width": 2000}));
        assert_eq!(s.panel_width, 760);
        assert_eq!(s.panel_width, 760);
        // fonts + selection in one patch, regardless of key order
        s.apply_patch(&json!({
            "font_title_family": "u1",
            "fonts": [
                {"id":"u1","family":"Vazirmatn","file":"u1.ttf"},
                {"id":"../evil","family":"x","file":"evil.ttf"},
                {"id":"u2","family":"OK","file":"u2.exe"},
                {"id":"u3","family":"Traversal","file":"..\\u3.ttf"}
            ]
        }));
        assert_eq!(s.fonts.len(), 1);
        assert_eq!(s.font_title_family, "u1");
        // removing the font clears the selection
        s.apply_patch(&json!({"fonts": []}));
        assert!(s.font_title_family.is_empty());
        let mut s2 = Settings::default();
        s2.apply_patch(&json!({"fonts":[{"id":"u9","family":"F","file":"u9.woff2"}],"font_text_family":"nope"}));
        assert!(s2.font_text_family.is_empty(), "unknown id rejected");
    }

    #[test]
    fn list_columns_defaults_to_auto_and_clamps() {
        let mut s = Settings::default();
        assert_eq!(s.list_columns, 0);
        s.apply_patch(&json!({"list_columns": 2}));
        assert_eq!(s.list_columns, 2);
        s.apply_patch(&json!({"list_columns": 9}));
        assert_eq!(s.list_columns, 3);
        s.apply_patch(&json!({"list_columns": 0}));
        assert_eq!(s.list_columns, 0);
        s.apply_patch(&json!({"list_columns": 3}));
        assert_eq!(Settings::from_value(&s.to_value()).list_columns, 3, "survives to_value/from_value roundtrip");
    }

    #[test]
    fn page_size_roundtrip_with_clamping() {
        let mut s = Settings::default();
        assert_eq!(s.page_size, 20);
        s.apply_patch(&json!({"page_size": 500}));
        assert_eq!(s.page_size, 200); // clamped
        s.apply_patch(&json!({"page_size": "ten"}));
        assert_eq!(s.page_size, 200); // bad values are ignored
        s.apply_patch(&json!({"page_size": 0}));
        assert_eq!(s.page_size, 5); // clamped to the minimum
        // dock side and font weight validate and clamp
        assert_eq!((s.dock_side.as_str(), s.font_weight), ("right", 400));
        s.apply_patch(&json!({"dock_side": "left", "font_weight": 700}));
        assert_eq!((s.dock_side.as_str(), s.font_weight), ("left", 700));
        s.apply_patch(&json!({"dock_side": "top", "font_weight": 50}));
        assert_eq!((s.dock_side.as_str(), s.font_weight), ("left", 100));
        let d = tmp();
        s.save(&d).unwrap();
        assert_eq!(Settings::load(&d), s);
    }
}
