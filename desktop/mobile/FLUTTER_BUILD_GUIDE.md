# Flutter APK Builds on This Machine — Full Guide (Windows)

> Written 2026-10-15 after building the Veleroy mobile APK. Everything below was
> verified empirically on this system. Hand this to any agent (or future self)
> before building **any** Flutter/Android APK here.

---

## 1. Toolchain inventory (where things live)

| Thing            | Path / Value                                            | Notes |
|------------------|---------------------------------------------------------|-------|
| Flutter SDK      | `C:\flutter` (3.44.1 stable, full git clone)            | `C:\flutter\bin\flutter.bat` |
| Dart SDK         | bundled: `C:\flutter\bin\cache\dart-sdk`                | don't install another |
| Android SDK      | `%LOCALAPPDATA%\Android\Sdk` (build-tools, platforms, ndk, cmake) | |
| **JDK (correct)**| `C:\Program Files\Android\Android Studio\jbr` (Java 21) | **must set JAVA_HOME** |
| JDK (WRONG, on PATH by default) | `C:\Program Files (x86)\Common Files\Oracle\Java\javapath` → **Java 8** | Gradle 8/9 **cannot** run on it |
| Gradle           | per-project wrapper (veleroy: 8.14.3)                   | `~/.gradle` = `%USERPROFILE%\.gradle` |
| Java for Gradle daemons | same Android Studio JBR                        | daemons log in `~/.gradle/daemon/<version>/` |
| Android Studio   | `C:\Program Files\Android` (IDE, works fine)              | JDK inside it: `...\Android Studio\jbr` |
| Emulator         | `%LOCALAPPDATA%\Android\Sdk\emulator\emulator.exe`        | Pixel_6_Pro AVD exists; `mox` AVD (android-36 x86_64) was created 2026-10-15, then removed — recreate per §8b |
| AVD images       | `%LOCALAPPDATA%\Android\Sdk\system-images\android-36\default\x86_64` | |

**Symptom if you forget JAVA_HOME:** `Unsupported class file major version` /
Gradle daemon crash / "JAVA_HOME is set to an invalid directory". Always set it.

---

## 2. The network reality (THE core problem)

General internet works (google.com → 200), but the hosts Flutter/Gradle need
are blocked or blackholed from this network (verified 2026-10-15):

| Host | Behavior here | What breaks |
|------|---------------|-------------|
| `pub.dev` | **HTTP 403** (IPv4; IPv6 unreachable) | `flutter pub get` fails with the **misleading** error: *"Insufficient permissions to the resource… authorization failed… dart pub token add"* — this is **NOT** a token problem, there are no credentials; the host is simply blocked |
| `storage.googleapis.com` | TCP+TLS connect fine, then **server never responds** (blackholed) | Flutter Gradle plugin downloads `io.flutter:*` engine artifacts from here by default → build hangs forever |
| `dl.google.com` / `maven.google.com` | reachable but degraded (fake-ish 404s, intermittent slowness) | AGP/androidx resolution stalls or falls through slowly |
| `plugins.gradle.org` / `services.gradle.org` | OK (Cloudflare) | — |
| `repo.maven.apache.org` | OK, ~0.5–3 s | — |

### Mirrors that WORK (verified + timing)

