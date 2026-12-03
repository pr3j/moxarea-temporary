//! Generates right-to-left Persian Word (.docx) documents from a case: the expert's opinion
//! draft ("نظریه") and the on-site checklist. Hand-built OOXML, no extra crates.
//!
//! Opinion section order follows the owner's "نظریه طلایی" standard: نتیجه فوری -> یافته‌های فنی ->
//! تحلیل و تطبیق -> مستندات -> پاسخ به قرار -> نتیجه نهایی.
//!
//! Template features: title banner, case card, stats strip, click-to-fill content controls
//! (placeholders vanish when typed over), prefilled tables (actions, notices, attachments, court
//! order), signature block, running header + "page X of Y" footer, real heading styles (Word
//! navigation pane), clickable checkboxes and a pre-submission checklist page.

use crate::jalali::{iso_to_jalali, to_fa_digits};
use crate::{db::Db, db::Row, labels, Error, Result};
use serde_json::Value;
use std::cell::Cell;
use std::fs::File;
use std::io::Write;
use std::path::Path;
use zip::{write::FileOptions, ZipWriter};

// Palette
const NAVY: &str = "1F3A5F";
const GOLD: &str = "C9A227";
const PALE: &str = "EEF2F7";
const AMBER: &str = "FFF8E1";
const GRID: &str = "B8C2D0";
const TEXT_W: u32 = 9638; // A4 width 11906 - 2 x 1134 margins

fn s<'a>(r: &'a Row, k: &str) -> &'a str {
    r.get(k).and_then(Value::as_str).unwrap_or("")
}

/// True once a case has at least one supplementary branch, i.e. its own duty is now the *initial* one.
fn has_children(r: &Row) -> bool {
    r.get("branch_count").and_then(Value::as_i64).unwrap_or(0) > 0
}

/// True when the structured party list holds at least one entry.
fn has_party_contacts(r: &Row) -> bool {
    let raw = s(r, "party_contacts").trim();
    raw.len() > 2 && raw != "[]"
}

