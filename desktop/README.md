# Moxarea (موکساریا)

Offline-first tracker for a court-appointed expert's cases and court notices (استحضاری / تسریع انجام کارشناسی / ابلاغ کارشناسی), with an **urgent** flag that makes a case stand out.

## Layout

- `desktop/` – Tauri 2 + React + TypeScript + Rust app (Windows/macOS/Linux)
- `docs/` – shared SQL schema, spec, sync protocol, handbook, and the sample opinion draft
- Mobile app (Flutter, Android/iOS) is a separate project: `D:\Projects\CoddedProgramsProjects\Mobile\moxarea`

Both apps use the same schema and the same backup ZIP format. See `desktop/README.md` and the mobile project's README for build steps and tests.

## Build

- Windows installer (NSIS `.exe` + `.msi`): run `moxarea-installer-build.bat`
- Android APK: run `moxarea-apk.bat` (builds the mobile project above)
