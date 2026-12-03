@echo off
REM Build the Moxarea release APK with the mirrors/env that work on this machine.
REM Runs from this file's project folder and logs to %TEMP%\moxarea-apk-build.log.
setlocal

set "PROJECT=%~dp0.."
set "LOG=%TEMP%\moxarea-apk-build.log"

set "JAVA_HOME=C:\Program Files\Android\Android Studio\jbr"
set "PATH=C:\Program Files\Android\Android Studio\jbr\bin;C:\flutter\bin;%PATH%"
set "ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk"
set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"

cd /d "%PROJECT%"
echo === %DATE% %TIME% > "%LOG%"
echo === project: %PROJECT% >> "%LOG%"

call C:\flutter\bin\flutter.bat pub get >> "%LOG%" 2>&1
if errorlevel 1 (
  echo PUB_GET_FAILED exit=%ERRORLEVEL% >> "%LOG%"
  exit /b 1
)

call C:\flutter\bin\flutter.bat build apk --release --verbose >> "%LOG%" 2>&1
set "RC=%ERRORLEVEL%"
echo EXIT=%RC% >> "%LOG%"
exit /b %RC%
