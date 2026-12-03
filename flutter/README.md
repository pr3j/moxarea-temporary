# Moxarea – Flutter app

Offline-first tracker for cases and court notices. Persian UI, Jalali dates, RTL.

The desktop app and the shared docs live in `D:\Projects\CoddedProgramsProjects\Rust\Moxarea2026oct9`.

## Build
```bash
# 1. generate platform folders in an empty directory
flutter create --org com.moxarea --project-name moxarea app
# 2. copy this project's files over it
cp -r lib pubspec.yaml app/
cd app && flutter pub get
# 3. run / build
flutter run
flutter build apk --release      # build/app/outputs/flutter-apk/app-release.apk
```

## Security (phase 2)
- The database is encrypted with SQLCipher. The random key lives in the Android Keystore / iOS Keychain.
- The app is covered by a lock screen (fingerprint / face / device PIN via `local_auth`) at start and after 60 s in the background.
- **Android:** in `android/app/src/main/AndroidManifest.xml` set `android:allowBackup="false"` on `<application>`
  (otherwise Android cloud backup can restore the encrypted DB without its key). Add
  `<uses-permission android:name="android.permission.USE_BIOMETRIC"/>`, make `MainActivity` extend `FlutterFragmentActivity`
  (required by `local_auth`), and set `minSdk = 23` in `android/app/build.gradle`.
- **iOS:** add `NSFaceIDUsageDescription` to `Info.plist`.
- Attachments are encrypted (ChaCha20-Poly1305, key in the Keystore/Keychain). Viewing one writes a temporary decrypted copy
  that is deleted when the app locks or restarts.
- Backups can be exported/imported as encrypted `.enbak` (same format as the desktop) or plain ZIP.
  Argon2id is computed in Dart, so encrypting/decrypting a backup takes several seconds on a phone.
- **Before trusting any real data, run `flutter test test/crypto_interop_test.dart`.** It decrypts vectors produced by the Rust
  app; if any test fails, backups/sync between the two apps are not compatible yet (tell me which one failed).

## Sync and reminders
- Menu -> «همگام‌سازی با رایانه»: scan the QR on the desktop, then «همگام‌سازی اکنون». Protocol: `SYNC.md` in the desktop project's `docs/` folder.
  **iOS:** add `NSLocalNetworkUsageDescription` (and `NSCameraUsageDescription` for the scanner) to `Info.plist`.
- Notices have an optional **مهلت انجام** (due date). The app schedules local notifications at 09:00 the day before and on the
  due date and shows overdue / due-soon counters. Android: `flutter_local_notifications` needs core-library desugaring
  (`isCoreLibraryDesugaringEnabled = true` and `coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.0.4'` in
  `android/app/build.gradle`) and the notification permission on Android 13+.

## Platform notes
- iOS: add `NSCameraUsageDescription` and `NSPhotoLibraryUsageDescription` to `ios/Runner/Info.plist`.
- Android: camera/file plugins work without extra manifest edits on current SDKs.
  If the release build fails on minSdk, set `minSdk = 21` in `android/app/build.gradle`.
- Fonts: the default font renders Persian but a dedicated one looks better. Add Vazirmatn under `fonts:` in pubspec and set `fontFamily` in `ThemeData`.

## Usage
- Tap **پرونده جدید** to add a case. Nothing is mandatory: an empty case saves fine and can be completed later.
  Open it to add notices (استحضاری / تسریع / ابلاغ کارشناسی), actions, payments and attachments.
- A notice marked **فوری** and not ticked done turns the case red and moves it to the top.
- Tap the pin on a case card to pin it to the top; drag pinned cards to reorder them.
- Long-press a notice, action, payment or attachment to delete it (attachments also have a delete button).
- Menu (top-left) → backup export/import (ZIP with all data and files), case-list export, sync, templates, notes/to-dos, settings.

## Feature parity with the desktop
Everything the desktop app offers now exists on the phone (the desktop code was not changed):
- **Theme Studio:** all 13 built-in palettes (روشن، تیره، کنتراست بالا، فیروزه، انار، یاس، خزه، زیتون، نیلوفر، سپهر، کتان، باران، کهربا),
  personal themes (create/copy/rename/delete), per-slot colour editing, theme JSON import/export, the high-contrast overlay
  with its own colours, and the four font weights (heading/subheading/body/button) next to device-font import.
- **Case list:** nine status cards (همه + eight filters), advanced search operators with the full in-app guide
  (`شعبه:`, `وضعیت:`, `فوری`, `سررسید`, `دستمزد:`, `اقدام:`, `محل:`, `طرف:`, `تکلیف:`, `متن:`, quoted phrases, `-` negation),
  pagination with jump-to-page, pin/drag reorder, and export of the whole filtered list to PDF/XLSX/CSV/Markdown/TXT.
- **Case detail:** fee status, open/finished switch, notices with urgent/overdue/soon badges, actions, payments with
  destination and payer, attachments with image thumbnails/open/share/delete, change history, per-case notes and to-dos,
  supplementary opinion chain, and export to PDF/XLSX/Markdown/TXT plus three Word documents:
  **پیش‌نویس نظریه (Word)** (the «نظریه طلایی» structure), **چک‌لیست بازدید (Word)** and the full report.
- **Settings:** language, login-method lineup with a password hint, page size, fonts and weights, and the desktop's danger
  zone («حذف همه‌چیز» with typed confirmation). The lock screen also offers «رمز را فراموش کرده‌ام» with the saved hint.
- **Word documents** are generated on the phone with the same styles, click-to-fill placeholders, checkboxes,
  running header and «صفحه X از Y» footer as the desktop (`lib/docx_templates.dart`).

## First-time setup (needs Flutter SDK)
```
./tool/setup_platforms.sh     # flutter create + manifest/permissions/icons/minSdk 23
flutter analyze && flutter test
flutter run
python3 tool/check_i18n.py    # every tr('…') key must exist in lib/en.dart
```
Release APK on this machine (mirrors + JDK 21, logged to `%TEMP%\moxarea-apk-build.log`):
```
tool\build-apk.bat
```
The shared `build-any-apk.bat` appends the project path to `flutter build apk` as an extra argument
(off-by-one in its argument loop), so use the project-local script above.
