import { open, save } from "@tauri-apps/plugin-dialog";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import { t } from "./i18n";
import { useCallback, useEffect, useRef, useState } from "react";
import { api, errorText } from "./api";
import { useConfirm } from "./confirm";
import { ActionDialog, CaseDialog, DutyDialog, Modal, NoticeDialog, PaymentDialog, contactsOf } from "./Dialogs";
import { historyText, historyWhen, type HistoryEvent } from "./historyView";
import ExportCaseDialog, { type CaseFormat } from "./ExportCaseDialog";
import { NotesDialog, TodoDialog } from "./NotesTodos";
import { isoToJalali, notifiedAgoLabel, todayIso, toFa } from "./jalali";
import { actionKinds, expertTypes, feeStatuses, noticeKinds, paymentDestinations } from "./labels";
import {
  BranchIcon, ClipIcon, CoinsIcon, DocIcon, DownloadIcon, ExcelIcon, EyeIcon, FolderOpenIcon, HistoryIcon, ImageIcon,
  NoteIcon, PdfIcon, TemplateIcon, TodoIcon, TrashIcon, VolumeIcon,
} from "./icons";
import type { CaseRow, Duty, Row } from "./types";

type Dialog =
  | { type: "case" }
  | { type: "notice"; row?: Row }
  | { type: "action"; row?: Row }
  | { type: "payment"; row?: Row }
  | null;

type PreviewKind = "image" | "video" | "audio" | "other";

const text = (v: unknown) => (typeof v === "string" ? v : "");
const baseName = (p: string) => p.split(/[\\/]/).pop() ?? p;
const extOf = (name: string) => (name.includes(".") ? name.split(".").pop()!.toLowerCase() : "");
const isImage = (name: string) => /\.(jpe?g|png|webp|bmp|gif|avif)$/i.test(name);
const isVideo = (name: string) => /\.(mp4|mov|webm|mkv|avi|m4v)$/i.test(name);
const isAudio = (name: string) => /\.(mp3|wav|ogg|m4a|aac|flac)$/i.test(name);

const kindOf = (name: string): PreviewKind =>
  isImage(name) ? "image" : isVideo(name) ? "video" : isAudio(name) ? "audio" : "other";

/** A small FontAwesome-style icon standing in for the file when no thumbnail is available. */
function fileIcon(name: string) {
  if (isImage(name)) return <ImageIcon size={26} />;
  if (isVideo(name)) return <EyeIcon size={26} />;
  if (isAudio(name)) return <VolumeIcon size={26} />;
  const ext = extOf(name);
  if (ext === "pdf") return <PdfIcon size={26} />;
  if (["xls", "xlsx", "csv", "ods"].includes(ext)) return <ExcelIcon size={26} />;
  if (["doc", "docx", "rtf", "odt", "txt", "md"].includes(ext)) return <DocIcon size={26} />;
  return <ClipIcon size={26} />;
}

function namesOf(json: unknown): string[] {
  try {
    const v = JSON.parse(typeof json === "string" && json ? json : "[]");
    return Array.isArray(v) ? v.map((x) => String(x)) : [];
  } catch {
    return [];
  }
}

/** The duty chain of a case (n=0 initial, n>0 supplementary), tolerant of old/partial rows. */
function dutiesOf(json: unknown): Duty[] {
  try {
    const v = JSON.parse(typeof json === "string" && json ? json : "[]");
    if (!Array.isArray(v)) return [];
    return v
      .map((x) => {
        const o = (x ?? {}) as Record<string, unknown>;
        return { n: Number(o.n) || 0, text: String(o.text ?? ""), at: typeof o.at === "string" ? o.at : undefined };
      })
      .filter((d) => d.text.trim() !== "");
  } catch {
    return [];
  }
}

