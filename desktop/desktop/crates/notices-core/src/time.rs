use std::time::{SystemTime, UNIX_EPOCH};

fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (if m <= 2 { y + 1 } else { y }, m, d)
}

/// UTC timestamp like `2026-10-04T15:55:00.123456Z` (same shape the Flutter app writes).
pub fn now_iso() -> String {
    let d = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    let secs = d.as_secs() as i64;
    let (y, m, day) = civil_from_days(secs.div_euclid(86_400));
    let rem = secs.rem_euclid(86_400);
    format!(
        "{y:04}-{m:02}-{day:02}T{:02}:{:02}:{:02}.{:06}Z",
        rem / 3600,
        rem % 3600 / 60,
        rem % 60,
        d.subsec_micros()
    )
}

pub fn today_iso() -> String {
    now_iso()[..10].to_string()
}

fn days_from_civil(y: i64, m: u32, d: u32) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y.rem_euclid(400);
    let mp = if m > 2 { m - 3 } else { m + 9 } as i64;
    let doy = (153 * mp + 2) / 5 + d as i64 - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// `2026-10-30` + 3 -> `2026-11-02`. Returns the input unchanged if it cannot be parsed.
pub fn add_days_iso(iso: &str, days: i64) -> String {
    let p: Vec<&str> = iso.get(..10).unwrap_or("").split('-').collect();
    if let [y, m, d] = p[..] {
        if let (Ok(y), Ok(m), Ok(d)) = (y.parse::<i64>(), m.parse::<u32>(), d.parse::<u32>()) {
            let (yy, mm, dd) = civil_from_days(days_from_civil(y, m, d) + days);
            return format!("{yy:04}-{mm:02}-{dd:02}");
        }
    }
    iso.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds_days_across_month_and_year() {
        assert_eq!(add_days_iso("2026-10-30", 3), "2026-11-02");
        assert_eq!(add_days_iso("2026-12-30", 3), "2027-01-02");
        assert_eq!(add_days_iso("2024-02-28", 1), "2024-02-29");
        assert_eq!(add_days_iso("2026-10-05", -5), "2026-09-30");
        assert_eq!(add_days_iso("junk", 1), "junk");
    }
}
