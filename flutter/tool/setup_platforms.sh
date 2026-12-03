#!/usr/bin/env bash
# Run once from mobile/ with Flutter installed: generates android/ios and applies Moxarea settings.
set -euo pipefail
cd "$(dirname "$0")/.."
flutter create . --org com.moxarea --project-name moxarea --platforms android,ios
flutter pub get
M=android/app/src/main/AndroidManifest.xml
python3 - "$M" <<'P'
import sys,re
p=sys.argv[1]; s=open(p,encoding='utf-8').read()
s=re.sub(r'android:label="[^"]*"','android:label="Moxarea"',s,1)
if 'allowBackup' not in s: s=s.replace('<application','<application android:allowBackup="false"',1)
perms=['POST_NOTIFICATIONS','CAMERA','USE_BIOMETRIC','RECEIVE_BOOT_COMPLETED','SCHEDULE_EXACT_ALARM','VIBRATE']
add=''.join(f'    <uses-permission android:name="android.permission.{x}"/>\n' for x in perms if x not in s)
s=s.replace('<application',add+'    <application',1)
open(p,'w',encoding='utf-8').write(s)
P
G=android/app/build.gradle; [ -f "$G" ] || G=android/app/build.gradle.kts
sed -i -E 's/minSdk(Version)?\s*=?\s*(flutter\.minSdkVersion|[0-9]+)/minSdk\1 = 23/' "$G" || true
for d in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
  [ -d assets/launcher/android/mipmap-$d ] && cp assets/launcher/android/mipmap-$d/* android/app/src/main/res/mipmap-$d/ || true
done
[ -d assets/launcher/ios ] && cp -r assets/launcher/ios/* ios/Runner/Assets.xcassets/AppIcon.appiconset/ 2>/dev/null || true
python3 tool/check_i18n.py
echo "Done. Now: flutter analyze && flutter test && flutter run"
