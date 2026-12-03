//! Minimal but genuine .xlsx writer (a ZIP of OOXML parts) for the case list.
//! Headers + rows arrive pre-formatted from the UI. Clean by construction:
//! one header style, one body style with thin borders, right-to-left sheet.

use crate::{Error, Result};
use std::io::{Cursor, Write};
use zip::{write::FileOptions, ZipWriter};

fn esc(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

fn col_name(mut n: usize) -> String {
    let mut s = String::new();
    loop {
        s.insert(0, (b'A' + (n % 26) as u8) as char);
        if n < 26 {
            break;
        }
        n = n / 26 - 1;
    }
    s
}

pub fn build_xlsx(headers: &[String], rows: &[Vec<String>]) -> Result<Vec<u8>> {
    if headers.is_empty() {
        return Err(Error::Msg("no columns".into()));
    }
    let ncols = headers.len();
    // column widths from content (cap 60, floor 12)
    let mut widths = vec![12usize; ncols];
    for (i, h) in headers.iter().enumerate() {
        widths[i] = widths[i].max(h.chars().count().min(60));
    }
    for r in rows {
        for (i, c) in r.iter().enumerate().take(ncols) {
            widths[i] = widths[i].max(c.chars().count().min(60));
        }
    }

    let mut sheet = String::from(
        r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0" rightToLeft="1"/></sheetViews><sheetFormat defaultRowHeight="18"/><cols>"#,
    );
    for (i, w) in widths.iter().enumerate() {
        sheet.push_str(&format!(
            "<col min=\"{}\" max=\"{}\" width=\"{:.1}\" customWidth=\"1\"/>",
            i + 1,
            i + 1,
            (*w as f32) * 1.35
        ));
    }
    sheet.push_str("</cols><sheetData>");
    let row_xml = |idx: usize, cells: &[String], style: u32| {
        let mut s = format!("<row r=\"{}\">", idx);
        for (i, c) in cells.iter().enumerate().take(ncols) {
            s.push_str(&format!(
                "<c r=\"{}{}\" s=\"{}\" t=\"inlineStr\"><is><t>{}</t></is></c>",
                col_name(i),
                idx,
                style,
                esc(c)
            ));
        }
        // pad short rows so every row has the same shape
        for i in cells.len()..ncols {
            s.push_str(&format!("<c r=\"{}{}\" s=\"{}\"/>", col_name(i), idx, style));
        }
        s.push_str("</row>");
        s
    };
    sheet.push_str(&row_xml(1, headers, 1));
    for (ri, r) in rows.iter().enumerate() {
        sheet.push_str(&row_xml(ri + 2, r, 2));
    }
    sheet.push_str("</sheetData></worksheet>");

    let styles = r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts><fills><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF1F3A5F"/><bgColor indexed="64"/></patternFill></fill><borders><border><left/><right/><top/><bottom/><diagonal/></border><border><left style="thin"><color auto="1"/></left><right style="thin"><color auto="1"/></right><top style="thin"><color auto="1"/></top><bottom style="thin"><color auto="1"/></bottom><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFill="1"/><xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0"/></cellXfs></styleSheet>"#;

    let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
    let opts = FileOptions::default();
    let files: &[(&str, &str)] = &[
        ("[Content_Types].xml",
            r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>"#),
        ("_rels/.rels",
            r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
        ("xl/workbook.xml",
            r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="cases" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
        ("xl/_rels/workbook.xml.rels",
            r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="../styles.xml"/></Relationships>"#),
    ];
    for (name, content) in files {
        zip.start_file(*name, opts)?;
        zip.write_all(content.as_bytes())?;
    }
    zip.start_file("xl/worksheets/sheet1.xml", opts)?;
    zip.write_all(sheet.as_bytes())?;
    zip.start_file("xl/styles.xml", opts)?;
    zip.write_all(styles.as_bytes())?;
    Ok(zip.finish()?.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;

    #[test]
    fn xlsx_is_a_valid_zip_with_borders_and_rtl() {
        let bytes = build_xlsx(
            &["بایگانی".to_string(), "شعبه".to_string()],
            &[vec!["۱۴۰۵-۷۷".to_string(), "شعبه ۳".to_string()]],
        )
        .unwrap();
        assert!(bytes.starts_with(b"PK"));
        let mut zip = zip::ZipArchive::new(Cursor::new(bytes)).unwrap();
        let mut sheet = String::new();
        zip.by_name("xl/worksheets/sheet1.xml").unwrap().read_to_string(&mut sheet).unwrap();
        assert!(sheet.contains("rightToLeft=\"1\""));
        assert!(sheet.contains("۱۴۰۵-۷۷"));
        let mut styles = String::new();
        zip.by_name("xl/styles.xml").unwrap().read_to_string(&mut styles).unwrap();
        assert!(styles.contains("style=\"thin\""));
    }

    #[test]
    fn xlsx_escapes_xml_and_rejects_empty_headers() {
        assert!(build_xlsx(&[], &[]).is_err());
        let bytes = build_xlsx(&["a<b".to_string()], &[vec!["x&y".to_string()]]).unwrap();
        let mut zip = zip::ZipArchive::new(Cursor::new(bytes)).unwrap();
        let mut sheet = String::new();
        zip.by_name("xl/worksheets/sheet1.xml").unwrap().read_to_string(&mut sheet).unwrap();
        assert!(sheet.contains("a&lt;b") && sheet.contains("x&amp;y"));
    }
}
