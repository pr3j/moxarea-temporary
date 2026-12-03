import React from "react";
import ReactDOM from "react-dom/client";
import App from "./App";
import { ConfirmProvider } from "./confirm";
import { SettingsProvider } from "./settings";
import "./styles.css";

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <SettingsProvider>
      <ConfirmProvider>
        <App />
      </ConfirmProvider>
    </SettingsProvider>
  </React.StrictMode>,
);
