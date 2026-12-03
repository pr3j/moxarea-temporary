import { useCallback, useEffect, useState } from "react";
import { t } from "./i18n";
import { api, errorText } from "./api";
import { Modal } from "./Dialogs";
import { isoToJalali } from "./jalali";
import { PlusIcon, TodoIcon, TrashIcon } from "./icons";
import type { Row } from "./types";

const text = (v: unknown) => (typeof v === "string" ? v : "");
const when = (r: Row) => isoToJalali(text(r.updated_at || r.created_at).slice(0, 10));

/** Universal (caseId == null) or per-case notes. Free text, newest first. */
export function NotesDialog(props: {
  caseId?: string | null;
  title?: string;
  onClose: () => void;
  notify: (m: string) => void;
  onChanged?: () => void;
}) {
  const { caseId = null, onClose, notify } = props;
  const [rows, setRows] = useState<Row[]>([]);
  const [draft, setDraft] = useState("");

  const load = useCallback(() => {
    api.notesRows(caseId).then(setRows).catch((e) => notify(errorText(e)));
  }, [caseId, notify]);

  useEffect(load, [load]);

  const run = async (fn: () => Promise<unknown>) => {
    try {
      await fn();
      load();
      props.onChanged?.();
    } catch (e) {
      notify(errorText(e));
    }
  };

  const add = () => {
    const body = draft.trim();
    if (!body) return;
    setDraft("");
    void run(() => api.save("notes", { case_id: caseId, body }));
  };

  const setBody = (id: string, body: string) =>
    setRows((rs) => rs.map((r) => (String(r.id) === id ? { ...r, body } : r)));

  return (
    <Modal title={props.title ?? t("یادداشت‌ها")} onClose={onClose} wide>
      <div className="row">
        <textarea
          rows={3}
          value={draft}
          placeholder={t("یادداشت جدید…")}
          onChange={(e) => setDraft(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) add();
          }}
        />
      </div>
      <div className="row end">
        <button className="primary" disabled={!draft.trim()} onClick={add}>
          <PlusIcon size={14} /> {t("افزودن یادداشت")}
        </button>
      </div>
      {rows.length === 0 && <p className="muted">{t("یادداشتی ثبت نشده")}</p>}
      <div className="note-list">
        {rows.map((r) => (
          <div className="note" key={String(r.id)}>
            <textarea
              rows={2}
              value={text(r.body)}
              onChange={(e) => setBody(String(r.id), e.target.value)}
              onBlur={() => void run(() => api.save("notes", { body: text(r.body) }, String(r.id)))}
            />
            <div className="note-foot">
              <small>{when(r)}</small>
              <button
                className="icon"
                title={t("حذف")}
                aria-label={t("حذف")}
                onClick={() => void run(() => api.remove("notes", String(r.id)))}
              >
                <TrashIcon />
              </button>
            </div>
          </div>
        ))}
      </div>
    </Modal>
  );
}

/** Universal (caseId == null) or per-case to-do list. */
export function TodoDialog(props: {
  caseId?: string | null;
  title?: string;
  onClose: () => void;
  notify: (m: string) => void;
  onChanged?: () => void;
}) {
  const { caseId = null, onClose, notify } = props;
  const [rows, setRows] = useState<Row[]>([]);
  const [draft, setDraft] = useState("");

  const load = useCallback(() => {
    api.todoRows(caseId).then(setRows).catch((e) => notify(errorText(e)));
  }, [caseId, notify]);

  useEffect(load, [load]);

  const run = async (fn: () => Promise<unknown>) => {
    try {
      await fn();
      load();
      props.onChanged?.();
    } catch (e) {
      notify(errorText(e));
    }
  };

  const add = () => {
    const s = draft.trim();
    if (!s) return;
    setDraft("");
    void run(() => api.save("todos", { case_id: caseId, text: s, done: 0 }));
  };

  const setText = (id: string, v: string) =>
    setRows((rs) => rs.map((r) => (String(r.id) === id ? { ...r, text: v } : r)));

  const done = rows.filter((r) => Number(r.done) === 1).length;

  return (
    <Modal title={props.title ?? t("کارها")} onClose={onClose} wide>
      <div className="row">
        <input
          value={draft}
          placeholder={t("کار جدید…")}
          onChange={(e) => setDraft(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") add();
          }}
        />
        <button className="primary" disabled={!draft.trim()} onClick={add}>
          <PlusIcon size={14} /> {t("افزودن")}
        </button>
      </div>
      {rows.length > 0 && (
        <p className="muted">
          <TodoIcon size={13} /> {t("{done} از {total} انجام شد", { done: String(done), total: String(rows.length) })}
        </p>
      )}
      {rows.length === 0 && <p className="muted">{t("کاری ثبت نشده")}</p>}
      <div className="note-list">
        {rows.map((r) => {
          const isDone = Number(r.done) === 1;
          return (
            <div className="item" key={String(r.id)}>
              <input
                type="checkbox"
                checked={isDone}
                title={t("انجام شد")}
                onChange={(e) => void run(() => api.save("todos", { done: e.target.checked ? 1 : 0 }, String(r.id)))}
              />
              <input
                className={isDone ? "struck grow" : "grow"}
                value={text(r.text)}
                onChange={(e) => setText(String(r.id), e.target.value)}
                onBlur={() => void run(() => api.save("todos", { text: text(r.text) }, String(r.id)))}
              />
              <button
                className="icon"
                title={t("حذف")}
                aria-label={t("حذف")}
                onClick={() => void run(() => api.remove("todos", String(r.id)))}
              >
                <TrashIcon />
              </button>
            </div>
          );
        })}
      </div>
    </Modal>
  );
}
