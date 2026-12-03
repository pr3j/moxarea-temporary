import { createContext, useCallback, useContext, useState, type ReactNode } from "react";
import { Modal } from "./Dialogs";
import { t } from "./i18n";

type Ask = (message: string) => Promise<boolean>;

const Ctx = createContext<Ask | null>(null);

/**
 * In-app confirmation dialog. `window.confirm` is silently ignored inside the
 * Tauri webview, which made every "delete" button look broken.
 */
export function ConfirmProvider(props: { children: ReactNode }) {
  const [pending, setPending] = useState<{ message: string; resolve: (ok: boolean) => void } | null>(null);

  const ask = useCallback<Ask>(
    (message) => new Promise<boolean>((resolve) => setPending({ message, resolve })),
    [],
  );

  const finish = (ok: boolean) => {
    pending?.resolve(ok);
    setPending(null);
  };

  return (
    <Ctx.Provider value={ask}>
      {props.children}
      {pending && (
        <Modal title={t("تأیید")} onClose={() => finish(false)}>
          <p>{pending.message}</p>
          <div className="row end">
            <button onClick={() => finish(false)}>{t("انصراف")}</button>
            <button className="danger" onClick={() => finish(true)}>
              {t("تأیید")}
            </button>
          </div>
        </Modal>
      )}
    </Ctx.Provider>
  );
}

export function useConfirm(): Ask {
  const c = useContext(Ctx);
  if (!c) throw new Error("useConfirm outside ConfirmProvider");
  return c;
}
