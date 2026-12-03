@echo off
REM ============================================================
REM  build-any-apk.bat  <flutter-project-folder> [extra flutter args]
REM  Reusable APK build for ANY Flutter project on this machine.
REM  Preconfigured with the mirrors/env that actually work here.
REM  See FLUTTER_BUILD_GUIDE.md next to this script for the why.
REM  Log: %TEMP%\flutter-apk-build.log   (overwritten each run)
REM
REM  Standalone:   build-any-apk.bat D:\Projects\...\my_flutter_app
REM  Detached (survives agent session ending):
REM    schtasks /Create /TN FlutterApkBuild /TR "D:\Projects\CoddedProgramsProjects\build-any-apk.bat D:\Projects\...\my_flutter_app" /SC ONCE /ST 23:59 /F
REM    schtasks /Run /TN FlutterApkBuild
REM    schtasks /Delete /TN FlutterApkBuild /F   (when done)
REM ============================================================
if "%~1"=="" (
  echo Usage: build-any-apk.bat ^<flutter-project-folder^> [extra flutter args]
  exit /b 2
)
setlocal

set "PROJECT=%~1"
set "LOG=%TEMP%\flutter-apk-build.log"

if not exist "%PROJECT%\pubspec.yaml" (
  echo ERROR: "%PROJECT%" does not look like a Flutter project - no pubspec.yaml found > "%LOG%"
  echo ERROR: no pubspec.yaml in "%PROJECT%"
  exit /b 2
)

REM ---- the environment that makes builds work on this machine ----
set "JAVA_HOME=C:\Program Files\Android\Android Studio\jbr"
set "PATH=C:\Program Files\Android\Android Studio\jbr\bin;C:\flutter\bin;%PATH%"
set "ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk"
set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"
REM -----------------------------------------------------------------

cd /d "%PROJECT%"
echo === %DATE% %TIME% > "%LOG%"
echo === project: %PROJECT% >> "%LOG%"
call C:\flutter\bin\flutter.bat pub get >> "%LOG%" 2>&1
if errorlevel 1 (
  echo PUB_GET_FAILED exit=%ERRORLEVEL% >> "%LOG%"
  echo pub get failed, see "%LOG%"
  exit /b 1
)

shift
set "EXTRA="
:collect
if "%~1"=="" goto run
set "EXTRA=%EXTRA% %~1"
shift
goto collect
:run

call C:\flutter\bin\flutter.bat build apk --verbose%EXTRA% >> "%LOG%" 2>&1
set "RC=%ERRORLEVEL%"
echo EXIT=%RC% >> "%LOG%"
if "%RC%"=="0" (
  echo BUILD OK -^> "%PROJECT%\build\app\outputs\flutter-apk\app-release.apk"
) else (
  echo BUILD FAILED exit=%RC% - see "%LOG%"
)
exit /b %RC%
