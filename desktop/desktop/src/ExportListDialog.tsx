import { t } from "./i18n";
import { Modal } from "./Dialogs";
import { DocIcon, ExcelIcon, PdfIcon, TableIcon, TemplateIcon } from "./icons";

export type ListFormat = "xlsx" | "csv" | "md" | "txt" | "pdf";

/** Picks the export format for the case list (all rows matching the current filter/search). */
export default function ExportListDialog(props: { onClose: () => void; onPick: (f: ListFormat) => void }) {
  const item = (f: ListFormat, label: string, hint: string, icon: React.ReactNode) => (
    <button className="export-item" onClick={() => props.onPick(f)}>
      {icon}
      <span>
        <b>{label}</b>
        <small>{hint}</small>
      </span>
    </button>
  );
  return (
    <Modal title={t("خروجی از فهرست پرونده‌ها")} onClose={props.onClose}>
      <div className="export-grid">
        {item("xlsx", "Excel (xlsx)", t("جدول با قاب و راست‌چین"), <ExcelIcon size={22} />)}
        {item("csv", "CSV", t("ساده برای هر برنامه صفحه‌گسترده"), <TableIcon size={22} />)}
        {item("md", "Markdown", t("جدول متنی برای یادداشت‌ها"), <DocIcon size={22} />)}
        {item("txt", "متن ساده", t("هر پرونده در یک خط"), <TemplateIcon size={22} />)}
        {item("pdf", "PDF", t("از پنجره چاپ، Print to PDF را انتخاب کنید"), <PdfIcon size={22} />)}
      </div>
    </Modal>
  );
}
