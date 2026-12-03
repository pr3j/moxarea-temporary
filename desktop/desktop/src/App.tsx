import { open, save } from "@tauri-apps/plugin-dialog";
import { listen } from "@tauri-apps/api/event";
import { t, useI18n } from "./i18n";
import SettingsDialog from "./SettingsDialog";
import TemplatesDialog from "./TemplatesDialog";
import { useSettings } from "./settings";
import { useCallback, useEffect, useRef, useState, type ReactNode } from "react";
import { api, errorText, type VaultStatus } from "./api";
import CaseDetail from "./CaseDetail";
import { CaseDialog } from "./Dialogs";
import ExportListDialog, { type ListFormat } from "./ExportListDialog";
import { NotesDialog, TodoDialog } from "./NotesTodos";
import LockScreen from "./LockScreen";
import LicenseScreen from "./LicenseScreen";
import SyncDialog from "./SyncDialog";
import { BackupIcon, BellIcon, BranchIcon, CheckIcon, CoinsIcon, GearIcon, HourglassIcon, KeyIcon, LockIcon, NoteIcon, PinIcon, PlusIcon, RestoreIcon, SearchIcon, SnoozeIcon, SyncIcon, TemplateIcon, TodoIcon, WarnIcon, XIcon } from "./icons";
import { AskPassphraseDialog, ExportBackupDialog } from "./PassphraseDialogs";
import { AuthLineupDialog } from "./auth";
import { isoToJalali, notifiedAgoLabel, toFa, todayIso } from "./jalali";
import { parseSearch } from "./search";
import { feeStatuses, expertTypes } from "./labels";
import type { CaseRow, CaseStats } from "./types";

type Filter = "all" | "open" | "urgent" | "overdue" | "noAction" | "unpaid" | "done" | "visit" | "supplementary";

const IDLE_LOCK_MS = 5 * 60 * 1000;
const SEARCH_DEBOUNCE_MS = 220;

const EMPTY_STATS: CaseStats = { total: 0, open: 0, urgent: 0, overdue: 0, noAction: 0, unpaid: 0, done: 0, visit: 0, supplementary: 0 };

/** Pill colours come from the active theme (editable in the theme studio). */
const PILL_COLORS: Record<Filter, string> = {
  all: "var(--st-all)",
  open: "var(--st-open)",
  urgent: "var(--st-urgent)",
  overdue: "var(--st-overdue)",
  noAction: "var(--st-no-action)",
  unpaid: "var(--st-unpaid)",
  done: "var(--st-done)",
  visit: "var(--st-visit)",
  supplementary: "var(--st-supplementary)",
};

const PILL_LABELS: Record<Filter, string> = {
  all: "همه",
  open: "پرونده باز",
  urgent: "فوری",
  overdue: "سررسید گذشته",
  noAction: "اقدام‌نشده",
  unpaid: "دستمزد پرداخت‌نشده",
  done: "تمام‌شده",
  visit: "بازدید",
  supplementary: "نظریه تکمیلی",
};

/** Best-matching filter for a case row, so the list cards carry the same colour as the pills. */
function caseStatus(r: CaseRow): Filter {
  if (r.status !== "open") return "done";
  if (r.urgent_open > 0) return "urgent";
  if (r.overdue_count > 0) return "overdue";
  if ((r.supplementary_count ?? 0) > 0) return "supplementary";
  if ((r.action_count ?? 0) === 0) return "noAction";
  if (r.fee_status !== "paid") return "unpaid";
  return "open";
}

interface RowIcon { key: string; color: string; title: string; node: React.ReactNode }

