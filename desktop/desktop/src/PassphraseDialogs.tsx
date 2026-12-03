import { useState } from "react";
import { t } from "./i18n";
import { Field, Modal } from "./Dialogs";
import { PassInput } from "./LockScreen";

/** Asks for the passphrase of an encrypted backup. */
export function AskPassphraseDialog(props: {
  title: string;
  onSubmit: (pass: string) => void;
  onClose: () => void;
}) {
  const [pass, setPass] = useState("");
  return (
    <Modal title={props.title} onClose={props.onClose}>
      <Field label={t("رمز عبور پشتیبان")}>
        <PassInput autoFocus value={pass} onChange={setPass} placeholder={t("رمز عبور پشتیبان")} />
      </Field>
      <div className="row end">
        <button onClick={props.onClose}>{t("انصراف")}</button>
        <button className="primary" disabled={!pass} onClick={() => props.onSubmit(pass)}>
          {t("تأیید")}
        </button>
      </div>
    </Modal>
  );
}

/** Chooses how a backup is exported: encrypted with a passphrase, or plain ZIP for the phone app. */
export function ExportBackupDialog(props: {
  onSubmit: (pass: string | null) => void;
  onClose: () => void;
}) {
  const [encrypted, setEncrypted] = useState(true);
  const [pass, setPass] = useState("");
  const [confirm, setConfirm] = useState("");
  const ok = !encrypted || (Array.from(pass).length >= 8 && pass === confirm);
  return (
    <Modal title={t("خروجی پشتیبان")} onClose={props.onClose}>
      <label className="check">
        <input type="checkbox" checked={encrypted} onChange={(e) => setEncrypted(e.target.checked)} />
        {t("رمزگذاری پشتیبان (پیشنهادی)")}
      </label>
      {encrypted ? (
        <>
          <Field label={t("رمز عبور پشتیبان (حداقل ۸ نویسه)")}>
            <PassInput value={pass} onChange={setPass} placeholder={t("رمز عبور پشتیبان (حداقل ۸ نویسه)")} />
          </Field>
          <Field label={t("تکرار رمز")}>
            <PassInput value={confirm} onChange={setConfirm} placeholder={t("تکرار رمز")} />
          </Field>
          <small className="muted">{t("این رمز می‌تواند با رمز برنامه فرق داشته باشد. بدون آن بازیابی ممکن نیست.")}</small>
        </>
      ) : (
        <p className="warn">
          {t("فایل ZIP ساده")} <b>{t("رمزگذاری نشده است")}</b> {t("و همهٔ پرونده‌ها و پیوست‌ها در آن خوانا هستند. فقط برای انتقال به برنامهٔ موبایل استفاده کنید و بعد از انتقال حذفش کنید.")}
        </p>
      )}
      <div className="row end">
        <button onClick={props.onClose}>{t("انصراف")}</button>
        <button className="primary" disabled={!ok} onClick={() => props.onSubmit(encrypted ? pass : null)}>
          {t("انتخاب محل ذخیره")}
        </button>
      </div>
    </Modal>
  );
}

