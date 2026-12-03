import { useCallback, useEffect, useState } from "react";
import { t } from "./i18n";
import { api, errorText } from "./api";
import { useConfirm } from "./confirm";
import { Modal, Field } from "./Dialogs";
import { templateKinds } from "./labels";
import { CheckIcon, PlusIcon, TrashIcon } from "./icons";
import type { Row } from "./types";

const text = (v: unknown) => (typeof v === "string" ? v : "");

/** Create / edit the user's reusable text templates and pick the default per task kind. */
export default function TemplatesDialog(props: { onClose: () => void; notify: (m: string) => void }) {
  const confirm = useConfirm();
  const [rows, setRows] = useState<Row[]>([]);
  const [editing, setEditing] = useState<null | Row>(null); // a row = edit; {} = new
  const [name, setName] = useState("");
  const [kind, setKind] = useState("notice");
  const [body, setBody] = useState("");

  const load = useCallback(async () => {
    try {
      setRows(await api.templateRows());
    } catch (e) {
      props.notify(errorText(e));
    }
  }, [props]);

  useEffect(() => {
    void load();
  }, [load]);

  const startNew = () => {
    setEditing({});
    setName("");
    setKind("notice");
    setBody("");
  };
  const startEdit = (r: Row) => {
    setEditing(r);
    setName(text(r.name));
    setKind(text(r.kind) || "notice");
    setBody(text(r.body));
  };

  const save = async () => {
    if (!editing) return;
    try {
      const id = editing.id ? String(editing.id) : undefined;
      const newId = await api.save(
        "templates",
        { name: name.trim(), kind, body, is_default: editing.is_default ?? 0 },
        id,
      );
      await load();
      // a brand-new template becomes the default for its kind right away
      if (!id && kind) await api.setDefaultTemplate(newId, true);
      await load();
      setEditing(null);
    } catch (e) {
      props.notify(errorText(e));
    }
  };

  const makeDefault = async (r: Row) => {
    try {
      await api.setDefaultTemplate(String(r.id), true);
      await load();
    } catch (e) {
      props.notify(errorText(e));
    }
  };

  const del = async (r: Row) => {
    if (!(await confirm(t("قالب «{name}» حذف شود؟", { name: text(r.name) })))) return;
    try {
      await api.remove("templates", String(r.id));
      await load();
    } catch (e) {
      props.notify(errorText(e));
    }
  };

  return (
    <Modal title={t("قالب‌های متن")} onClose={props.onClose} wide>
      {!editing && (
        <>
          <p className="muted">
            {t("برای هر کار می‌توانید متن آماده بسازید و یک قالب را پیش‌فرض همان کار کنید؛ هنگام ثبت، دکمهٔ «قالب» متن را پر می‌کند.")}
          </p>
          <div className="row">
            <button className="primary" onClick={startNew}>
              <PlusIcon size={14} /> {t("قالب جدید")}
            </button>
          </div>
          <div className="tpl-list">
            {rows.length === 0 && <p className="muted">{t("هنوز قالبی ساخته نشده")}</p>}
            {rows.map((r) => {
              const isDefault = r.is_default === 1;
              return (
                <div key={String(r.id)} className="item tpl-item">
                  <div className="grow" onClick={() => startEdit(r)}>
                    <div>
                      <b>{text(r.name)}</b> <small className="muted">، {t(templateKinds[text(r.kind)] ?? text(r.kind))}</small>
                      {isDefault && <span className="badge sup-badge">{t("پیش‌فرض")}</span>}
                    </div>
                    <small className="clip">{text(r.body)}</small>
                  </div>
                  {!isDefault && (
                    <button className="icon" title={t("پیش‌فرض این کار")} aria-label={t("پیش‌فرض این کار")} onClick={() => void makeDefault(r)}>
                      <CheckIcon />
                    </button>
                  )}
                  <button className="icon" title={t("حذف")} aria-label={t("حذف")} onClick={() => void del(r)}>
                    <TrashIcon />
                  </button>
                </div>
              );
            })}
          </div>
        </>
      )}
      {editing && (
        <>
          <div className="form-grid">
            <Field label={t("نام قالب")}>
              <input value={name} onChange={(e) => setName(e.target.value)} />
            </Field>
            <Field label={t("برای چه کاری")}>
              <select value={kind} onChange={(e) => setKind(e.target.value)}>
                {Object.entries(templateKinds).map(([k, v]) => (
                  <option key={k} value={k}>
                    {t(v)}
                  </option>
                ))}
              </select>
            </Field>
          </div>
          <Field label={t("متن قالب")}>
            <textarea rows={8} value={body} onChange={(e) => setBody(e.target.value)} />
          </Field>
          <div className="row end">
            <button onClick={() => setEditing(null)}>{t("انصراف")}</button>
            <button className="primary" disabled={name.trim() === "" || body.trim() === ""} onClick={() => void save()}>
              {t("ذخیره")}
            </button>
          </div>
        </>
      )}
    </Modal>
  );
}
