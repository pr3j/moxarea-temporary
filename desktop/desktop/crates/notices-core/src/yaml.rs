//! Tiny block-style YAML writer (no external crate). Emits plain scalars where safe
//! and quotes everything else, so the output is human-readable and parseable by any
//! YAML engine. Only the JSON-shaped values we build backups from are supported.

use serde_json::{Map, Value};

fn is_plain(s: &str) -> bool {
    if s.is_empty() {
        return false;
    }
    let first = s.chars().next().unwrap();
    if matches!(first, ' ' | '-' | '?' | ':' | ',' | '[' | ']' | '{' | '}' | '&' | '*' | '!' | '|' | '>' | '%' | '@' | '`' | '"' | '\'' | '#') {
        return false;
    }
    if s.ends_with(' ') {
        return false;
    }
    let lower = s.to_ascii_lowercase();
    if matches!(lower.as_str(), "true" | "false" | "null" | "~" | "yes" | "no" | "on" | "off") {
        return false;
    }
    if s.parse::<f64>().is_ok() {
        return false;
    }
    for c in s.chars() {
        match c {
            ':' | '#' | ',' | '[' | ']' | '{' | '}' | '&' | '*' | '!' | '|' | '>' | '%' | '@'
            | '`' | '"' | '\'' | '\n' | '\r' | '\t' => return false,
            _ => {}
        }
    }
    true
}

fn quote(s: &str) -> String {
    let mut o = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            c if (c as u32) < 0x20 => o.push_str(&format!("\\u{:04x}", c as u32)),
            c => o.push(c),
        }
    }
    o.push('"');
    o
}

fn key_of(k: &str) -> String {
    if is_plain(k) {
        k.to_string()
    } else {
        quote(k)
    }
}

fn scalar(v: &Value) -> String {
    match v {
        Value::Null => "null".into(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => n.to_string(),
        Value::String(s) => {
            if is_plain(s) {
                s.clone()
            } else {
                quote(s)
            }
        }
        _ => quote(&v.to_string()),
    }
}

fn pad(indent: usize) -> String {
    "  ".repeat(indent)
}

fn emit_map(m: &Map<String, Value>, indent: usize, out: &mut String) {
    for (k, v) in m {
        let key = key_of(k);
        match v {
            Value::Object(o) if !o.is_empty() => {
                out.push_str(&format!("{}{}:\n", pad(indent), key));
                emit_map(o, indent + 1, out);
            }
            Value::Object(_) => out.push_str(&format!("{}{}: {{}}\n", pad(indent), key)),
            Value::Array(a) if !a.is_empty() => {
                out.push_str(&format!("{}{}:\n", pad(indent), key));
                emit_seq(a, indent, out);
            }
            Value::Array(_) => out.push_str(&format!("{}{}: []\n", pad(indent), key)),
            other => out.push_str(&format!("{}{}: {}\n", pad(indent), key, scalar(other))),
        }
    }
}

fn emit_seq(a: &[Value], indent: usize, out: &mut String) {
    for v in a {
        match v {
            Value::Object(o) if !o.is_empty() => {
                let mut first = true;
                for (k, val) in o {
                    let key = key_of(k);
                    let prefix = if first {
                        format!("{}- ", pad(indent))
                    } else {
                        format!("{}  ", pad(indent))
                    };
                    first = false;
                    match val {
                        Value::Object(o2) if !o2.is_empty() => {
                            out.push_str(&format!("{}{}:\n", prefix, key));
                            emit_map(o2, indent + 2, out);
                        }
                        Value::Object(_) => out.push_str(&format!("{}{}: {{}}\n", prefix, key)),
                        Value::Array(a2) if !a2.is_empty() => {
                            out.push_str(&format!("{}{}:\n", prefix, key));
                            emit_seq(a2, indent + 1, out);
                        }
                        Value::Array(_) => out.push_str(&format!("{}{}: []\n", prefix, key)),
                        other => out.push_str(&format!("{}{}: {}\n", prefix, key, scalar(other))),
                    }
                }
            }
            Value::Object(_) => out.push_str(&format!("{}- {{}}\n", pad(indent))),
            other => out.push_str(&format!("{}- {}\n", pad(indent), scalar(other))),
        }
    }
}

/// Renders a JSON value as block-style YAML.
pub fn to_yaml(value: &Value) -> String {
    let mut out = String::new();
    match value {
        Value::Object(m) => emit_map(m, 0, &mut out),
        Value::Array(a) => emit_seq(a, 0, &mut out),
        other => out.push_str(&format!("{}\n", scalar(other))),
    }
    out
}

/// A filesystem/ZIP-safe slug for a project folder name (keeps letters/digits/-/_), with a fallback.
pub fn slug(raw: &str, fallback: &str) -> String {
    let mut s = String::new();
    let mut last_dash = false;
    for c in raw.trim().chars() {
        if c.is_alphanumeric() || c == '_' {
            s.push(c);
            last_dash = false;
        } else if !s.is_empty() && !last_dash {
            s.push('-');
            last_dash = true;
        }
    }
    let s = s.trim_matches('-');
    let out = s.chars().take(60).collect::<String>();
    if out.is_empty() {
        fallback.to_string()
    } else {
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn prints_readable_yaml_and_quotes_dangerous_scalars() {
        let v = json!({
            "project": { "archive_no": "1405-77", "branch": "شعبه ۳", "empty": "", "n": 3 },
            "notices": [ { "kind": "expedite", "urgent": 1 }, { "kind": "reminder" } ],
            "items": [],
            "notes": ["a: b", "plain"]
        });
        let y = to_yaml(&v);
        assert!(y.contains("archive_no: 1405-77"), "{y}");
        assert!(y.contains("branch: شعبه ۳"), "{y}");
        assert!(y.contains("empty: \"\""), "{y}");
        assert!(y.contains("- kind: expedite"), "{y}");
        assert!(y.contains("items: []"), "{y}");
        assert!(y.contains("\"a: b\""), "{y}");
        assert!(y.ends_with('\n'));
    }

    #[test]
    fn slug_is_safe() {
        assert_eq!(slug("1405-77", "x"), "1405-77");
        assert_eq!(slug("شعبه ۳ تهران", "x"), "شعبه-۳-تهران");
        assert_eq!(slug("a/b\\c", "x"), "a-b-c");
        assert_eq!(slug("", "fallback-id"), "fallback-id");
    }
}
