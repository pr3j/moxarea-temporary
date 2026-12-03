import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'i18n.dart';
import 'license.dart';
import 'lock_gate.dart';
import 'screens/home_screen.dart';
import 'screens/license_screen.dart';
import 'settings.dart';
import 'storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await wipeViewDir(); // decrypted copies left over from a previous session
  } catch (_) {}
  await AppSettings.instance.load(); // language / theme / fonts, remembered between runs
  await AppSettings.instance.loadFonts(); // imported device fonts (Dana stays the fallback)
  runApp(const App());
  // seal old plaintext project/history files, then backfill every project's document
  try {
    await migrateInfoFiles();
  } catch (_) {}
  try {
    await writeProjectDocs();
  } catch (_) {}
  // turn any old encrypted attachments into ordinary, openable files
  try {
    await decryptLegacyFiles();
  } catch (_) {}
}

/// Rebuilds the whole app from scratch (used after „delete everything“).
void restartApp() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppSettings.instance,
        builder: (context, _) {
          final s = AppSettings.instance;
          return MaterialApp(
            title: tr('موکساریا'),
            debugShowCheckedModeBanner: false,
            locale: s.isFa ? const Locale('fa', 'IR') : const Locale('en'),
            supportedLocales: const [Locale('fa', 'IR'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: buildTheme(s),
            builder: (context, child) => LockGate(child: child ?? const SizedBox.shrink()),
            // keyed on the language so the home screen (and its lists) rebuild when it changes
            home: KeyedSubtree(key: ValueKey(s.language), child: const LicensedHome()),
          );
        },
      );
}

class LicensedHome extends StatefulWidget {
  const LicensedHome({super.key});
  @override
  State<LicensedHome> createState() => _LicensedHomeState();
}

class _LicensedHomeState extends State<LicensedHome> {
  bool? _licensed;
  @override
  void initState() {
    super.initState();
    LicenseStore.instance.isLicensed().then((v) {
      if (mounted) setState(() => _licensed = v);
    });
  }

  void _onLicensed() {
    setState(() => _licensed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_licensed == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_licensed!) {
      return LicenseScreen(onLicensed: _onLicensed);
    }
    return const HomeScreen();
  }
}
