import QRCode from "qrcode";
import { t } from "./i18n";
import { useEffect, useState } from "react";
import { api, errorText, type SyncInfo } from "./api";
import { useConfirm } from "./confirm";
import { open, save } from "@tauri-apps/plugin-dialog";
import { Modal } from "./Dialogs";
import { toFa } from "./jalali";
import { BackupIcon, RestoreIcon } from "./icons";

/** Starts the local sync server and shows a QR code the phone app scans to pair. */
export default function SyncDialog(props: { onClose: () => void }) {
  const confirm = useConfirm();
  const [info, setInfo] = useState<SyncInfo | null>(null);
  const [qr, setQr] = useState<string>("");
  const [error, setError] = useState<string | null>(null);
  const [fileMsg, setFileMsg] = useState<string | null>(null);

  const start = async () => {
    try {
      const i = await api.syncStart();
      setInfo(i);
      setQr(await QRCode.toDataURL(i.uri, { margin: 1, width: 260 }));
    } catch (e) {
      setError(errorText(e));
    }
  };

  useEffect(() => {
    void start();
    return () => {
      void api.syncStop().catch(() => undefined);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const reset = async () => {
    if (!(await confirm(t("اتصال همهٔ گوشی‌های جفت‌شده قطع شود و کد جدید ساخته شود؟")))) return;
    await api.syncResetPairing();
    await start();
  };

  const exportFile = async () => {
    setFileMsg(null);
    const dest = await save({
      defaultPath: `moxarea-sync-${new Date().toISOString().slice(0, 10)}.moxasync`,
      filters: [{ name: "Sync file", extensions: ["moxasync"] }],
    });
    if (!dest) return;
    try {
      const n = await api.exportSyncFile(dest);
      setFileMsg(t("{n} ردیف در فایل همگام‌سازی نوشته شد", { n: toFa(n) }));
    } catch (e) {
      setFileMsg(errorText(e));
    }
  };

  const importFile = async () => {
    setFileMsg(null);
    const src = await open({
      multiple: false,
      filters: [{ name: "Sync file", extensions: ["moxasync", "json"] }],
    });
    if (!src || Array.isArray(src)) return;
    try {
      const n = await api.importSyncFile(src);
      setFileMsg(t("{n} ردیف وارد یا به‌روزرسانی شد", { n: toFa(n) }));
    } catch (e) {
      setFileMsg(errorText(e));
    }
  };

  return (
    <Modal title={t("همگام‌سازی با موبایل")} onClose={props.onClose}>
      {error && <div className="err">{error}</div>}
      {info && (
        <>
          <p>
            {t("گوشی و رایانه باید به")} <b>{t("یک شبکهٔ Wi-Fi")}</b> {t("وصل باشند. در برنامهٔ موبایل «همگام‌سازی» را باز کنید و این کد را اسکن کنید.")}
          </p>
          {qr && <img className="qr" src={qr} alt="QR" width={260} height={260} />}
          <small className="muted">{t("اگر اسکن ممکن نبود، این نشانی را در برنامهٔ موبایل وارد کنید:")}</small>
          <code className="block">{info.uri}</code>
          <p className="warn">
            {t("تا وقتی این پنجره باز است، رایانه برای همگام‌سازی آماده است. با بستن پنجره یا قفل برنامه، همگام‌سازی متوقف می‌شود. اگر ویندوز دربارهٔ فایروال پرسید، هم «Private» و هم «Public» را مجاز کنید (شبکهٔ هات‌اسپات معمولاً Public حساب می‌شود). این کد را به کسی ندهید.")}
          </p>
          <p className="muted">
            {t("هات‌اسپات گوشی هم کافی است: رایانه را به هات‌اسپات وصل کنید و در همان شبکه اسکن کنید. گوشی نشانی رایانه را خودش پیدا می‌کند، حتی اگر عوض شده باشد.")}
          </p>
        </>
      )}
      <div className="row end">
        <button className="danger" onClick={() => void reset()}>{t("کد جدید (قطع اتصال گوشی‌ها)")}</button>
        <button className="primary" onClick={props.onClose}>{t("بستن")}</button>
      </div>
      <hr className="sep" />
      <h3>{t("همگام‌سازی با فایل (بدون Wi-Fi)")}</h3>
      <p className="muted">
        {t("فایل فقط آخرین تغییرها را منتقل می‌کند (پشتیبان نیست). پیوست‌ها فقط با Wi-Fi منتقل می‌شوند.")}
      </p>
      <div className="row wrap">
        <button className="tool" onClick={() => void exportFile()}><BackupIcon size={15} /> {t("ساخت فایل همگام‌سازی")}</button>
        <button className="tool" onClick={() => void importFile()}><RestoreIcon size={15} /> {t("خواندن فایل همگام‌سازی")}</button>
      </div>
      {fileMsg && <p className="muted">{fileMsg}</p>}
    </Modal>
  );
}
