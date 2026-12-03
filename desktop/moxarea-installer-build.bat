@echo off
REM Moxarea Windows installer build (Tauri: NSIS setup.exe + MSI).
REM Detached via Task Scheduler so the build survives an agent session ending.
REM Log: %TEMP%\moxarea-installer-build.log
setlocal
set "PROJECT=D:\Projects\CoddedProgramsProjects\Rust\Moxarea2026oct9\licensed\Moxarea2026oct9\desktop"
set "LOG=%TEMP%\moxarea-installer-build.log"
REM OpenSSL (vendored via rusqlite) needs Strawberry perl; Git's perl lacks modules.
REM It must come first or Configure dies with "Locale/Maketext/Simple.pm not found".
set "PATH=C:\Strawberry\perl\bin;C:\Users\Leonos\.rustup\toolchains\stable-x86_64-pc-windows-msvc\bin;C:\Users\Leonos\.cargo\bin;%PATH%"
REM tauri-winres needs RC.EXE from the Windows SDK; it is not on the plain system PATH.
set "SDKRC=C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64"
set "PATH=%SDKRC%;%PATH%"
REM Both spellings are honoured by embed-resource; keep them pointing at the real compiler.
set "RC=%SDKRC%\rc.exe"
set "RC_x86_64_pc_windows_msvc=%SDKRC%\rc.exe"
REM The project path is deep: vendored OpenSSL sources exceed Windows' 260-char MAX_PATH
REM under target\ (Configure then reports random "missing" files). Build in a short dir.
set "CARGO_TARGET_DIR=D:\mb"
cd /d "%PROJECT%"
echo === %DATE% %TIME% > "%LOG%"
echo RC=%RC% >> "%LOG%"
cargo --version >> "%LOG%" 2>&1
call npm run build >> "%LOG%" 2>&1
set "CODE=%ERRORLEVEL%"
echo NPM_BUILD_EXIT=%CODE% >> "%LOG%"
if not "%CODE%"=="0" exit /b %CODE%
call npx tauri build >> "%LOG%" 2>&1
set "CODE=%ERRORLEVEL%"
echo EXIT=%CODE% >> "%LOG%"
if "%CODE%"=="0" (
  echo BUILD OK >> "%LOG%"
) else (
  echo BUILD FAILED exit=%CODE% >> "%LOG%"
)
exit /b %CODE%