| Purpose | URL | Speed |
|---------|-----|-------|
| Dart packages (pub) | `https://pub.flutter-io.cn` | fast |
| Flutter engine/storage | `https://storage.flutter-io.cn` | ~1.6 s |
| Google Maven mirror | `https://maven.aliyun.com/repository/google` | 1–6 s (slow but reliable) |
| Maven Central mirror | `https://maven.aliyun.com/repository/central` | 1–6 s |
| Gradle plugin portal mirror | `https://maven.aliyun.com/repository/gradle-plugin` | — |
| Huawei Maven mirror | `https://repo.huaweicloud.com/repository/maven/` | ~5 s (Flutter's own gradle plugin injects this one — see §5) |

These are the official Flutter China mirrors (`flutter-io.cn`); they're the
same ones Flutter docs recommend for users in networks where Google is blocked.

---

## 3. REQUIRED environment for every Flutter build here

Set these in every shell / build script / agent job:

```bat
set JAVA_HOME=C:\Program Files\Android\Android Studio\jbr
set PATH=C:\Program Files\Android\Android Studio\jbr\bin;C:\flutter\bin;%PATH%
set ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk
set PUB_HOSTED_URL=https://pub.flutter-io.cn
set FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
```

(POSIX/bash equivalent: export the same values.)

Why each one:
- `JAVA_HOME` — see §1, system default is Java 8.
- `PUB_HOSTED_URL` — replaces blocked pub.dev for `pub get`.
- `FLUTTER_STORAGE_BASE_URL` — **the big one**. The Flutter Gradle plugin reads
  this env var (`FlutterPlugin.kt` → `FlutterPluginConstants`, default
  `https://storage.googleapis.com`) and uses it as the maven host for `io.flutter:*`
  engine artifacts. Without it, Gradle connects to the blackholed
  storage.googleapis.com and the build hangs with **zero output** for hours.
  The flutter tool itself also uses it for engine/Dart SDK downloads.
- `ANDROID_HOME` — belt-and-braces; each project also needs
  `android/local.properties` with `sdk.dir` + `flutter.sdk=C:\flutter`
  (Android Studio generates this; keep it, it's per-machine anyway).

---

## 4. The Gradle timeout landmine (ALREADY FIXED — don't undo it)

`%USERPROFILE%\.gradle\gradle.properties` originally contained:

```properties
systemProp.org.gradle.internal.http.connectionTimeout=10000000
systemProp.org.gradle.internal.http.socketTimeout=10000000
```

That is **~2.8 hours**. Someone set it big so Gradle would "never give up" on
the flaky network — but the effect is the opposite: when a connection is
silently dropped (very common with the blocked hosts above), Gradle waits on
the dead socket for hours instead of timing out in 30 s and retrying/trying the
next repo. This froze builds with the app sitting forever at:

```
Running Gradle task 'assembleRelease'...
```

It is now (2026-10-15):

```properties
systemProp.org.gradle.internal.http.connectionTimeout=30000
systemProp.org.gradle.internal.http.socketTimeout=60000
```

(original values preserved in a comment in that file). **If a build hangs
again, check this file first.** Finite timeouts + repo fallback chains are what
let Gradle survive this network.

---

## 5. Where the repositories come from (don't be confused by Huawei)

- **Your project's** `android/build.gradle.kts` / `android/settings.gradle.kts`
  should list mirrors FIRST, then the real repos as fallback, e.g.:
  ```kotlin
  maven(url = "https://maven.aliyun.com/repository/google")
  maven(url = "https://maven.aliyun.com/repository/central")
  google()
  mavenCentral()
  ```
  (Veleroy already does this. Copy this pattern into new projects.)
- **Flutter's own gradle plugin build** (`C:\flutter\packages\flutter_tools\gradle\settings.gradle.kts`)
  is compiled on every build and hardcodes `https://repo.huaweicloud.com/repository/maven/`
  + mavenCentral. That's why you'll see Gradle talking to `repo.huaweicloud.com`
  (38.54.123.56) even when your project never mentions Huawei. It works (~5 s);
  leave it alone.

---

## 6. How to tell a slow build from a stuck build

On a **first** build of a new project, expect **10–20 minutes** of silence at
`Running Gradle task 'assembleRelease'...` while hundreds of artifacts
download at 1–15 s each. That is NORMAL here. Verify it's actually working:

- Bash (Git Bash): `find ~/.gradle/caches/modules-2/files-2.1 -newermt "-5 minutes" -type f | wc -l`
  → number should keep growing.
- PowerShell:
  `(Get-ChildItem "$env:USERPROFILE\.gradle\caches\modules-2\files-2.1" -Recurse -File | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-5) }).Count`
- Once you see `Task :app:processReleaseResources` / `Task :app:packageRelease`
  in a verbose log, downloads are done and it's pure local CPU from there.

If the count stays **0 for 10+ minutes**, it's stuck. Diagnose:

1. Find the Gradle **daemon** PID: `jps` or Task Manager (it's the `java.exe`
   with `--add-opens=java.base/java.lang=ALL-UNNAMED` and a big `-Xmx`).
2. `netstat -ano | findstr <PID>` → which repo IPs is it sitting on?
   (map: aliyun=163.181.x, huawei=38.54.123.56, maven central=104.18.x,
   storage.googleapis.com=142.25x.x — that last one = you forgot FLUTTER_STORAGE_BASE_URL)
3. `jstack <PID>` (JBR has jstack at `C:\Program Files\Android\Android Studio\jbr\bin\jstack.exe`)
   → many threads stuck in `SSLSocketImpl...read` = waiting on dead connections.
4. Fix = set §3 env vars, check §4 timeouts, kill only YOUR build's process
   tree, restart. Already-downloaded artifacts are cached, so restarts resume fast.

---

## 7. pub quirks on this machine

- `dart pub get --offline` will NOT work for packages cached under a different
  hosted dir: the cache keeps `hosted\pub.dev\`, `hosted\pub.flutter-io.cn\`,
  `hosted\mirrors.tuna...` etc. **separately**. If a package was only ever
  downloaded via the mirror, offline mode with the default pub.dev source can't
  see it. Just use online mode with `PUB_HOSTED_URL` set — the mirror is fast.
- If `PUB_HOSTED_URL` differs from the URL recorded in `pubspec.lock`, pub
  re-resolves and rewrites the lock's mirror URL. Same versions, same sha256 —
  harmless. Back up `pubspec.lock` first if you care.
- Ignore the "N packages have newer versions" noise; it's informational.

---

## 8. Agent sessions: make builds SURVIVE the session ending

Background jobs started by a Freebuff agent **die when the session ends**, and
the death is disguised as:

```
Running Gradle task 'assembleRelease'...   <NNN>s
Gradle task assembleRelease failed with exit code 1
```

…with **no error text at all** (the daemon gets killed mid-flight). Don't waste
time debugging that as a build failure — check whether your session just ended.

To build something that survives, run it detached via Task Scheduler:

1. Write a build `.bat` (see `build-any-apk.bat` next to this guide — it takes
   the project folder as its first argument and logs to a fixed file).
2. ```bat
   schtasks /Create /TN FlutterApkBuild /TR "C:\path\to\build.bat" /SC ONCE /ST 23:59 /F
   schtasks /Run /TN FlutterApkBuild
   ```
3. Poll the log file. Use `--verbose` (the script does) so that IF it fails you
   see Gradle's real error — plain `flutter build apk` **swallows** Gradle's
   error output and only prints the useless "exit code 1".
4. Clean up: `schtasks /Delete /TN FlutterApkBuild /F`

---

## 9. Project checklist for a NEW Android project here

1. `android/local.properties`: `sdk.dir=%LOCALAPPDATA%\Android\Sdk`, `flutter.sdk=C:\flutter`
2. Mirror repos in `settings.gradle.kts` (pluginManagement + dependencyResolutionManagement)
   and `build.gradle.kts` (allprojects), mirrors **before** google()/mavenCentral().
3. Kotlin: Flutter 3.44 warns KGP **< 2.2.20 will be dropped soon** — use
   `org.jetbrains.kotlin.android` **2.2.20** in new projects (Moxarea: 2.2.20 works
   with AGP 9.0.1 + Gradle 9.1.0; 2.3.20/2.4.x do NOT — `analyze --suggestions`
   flags them as incompatible with Gradle 9.1.0).
4. Release signing: Flutter's default template signs release with **debug keys**.
   Fine for sideloading/testing APKs; you need a real keystore for Play Store.
5. Set §3 env vars, then: `flutter pub get`, `flutter build apk` (fat APK:
   arm64-v8a + armeabi-v7a + x86_64) or `flutter build apk --split-per-abi`.

---

## 10. Moxarea lessons (2026-10-15): the crash + icon + plugin gauntlet

Verified while fixing the Moxarea APK. Applies to every future project.

### 10a. Renaming applicationId? Move MainActivity too
`ClassNotFoundException: com.xxx.MainActivity` = instant open-then-close crash.
When you change `namespace`/`applicationId`, the Kotlin file must move with it:
`android/app/src/main/kotlin/com/moxarea/mobile/MainActivity.kt` with
`package com.moxarea.mobile`. Diagnose in seconds: `adb logcat -d |
Select-String "FATAL EXCEPTION"` (§8b).

### 10b. local_auth needs FragmentActivity (real phones only!)
`LocalAuthException(code: uiUnavailable, The current Activity must be a
FragmentActivity)` locks every user WITH biometrics out of the app (emulators
without enrolled biometrics never trip it, so you won't catch it without a
real phone — Moxarea lesson). Fix, in `MainActivity.kt`:
```kotlin
import io.flutter.embedding.android.FlutterFragmentActivity
class MainActivity : FlutterFragmentActivity()
```

### 10c. Launcher icons: the 72dp safe-zone rule
Launchers (esp. circle masks) display roughly the **center 72dp of the 108dp
adaptive canvas, scaled up ~1.5×**. A full-bleed artwork used as-is as the
foreground looks "zoomed in". Correct composition:
- foreground PNG (108/162/216/324/432 px): artwork shrunk to the center **72%**,
  transparent surround;
- `mipmap-anydpi-v26/ic_launcher.xml` unchanged (bg + fg layers);
- `values/ic_launcher_background.xml`: solid color **sampled from the artwork
  background** (Moxarea teal `#1F5A59`) so the outer ring blends seamlessly;
- legacy `ic_launcher.png`: full-bleed artwork (48/72/96/144/192);
- `ic_launcher_round.png`: same safe-zone composition on the solid color,
  circle-masked.
Measure first: opaque-pixel bounding box + text-band rows (PIL+numpy). If the
artwork has bottom text, verify it lands inside the safe circle in a preview
render before building.

### 10d. Plugin buildscript pins vs root AGP (the NPE rabbit hole)
Symptom: `Failed to notify project evaluation listener` + NPE in
`FlutterPluginUtils.getLegacyAndroidExtension` right after some legacy plugin
evaluates. It's Flutter 3.44's version checker (`findByType(BaseExtension)!!`)
choking — but the ROOT cause is usually version skew or a failed subproject:
1. First check the verbose log for the REAL error above it (Moxarea's was
   `android_file_picker` needing AGP 8.5.2 from blocked hosts, then a missing
   SDK platform, then desugaring — each masked by the next).
2. Keep root AGP = what the plugins ship (Moxarea: 9.0.1 works once network +
   SDK pieces are in place).
3. `open_filex` 4.7.0 hardcodes `compileSdkVersion 34`; SDK here has 28/35/36.
   Patched in the pub cache (re-patch after every `pub upgrade open_filex`).
4. `flutter_local_notifications` ≥22 needs in `android/app/build.gradle.kts`:
   `isCoreLibraryDesugaringEnabled = true` + dependency
   `coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")`.
5. Major upgrades that were needed for AGP 9: `mobile_scanner` 5→7,
   `local_auth` 2→3 (`authenticate()` args changed:
   `persistAcrossBackgrounding` replaces `options: AuthenticationOptions`),
   `share_plus` 10→13, `flutter_timezone` (`.identifier`), `file_picker` 8→13
   (`FilePicker.pickFiles()` static, returns `List<PlatformFile>`),
   `flutter_local_notifications` 17→22 (`initialize(settings:)`,
   named-arg `zonedSchedule`, no `UILocalNotificationDateInterpretation`).

---

## 8b. Emulator workflow (Pixel 6 / headless, for crash diagnosis)

Android Studio works and a Pixel_6_Pro AVD exists. For agent-driven testing:

```bat
:: 1. create (once)
set JAVA_HOME=C:\Program Files\Android\Android Studio\jbr
avdmanager.bat create avd -n mox -k "system-images;android-36;default;x86_64" --device "pixel"
:: 2. launch headless, DETACHED (agent sessions kill children -> schtasks)
schtasks /Create /TN MoxEmu /TR "D:\path\to\mox-emu.bat" /SC ONCE /ST 23:59 /F
schtasks /Run /TN MoxEmu
:: mox-emu.bat: emulator.exe -avd mox -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -memory 3072
:: 3. wait for boot
adb wait-for-device & adb shell getprop sys.boot_completed   (want: 1)
:: 4. install + launch + crash log
adb install -r app.apk
adb logcat -c
adb shell monkey -p com.xxx.mobile -c android.intent.category.LAUNCHER 1
adb logcat -d | Select-String "FATAL EXCEPTION"
:: 5. screenshots (adb pull! PowerShell `>` corrupts binary)
adb shell screencap -p /sdcard/x.png & adb pull /sdcard/x.png local.png
:: tap: adb shell input tap <x> <y>   (device pixels, e.g. 1080x2400)
:: 6. cleanup: adb emu kill & schtasks /Delete /TN MoxEmu /F
```

Notes: `adb devices` may hang the first time (daemon start) — run
`adb start-server` first with a short timeout. One connected emulator is enough
for install/logcat/screenshots; `flutter run` is NOT needed.

---

## 10. Known-good build command (copy-paste)

See `build-any-apk.bat` in this folder. Minimal manual version (cmd):

```bat
set JAVA_HOME=C:\Program Files\Android\Android Studio\jbr
set PATH=C:\Program Files\Android\Android Studio\jbr\bin;C:\flutter\bin;%PATH%
set ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk
set PUB_HOSTED_URL=https://pub.flutter-io.cn
set FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
cd /d D:\path\to\your\flutter\project
call C:\flutter\bin\flutter.bat pub get
call C:\flutter\bin\flutter.bat build apk --verbose > build.log 2>&1
echo EXIT=%ERRORLEVEL%
```

Output lands in `<project>\build\app\outputs\flutter-apk\app-release.apk`.

---

## Appendix A — Bonus: Rust/Tauri on this machine has a related landmine

Not Flutter, but same session's lesson: the **rustup shims are broken** —
`C:\Users\Leonos\.cargo\bin\rustc.exe` and `rustup.exe` exit **127 silently**
(no output). `cargo.exe` there happens to be a real 31 MB binary so it works,
but anything that shells out to `rustc -vV` (e.g. `tauri build`) panics with
`called Option::unwrap() on a None value` in tauri-cli.

**Workaround:** prepend the real toolchain to PATH before building:

```bat
set PATH=C:\Users\Leonos\.rustup\toolchains\stable-x86_64-pc-windows-msvc\bin;C:\Users\Leonos\.cargo\bin;%PATH%
```

(The real `rustc.exe`/`cargo.exe` inside the toolchain dir work fine. The shim
breakage smells like antivirus quarantining the small proxy exes — worth a look
some day.)

## Appendix B — Windows/MSYS process hygiene (for agents)

- Git Bash's `ps` shows **MSYS pseudo-PIDs**, which are NOT the Windows PIDs.
  `taskkill //PID <msys-pid>` will kill the WRONG process or say "not found".
  Get real PIDs via PowerShell:
  `Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*flutter*' } | Select ProcessId, ParentProcessId`
- Kill only your own build's process tree (root = the `bash.exe /c/flutter/bin/flutter build apk`
  or the scheduled-task cmd). Other daemons/projects may be building
  concurrently; Gradle daemons and `~/.gradle` caches are shared and that's fine.
