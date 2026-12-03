pub fn notice_kind(k: &str) -> &'static str {
    match k {
        "reminder" => "استحضاری",
        "expedite" => "تسریع انجام کارشناسی",
        "assignment" => "ابلاغ کارشناسی",
        "supplementary" => "نظریه تکمیلی",
        "other" => "سایر",
        _ => "اخطار",
    }
}

pub fn action_kind(k: &str) -> &'static str {
    match k {
        "registry" => "بررسی پرونده ثبتی",
        "inquiry" => "استعلام",
        "visit" => "بازدید",
        "opinion" => "نظریه",
        _ => "سایر",
    }
}

pub fn expert_type(k: &str) -> &'static str {
    match k {
        "panel" => "هیأتی",
        _ => "انفرادی",
    }
}

pub fn fee_status(k: &str) -> &'static str {
    match k {
        "paid" => "پرداخت شده",
        "partial" => "بخشی پرداخت شده",
        _ => "پرداخت‌نشده",
    }
}