/** Every status a row can carry, described as an icon so nothing needs a filter to be seen. */
function caseIcons(r: CaseRow): RowIcon[] {
  const icons: RowIcon[] = [];
  if (r.status !== "open") {
    icons.push({ key: "done", color: "var(--st-done)", title: "تمام‌شده", node: <CheckIcon size={15} /> });
  }
  if ((r.supplementary_count ?? 0) > 0) {
    icons.push({ key: "sup", color: "var(--st-supplementary)", title: "نظریه تکمیلی", node: <BranchIcon size={15} /> });
  }
  if (r.urgent_open > 0) {
    icons.push({ key: "urgent", color: "var(--st-urgent)", title: "فوری", node: <WarnIcon size={15} /> });
  }
  if (r.overdue_count > 0) {
    icons.push({ key: "overdue", color: "var(--st-overdue)", title: "سررسید گذشته", node: <SnoozeIcon size={15} /> });
  }
  if ((r.due_soon ?? 0) > 0) {
    icons.push({ key: "soon", color: "var(--soon)", title: "مهلت نزدیک", node: <HourglassIcon size={14} /> });
  }
  const paid = r.fee_status === "paid";
  icons.push({
    key: "fee",
    color: paid ? "var(--st-done)" : "var(--st-unpaid)",
    title: paid ? "پرداخت شده" : "پرداخت‌نشده",
    node: <CoinsIcon size={15} />,
  });
  if (r.status === "open" && (r.action_count ?? 0) === 0) {
    icons.push({ key: "noAction", color: "var(--st-no-action)", title: "اقدام‌نشده", node: <TodoIcon size={15} /> });
  }
  if (r.status === "open" && icons.length === 1) {
    icons.push({ key: "open", color: "var(--st-open)", title: "باز", node: <BellIcon size={15} /> });
  }
  return icons;
}

