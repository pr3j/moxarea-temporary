//! Gregorian -> Jalali (33-year arithmetic algorithm, accurate for modern dates).

pub fn gregorian_to_jalali(gy: i32, gm: i32, gd: i32) -> (i32, i32, i32) {
    const G_D_M: [i32; 12] = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
    let gy2 = if gm > 2 { gy + 1 } else { gy };
    let mut days = 355_666 + 365 * gy + (gy2 + 3) / 4 - (gy2 + 99) / 100 + (gy2 + 399) / 400
        + gd
        + G_D_M[(gm - 1) as usize];
    let mut jy = -1595 + 33 * (days / 12_053);
    days %= 12_053;
    jy += 4 * (days / 1461);
    days %= 1461;
    if days > 365 {
        jy += (days - 1) / 365;
        days = (days - 1) % 365;
    }
    let (jm, jd) = if days < 186 {
        (1 + days / 31, 1 + days % 31)
    } else {
        (7 + (days - 186) / 30, 1 + (days - 186) % 30)
    };
    (jy, jm, jd)
}

pub fn to_fa_digits(s: &str) -> String {
    s.chars()
        .map(|c| match c {
            '0'..='9' => char::from_u32('۰' as u32 + (c as u32 - '0' as u32)).unwrap_or(c),
            _ => c,
        })
        .collect()
}

/// `2026-10-04` -> `۱۴۰۵/۰۷/۱۲`. Returns an empty string for malformed input.
pub fn iso_to_jalali(iso: &str) -> String {
    let p: Vec<i32> = iso.get(..10).unwrap_or("").split('-').filter_map(|x| x.parse().ok()).collect();
    if p.len() != 3 || !(1..=12).contains(&p[1]) || !(1..=31).contains(&p[2]) {
        return String::new();
    }
    let (y, m, d) = gregorian_to_jalali(p[0], p[1], p[2]);
    to_fa_digits(&format!("{y}/{m:02}/{d:02}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn known_dates() {
        assert_eq!(gregorian_to_jalali(2026, 10, 4), (1405, 7, 12));
        assert_eq!(gregorian_to_jalali(2026, 3, 21), (1405, 1, 1));
        assert_eq!(gregorian_to_jalali(2025, 3, 21), (1404, 1, 1));
        assert_eq!(gregorian_to_jalali(2024, 3, 20), (1403, 1, 1));
        assert_eq!(gregorian_to_jalali(2025, 3, 20), (1403, 12, 30)); // 1403 is a leap year
    }

    #[test]
    fn formats() {
        assert_eq!(iso_to_jalali("2026-10-04"), "۱۴۰۵/۰۷/۱۲");
        assert_eq!(iso_to_jalali("garbage"), "");
    }
}