export default function CaseDetail(props: {
  caseId: string;
  onChanged: () => void;
  onDeleted: () => void;
  notify: (m: string) => void;
}) {
  const { caseId, onChanged, onDeleted, notify } = props;
  const confirm = useConfirm();
  const [c, setC] = useState<CaseRow | null>(null);
  const [notices, setNotices] = useState<Row[]>([]);
  const [actions, setActions] = useState<Row[]>([]);
  const [atts, setAtts] = useState<Row[]>([]);
  const [payments, setPayments] = useState<Row[]>([]);
  const [history, setHistory] = useState<HistoryEvent[] | null>(null);
  const [dialog, setDialog] = useState<Dialog>(null);
  const [supplementary, setSupplementary] = useState(false);
  const [exportCase, setExportCase] = useState(false);
  const [notesOpen, setNotesOpen] = useState(false);
  const [todoOpen, setTodoOpen] = useState(false);
  const [preview, setPreview] = useState<{ url: string; name: string; kind: PreviewKind } | null>(null);
  const [thumbs, setThumbs] = useState<Record<string, string>>({});
  const [dragging, setDragging] = useState(false);
  const thumbsRef = useRef<Record<string, string>>({});

  const load = useCallback(async () => {
    const [cc, n, a, f, p] = await Promise.all([
      api.getCase(caseId),
      api.children("notices", caseId),
      api.children("actions", caseId),
      api.children("attachments", caseId),
      api.children("payments", caseId),
    ]);
    setC(cc);
    setNotices(n);
    setActions(a);
    setAtts(f);
    setPayments(p);
  }, [caseId]);

  useEffect(() => {
    load().catch((e) => notify(errorText(e)));
    setHistory(null);
    api.readHistoryEvents(caseId).then(setHistory).catch(() => setHistory([]));
  }, [load, caseId, notify]);

  const run = async (fn: () => Promise<unknown>) => {
    try {
      await fn();
      await load();
      onChanged();
    } catch (e) {
      notify(errorText(e));
    }
  };

  const del = async (table: string, id: string, what: string) => {
    if (await confirm(t("حذف {what}؟", { what }))) void run(() => api.remove(table, id));
  };

  const addPaths = async (paths: string[]) => {
    if (paths.length === 0) return;
    try {
      await run(async () => {
        for (const p of paths) await api.addAttachment(caseId, p, baseName(p));
      });
    } catch {
      /* run already reported it */
    }
  };
  const addPathsRef = useRef(addPaths);
  addPathsRef.current = addPaths;

  const addFiles = async () => {
    const picked = await open({ multiple: true });
    if (!picked) return;
    const paths = Array.isArray(picked) ? picked : [picked];
    void addPaths(paths);
  };

  // Desktop drag-and-drop: dropping OS files anywhere on the window attaches them.
  useEffect(() => {
    let un: (() => void) | undefined;
    getCurrentWebview()
      .onDragDropEvent((ev) => {
        const p = ev.payload;
        if (p.type === "over") {
          setDragging(true);
        } else if (p.type === "drop") {
          setDragging(false);
          if (p.paths.length > 0) void addPathsRef.current(p.paths);
        } else {
          setDragging(false);
        }
      })
      .then((f) => {
        un = f;
      })
      .catch(() => {});
    return () => un?.();
  }, []);

  // Image thumbnails, loaded once per stored file, cleared when the list changes.
  useEffect(() => {
    let alive = true;
    (async () => {
      const next: Record<string, string> = {};
      for (const f of atts) {
        const sn = text(f.stored_name);
        if (!sn || !isImage(sn)) continue;
        if (thumbsRef.current[sn]) {
          next[sn] = thumbsRef.current[sn];
          continue;
        }
        try {
          const bytes = await api.readAttachmentBytes(caseId, sn);
          if (!alive) return;
          next[sn] = URL.createObjectURL(new Blob([bytes]));
        } catch {
          /* skipped: not previewable */
        }
      }
      if (!alive) return;
      for (const [k, u] of Object.entries(thumbsRef.current)) if (!next[k]) URL.revokeObjectURL(u);
      thumbsRef.current = next;
      setThumbs(next);
    })();
    return () => {
      alive = false;
    };
  }, [atts, caseId]);

  useEffect(() => () => Object.values(thumbsRef.current).forEach((u) => URL.revokeObjectURL(u)), []);

  const download = async (storedName: string, fileName: string) => {
    try {
      const dest = await save({ defaultPath: fileName });
      if (!dest) return;
      await api.downloadAttachment(caseId, storedName, dest);
      notify(t("فایل ذخیره شد"));
    } catch (e) {
      notify(errorText(e));
    }
  };

  const showPreview = async (storedName: string, fileName: string) => {
    try {
      const bytes = await api.readAttachmentBytes(caseId, storedName);
      const url = URL.createObjectURL(new Blob([bytes]));
      setPreview({ url, name: fileName, kind: kindOf(fileName) });
    } catch (e) {
      notify(errorText(e));
    }
  };

  const closePreview = () => {
    if (preview) URL.revokeObjectURL(preview.url);
    setPreview(null);
  };

  /** The case broken into section / item / detail rows (for xlsx, PDF and plain text). */
  const caseTable = (): { headers: string[]; data: string[][] } => {
    const headers = [t("بخش"), t("مورد"), t("توضیح")];
    const data: string[][] = [];
    if (c) {
      const stored = dutiesOf(c.duties);
      const hasSup = stored.length > 0 || Boolean(c.branch_of);
      const chain = stored.length ? stored : c.duty ? [{ n: 0, text: c.duty }] : [];
      const info: [string, string][] = [
        [t("شماره بایگانی:"), toFa(c.archive_no)],
        [t("شعبه:"), c.branch],
        [t("تاریخ ابلاغ:"), isoToJalali(c.notified_on)],
        [t("نوع کارشناسی:"), [t(expertTypes[c.expert_type] ?? ""), namesOf(c.expert_names).join("، ")].filter(Boolean).join("، ")],
        [t("دستمزد کارشناسی"), t(feeStatuses[c.fee_status] ?? "")],
        [t("وضعیت"), c.status === "done" ? t("تمام‌شده") : t("باز")],
      ];
      if (c.location) info.push([t("محل:"), c.location]);
      if (c.parties) info.push([t("طرفین:"), c.parties]);
      for (const d of chain) {
        info.push([
          d.n > 0
            ? t("نظریه تکمیلی {n}:", { n: toFa(d.n) })
            : hasSup
              ? t("تکلیف کارشناسی اولیه:")
              : t("تکلیف کارشناس:"),
          d.text,
        ]);
      }
      if (c.description) info.push([t("توضیحات:"), c.description]);
      for (const [k, v] of info) data.push([t("اطلاعات پرونده"), k.replace(/:$/, ""), v]);
      for (const n of notices) {
        data.push([
          t("اخطارها و ابلاغ‌ها"),
          isoToJalali(text(n.received_on)),
          [t(noticeKinds[text(n.kind)] ?? ""), n.urgent === 1 ? `(${t("فوری")})` : "", text(n.text)].filter(Boolean).join(" "),
        ]);
      }
      for (const a of actions) {
        data.push([
          t("اقدامات (ثبتی، استعلام، بازدید…)"),
          isoToJalali(text(a.done_on)),
          [t(actionKinds[text(a.kind)] ?? ""), text(a.note), text(a.result) && `→ ${text(a.result)}`].filter(Boolean).join("، "),
        ]);
      }
      for (const p of payments) {
        const dest = t(paymentDestinations[text(p.destination)] ?? "");
        data.push([t("پرداخت‌ها"), isoToJalali(text(p.paid_on)), [text(p.amount), dest || "-", text(p.note)].filter(Boolean).join("، ")]);
      }
      for (const f of atts) data.push([t("پیوست‌ها"), text(f.file_name), ""]);
    }
    return { headers, data };
  };

  const doExportCase = async (format: CaseFormat) => {
    setExportCase(false);
    if (format === "docx") {
      if (!c) return;
      const dest = await save({
        defaultPath: `${t("پرونده")}-${c.archive_no}.docx`,
        filters: [{ name: "Word", extensions: ["docx"] }],
      });
      if (!dest) return;
      try {
        await api.exportCaseDocx(caseId, dest);
        await api.openPath(dest);
      } catch (e) {
        notify(errorText(e));
      }
      return;
    }
    if (format === "md") return void exportMarkdown();
    const { headers, data } = caseTable();
    const stem = `${t("پرونده")}-${c?.archive_no ?? ""}`;
    try {
      if (format === "xlsx") {
        const dest = await save({ defaultPath: `${stem}.xlsx`, filters: [{ name: "Excel", extensions: ["xlsx"] }] });
        if (!dest) return;
        const n = await api.exportXlsx(dest, headers, data);
        notify(t("{n} ردیف ذخیره شد", { n: toFa(n) }));
        await api.openPath(dest);
      } else if (format === "txt") {
        const dest = await save({ defaultPath: `${stem}.txt`, filters: [{ name: "TXT", extensions: ["txt"] }] });
        if (!dest) return;
        const content = [headers, ...data].map((row) => row.join("  |  ")).join("\r\n");
        await api.writeTextFile(dest, "\uFEFF" + content);
        notify(t("{n} ردیف ذخیره شد", { n: toFa(data.length) }));
        await api.openPath(dest);
      } else {
        window.dispatchEvent(
          new CustomEvent("print-list", { detail: { headers, data, title: `${t("پرونده")} ${c?.archive_no ?? ""}` } }),
        );
      }
    } catch (e) {
      notify(errorText(e));
    }
  };

  /** The whole case as a Markdown note (info + notices + actions + payments + attachments). */
  const exportMarkdown = async () => {
    if (!c) return;
    const dest = await save({
      defaultPath: `${t("پرونده")}-${c.archive_no}.md`,
      filters: [{ name: "Markdown", extensions: ["md"] }],
    });
    if (!dest) return;
    try {
      const lines: string[] = [];
      lines.push(`# ${t("پرونده بایگانی")} ${c.archive_no}، ${c.branch}`);
      lines.push("");
      lines.push(`- ${t("تاریخ ابلاغ:")} ${isoToJalali(c.notified_on)}`);
      lines.push(`- ${t("نوع کارشناسی:")} ${t(expertTypes[c.expert_type] ?? "")} ${namesOf(c.expert_names).join("، ")}`);
      lines.push(`- ${t("دستمزد کارشناسی")}: ${t(feeStatuses[c.fee_status] ?? "")}`);
      if (c.location) lines.push(`- ${t("محل:")} ${c.location}`);
      if (c.parties) lines.push(`- ${t("طرفین:")} ${c.parties}`);
      const stored = dutiesOf(c.duties);
      const hasSup = stored.length > 0 || Boolean(c.branch_of);
      const chain = stored.length ? stored : c.duty ? [{ n: 0, text: c.duty }] : [];
      for (const d of chain) {
        const label = d.n > 0
          ? t("نظریه تکمیلی {n}:", { n: toFa(d.n) })
          : hasSup
            ? t("تکلیف کارشناسی اولیه:")
            : t("تکلیف کارشناس:");
        lines.push(`\n**${label}**\n\n${d.text}`);
      }
      if (c.description) lines.push(`\n**${t("توضیحات:")}**\n\n${c.description}`);
      if (notices.length) {
        lines.push(`\n## ${t("اخطارها و ابلاغ‌ها")}\n`);
        for (const n of notices) {
          lines.push(`- ${isoToJalali(text(n.received_on))}، ${t(noticeKinds[text(n.kind)] ?? "")}${n.urgent === 1 ? ` (${t("فوری")})` : ""}${text(n.text) ? `: ${text(n.text)}` : ""}`);
        }
      }
      if (actions.length) {
        lines.push(`\n## ${t("اقدامات (ثبتی، استعلام، بازدید…)")}\n`);
        for (const a of actions) {
          lines.push(`- ${isoToJalali(text(a.done_on))}، ${t(actionKinds[text(a.kind)] ?? "")}${text(a.note) ? `: ${text(a.note)}` : ""}${text(a.result) ? ` → ${text(a.result)}` : ""}`);
        }
      }
      if (payments.length) {
        lines.push(`\n## ${t("پرداخت‌ها")}\n`);
        for (const p of payments) {
          const dest = t(paymentDestinations[text(p.destination)] ?? "");
          lines.push(`- ${isoToJalali(text(p.paid_on))}، ${text(p.amount)}${dest ? `، ${dest}` : ""}${text(p.note) ? ` (${text(p.note)})` : ""}`);
        }
      }
      if (atts.length) {
        lines.push(`\n## ${t("پیوست‌ها")}\n`);
        for (const f of atts) lines.push(`- ${text(f.file_name)}`);
      }
      await api.writeTextFile(dest, "\uFEFF" + lines.join("\n"));
      await api.openPath(dest);
    } catch (e) {
      notify(errorText(e));
    }
  };

  if (!c) return <div className="empty">{t("در حال بارگذاری…")}</div>;
  const done = c.status === "done";
  const names = namesOf(c.expert_names);
  const contacts = contactsOf(c.party_contacts, c.parties, c.phone);
  const storedDuties = dutiesOf(c.duties);
  const hasSup = storedDuties.length > 0 || Boolean(c.branch_of);
  const dutyChain: Duty[] = storedDuties.length
    ? storedDuties
    : c.duty
      ? [{ n: 0, text: c.duty }]
      : [];
  const nextDutyNo = dutyChain.reduce((m, d) => Math.max(m, d.n), 0) + 1;
  const dutyLabel = (d: Duty, asInitial = hasSup) =>
    d.n > 0
      ? t("نظریه تکمیلی {n}:", { n: toFa(d.n) })
      : asInitial
        ? t("تکلیف کارشناسی اولیه:")
        : t("تکلیف کارشناس:");
  const payer = contacts.map((x) => x.name).filter(Boolean).join("، ") || c.parties || "";

  return (
    <div className="detail">
      {dragging && (
        <div className="drop-overlay" aria-hidden="true">
          <div className="drop-box">
            <ClipIcon size={30} />
            <p>{t("فایل را اینجا رها کنید")}</p>
          </div>
        </div>
      )}
      <header className="detail-head">
        <h2>
          {t("پرونده بایگانی")} <bdi dir="ltr">{toFa(c.archive_no)}</bdi>، {c.branch}
          {hasSup && <span className="badge sup-badge">{t("نظریه تکمیلی")}</span>}
          {done && <span className="badge done-badge">{t("تمام‌شده")}</span>}
        </h2>
        <div className="row wrap">
          <button className="primary tool" onClick={() => setExportCase(true)}><TemplateIcon /> {t("خروجی این پرونده")}</button>
          <button className="tool" onClick={() => setNotesOpen(true)}><NoteIcon /> {t("یادداشت پرونده")}</button>
          <button className="tool" onClick={() => setTodoOpen(true)}><TodoIcon /> {t("کارهای پرونده")}</button>
          <button className="tool" onClick={() => void api.openCaseFolder(caseId).catch((e) => notify(errorText(e)))}>
            <FolderOpenIcon /> {t("پوشه پرونده")}
          </button>
          <button className="tool" onClick={() => setSupplementary(true)}><BranchIcon /> {t("نظریه تکمیلی")}</button>
          <button onClick={() => setDialog({ type: "case" })}>{t("ویرایش")}</button>
          <button
            className="danger"
            onClick={async () => {
              if (await confirm(t("این پرونده و همه اخطارها و اقدامات آن حذف شود؟"))) {
                void api.removeCase(caseId).then(onDeleted).catch((e) => notify(errorText(e)));
              }
            }}
          >
            {t("حذف")}
          </button>
        </div>
      </header>

      <section className="card info">
        <div className="info-grid2">
          <div className="fi s4">
            <span className="fi-k">{t("شماره بایگانی:")}</span>
            <div className="fi-v"><bdi dir="ltr">{toFa(c.archive_no)}</bdi></div>
          </div>
          <div className="fi s4">
            <span className="fi-k">{t("شعبه:")}</span>
            <div className="fi-v">{c.branch}</div>
          </div>
          <div className="fi s4">
            <span className="fi-k">{t("تاریخ ابلاغ:")}</span>
            <div className="fi-v">
              {isoToJalali(c.notified_on)}
              {notifiedAgoLabel(c.notified_on) && (
                <span className="muted"> · {notifiedAgoLabel(c.notified_on)}</span>
              )}
            </div>
          </div>
          <div className="fi s7">
            <span className="fi-k">{t("نوع کارشناسی:")}</span>
            <div className="fi-v">
              {t(expertTypes[c.expert_type] ?? "")}
              {names.length > 0 && <span className="muted">، {names.join("، ")}</span>}
            </div>
          </div>
          <div className="fi s5">
            <span className="fi-k">{t("محل:")}</span>
            <div className="fi-v">{c.location || "-"}</div>
          </div>
          <div className="fi s12">
            <span className="fi-k">{t("طرفین:")}</span>
            <div className="fi-v">
              {contacts.length === 0 ? (
                "-"
              ) : (
                <div className="party-view">
                  {contacts.map((x, i) => (
                    <div key={i}>
                      {x.name || "-"}
                      {x.phone && (
                        <>
                          {" - "}
                          <a dir="ltr" href={`tel:${x.phone}`}>
                            {x.phone}
                          </a>
                        </>
                      )}
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
          {dutyChain.map((d, i) => (
            <div className="fi s12" key={`duty-${i}`}>
              <span className="fi-k">{dutyLabel(d)}</span>
              <div className="fi-v duty-text">{d.text}</div>
            </div>
          ))}
          {c.description && (
            <div className="fi s12">
              <span className="fi-k">{t("توضیحات:")}</span>
              <div className="fi-v duty-text">{c.description}</div>
            </div>
          )}
          <div className="fi s6">
            <span className="fi-k">{t("دستمزد کارشناسی")}</span>
            <select
              value={c.fee_status}
              onChange={(e) => void run(() => api.save("cases", { fee_status: e.target.value }, caseId))}
            >
              {Object.entries(feeStatuses).map(([k, v]) => <option key={k} value={k}>{t(v)}</option>)}
            </select>
          </div>
          <div className="fi s6">
            <span className="fi-k">{t("وضعیت")}</span>
            <label className="check">
              <input
                type="checkbox"
                checked={done}
                onChange={(e) => void run(() => api.save("cases", { status: e.target.checked ? "done" : "open" }, caseId))}
              />
              {t("پرونده تمام شد (نظریه ارسال شد)")}
            </label>
          </div>
        </div>
      </section>

      <div className="detail-sections">
        <section className="card">
          <div className="card-head">
            <h3>{t("اخطارها و ابلاغ‌ها")}</h3>
            <button onClick={() => setDialog({ type: "notice" })}>{t("+ افزودن")}</button>
          </div>
          {notices.length === 0 && <p className="muted">{t("موردی ثبت نشده")}</p>}
          {notices.map((n) => {
            const urgent = n.urgent === 1;
            const nDone = n.done === 1;
            const due = text(n.due_on);
            const overdue = !nDone && due !== "" && due < todayIso();
            return (
              <div key={String(n.id)} className={`item ${urgent && !nDone ? "urgent" : ""}`}>
                <input
                  type="checkbox"
                  checked={nDone}
                  title={t("انجام شد")}
                  onChange={(e) => void run(() => api.save("notices", { done: e.target.checked ? 1 : 0 }, String(n.id)))}
                />
                <div className="grow" onClick={() => setDialog({ type: "notice", row: n })}>
                  <div className={nDone ? "struck" : ""}>
                    {t(noticeKinds[text(n.kind)] ?? "")}
                    {urgent && <span className="badge">{t("فوری")}</span>}
                    {overdue && <span className="badge warn-badge">{t("سررسید گذشته")}</span>}
                  </div>
                  <small>
                    {isoToJalali(text(n.received_on))}
                    {due && ` · ${t("مهلت")}: ${isoToJalali(due)}`}
                    {text(n.text) && `، ${text(n.text)}`}
                  </small>
                </div>
                <button className="icon" title={t("حذف")} aria-label={t("حذف")} onClick={() => del("notices", String(n.id), t("این اخطار"))}><TrashIcon /></button>
              </div>
            );
          })}
        </section>

        <section className="card">
          <div className="card-head">
            <h3>{t("اقدامات (ثبتی، استعلام، بازدید…)")}</h3>
            <button onClick={() => setDialog({ type: "action" })}>{t("+ افزودن")}</button>
          </div>
          {actions.length === 0 && <p className="muted">{t("موردی ثبت نشده")}</p>}
          {actions.map((a) => (
            <div key={String(a.id)} className="item">
              <div className="grow" onClick={() => setDialog({ type: "action", row: a })}>
                <div>{t(actionKinds[text(a.kind)] ?? "")}</div>
                <small>
                  {isoToJalali(text(a.done_on))}
                  {text(a.note) && `، ${text(a.note)}`}
                  {text(a.result) && ` (${t("نتیجه")}: ${text(a.result)})`}
                </small>
              </div>
              <button className="icon" title={t("حذف")} aria-label={t("حذف")} onClick={() => del("actions", String(a.id), t("این اقدام"))}><TrashIcon /></button>
            </div>
          ))}
        </section>

        <section className="card">
          <div className="card-head">
            <h3>
              <CoinsIcon size={15} /> {t("پرداخت‌ها")}
              {payments.length > 0 && <span className="badge">{toFa(payments.length)} {t("قسمت")}</span>}
            </h3>
            <button onClick={() => setDialog({ type: "payment" })}>{t("+ ثبت پرداخت")}</button>
          </div>
          {payer && <p className="muted payer">{t("پرداخت‌کننده:")} {payer}</p>}
          {payments.length === 0 && <p className="muted">{t("پرداختی ثبت نشده")}</p>}
          {payments.map((p) => (
            <div key={String(p.id)} className="item">
              <div className="grow" onClick={() => setDialog({ type: "payment", row: p })}>
                <div><b>{text(p.amount)}</b></div>
                <small>
                  {isoToJalali(text(p.paid_on))} · {t(paymentDestinations[text(p.destination)] ?? "-")}
                  {text(p.note) && `، ${text(p.note)}`}
                </small>
              </div>
              <button className="icon" title={t("حذف")} aria-label={t("حذف")} onClick={() => del("payments", String(p.id), t("این پرداخت"))}><TrashIcon /></button>
            </div>
          ))}
        </section>

        <section className="card full">
          <div className="card-head">
            <h3>{t("پیوست‌ها")}</h3>
            <div className="row">
              <button onClick={() => void api.openCaseFolder(caseId).catch((e) => notify(errorText(e)))}>
                <FolderOpenIcon size={14} /> {t("پوشه پرونده")}
              </button>
              <button onClick={() => void addFiles()}>{t("+ افزودن فایل")}</button>
            </div>
          </div>
          <div className="att-drop" onClick={() => void addFiles()} role="button" tabIndex={0}>
            <ClipIcon size={16} /> {t("فایل‌های این پرونده را اینجا رها کنید یا دکمهٔ «افزودن فایل» را بزنید")}
          </div>
          {atts.length === 0 && <p className="muted">{t("موردی ثبت نشده")}</p>}
          <div className="att-grid">
            {atts.map((f) => {
              const sn = text(f.stored_name);
              const name = text(f.file_name);
              const kind = kindOf(name);
              const thumb = thumbs[sn];
              const ext = extOf(name);
              return (
                <div key={String(f.id)} className="att-card">
                  <button
                    type="button"
                    className="att-thumb"
                    title={t("باز کردن")}
                    aria-label={t("باز کردن")}
                    onClick={() => void api.openAttachment(caseId, sn).catch((e) => notify(errorText(e)))}
                  >
                    {thumb && kind === "image" ? <img src={thumb} alt={name} /> : fileIcon(name)}
                  </button>
                  <div className="att-meta">
                    <div className="att-name" title={name}>{name}</div>
                    {ext && <span className="att-ext">{ext}</span>}
                  </div>
                  <div className="att-actions">
                    {kind !== "other" && (
                      <button className="icon" title={t("پیش‌نمایش")} aria-label={t("پیش‌نمایش")} onClick={() => void showPreview(sn, name)}>
                        <EyeIcon size={14} />
                      </button>
                    )}
                    <button className="icon" title={t("ذخیره یک نسخه")} aria-label={t("ذخیره یک نسخه")} onClick={() => void download(sn, name)}>
                      <DownloadIcon size={14} />
                    </button>
                    <button className="icon" title={t("حذف")} aria-label={t("حذف")} onClick={() => del("attachments", String(f.id), t("این پیوست"))}>
                      <TrashIcon size={14} />
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        </section>

        <details className="card history-card full">
          <summary>
            <HistoryIcon size={15} /> {t("تاریخچه پرونده")}
          </summary>
          <button
            className="icon history-refresh"
            title={t("به‌روزرسانی")}
            aria-label={t("به‌روزرسانی")}
            onClick={(e) => {
              e.preventDefault();
              api.readHistoryEvents(caseId).then(setHistory).catch(() => setHistory([]));
            }}
          >
            <HistoryIcon size={14} />
          </button>
          {history === null ? (
            <p className="muted">{t("در حال بارگذاری…")}</p>
          ) : history.length === 0 ? (
            <p className="muted">{t("هنوز رویدادی ثبت نشده")}</p>
          ) : (
            <ul className="history-list">
              {history.map((e, i) => (
                <li key={i}>
                  <span>{historyText(e)}</span>
                  <small className="muted">{historyWhen(e.at)}</small>
                </li>
              ))}
            </ul>
          )}
        </details>
      </div>

      {exportCase && <ExportCaseDialog onClose={() => setExportCase(false)} onPick={(f) => void doExportCase(f)} />}
      {notesOpen && (
        <NotesDialog caseId={caseId} title={t("یادداشت پرونده")} onClose={() => setNotesOpen(false)} notify={notify} onChanged={onChanged} />
      )}
      {todoOpen && (
        <TodoDialog caseId={caseId} title={t("کارهای پرونده")} onClose={() => setTodoOpen(false)} notify={notify} onChanged={onChanged} />
      )}
      {preview && (
        <Modal title={`${preview.name}، ${t("شماره بایگانی:")} ${toFa(c.archive_no)}`} onClose={closePreview} wide>
          <div className="preview-img">
            {preview.kind === "image" ? (
              <img src={preview.url} alt={preview.name} />
            ) : preview.kind === "video" ? (
              <video src={preview.url} controls autoPlay playsInline />
            ) : (
              <audio src={preview.url} controls autoPlay />
            )}
          </div>
        </Modal>
      )}
      {dialog?.type === "case" && (
        <CaseDialog
          existing={c}
          onClose={() => setDialog(null)}
          onSave={(v) => {
            setDialog(null);
            // Keep the chain in sync when the current duty is edited: the last entry mirrors `duty`.
            const d = dutiesOf(c.duties);
            if (d.length > 0 && typeof v.duty === "string") {
              d[d.length - 1] = { ...d[d.length - 1], text: v.duty };
              v = { ...v, duties: JSON.stringify(d) };
            }
            void run(() => api.save("cases", v, caseId));
          }}
        />
      )}
      {dialog?.type === "notice" && (
        <NoticeDialog
          existing={dialog.row}
          onClose={() => setDialog(null)}
          onSave={(v) => {
            const id = dialog.row ? String(dialog.row.id) : undefined;
            setDialog(null);
            void run(() => api.save("notices", { ...v, case_id: caseId }, id));
          }}
        />
      )}
      {dialog?.type === "action" && (
        <ActionDialog
          existing={dialog.row}
          onClose={() => setDialog(null)}
          onSave={(v) => {
            const id = dialog.row ? String(dialog.row.id) : undefined;
            setDialog(null);
            void run(() => api.save("actions", { ...v, case_id: caseId }, id));
          }}
        />
      )}
      {dialog?.type === "payment" && (
        <PaymentDialog
          existing={dialog.row}
          onClose={() => setDialog(null)}
          onSave={(v) => {
            const id = dialog.row ? String(dialog.row.id) : undefined;
            setDialog(null);
            void run(() => api.save("payments", { ...v, case_id: caseId }, id));
          }}
        />
      )}
      {supplementary && c && (
        <DutyDialog
          previous={dutyChain}
          labels={(d) => dutyLabel(d, true)}
          nextLabel={t("نظریه تکمیلی {n}:", { n: toFa(nextDutyNo) })}
          onClose={() => setSupplementary(false)}
          onSave={(body) => {
            setSupplementary(false);
            const next: Duty[] = [...dutyChain, { n: nextDutyNo, text: body, at: todayIso() }];
            void run(() =>
              api.save("cases", { duties: JSON.stringify(next), duty: body, status: "open" }, caseId),
            ).then(() => notify(t("نظریه تکمیلی ثبت شد")));
          }}
        />
      )}
    </div>
  );
}