function Main(props: { onLocked: () => void }) {
  const { settings, update } = useSettings();
  const [rows, setRows] = useState<CaseRow[]>([]);
  const [total, setTotal] = useState(0);
  const [stats, setStats] = useState<CaseStats>(EMPTY_STATS);
  const [filter, setFilter] = useState<Filter>("open");
  const [query, setQuery] = useState("");
  const [debounced, setDebounced] = useState("");
  const [selected, setSelected] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [exporting, setExporting] = useState(false);
  const [exportList, setExportList] = useState(false);
  const [changingPass, setChangingPass] = useState(false);
  const [syncing, setSyncing] = useState(false);
  const [templatesOpen, setTemplatesOpen] = useState(false);
  const [notesOpen, setNotesOpen] = useState(false);
  const [todoOpen, setTodoOpen] = useState(false);
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [askPass, setAskPass] = useState<{ src: string; wrong: boolean } | null>(null);
  const [refresh, setRefresh] = useState(0);

  // pagination (server-side: only one page crosses the IPC bridge)
  const [page, setPage] = useState(1);
  const [jump, setJump] = useState("");
  const pageSize = settings.page_size > 0 ? settings.page_size : 20;
  const pageCount = Math.max(1, Math.ceil(total / pageSize));
  const safePage = Math.min(Math.max(1, page), pageCount);

  // panel resizing (drag handle between the list and the detail pane)
  const [dragW, setDragW] = useState<number | null>(null);
  const dragWRef = useRef(0);
  const asideRef = useRef<HTMLElement | null>(null);
  const [dragging, setDragging] = useState(false);

  const lockNow = useCallback(() => {
    void api.vaultLock().finally(props.onLocked);
  }, [props]);

  // auto-lock after inactivity
  useEffect(() => {
    let timer = window.setTimeout(lockNow, IDLE_LOCK_MS);
    const reset = () => {
      window.clearTimeout(timer);
      timer = window.setTimeout(lockNow, IDLE_LOCK_MS);
    };
    const events = ["mousemove", "keydown", "mousedown", "wheel"];
    events.forEach((e) => window.addEventListener(e, reset));
    return () => {
      window.clearTimeout(timer);
      events.forEach((e) => window.removeEventListener(e, reset));
    };
  }, [lockNow]);

  const notify = useCallback((m: string) => {
    setToast(m);
    window.setTimeout(() => setToast(null), 5000);
  }, []);

  useEffect(() => {
    const id = window.setTimeout(() => setDebounced(query), SEARCH_DEBOUNCE_MS);
    return () => window.clearTimeout(id);
  }, [query]);

  // one server-side query for the visible page; stats power the pills
  useEffect(() => {
    let alive = true;
    const parsed = parseSearch(debounced);
    api
      .caseRowsPaged({ filter, text: parsed.text, ops: parsed.ops, page: safePage, page_size: pageSize })
      .then((p) => {
        if (!alive) return;
        setRows(p.rows);
        setTotal(p.total);
      })
      .catch((e) => alive && notify(errorText(e)));
    api.caseStats().then((s) => alive && setStats(s)).catch(() => undefined);
    return () => {
      alive = false;
    };
  }, [filter, debounced, safePage, pageSize, refresh, notify]);

  useEffect(() => {
    setPage(1);
    setJump("");
  }, [filter, debounced, pageSize, refresh]);

  const goJump = () => {
    const n = Number(jump);
    if (Number.isFinite(n) && n >= 1) setPage(Math.min(Math.floor(n), pageCount));
    setJump("");
  };

  // pin: pinned cases stay on top of the list; drag a pinned card onto another to reorder them
  const [pinDrag, setPinDrag] = useState<string | null>(null);
  const togglePin = (r: CaseRow) => {
    api.setCasePinned(r.id, r.pinned !== 1)
      .then(() => setRefresh((n) => n + 1))
      .catch((e) => notify(errorText(e)));
  };
  const dropPin = (targetId: string) => {
    const dragged = pinDrag;
    setPinDrag(null);
    if (!dragged || dragged === targetId) return;
    const order = rows.filter((x) => x.pinned === 1).map((x) => x.id);
    if (!order.includes(dragged) || !order.includes(targetId)) return;
    order.splice(order.indexOf(dragged), 1);
    order.splice(order.indexOf(targetId), 0, dragged);
    api.reorderPinned(order)
      .then(() => setRefresh((n) => n + 1))
      .catch((e) => notify(errorText(e)));
  };

  // drag the handle to resize the case-list panel
  useEffect(() => {
    if (!dragging) return;
    const move = (e: MouseEvent) => {
      const rect = asideRef.current?.getBoundingClientRect();
      if (!rect) return;
      const anchoredRight = rect.left + rect.width / 2 > window.innerWidth / 2;
      const w = Math.round(anchoredRight ? rect.right - e.clientX : e.clientX - rect.left);
      const clamped = Math.max(240, Math.min(760, w));
      dragWRef.current = clamped;
      setDragW(clamped);
    };
    const up = () => {
      setDragging(false);
      setDragW(null);
      if (dragWRef.current) void update({ panel_width: dragWRef.current });
    };
    window.addEventListener("mousemove", move);
    window.addEventListener("mouseup", up);
    document.body.classList.add("resizing");
    return () => {
      window.removeEventListener("mousemove", move);
      window.removeEventListener("mouseup", up);
      document.body.classList.remove("resizing");
    };
  }, [dragging, update]);

  const exportBackup = async (pass: string | null) => {
    setExporting(false);
    const dest = await save({
      defaultPath: `expert-notices-${todayIso()}.${pass ? "enbak" : "zip"}`,
      filters: [pass ? { name: "Encrypted backup", extensions: ["enbak"] } : { name: "ZIP", extensions: ["zip"] }],
    });
    if (!dest) return;
    try {
      await api.exportBackup(dest, pass);
      notify(t("پشتیبان ذخیره شد"));
    } catch (e) {
      notify(t("خطا در پشتیبان‌گیری: {err}", { err: errorText(e) }));
    }
  };

  const runImport = async (src: string, pass: string | null) => {
    try {
      const n = await api.importBackup(src, pass);
      setAskPass(null);
      notify(t("{n} مورد وارد یا به‌روزرسانی شد", { n: toFa(n) }));
      setRefresh((v) => v + 1);
    } catch (e) {
      const code = String(e);
      if (code === "NEEDS_PASSPHRASE") setAskPass({ src, wrong: false });
      else if (code === "WRONG_PASSPHRASE") setAskPass({ src, wrong: true });
      else notify(t("فایل پشتیبان معتبر نیست: {err}", { err: errorText(e) }));
    }
  };

  const importBackup = async () => {
    const src = await open({
      multiple: false,
      filters: [{ name: "Backup", extensions: ["enbak", "zip"] }],
    });
    if (!src || Array.isArray(src)) return;
    await runImport(src, null);
  };

  /** Exports every case matching the current filter + search (not just the page). */
  const doExportList = async (format: ListFormat) => {
    setExportList(false);
    try {
      const parsed = parseSearch(debounced);
      const all: CaseRow[] = [];
      let p = 1;
      for (;;) {
        const chunk = await api.caseRowsPaged({ filter, text: parsed.text, ops: parsed.ops, page: p, page_size: 200 });
        all.push(...chunk.rows);
        if (all.length >= chunk.total || chunk.rows.length === 0) break;
        p += 1;
      }
      const headers = [
        t("شماره بایگانی"), t("نام شعبه"), t("تاریخ ابلاغ"), t("نوع کارشناسی"), t("طرفین"),
        t("شماره تماس"), t("محل"), t("دستمزد کارشناسی"), t("وضعیت"),
      ];
      const data = all.map((r) => [
        toFa(r.archive_no), r.branch, isoToJalali(r.notified_on),
        [t(expertTypes[r.expert_type] ?? ""), expertNamesOf(r).join("، ")].filter(Boolean).join("، "),
        r.parties ?? "", r.phone ?? "", r.location ?? "", t(feeStatuses[r.fee_status] ?? ""),
        r.status === "open" ? t("باز") : t("تمام‌شده"),
      ]);
      const stem = `${t("فهرست پرونده‌ها")}-${todayIso()}`;
      if (format === "xlsx") {
        const dest = await save({ defaultPath: `${stem}.xlsx`, filters: [{ name: "Excel", extensions: ["xlsx"] }] });
        if (!dest) return;
        const n = await api.exportXlsx(dest, headers, data);
        notify(t("{n} ردیف ذخیره شد", { n: toFa(n) }));
        await api.openPath(dest);
      } else if (format === "csv" || format === "md" || format === "txt") {
        const dest = await save({ defaultPath: `${stem}.${format}`, filters: [{ name: format.toUpperCase(), extensions: [format] }] });
        if (!dest) return;
        const content =
          format === "csv"
            ? [headers, ...data].map((row) => row.map((c) => `"${c.replaceAll('"', '""')}"`).join(",")).join("\r\n")
            : format === "md"
              ? [`| ${headers.join(" | ")} |`, `| ${headers.map(() => "---").join(" | ")} |`, ...data.map((row) => `| ${row.map((c) => c.replaceAll("|", "\\|")).join(" | ")} |`)].join("\n")
              : data.map((row) => row.join("  |  ")).join("\r\n");
        await api.writeTextFile(dest, "\uFEFF" + content);
        notify(t("{n} ردیف ذخیره شد", { n: toFa(all.length) }));
        await api.openPath(dest);
      } else {
        // PDF: hand the table to the system print dialog (choose "Microsoft Print to PDF")
        window.dispatchEvent(new CustomEvent("print-list", { detail: { headers, data, title: t("فهرست پرونده‌ها") } }));
      }
    } catch (e) {
      notify(errorText(e));
    }
  };

  const dock = (title: string, onClick: () => void, icon: ReactNode, cls = "") => (
    <button key={title} className={`dock-btn ${cls}`} title={title} aria-label={title} onClick={onClick}>
      {icon}
    </button>
  );

  const pills: Filter[] = ["all", "open", "urgent", "overdue", "noAction", "unpaid", "done", "visit", "supplementary"];
  const pillCount = (f: Filter) =>
    f === "all" ? stats.total : f === "noAction" ? stats.noAction : (stats[f as keyof CaseStats] as number);

  const searchBox = (
    <>
      <div className="search-box">
        <SearchIcon size={15} />
        <input
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder={t("جست‌وجو: شماره بایگانی، شعبه، طرفین، محل…")}
          aria-label={t("جست‌وجو…")}
        />
        {query && (
          <button className="icon" title={t("پاک کردن جست‌وجو")} aria-label={t("پاک کردن جست‌وجو")} onClick={() => setQuery("")}>
            <XIcon size={14} />
          </button>
        )}
      </div>
      <details className="search-help">
        <summary>{t("راهنمای جست‌وجوی پیشرفته")}</summary>
        <div className="help-grid">
          <code dir="rtl">شعبه:تهران</code><span>{t("جست‌وجو در نام شعبه")}</span>
          <code dir="rtl">وضعیت:باز</code><span>{t("باز / تمام‌شده")}</span>
          <code dir="rtl">فوری</code><span>{t("پرونده‌های با اخطار فوری")}</span>
          <code dir="rtl">-فوری</code><span>{t("بدون اخطار فوری")}</span>
          <code dir="rtl">سررسید</code><span>{t("دارای مهلت گذشته")}</span>
          <code dir="rtl">دستمزد:پرداخت‌نشده</code><span>{t("وضعیت دستمزد")}</span>
          <code dir="rtl">اقدام:ندارد</code><span>{t("بدون اقدام ثبت‌شده")}</span>
          <code dir="rtl">محل:کرج</code><span>{t("محل ملک")}</span>
          <code dir="rtl">طرف:احمدی</code><span>{t("نام طرفین")}</span>
          <code dir="rtl">تکلیف:نقشه</code><span>{t("متن تکلیف کارشناس")}</span>
          <code dir="rtl">متن:استعلام</code><span>{t("متن اخطارها و یادداشت اقدام‌ها")}</span>
          <code dir="rtl">"احمدی 0912"</code><span>{t("عبارت دقیق با گیومه")}</span>
        </div>
      </details>
    </>
  );

  return (
    <>
    <div className={`app dock-${settings.dock_side} panel-${settings.panel_side}`}>
      <nav className="dock" aria-label={t("داک")}>
        {dock(t("+ پرونده جدید"), () => setCreating(true), <PlusIcon size={20} />, "fab")}
        <div className="dock-sep" />
        {dock(t("خروجی پشتیبان"), () => setExporting(true), <BackupIcon size={18} />)}
        {dock(t("بازیابی از پشتیبان"), () => void importBackup(), <RestoreIcon size={18} />)}
        {dock(t("همگام‌سازی با موبایل"), () => setSyncing(true), <SyncIcon size={18} />)}
        {dock(t("قالب‌های متن"), () => setTemplatesOpen(true), <TemplateIcon size={18} />)}
        {dock(t("یادداشت‌ها"), () => setNotesOpen(true), <NoteIcon size={18} />)}
        {dock(t("کارها"), () => setTodoOpen(true), <TodoIcon size={18} />)}
        {dock(t("روش‌های ورود"), () => setChangingPass(true), <KeyIcon size={18} />)}
        <div className="grow" />
        {dock(t("تنظیمات"), () => setSettingsOpen(true), <GearIcon size={19} />)}
        {dock(t("قفل برنامه"), lockNow, <LockIcon size={18} />)}
      </nav>

      <div className="content">
        <aside
          ref={asideRef}
          className={`panel search-${settings.search_position}`}
          style={{ width: dragW ?? settings.panel_width }}
        >
          {settings.search_position === "top" && searchBox}

          <div className="pills" role="tablist" aria-label={t("فیلتر پرونده‌ها")}>
            {pills.map((f) => (
              <button
                key={f}
                role="tab"
                aria-selected={filter === f}
                className={`pill${filter === f ? " sel" : ""}`}
                style={{ "--pill": PILL_COLORS[f] } as React.CSSProperties}
                title={t(PILL_LABELS[f])}
                onClick={() => setFilter(f)}
              >
                <span>{t(PILL_LABELS[f])}</span>
                <b>{toFa(pillCount(f))}</b>
              </button>
            ))}
          </div>

          <div className="list">
            {rows.length === 0 && <div className="empty">{t("پرونده‌ای یافت نشد")}</div>}
            {rows.map((r) => (
              <div
                key={r.id}
                className={`case st ${r.urgent_open > 0 ? "urgent" : ""} ${selected === r.id ? "sel" : ""} ${r.status === "done" ? "dim" : ""} ${r.pinned === 1 ? "pinned" : ""} ${pinDrag === r.id ? "pin-drag" : ""}`}
                style={{ "--pill": PILL_COLORS[caseStatus(r)] } as React.CSSProperties}
                title={t(PILL_LABELS[caseStatus(r)])}
                onClick={() => setSelected(r.id)}
                draggable={r.pinned === 1}
                onDragStart={(e) => {
                  if (r.pinned !== 1) return e.preventDefault();
                  e.dataTransfer.effectAllowed = "move";
                  setPinDrag(r.id);
                }}
                onDragOver={(e) => {
                  if (pinDrag && r.pinned === 1 && pinDrag !== r.id) e.preventDefault();
                }}
                onDrop={(e) => {
                  e.preventDefault();
                  dropPin(r.id);
                }}
                onDragEnd={() => setPinDrag(null)}
              >
                <div className="title">
                  <span className="case-title-text">
                    {t("بایگانی")} <bdi dir="ltr">{toFa(r.archive_no)}</bdi>، {r.branch}
                  </span>
                  <button
                    className={`pin-btn${r.pinned === 1 ? " on" : ""}`}
                    title={r.pinned === 1 ? t("برداشتن پین") : t("پین کردن")}
                    aria-label={r.pinned === 1 ? t("برداشتن پین") : t("پین کردن")}
                    onClick={(e) => {
                      e.stopPropagation();
                      togglePin(r);
                    }}
                  >
                    <PinIcon size={13} />
                  </button>
                  <span className="case-icons">
                    {caseIcons(r).map((ic) => (
                      <span key={ic.key} className="st-ic" style={{ color: ic.color }} title={t(ic.title)} aria-label={t(ic.title)}>
                        {ic.node}
                      </span>
                    ))}
                  </span>
                </div>
                <small>
                  {t("ابلاغ:")} {isoToJalali(r.notified_on)}
                  {notifiedAgoLabel(r.notified_on) && (
                    <span className="days-ago"> · {notifiedAgoLabel(r.notified_on)}</span>
                  )} · {toFa(r.notice_count)} {t("اخطار ·")}{" "}
                  {toFa(r.action_count)} {t("اقدام ·")} {toFa(r.payment_count ?? 0)} {t("پرداخت ·")} {t(feeStatuses[r.fee_status] ?? "")}
                </small>
                {r.duty && <small className="clip">{r.duty}</small>}
              </div>
            ))}
          </div>

          <div className="list-foot">
            <button className="icon" title={t("خروجی از فهرست")} aria-label={t("خروجی از فهرست")} onClick={() => setExportList(true)}>
              <BackupIcon size={15} />
            </button>
            {pageCount > 1 && (
              <div className="pager" role="navigation" aria-label={t("صفحه‌بندی")}>
                <button
                  className="icon pager-arrow"
                  title={t("صفحه قبلی")}
                  aria-label={t("صفحه قبلی")}
                  disabled={safePage <= 1}
                  onClick={() => setPage(safePage - 1)}
                >
                  <span className="pager-arrow-glyph">›</span>
                </button>
                <span className="pager-info">
                  {t("صفحه")} {toFa(safePage)} {t("از")} {toFa(pageCount)}
                </span>
                <input
                  className="pager-jump"
                  dir="ltr"
                  inputMode="numeric"
                  placeholder="#"
                  aria-label={t("رفتن به صفحه")}
                  value={jump}
                  onChange={(e) => setJump(e.target.value.replace(/[^0-9]/g, ""))}
                  onKeyDown={(e) => {
                    if (e.key === "Enter") goJump();
                  }}
                  onBlur={goJump}
                />
                <button
                  className="icon pager-arrow"
                  title={t("صفحه بعدی")}
                  aria-label={t("صفحه بعدی")}
                  disabled={safePage >= pageCount}
                  onClick={() => setPage(safePage + 1)}
                >
                  <span className="pager-arrow-glyph">‹</span>
                </button>
              </div>
            )}
            {pageCount <= 1 && <span className="pager-info">{toFa(total)} {t("پرونده")}</span>}
          </div>

          {settings.search_position === "bottom" && searchBox}
        </aside>

        <div
          className={`resizer ${dragging ? "active" : ""}`}
          role="separator"
          aria-orientation="vertical"
          aria-label={t("تغییر اندازه پنل")}
          onMouseDown={(e) => {
            e.preventDefault();
            dragWRef.current = settings.panel_width;
            setDragging(true);
          }}
        />

        <main className="main">
          {selected ? (
            <CaseDetail
              key={selected}
              caseId={selected}
              notify={notify}
              onChanged={() => setRefresh((v) => v + 1)}
              onDeleted={() => {
                setSelected(null);
                setRefresh((v) => v + 1);
              }}
            />
          ) : (
            <div className="empty big">{t("یک پرونده را انتخاب کنید یا پرونده جدید بسازید")}</div>
          )}
        </main>
      </div>

      {creating && (
        <CaseDialog
          onClose={() => setCreating(false)}
          onSave={(v) => {
            setCreating(false);
            void api
              .save("cases", v)
              .then(async (id) => {
                setRefresh((v) => v + 1);
                setSelected(id);
              })
              .catch((e) => notify(errorText(e)));
          }}
        />
      )}
      {settingsOpen && <SettingsDialog onClose={() => setSettingsOpen(false)} />}
      {templatesOpen && <TemplatesDialog onClose={() => setTemplatesOpen(false)} notify={notify} />}
      {notesOpen && <NotesDialog onClose={() => setNotesOpen(false)} notify={notify} />}
      {todoOpen && <TodoDialog onClose={() => setTodoOpen(false)} notify={notify} />}
      {exportList && <ExportListDialog onClose={() => setExportList(false)} onPick={(f) => void doExportList(f)} />}
      {syncing && <SyncDialog onClose={() => { setSyncing(false); setRefresh((v) => v + 1); }} />}
      {exporting && <ExportBackupDialog onClose={() => setExporting(false)} onSubmit={(p) => void exportBackup(p)} />}
      {changingPass && (
        <AuthLineupDialog
          onClose={() => setChangingPass(false)}
          onDone={() => {
            setChangingPass(false);
            notify(t("روش‌های ورود به‌روزرسانی شد"));
          }}
        />
      )}
      {askPass && (
        <AskPassphraseDialog
          title={askPass.wrong ? t("رمز اشتباه بود؛ دوباره وارد کنید") : t("رمز عبور پشتیبان")}
          onClose={() => setAskPass(null)}
          onSubmit={(p) => void runImport(askPass.src, p)}
        />
      )}
      {toast && <div className="toast">{toast}</div>}
    </div>
    <PrintListener />
    </>
  );
}