fn esc(t: &str) -> String {
    t.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn fa(n: usize) -> String {
    to_fa_digits(&n.to_string())
}

/// Per-document state: unique ids for content controls.
struct Ctx {
    next: Cell<u32>,
}
impl Ctx {
    fn new() -> Self {
        Ctx { next: Cell::new(1000) }
    }
    fn id(&self) -> u32 {
        let v = self.next.get() + 1;
        self.next.set(v);
        v
    }
}

// ---------- paragraph / run helpers ----------

fn run(text: &str, style: Option<&str>) -> String {
    let rs = style.map(|x| format!("<w:rStyle w:val=\"{x}\"/>")).unwrap_or_default();
    format!("<w:r><w:rPr>{rs}<w:rtl/></w:rPr><w:t xml:space=\"preserve\">{}</w:t></w:r>", esc(text))
}

fn para(style: &str, runs: &str) -> String {
    format!("<w:p><w:pPr><w:pStyle w:val=\"{style}\"/><w:bidi/></w:pPr>{runs}</w:p>")
}

fn p(style: &str, text: &str) -> String {
    para(style, &run(text, None))
}

fn centered(style: &str, text: &str) -> String {
    format!(
        "<w:p><w:pPr><w:pStyle w:val=\"{style}\"/><w:bidi/><w:jc w:val=\"center\"/></w:pPr>{}</w:p>",
        run(text, None)
    )
}

/// Block-level click-to-fill content control showing grey placeholder text.
fn fill(cx: &Ctx, alias: &str, hint: &str) -> String {
    format!(
        "<w:sdt><w:sdtPr><w:alias w:val=\"{a}\"/><w:tag w:val=\"{a}\"/><w:id w:val=\"{id}\"/><w:showingPlcHdr/><w:text w:multiLine=\"1\"/></w:sdtPr>\
<w:sdtContent>{p}</w:sdtContent></w:sdt>",
        a = esc(alias),
        id = cx.id(),
        p = para("Body", &run(hint, Some("Placeholder")))
    )
}

/// Inline click-to-fill control (inside a paragraph).
fn fill_inline(cx: &Ctx, alias: &str, hint: &str) -> String {
    format!(
        "<w:sdt><w:sdtPr><w:alias w:val=\"{a}\"/><w:tag w:val=\"{a}\"/><w:id w:val=\"{id}\"/><w:showingPlcHdr/><w:text/></w:sdtPr>\
<w:sdtContent>{r}</w:sdtContent></w:sdt>",
        a = esc(alias),
        id = cx.id(),
        r = run(hint, Some("Placeholder"))
    )
}

/// Clickable checkbox (Word 2010+); shows ☐/☒.
fn checkbox(cx: &Ctx) -> String {
    format!(
        "<w:sdt><w:sdtPr><w:id w:val=\"{}\"/><w14:checkbox><w14:checked w14:val=\"0\"/>\
<w14:checkedState w14:val=\"2612\" w14:font=\"MS Gothic\"/><w14:uncheckedState w14:val=\"2610\" w14:font=\"MS Gothic\"/></w14:checkbox></w:sdtPr>\
<w:sdtContent><w:r><w:rPr><w:rFonts w:ascii=\"MS Gothic\" w:eastAsia=\"MS Gothic\" w:hAnsi=\"MS Gothic\" w:hint=\"eastAsia\"/><w:sz w:val=\"28\"/></w:rPr><w:t>\u{2610}</w:t></w:r></w:sdtContent></w:sdt>",
        cx.id()
    )
}

// ---------- table helpers ----------

struct C {
    w: u32,
    body: String, // block content (paragraphs)
    fill: Option<&'static str>,
    span: u32,
    border_right: Option<(&'static str, u32)>, // colour, eighths of a point (accent bar)
    valign_center: bool,
}

fn c(w: u32, body: String) -> C {
    C { w, body, fill: None, span: 1, border_right: None, valign_center: false }
}
impl C {
    fn fill(mut self, f: &'static str) -> C {
        self.fill = Some(f);
        self
    }
    fn span(mut self, n: u32) -> C {
        self.span = n;
        self
    }
    fn accent(mut self, col: &'static str, sz: u32) -> C {
        self.border_right = Some((col, sz));
        self
    }
    fn mid(mut self) -> C {
        self.valign_center = true;
        self
    }
    fn xml(&self) -> String {
        let mut pr = format!("<w:tcW w:w=\"{}\" w:type=\"dxa\"/>", self.w);
        if self.span > 1 {
            pr.push_str(&format!("<w:gridSpan w:val=\"{}\"/>", self.span));
        }
        if let Some((col, sz)) = self.border_right {
            pr.push_str(&format!("<w:tcBorders><w:right w:val=\"single\" w:sz=\"{sz}\" w:space=\"0\" w:color=\"{col}\"/></w:tcBorders>"));
        }
        if let Some(f) = self.fill {
            pr.push_str(&format!("<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"{f}\"/>"));
        }
        if self.valign_center {
            pr.push_str("<w:vAlign w:val=\"center\"/>");
        }
        format!("<w:tc><w:tcPr>{pr}</w:tcPr>{}</w:tc>", self.body)
    }
}

fn txt(t: &str) -> String {
    p("TableText", t)
}
fn head_txt(t: &str) -> String {
    p("TableHead", t)
}

/// A bordered RTL table. `grid` = column widths; `rows` = (cells, header?, cantSplit?)
fn table(grid: &[u32], rows: Vec<(Vec<C>, bool, bool)>, borders: bool) -> String {
    let b = |n: &str| {
        if borders {
            format!("<w:{n} w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"{GRID}\"/>")
        } else {
            format!("<w:{n} w:val=\"nil\"/>")
        }
    };
    let total: u32 = grid.iter().sum();
    let mut t = format!(
        "<w:tbl><w:tblPr><w:tblW w:w=\"{total}\" w:type=\"dxa\"/><w:bidiVisual/><w:tblLayout w:type=\"fixed\"/>\
<w:tblBorders>{}{}{}{}{}{}</w:tblBorders>\
<w:tblCellMar><w:top w:w=\"50\" w:type=\"dxa\"/><w:left w:w=\"100\" w:type=\"dxa\"/><w:bottom w:w=\"50\" w:type=\"dxa\"/><w:right w:w=\"100\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr><w:tblGrid>",
        b("top"), b("left"), b("bottom"), b("right"), b("insideH"), b("insideV")
    );
    for g in grid {
        t.push_str(&format!("<w:gridCol w:w=\"{g}\"/>"));
    }
    t.push_str("</w:tblGrid>");
    for (cells, header, cant_split) in rows {
        let trpr = if header {
            "<w:trPr><w:tblHeader/></w:trPr>"
        } else if cant_split {
            "<w:trPr><w:cantSplit/></w:trPr>"
        } else {
            ""
        };
        t.push_str(&format!("<w:tr>{trpr}{}</w:tr>", cells.iter().map(C::xml).collect::<String>()));
    }
    t.push_str("</w:tbl>");
    t
}

/// Header row in navy with white text.
fn header_row(grid: &[u32], labels: &[&str]) -> (Vec<C>, bool, bool) {
    (
        grid.iter().zip(labels).map(|(w, l)| c(*w, head_txt(l)).fill(NAVY).mid()).collect(),
        true,
        false,
    )
}

fn spacer() -> String {
    p("Spacer", "")
}

/// Full-width banner (title) in navy with gold bottom accent.
fn banner(title: &str, subtitle: &str) -> String {
    let body = format!("{}{}", centered("BannerTitle", title), centered("BannerSub", subtitle));
    table(&[TEXT_W], vec![(vec![c(TEXT_W, body).fill(NAVY)], false, true)], false)
}

/// Callout box with a gold accent bar and warm tint.
fn callout(label: &str, inner: String) -> String {
    let body = format!("{}{}", p("CalloutLabel", label), inner);
    table(&[TEXT_W], vec![(vec![c(TEXT_W, body).fill(AMBER).accent(GOLD, 36)], false, true)], false)
}

fn h1(t: &str) -> String {
    p("Heading1", t)
}
fn h2(t: &str) -> String {
    p("Heading2", t)
}

/// Case card: 4-column grid of label/value pairs.
fn case_card(rows: &[(&str, String, &str, String)], wide: &[(&str, String)]) -> String {
    let g = [1500u32, 3319, 1500, 3319];
    let mut out = Vec::new();
    for (l1, v1, l2, v2) in rows {
        out.push((
            vec![
                c(g[0], head_lbl(l1)).fill(PALE),
                c(g[1], txt(v1)),
                c(g[2], head_lbl(l2)).fill(PALE),
                c(g[3], txt(v2)),
            ],
            false,
            true,
        ));
    }
    for (l, v) in wide {
        out.push((
            vec![c(g[0], head_lbl(l)).fill(PALE), c(g[1] + g[2] + g[3], txt(v)).span(3)],
            false,
            true,
        ));
    }
    table(&g, out, true)
}
fn head_lbl(t: &str) -> String {
    p("TableLabel", t)
}

/// Four-tile stats strip.
fn stats(items: &[(String, &str)]) -> String {
    let w = TEXT_W / items.len() as u32;
    let cells: Vec<C> = items
        .iter()
        .map(|(n, l)| c(w, format!("{}{}", centered("StatNum", n), centered("StatLabel", l))).fill(PALE).mid())
        .collect();
    table(&vec![w; items.len()], vec![(cells, false, true)], true)
}

// ---------- opinion draft ----------

pub fn build_opinion_draft(db: &Db, case_id: &str, out: &Path) -> Result<()> {
    let case = db
        .get_case(case_id)?
        .ok_or_else(|| Error::Msg("case not found".into()))?;
    let mut notices = db.children("notices", case_id)?;
    let mut actions = db.children("actions", case_id)?;
    let attachments = db.children("attachments", case_id)?;
    notices.reverse(); // oldest first
    actions.reverse();
    let cx = Ctx::new();

    let archive = to_fa_digits(s(&case, "archive_no"));
    let branch = s(&case, "branch");
    let notified = iso_to_jalali(s(&case, "notified_on"));
    let duty = s(&case, "duty");
    let urgent_n = notices.iter().filter(|n| n.get("urgent").and_then(Value::as_i64) == Some(1)).count();

    let mut b = String::new();

    // --- title banner + case card + stats ---
    b.push_str(&banner("نظریه کارشناسی", &format!("پرونده بایگانی {archive}، شعبه {branch}، پیش‌نویس محرمانه")));
    b.push_str(&spacer());
    let mut wide: Vec<(&str, String)> = Vec::new();
    if !s(&case, "parties").is_empty() {
        wide.push(("طرفین", s(&case, "parties").to_string()));
    }
    if !s(&case, "location").is_empty() {
        wide.push(("محل", s(&case, "location").to_string()));
    }
    if !duty.is_empty() {
        let label = if has_children(&case) { "تکلیف کارشناسی اولیه" } else { "تکلیف کارشناس" };
        wide.push((label, duty.to_string()));
    }
    b.push_str(&case_card(
        &[
            ("شماره بایگانی", archive.clone(), "شعبه", branch.to_string()),
            ("تاریخ ابلاغ", notified.clone(), "نوع کارشناسی", labels::expert_type(s(&case, "expert_type")).to_string()),
            ("دستمزد", labels::fee_status(s(&case, "fee_status")).to_string(), "تاریخ تنظیم", String::new()),
        ],
        &wide,
    ));
    b.push_str(&spacer());
    b.push_str(&stats(&[
        (fa(notices.len()), "ابلاغ و اخطار"),
        (fa(urgent_n), "فوری"),
        (fa(actions.len()), "اقدام انجام‌شده"),
        (fa(attachments.len()), "پیوست"),
    ]));
    b.push_str(&spacer());

    // --- opening ---
    b.push_str(&para(
        "Body",
        &format!(
            "{}{}{}",
            run("اینجانب ", None),
            fill_inline(&cx, "نام کارشناس", "[نام و نام خانوادگی کارشناس]"),
            run(&format!("، بر اساس ابلاغیه مورخ {notified} شعبه {branch}، به‌عنوان کارشناس منتخب تعیین شدم و پس از بررسی‌های لازم، نظر خود را به شرح زیر اعلام می‌دارم."), None),
        ),
    ));

    // --- 1 نتیجه فوری ---
    b.push_str(&h1("۱. نتیجه فوری"));
    b.push_str(&callout(
        "پاسخ در یک نگاه",
        format!(
            "{}{}",
            fill(&cx, "نتیجه فوری", "[پاسخ مستقیم به پرسش قاضی در ۲ تا ۳ جمله؛ نتیجه نباید لابه‌لای متن گم شود]"),
            p("Hint", "این بخش را آخر از همه بنویسید، اما همین‌جا و در ابتدا بماند.")
        ),
    ));

    // --- 2 یافته‌های فنی ---
    b.push_str(&h1("۲. یافته‌های فنی"));
    b.push_str(&h2("۲-۱. اقدامات انجام‌شده"));
    let g = [500u32, 1300, 1800, 3838, 2200];
    let mut rows = vec![header_row(&g, &["#", "تاریخ", "اقدام", "شرح", "نتیجه"])];
    for (i, a) in actions.iter().enumerate() {
        rows.push((
            vec![
                c(g[0], txt(&fa(i + 1))),
                c(g[1], txt(&iso_to_jalali(s(a, "done_on")))),
                c(g[2], txt(labels::action_kind(s(a, "kind")))),
                c(g[3], txt(s(a, "note"))),
                c(g[4], txt(s(a, "result"))),
            ],
            false,
            true,
        ));
    }
    if actions.is_empty() {
        rows.push((g.iter().map(|w| c(*w, txt(""))).collect(), false, true));
        rows.push((g.iter().map(|w| c(*w, txt(""))).collect(), false, true));
    }
    b.push_str(&table(&g, rows, true));

    b.push_str(&h2("۲-۲. اندازه‌ها و برداشت‌ها"));
    let g = [3638u32, 3000, 3000];
    let mut rows = vec![header_row(&g, &["مورد اندازه‌گیری", "مقدار / ابعاد", "محل و ملاحظات"])];
    for _ in 0..4 {
        rows.push((g.iter().map(|w| c(*w, txt(""))).collect(), false, true));
    }
    b.push_str(&table(&g, rows, true));
    b.push_str(&spacer());
    b.push_str(&h2("۲-۳. مشاهدات محلی"));
    b.push_str(&fill(&cx, "مشاهدات محلی", "[وضع موجود، تفاوت با اسناد، عکس‌ها و نقشه‌های برداشت‌شده؛ جزئیات ثبتی و فنی حذف نشوند]"));

    // --- 3 تحلیل و تطبیق ---
    b.push_str(&h1("۳. تحلیل و تطبیق"));
    let g = [1900u32, 2600, 2600, 2538];
    let mut rows = vec![header_row(&g, &["موضوع", "بر اساس مدارک", "بر اساس وضع موجود", "نتیجه تطبیق"])];
    for _ in 0..3 {
        rows.push((g.iter().map(|w| c(*w, txt(""))).collect(), false, true));
    }
    b.push_str(&table(&g, rows, true));
    b.push_str(&spacer());
    b.push_str(&fill(&cx, "تحلیل", "[استدلال فنی: چرا از تطبیق مدارک با وضع موجود این نتیجه به دست می‌آید]"));

    // --- 4 مستندات ---
    b.push_str(&h1("۴. مستندات"));
    b.push_str(&h2("۴-۱. ابلاغ‌ها و اخطارها"));
    let g = [500u32, 1300, 1900, 1300, 1000, 3638];
    let mut rows = vec![header_row(&g, &["#", "تاریخ دریافت", "نوع", "مهلت", "فوری", "متن / توضیح"])];
    for (i, n) in notices.iter().enumerate() {
        let due = s(n, "due_on");
        let urgent = n.get("urgent").and_then(Value::as_i64) == Some(1);
        let mut r = vec![
            c(g[0], txt(&fa(i + 1))),
            c(g[1], txt(&iso_to_jalali(s(n, "received_on")))),
            c(g[2], txt(labels::notice_kind(s(n, "kind")))),
            c(g[3], txt(&if due.is_empty() { String::new() } else { iso_to_jalali(due) })),
            c(g[4], txt(if urgent { "● فوری" } else { "" })),
            c(g[5], txt(s(n, "text"))),
        ];
        if urgent {
            r[4] = std::mem::replace(&mut r[4], c(0, String::new())).fill("FDE8E8");
        }
        rows.push((r, false, true));
    }
    if notices.is_empty() {
        rows.push((g.iter().map(|w| c(*w, txt(""))).collect(), false, true));
    }
    b.push_str(&table(&g, rows, true));

    b.push_str(&h2("۴-۲. مدارک و پیوست‌ها"));
    let g = [500u32, 4500, 4638];
    let mut rows = vec![header_row(&g, &["#", "نام فایل / سند", "توضیح"])];
    for (i, a) in attachments.iter().enumerate() {
        rows.push((vec![c(g[0], txt(&fa(i + 1))), c(g[1], txt(s(a, "file_name"))), c(g[2], txt(""))], false, true));
    }
    for k in 0..3 {
        rows.push((vec![c(g[0], txt(&fa(attachments.len() + k + 1))), c(g[1], txt("")), c(g[2], txt(""))], false, true));
    }
    b.push_str(&table(&g, rows, true));
    b.push_str(&spacer());
    b.push_str(&fill(&cx, "سایر مستندات", "[سند مالکیت، گردش ثبتی، استعلام‌ها، نقشه‌ها و سایر مدارکی که به آن‌ها استناد شده است]"));

    // --- 5 پاسخ به قرار ---
    b.push_str(&h1("۵. پاسخ به قرار"));
    let g = [3600u32, 4238, 1800];
    let mut rows = vec![header_row(&g, &["بند قرار / پرسش", "پاسخ کارشناس", "ارجاع به مستند"])];
    rows.push((
        vec![c(g[0], txt(if duty.is_empty() { "" } else { duty })), c(g[1], txt("")), c(g[2], txt(""))],
        false,
        true,
    ));
    for _ in 0..2 {
        rows.push((g.iter().map(|w| c(*w, txt(""))).collect(), false, true));
    }
    b.push_str(&table(&g, rows, true));
    b.push_str(&p("Hint", "به ازای هر بند قرار یک ردیف؛ هیچ بندی بدون پاسخ نماند."));

    // --- 6 نتیجه نهایی ---
    b.push_str(&h1("۶. نتیجه نهایی"));
    b.push_str(&callout("نظر نهایی کارشناس", fill(&cx, "نتیجه نهایی", "[نظر نهایی، روشن و بدون ابهام، هماهنگ با «نتیجه فوری»]")));
    b.push_str(&spacer());
    b.push_str(&p("Body", "نظریه فوق بر اساس بررسی‌های فنی انجام‌شده و با رعایت بی‌طرفی ارائه شد و تا پایان رسیدگی قابل تکمیل است."));

    // signature block
    let g = [2800u32, 2200, 1800, 2838];
    let tall = format!("{}{}{}", txt(""), txt(""), txt(""));
    let rows = vec![
        header_row(&g, &["نام و نام خانوادگی", "شماره پروانه / مجوز", "تاریخ", "امضا و مهر"]),
        (
            vec![
                c(g[0], fill(&cx, "نام امضاکننده", "[نام کارشناس]")),
                c(g[1], fill(&cx, "شماره پروانه", "[شماره]")),
                c(g[2], fill(&cx, "تاریخ امضا", "[تاریخ]")),
                c(g[3], tall),
            ],
            false,
            true,
        ),
    ];
    b.push_str(&table(&g, rows, true));

    // --- pre-submission checklist (separate page) ---
    b.push_str("<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>");
    b.push_str(&h1("فهرست کنترل پیش از تحویل"));
    b.push_str(&p("Hint", "این صفحه برای خود کارشناس است؛ پس از تکمیل، پیش از ارسال به دادگاه آن را حذف کنید."));
    let items = [
        "پاسخ مستقیم به پرسش قاضی در «نتیجه فوری» آمده و با «نتیجه نهایی» یکسان است.",
        "برای همه بندهای قرار، پاسخ جداگانه نوشته شده است.",
        "اندازه‌ها و برداشت‌های محل با یادداشت‌های بازدید تطبیق داده شد.",
        "مدارک ثبتی، استعلام‌ها و نقشه‌ها پیوست و در بخش مستندات فهرست شده‌اند.",
        "تعداد ابلاغیه‌ها و تاریخ‌ها با پرونده یکی است.",
        "همه [متن‌های داخل کروشه] تکمیل یا حذف شدند.",
        "املا، ارقام و واحدها یک‌بار بازخوانی شد.",
        "مهلت قانونی تحویل رعایت شده یا درخواست تمدید ثبت شده است.",
        "نظریه امضا و مهر شد؛ از پرونده‌ی خود نسخه پشتیبان گرفته شد.",
    ];
    let g = [700u32, TEXT_W - 700];
    let rows: Vec<_> = items
        .iter()
        .map(|t| {
            (
                vec![
                    c(g[0], format!("<w:p><w:pPr><w:pStyle w:val=\"TableText\"/><w:bidi/><w:jc w:val=\"center\"/></w:pPr>{}</w:p>", checkbox(&cx))).mid(),
                    c(g[1], txt(t)).mid(),
                ],
                false,
                true,
            )
        })
        .collect();
    b.push_str(&table(&g, rows, true));

    write_docx(&b, &format!("نظریه کارشناسی · بایگانی {archive} · شعبه {branch}"), out)
}

// ---------- on-site checklist ----------

/// Printable on-site (site-visit) checklist: a table of the 8 information items, pre-filled
/// from the case where the data exists, with empty rows to write in by hand.
pub fn build_site_checklist(db: &Db, case_id: &str, out: &Path) -> Result<()> {
    let case = db
        .get_case(case_id)?
        .ok_or_else(|| Error::Msg("case not found".into()))?;
    let mut actions = db.children("actions", case_id)?;
    let attachments = db.children("attachments", case_id)?;
    actions.reverse();
    let cx = Ctx::new();

    let archive = to_fa_digits(s(&case, "archive_no"));
    let branch = s(&case, "branch");
    let notified = iso_to_jalali(s(&case, "notified_on"));

    let mut info = format!("بایگانی {archive} – شعبه {branch} – ابلاغ {notified}");
    if !s(&case, "location").is_empty() {
        info.push_str(&format!(" – محل: {}", s(&case, "location")));
    }
    let actions_txt = actions
        .iter()
        .map(|a| {
            let mut t = format!("{} {}", iso_to_jalali(s(a, "done_on")), labels::action_kind(s(a, "kind")));
            if !s(a, "result").is_empty() {
                t.push_str(&format!(" ({})", s(a, "result")));
            }
            t
        })
        .collect::<Vec<_>>()
        .join("؛ ");
    let docs_txt = attachments.iter().map(|a| s(a, "file_name").to_string()).collect::<Vec<_>>().join("؛ ");

    // (title, prefilled text, blank lines to leave for handwriting)
    let rows_in: [(&str, String, usize); 8] = [
        ("اطلاعات پرونده", info, 2),
        ("دقیقاً چه چیزی را قاضی خواسته است", s(&case, "duty").to_string(), 3),
        ("ادعای هر یک از طرفین", s(&case, "parties").to_string(), 4),
        ("مدارک موجود", docs_txt, 3),
        ("اقدامات انجام‌شده", actions_txt, 3),
        ("یافته‌های فنی", String::new(), 5),
        ("نتیجه‌گیری مقدماتی", String::new(), 3),
        ("نقشه‌ها و فایل‌ها", String::new(), 3),
    ];

    let g = [500u32, 2400, 5738, 1000];
    let mut rows = vec![header_row(&g, &["#", "مورد", "یادداشت", "انجام شد"])];
    for (i, (title, pre, lines)) in rows_in.iter().enumerate() {
        let mut notes = txt(pre);
        for _ in 1..*lines {
            notes.push_str(&txt(""));
        }
        rows.push((
            vec![
                c(g[0], txt(&fa(i + 1))).fill(PALE),
                c(g[1], head_lbl(title)).fill(PALE),
                c(g[2], notes),
                c(g[3], format!("<w:p><w:pPr><w:pStyle w:val=\"TableText\"/><w:bidi/><w:jc w:val=\"center\"/></w:pPr>{}</w:p>", checkbox(&cx))).mid(),
            ],
            false,
            true,
        ));
    }

    let mut b = banner("چک‌لیست بازدید محلی", &format!("پرونده بایگانی {archive}، شعبه {branch}"));
    b.push_str(&spacer());
    b.push_str(&table(&g, rows, true));
    b.push_str(&spacer());
    let g2 = [3200u32, 2200, 4238];
    b.push_str(&table(
        &g2,
        vec![(
            vec![
                c(g2[0], format!("{}{}", head_lbl("تاریخ بازدید"), txt(""))),
                c(g2[1], format!("{}{}", head_lbl("ساعت"), txt(""))),
                c(g2[2], format!("{}{}", head_lbl("حاضرین"), txt(""))),
            ],
            false,
            true,
        )],
        true,
    ));
    write_docx(&b, &format!("چک‌لیست بازدید · بایگانی {archive} · شعبه {branch}"), out)
}

/// General per-case report: case card + notices + actions + payments + attachments.
/// This is the "export to Word" for a single case (distinct from the opinion draft).
pub fn build_case_report(db: &Db, case_id: &str, out: &Path) -> Result<()> {
    let case = db
        .get_case(case_id)?
        .ok_or_else(|| Error::Msg("case not found".into()))?;
    let mut notices = db.children("notices", case_id)?;
    let mut actions = db.children("actions", case_id)?;
    let payments = db.children("payments", case_id)?;
    let attachments = db.children("attachments", case_id)?;
    notices.reverse();
    actions.reverse();

    let archive = to_fa_digits(s(&case, "archive_no"));
    let branch = s(&case, "branch");
    let notified = iso_to_jalali(s(&case, "notified_on"));
    let names = {
        let raw: Vec<Value> = serde_json::from_str(s(&case, "expert_names")).unwrap_or_default();
        raw.iter().filter_map(Value::as_str).collect::<Vec<_>>().join("، ")
    };
    let expert = {
        let base = labels::expert_type(s(&case, "expert_type"));
        if names.is_empty() { base.to_string() } else { format!("{base}، {names}") }
    };

    let mut wide: Vec<(&str, String)> = Vec::new();
    if !s(&case, "parties").is_empty() {
        wide.push(("طرفین", s(&case, "parties").to_string()));
    }
    if !s(&case, "location").is_empty() {
        wide.push(("محل", s(&case, "location").to_string()));
    }
    if !s(&case, "phone").is_empty() && !has_party_contacts(&case) {
        wide.push(("شماره تماس", s(&case, "phone").to_string()));
    }
    if !s(&case, "duty").is_empty() {
        let label = if has_children(&case) { "تکلیف کارشناسی اولیه" } else { "تکلیف کارشناس" };
        wide.push((label, s(&case, "duty").to_string()));
    }
    if !s(&case, "description").is_empty() {
        wide.push(("توضیحات", s(&case, "description").to_string()));
    }

    let status = if s(&case, "status") == "open" { "باز" } else { "تمام‌شده" };

    let mut b = banner("گزارش پرونده کارشناسی", &format!("بایگانی {archive}، شعبه {branch}، وضعیت: {status}"));
    b.push_str(&spacer());
    b.push_str(&case_card(
        &[
            ("شماره بایگانی", archive.clone(), "شعبه", branch.to_string()),
            ("تاریخ ابلاغ", notified, "نوع کارشناسی", expert),
            ("دستمزد کارشناسی", labels::fee_status(s(&case, "fee_status")).to_string(), "وضعیت پرونده", status.to_string()),
        ],
        &wide,
    ));
    b.push_str(&spacer());

    // notices
    b.push_str(&h2("اخطارها و ابلاغ‌ها"));
    if notices.is_empty() {
        b.push_str(&p("Body", "موردی ثبت نشده است."));
    } else {
        let g = [600u32, 1400, 2100, 900, 4638];
        let mut rows = vec![header_row(&g, &["#", "تاریخ دریافت", "نوع", "فوری", "متن"])];
        for (i, n) in notices.iter().enumerate() {
            let urgent = if n.get("urgent").and_then(Value::as_i64) == Some(1) { "بله" } else { "" };
            rows.push((
                vec![
                    c(g[0], txt(&fa(i + 1))),
                    c(g[1], txt(&iso_to_jalali(s(n, "received_on")))),
                    c(g[2], txt(labels::notice_kind(s(n, "kind")))),
                    c(g[3], txt(urgent)),
                    c(g[4], txt(s(n, "text"))),
                ],
                false,
                true,
            ));
        }
        b.push_str(&table(&g, rows, true));
    }
    b.push_str(&spacer());

    // actions
    b.push_str(&h2("اقدامات انجام‌شده"));
    if actions.is_empty() {
        b.push_str(&p("Body", "موردی ثبت نشده است."));
    } else {
        let g = [600u32, 1300, 1900, 2900, 2938];
        let mut rows = vec![header_row(&g, &["#", "تاریخ", "اقدام", "یادداشت", "نتیجه"])];
        for (i, a) in actions.iter().enumerate() {
            rows.push((
                vec![
                    c(g[0], txt(&fa(i + 1))),
                    c(g[1], txt(&iso_to_jalali(s(a, "done_on")))),
                    c(g[2], txt(labels::action_kind(s(a, "kind")))),
                    c(g[3], txt(s(a, "note"))),
                    c(g[4], txt(s(a, "result"))),
                ],
                false,
                true,
            ));
        }
        b.push_str(&table(&g, rows, true));
    }
    b.push_str(&spacer());

    // payments
    if !payments.is_empty() {
        b.push_str(&h2("پرداخت‌ها"));
        let g = [600u32, 2600, 1600, 4838];
        let mut rows = vec![header_row(&g, &["#", "مبلغ", "تاریخ پرداخت", "توضیح"])];
        for (i, pp) in payments.iter().enumerate() {
            rows.push((
                vec![
                    c(g[0], txt(&fa(i + 1))),
                    c(g[1], txt(s(pp, "amount"))),
                    c(g[2], txt(&iso_to_jalali(s(pp, "paid_on")))),
                    c(g[3], txt(s(pp, "note"))),
                ],
                false,
                true,
            ));
        }
        b.push_str(&table(&g, rows, true));
        b.push_str(&spacer());
    }

    // attachments
    b.push_str(&h2("پیوست‌ها"));
    if attachments.is_empty() {
        b.push_str(&p("Body", "پیوستی ثبت نشده است."));
    } else {
        for a in &attachments {
            b.push_str(&p("Body", &format!("• {}", s(a, "file_name"))));
        }
    }

    write_docx(&b, &format!("گزارش پرونده · بایگانی {archive} · شعبه {branch}"), out)
}

// ---------- package ----------
fn field(instr: &str, sample: &str) -> String {
    format!("<w:fldSimple w:instr=\" {instr} \"><w:r><w:rPr><w:rtl/></w:rPr><w:t>{sample}</w:t></w:r></w:fldSimple>")
}

const NS: &str = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" \
xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" \
xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" \
xmlns:w14=\"http://schemas.microsoft.com/office/word/2010/wordml\" mc:Ignorable=\"w14\"";

fn styles_xml() -> String {
    let font = "<w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\" w:cs=\"B Nazanin\"/>";
    let ps = |id: &str, name: &str, based: &str, ppr: &str, rpr: &str| {
        format!(
            "<w:style w:type=\"paragraph\" w:styleId=\"{id}\"><w:name w:val=\"{name}\"/><w:basedOn w:val=\"{based}\"/><w:qFormat/><w:pPr>{ppr}</w:pPr><w:rPr>{rpr}</w:rPr></w:style>"
        )
    };
    let sz = |n: u32| format!("<w:sz w:val=\"{n}\"/><w:szCs w:val=\"{n}\"/>");
    let bold = "<w:b/><w:bCs/>";
    let col = |c: &str| format!("<w:color w:val=\"{c}\"/>");
    let mut x = format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:styles {NS}>\
<w:docDefaults><w:rPrDefault><w:rPr>{font}{}<w:lang w:val=\"en-US\" w:bidi=\"fa-IR\"/></w:rPr></w:rPrDefault>\
<w:pPrDefault><w:pPr><w:spacing w:after=\"100\" w:line=\"340\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>\
<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/><w:pPr><w:bidi/></w:pPr><w:rPr><w:rtl/></w:rPr></w:style>\
<w:style w:type=\"character\" w:default=\"1\" w:styleId=\"DefaultParagraphFont\"><w:name w:val=\"Default Paragraph Font\"/><w:uiPriority w:val=\"1\"/><w:semiHidden/></w:style>",
        sz(26)
    );
    x.push_str(&ps("Body", "Body Text", "Normal", "<w:jc w:val=\"both\"/>", ""));
    x.push_str(&ps(
        "Heading1", "heading 1", "Normal",
        &format!("<w:keepNext/><w:keepLines/><w:pBdr><w:bottom w:val=\"single\" w:sz=\"12\" w:space=\"4\" w:color=\"{GOLD}\"/></w:pBdr><w:spacing w:before=\"360\" w:after=\"140\"/><w:outlineLvl w:val=\"0\"/>"),
        &format!("{bold}{}{}", col(NAVY), sz(34)),
    ));
    x.push_str(&ps(
        "Heading2", "heading 2", "Normal",
        "<w:keepNext/><w:keepLines/><w:spacing w:before=\"220\" w:after=\"80\"/><w:outlineLvl w:val=\"1\"/>",
        &format!("{bold}{}{}", col("2E6F8E"), sz(28)),
    ));
    x.push_str(&ps("BannerTitle", "Banner Title", "Normal", "<w:spacing w:before=\"220\" w:after=\"40\"/>", &format!("{bold}{}{}", col("FFFFFF"), sz(56))));
    x.push_str(&ps("BannerSub", "Banner Subtitle", "Normal", "<w:spacing w:after=\"220\"/>", &format!("{}{}", col("E8D48A"), sz(24))));
    x.push_str(&ps("CalloutLabel", "Callout Label", "Normal", "<w:keepNext/><w:spacing w:before=\"60\" w:after=\"40\"/>", &format!("{bold}{}{}", col("8A6D00"), sz(22))));
    x.push_str(&ps("StatNum", "Stat Number", "Normal", "<w:spacing w:before=\"80\" w:after=\"0\"/>", &format!("{bold}{}{}", col(NAVY), sz(44))));
    x.push_str(&ps("StatLabel", "Stat Label", "Normal", "<w:spacing w:after=\"80\"/>", &format!("{}{}", col("5A6A7F"), sz(20))));
    x.push_str(&ps("TableText", "Table Text", "Normal", "<w:spacing w:after=\"20\" w:line=\"276\" w:lineRule=\"auto\"/>", &sz(22)));
    x.push_str(&ps("TableHead", "Table Head", "Normal", "<w:keepNext/><w:spacing w:after=\"20\" w:line=\"276\" w:lineRule=\"auto\"/>", &format!("{bold}{}{}", col("FFFFFF"), sz(22))));
    x.push_str(&ps("TableLabel", "Table Label", "Normal", "<w:spacing w:after=\"20\" w:line=\"276\" w:lineRule=\"auto\"/>", &format!("{bold}{}{}", col(NAVY), sz(21))));
    x.push_str(&ps("Hint", "Hint", "Normal", "<w:spacing w:before=\"40\" w:after=\"60\"/>", &format!("<w:i/><w:iCs/>{}{}", col("6B7785"), sz(19))));
    x.push_str(&ps("Spacer", "Spacer", "Normal", "<w:spacing w:after=\"0\" w:line=\"200\" w:lineRule=\"exact\"/>", &sz(8)));
    x.push_str(&ps("Header", "header", "Normal", &format!("<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"4\" w:color=\"{GRID}\"/></w:pBdr><w:spacing w:after=\"0\"/>"), &format!("{}{}", col("5A6A7F"), sz(18))));
    x.push_str(&ps("Footer", "footer", "Normal", &format!("<w:pBdr><w:top w:val=\"single\" w:sz=\"6\" w:space=\"4\" w:color=\"{GRID}\"/></w:pBdr><w:spacing w:after=\"0\"/><w:jc w:val=\"center\"/>"), &format!("{}{}", col("5A6A7F"), sz(18))));
    x.push_str(
        "<w:style w:type=\"character\" w:styleId=\"Placeholder\"><w:name w:val=\"Placeholder Text\"/><w:qFormat/>\
<w:rPr><w:i/><w:iCs/><w:color w:val=\"7A7A7A\"/><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"FFF3C4\"/></w:rPr></w:style>",
    );
    x.push_str("</w:styles>");
    x
}

/// Wraps WordprocessingML body content into a complete RTL A4 .docx package with header/footer.
fn write_docx(body: &str, running_title: &str, out: &Path) -> Result<()> {
    let document = format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
<w:document {NS}><w:body>{body}\
<w:sectPr><w:headerReference w:type=\"default\" r:id=\"rId2\"/><w:footerReference w:type=\"default\" r:id=\"rId3\"/>\
<w:pgSz w:w=\"11906\" w:h=\"16838\"/>\
<w:pgMar w:top=\"1300\" w:right=\"1134\" w:bottom=\"1200\" w:left=\"1134\" w:header=\"567\" w:footer=\"567\" w:gutter=\"0\"/>\
<w:bidi/></w:sectPr></w:body></w:document>"
    );
    let header = format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:hdr {NS}>{}</w:hdr>",
        p("Header", running_title)
    );
    let footer = format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:ftr {NS}>{}</w:ftr>",
        para(
            "Footer",
            &format!("{}{}{}{}", run("صفحه ", None), field("PAGE", "1"), run(" از ", None), field("NUMPAGES", "1"))
        )
    );
    let core = format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">\
<dc:title>{}</dc:title><dc:creator>Moxarea</dc:creator></cp:coreProperties>",
        esc(running_title)
    );

    const CONTENT_TYPES: &str = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\
