//! Deadline reminders: what is due, which tray-icon state the app is in, and when to notify.
//! Everything here is pure (the caller supplies today's date and the time of day) so it is testable.

use crate::{time, Result};
use serde_json::{json, Value};
use std::path::Path;

/// Only due dates and counts, never case details, so it can be kept in a plain file and used
/// while the vault is locked (see `Settings::reminders_while_locked`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ReminderSnapshot {
    pub urgent_open: i64,
    pub items: Vec<(String, i64)>, // (due date yyyy-mm-dd, number of open notices)
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Counts {
    pub overdue: i64,
    pub today: i64,
    pub tomorrow: i64,
    pub soon: i64, // due today .. today+3
    pub urgent_open: i64,
}

impl ReminderSnapshot {
    pub fn counts(&self, today: &str) -> Counts {
        let tomorrow = time::add_days_iso(today, 1);
        let soon_end = time::add_days_iso(today, 3);
        let mut c = Counts { urgent_open: self.urgent_open, ..Default::default() };
        for (due, n) in &self.items {
            let d = due.as_str();
            if d < today {
                c.overdue += n;
            } else {
                if d == today {
                    c.today += n;
                }
                if d == tomorrow {
                    c.tomorrow += n;
                }
                if d <= soon_end.as_str() {
                    c.soon += n;
                }
            }
        }
        c
    }

    pub fn to_value(&self) -> Value {
        json!({
            "urgent": self.urgent_open,
            "items": self.items.iter().map(|(d, n)| json!({"due": d, "n": n})).collect::<Vec<_>>(),
        })
    }

    pub fn from_value(v: &Value) -> Self {
        let items = v["items"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|i| Some((i["due"].as_str()?.to_string(), i["n"].as_i64()?)))
            .collect();
        Self { urgent_open: v["urgent"].as_i64().unwrap_or(0), items }
    }

    pub fn read(dir: &Path) -> Option<Self> {
        let v: Value = serde_json::from_slice(&std::fs::read(dir.join("reminders.json")).ok()?).ok()?;
        Some(Self::from_value(&v))
    }

    pub fn write(&self, dir: &Path) -> Result<()> {
        let tmp = dir.join("reminders.json.tmp");
        std::fs::write(&tmp, serde_json::to_vec(&self.to_value())?)?;
        std::fs::rename(tmp, dir.join("reminders.json"))?;
        Ok(())
    }

    pub fn remove_file(dir: &Path) {
        let _ = std::fs::remove_file(dir.join("reminders.json"));
    }
}

/// The one-colour-per-state logo variants. Order of precedence is in `icon_state`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IconState {
    Normal,
    Locked,
    Attention,
    Critical,
    Syncing,
}

impl IconState {
    pub fn name(self) -> &'static str {
        match self {
            IconState::Normal => "normal",
            IconState::Locked => "locked",
            IconState::Attention => "attention",
            IconState::Critical => "critical",
            IconState::Syncing => "syncing",
        }
    }
}

/// Critical (overdue or urgent) > Attention (due within 3 days) > Syncing > Locked > Normal.
/// Deadlines outrank "locked": a locked app with an overdue notice must still look red.
pub fn icon_state(locked: bool, syncing: bool, c: &Counts) -> IconState {
    if c.overdue > 0 || c.urgent_open > 0 {
        IconState::Critical
    } else if c.soon > 0 {
        IconState::Attention
    } else if syncing {
        IconState::Syncing
    } else if locked {
        IconState::Locked
    } else {
        IconState::Normal
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn snap(items: &[(&str, i64)], urgent: i64) -> ReminderSnapshot {
        ReminderSnapshot { urgent_open: urgent, items: items.iter().map(|(d, n)| (d.to_string(), *n)).collect() }
    }

    #[test]
    fn counts_buckets() {
        let s = snap(&[("2026-10-01", 2), ("2026-10-05", 1), ("2026-10-06", 3), ("2026-10-08", 4), ("2026-10-20", 9)], 1);
        let c = s.counts("2026-10-05");
        assert_eq!(c, Counts { overdue: 2, today: 1, tomorrow: 3, soon: 8, urgent_open: 1 });
    }

    #[test]
    fn icon_state_precedence() {
        let none = Counts::default();
        assert_eq!(icon_state(false, false, &none), IconState::Normal);
        assert_eq!(icon_state(true, false, &none), IconState::Locked);
        assert_eq!(icon_state(false, true, &none), IconState::Syncing);
        assert_eq!(icon_state(true, true, &none), IconState::Syncing);
        let soon = Counts { soon: 1, ..none };
        assert_eq!(icon_state(true, true, &soon), IconState::Attention);
        let overdue = Counts { overdue: 1, soon: 1, ..none };
        assert_eq!(icon_state(true, false, &overdue), IconState::Critical);
        let urgent = Counts { urgent_open: 1, ..none };
        assert_eq!(icon_state(false, false, &urgent), IconState::Critical);
    }

    #[test]
    fn snapshot_file_roundtrip_holds_no_case_details() {
        let d = std::env::temp_dir().join(format!("rem-test-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&d).unwrap();
        let s = snap(&[("2026-10-05", 2)], 1);
        s.write(&d).unwrap();
        assert_eq!(ReminderSnapshot::read(&d).unwrap(), s);
        let raw = std::fs::read_to_string(d.join("reminders.json")).unwrap();
        assert!(!raw.contains("archive") && !raw.contains("branch"));
        ReminderSnapshot::remove_file(&d);
        assert!(ReminderSnapshot::read(&d).is_none());
    }
}