/** The expert names of a case as a list (panel cases carry several names). */
function expertNamesOf(r: CaseRow): string[] {
  try {
    const v = JSON.parse((r.expert_names as string) || "[]");
    return Array.isArray(v) ? v.filter((x) => typeof x === "string") : [];
  } catch {
    return [];
  }
}

/** Renders a hidden table and calls `window.print()` when asked from `doExportList`. */
function PrintListener() {
  const [print, setPrint] = useState<null | { headers: string[]; data: string[][]; title: string }>(null);
  useEffect(() => {
    const on = (e: Event) => setPrint((e as CustomEvent).detail);
    window.addEventListener("print-list", on);
    return () => window.removeEventListener("print-list", on);
  }, []);
  useEffect(() => {
    if (!print) return;
    const id = window.setTimeout(() => {
      window.print();
      setPrint(null);
    }, 60);
    return () => window.clearTimeout(id);
  }, [print]);
  if (!print) return null;
  return (
    <div className="print-only">
      <h2>{print.title}</h2>
      <table>
        <thead>
          <tr>{print.headers.map((h) => <th key={h}>{h}</th>)}</tr>
        </thead>
        <tbody>
          {print.data.map((row, i) => (
            <tr key={i}>{row.map((c, j) => <td key={j}>{c}</td>)}</tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export default function App() {
  useI18n(); // re-render everything when the language changes
  const [licensed, setLicensed] = useState<boolean | "loading">("loading");
  const [status, setStatus] = useState<VaultStatus | "loading">("loading");

  useEffect(() => {
    api.licenseStatus().then((r) => setLicensed(!!r?.licensed)).catch(() => setLicensed(false));
  }, []);

  useEffect(() => {
    if (!licensed || licensed === "loading") return;
    api.vaultStatus().then(setStatus).catch(() => setStatus("locked"));
    const onLocked = () => setStatus("locked");
    window.addEventListener("vault-locked", onLocked);
    const unlisten = listen("vault-locked", onLocked).catch(() => undefined);
    return () => {
      window.removeEventListener("vault-locked", onLocked);
      void unlisten.then((u) => u?.());
    };
  }, [licensed]);

  if (licensed === "loading") return <div className="empty big">…</div>;
  if (!licensed) return <LicenseScreen onLicensed={() => setLicensed(true)} />;
  if (status === "loading") return <div className="empty big">…</div>;
  return status !== "unlocked" ? (
    <LockScreen status={status} onUnlocked={() => setStatus("unlocked")} />
  ) : (
    <Main onLocked={() => setStatus("locked")} />
  );
}