<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>\
<Default Extension=\"xml\" ContentType=\"application/xml\"/>\
<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>\
<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>\
<Override PartName=\"/word/header1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml\"/>\
<Override PartName=\"/word/footer1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml\"/>\
<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>\
</Types>";
    const RELS: &str = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\
<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>\
<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>\
</Relationships>";
    const DOC_RELS: &str = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\
<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>\
<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/header\" Target=\"header1.xml\"/>\
<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer\" Target=\"footer1.xml\"/>\
</Relationships>";

    let styles = styles_xml();
    let mut zip = ZipWriter::new(File::create(out)?);
    let opts = FileOptions::default();
    for (name, content) in [
        ("[Content_Types].xml", CONTENT_TYPES),
        ("_rels/.rels", RELS),
        ("docProps/core.xml", core.as_str()),
        ("word/document.xml", document.as_str()),
        ("word/_rels/document.xml.rels", DOC_RELS),
        ("word/styles.xml", styles.as_str()),
        ("word/header1.xml", header.as_str()),
        ("word/footer1.xml", footer.as_str()),
    ] {
        zip.start_file(name, opts)?;
        zip.write_all(content.as_bytes())?;
    }
    zip.finish()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::io::Read;

    #[test]
    fn draft_contains_case_data_and_escapes_xml() {
        let db = Db::open_in_memory().unwrap();
        let case = db
            .save("cases", json!({"archive_no":"1405-12","branch":"شعبه <۵> & همکاران","notified_on":"2026-10-04","duty":"تعیین خسارت"}).as_object().unwrap(), None)
            .unwrap();
        db.save("actions", json!({"case_id":case,"kind":"visit","done_on":"2026-10-10","note":"بازدید از محل","result":"انجام شد"}).as_object().unwrap(), None).unwrap();
        db.save("notices", json!({"case_id":case,"kind":"expedite","received_on":"2026-10-12","urgent":1}).as_object().unwrap(), None).unwrap();
        db.save("attachments", json!({"case_id":case,"file_name":"letter.pdf","stored_name":"x.pdf"}).as_object().unwrap(), None).unwrap();

        let out = std::env::temp_dir().join(format!("draft-{}.docx", uuid::Uuid::new_v4()));
        build_opinion_draft(&db, &case, &out).unwrap();

        let mut z = zip::ZipArchive::new(File::open(&out).unwrap()).unwrap();
        let mut xml = String::new();
        z.by_name("word/document.xml").unwrap().read_to_string(&mut xml).unwrap();
        assert!(xml.contains("۱۴۰۵-۱۲"));
        assert!(xml.contains("&lt;۵&gt; &amp; همکاران"));
        assert!(xml.contains("۱۴۰۵/۰۷/۱۲")); // notified date
        assert!(xml.contains("بازدید"));
        assert!(xml.contains("● فوری"));
        assert!(xml.contains("letter.pdf"));
        assert!(xml.contains("w14:checkbox") && xml.contains("<w:showingPlcHdr/>") && xml.contains("w:tblHeader"));
        let mut f = String::new();
        z.by_name("word/footer1.xml").unwrap().read_to_string(&mut f).unwrap();
        assert!(f.contains("NUMPAGES"));
        assert!(xml.contains("<w:bidi/>"));
        // sections appear in the "golden" order
        let order = ["۱. نتیجه فوری", "۲. یافته‌های فنی", "۳. تحلیل و تطبیق", "۴. مستندات", "۵. پاسخ به قرار", "۶. نتیجه نهایی"];
        let pos: Vec<usize> = order.iter().map(|h| xml.find(h).expect(h)).collect();
        assert!(pos.windows(2).all(|w| w[0] < w[1]), "sections out of order: {pos:?}");
        std::fs::copy(&out, "/tmp/sample-draft.docx").ok();
    }
    #[test]
    fn checklist_has_eight_items_and_prefills_case_data() {
        let db = Db::open_in_memory().unwrap();
        let case = db
            .save("cases", json!({"archive_no":"1405-12","branch":"۵","notified_on":"2026-10-04","duty":"تعیین حدود ملک","parties":"الف و ب"}).as_object().unwrap(), None)
            .unwrap();
        db.save("attachments", json!({"case_id":case,"file_name":"map.pdf","stored_name":"y.pdf"}).as_object().unwrap(), None).unwrap();
        let out = std::env::temp_dir().join(format!("check-{}.docx", uuid::Uuid::new_v4()));
        build_site_checklist(&db, &case, &out).unwrap();
        let mut z = zip::ZipArchive::new(File::open(&out).unwrap()).unwrap();
        let mut xml = String::new();
        z.by_name("word/document.xml").unwrap().read_to_string(&mut xml).unwrap();
        assert!(xml.contains("<w:tbl>") && xml.contains("<w:bidiVisual/>"));
        assert!(xml.matches("<w:trPr><w:cantSplit/></w:trPr>").count() >= 8);
        for t in ["اطلاعات پرونده", "مدارک موجود", "نقشه‌ها و فایل‌ها", "تعیین حدود ملک", "map.pdf", "الف و ب"] {
            assert!(xml.contains(t), "missing {t}");
        }
        std::fs::copy(&out, "/tmp/sample-checklist.docx").ok();
    }
}
