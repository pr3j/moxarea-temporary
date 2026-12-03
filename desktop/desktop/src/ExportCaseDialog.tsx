import { t } from "./i18n";
import { Modal } from "./Dialogs";
import { DocIcon, ExcelIcon, PdfIcon, TableIcon, TemplateIcon } from "./icons";

export type CaseFormat = "xlsx" | "docx" | "md" | "txt" | "pdf";

/** Picks the export format for a single case (info + notices + actions + payments + attachments). */
export default function ExportCaseDialog(props: { onClose: () => void; onPick: (f: CaseFormat) => void }) {
  const item = (f: CaseFormat, label: string, hint: string, icon: React.ReactNode) => (
    <button className="export-item" onClick={() => props.onPick(f)}>
      {icon}
      <span>
        <b>{label}</b>
        <small>{hint}</small>
      </span>
    </button>
  );
  return (
    <Modal title={t("خروجی این پرونده")} onClose={props.onClose}>
      <div className="export-grid">
        {item("xlsx", "Excel (xlsx)", t("جدول بخش‌بخش با قاب و راست‌چین"), <ExcelIcon size={22} />)}
        {item("docx", "Word (docx)", t("گزارش کامل با فصل‌ها و جدول‌ها"), <DocIcon size={22} />)}
        {item("md", "Markdown", t("یادداشت متنی پرونده"), <TemplateIcon size={22} />)}
        {item("txt", "متن ساده", t("هر ردیف در یک خط"), <TableIcon size={22} />)}
        {item("pdf", "PDF", t("از پنجره چاپ، Print to PDF را انتخاب کنید"), <PdfIcon size={22} />)}
      </div>
    </Modal>
  );
}
