import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Every colour slot the theme studio edits (same order and meaning as the desktop).
const themeKeys = <String>[
  'bg', 'card', 'caseBg', 'line', 'ink', 'muted', 'brand', 'onBrand', 'hover',
  'danger', 'dangerBg', 'warn', 'soon',
  'stAll', 'stOpen', 'stUrgent', 'stOverdue', 'stNoAction', 'stUnpaid', 'stDone', 'stVisit', 'stSupplementary',
];

/// Slots of the optional high-contrast overlay, layered on any theme.
const hcKeys = <String>['line', 'ink', 'muted', 'bg', 'card', 'brand'];

class AppTheme {
  final String id;
  final String name;
  final Map<String, int> colors;
  final bool builtin;
  const AppTheme({required this.id, required this.name, required this.colors, this.builtin = false});
}

/// Status/pill palettes, tuned per brightness family (identical to desktop `themes.ts`).
const _statusLight = <String, int>{
  'stAll': 0xFF607D8B, 'stOpen': 0xFF546E7A, 'stUrgent': 0xFFD32F2F, 'stOverdue': 0xFFB71C1C,
  'stNoAction': 0xFFEF6C00, 'stUnpaid': 0xFF5E35B1, 'stDone': 0xFF2E7D32, 'stVisit': 0xFF00897B,
  'stSupplementary': 0xFF00695C,
};
const _statusDark = <String, int>{
  'stAll': 0xFF90A4AE, 'stOpen': 0xFF78909C, 'stUrgent': 0xFFFF6B6B, 'stOverdue': 0xFFFF8A80,
  'stNoAction': 0xFFFFB74D, 'stUnpaid': 0xFFB39DDB, 'stDone': 0xFF81C784, 'stVisit': 0xFF4DD0E1,
  'stSupplementary': 0xFF4DB6AC,
};
const _statusContrast = <String, int>{
  'stAll': 0xFF000000, 'stOpen': 0xFF000000, 'stUrgent': 0xFFB00000, 'stOverdue': 0xFF7A0000,
  'stNoAction': 0xFF8A3B00, 'stUnpaid': 0xFF4A1D8A, 'stDone': 0xFF0A5C1E, 'stVisit': 0xFF005F56,
  'stSupplementary': 0xFF004D40,
};

final _light = <String, int>{
  'bg': 0xFFF4F6F9, 'card': 0xFFFFFFFF, 'caseBg': 0xFFFFFFFF, 'line': 0xFFDDE3EA,
  'ink': 0xFF1D2733, 'muted': 0xFF6B7785, 'brand': 0xFF1F3A5F, 'onBrand': 0xFFFFFFFF,
  'hover': 0xFFEEF2F7, 'danger': 0xFFD32F2F, 'dangerBg': 0xFFFDEEEE, 'warn': 0xFFE65100,
  'soon': 0xFFF9A825, ..._statusLight,
};

Map<String, int> _mk(Map<String, int> base, Map<String, int> status) => {
      ..._light,
      ...base,
      ...status,
      'caseBg': base['caseBg'] ?? base['card'] ?? _light['card']!,
    };

final _dark = _mk(const {
  'bg': 0xFF0F1620, 'card': 0xFF18222F, 'line': 0xFF2B394A, 'ink': 0xFFE6EDF5,
  'muted': 0xFF93A1B3, 'brand': 0xFF3B6FD6, 'onBrand': 0xFFFFFFFF, 'danger': 0xFFFF6B6B,
  'dangerBg': 0xFF3A1D1F, 'warn': 0xFFFF9A4D, 'soon': 0xFFF2C14E, 'hover': 0xFF223044,
}, _statusDark);

final _contrast = _mk(const {
  'bg': 0xFFFFFFFF, 'card': 0xFFFFFFFF, 'line': 0xFF000000, 'ink': 0xFF000000,
  'muted': 0xFF333333, 'brand': 0xFF000000, 'onBrand': 0xFFFFFFFF, 'danger': 0xFFB00000,
  'dangerBg': 0xFFFFE5E5, 'warn': 0xFF8A3B00, 'soon': 0xFF7A5B00, 'hover': 0xFFE8E8E8,
}, _statusContrast);

final _firouzeh = _mk(const {
  'bg': 0xFF284141, 'card': 0xFF2E4A4A, 'line': 0xFF1A2E2E, 'ink': 0xFFE8F2F2,
  'muted': 0xFF7FA3A3, 'brand': 0xFFE8907F, 'onBrand': 0xFF20302F, 'danger': 0xFFF26D6D,
  'dangerBg': 0xFF4A2B30, 'warn': 0xFFE8A13C, 'soon': 0xFFE8C53C, 'hover': 0xFF33555A,
}, _statusDark);

final _anar = _mk(const {
  'bg': 0xFF43262B, 'card': 0xFF4C2D33, 'line': 0xFF331B20, 'ink': 0xFFF2E8E9,
  'muted': 0xFFA37F86, 'brand': 0xFFEF8093, 'onBrand': 0xFF3D2227, 'danger': 0xFFF26D6D,
  'dangerBg': 0xFF552B31, 'warn': 0xFFE8A13C, 'soon': 0xFFE8C53C, 'hover': 0xFF553137,
}, _statusDark);

final _yasi = _mk(const {
  'bg': 0xFF2A2742, 'card': 0xFF332F4E, 'line': 0xFF1D1B30, 'ink': 0xFFE9E8F2,
  'muted': 0xFF8F8AB0, 'brand': 0xFF9A86F0, 'onBrand': 0xFF232038, 'danger': 0xFFF26D6D,
  'dangerBg': 0xFF432D3A, 'warn': 0xFFE8A13C, 'soon': 0xFFE8C53C, 'hover': 0xFF39355C,
}, _statusDark);

final _moss = _mk(const {
  'bg': 0xFF2A3627, 'card': 0xFF32402E, 'line': 0xFF1E271C, 'ink': 0xFFEAF2E8,
  'muted': 0xFF87A380, 'brand': 0xFF82CF93, 'onBrand': 0xFF22301F, 'danger': 0xFFF26D6D,
  'dangerBg': 0xFF463028, 'warn': 0xFFE8A13C, 'soon': 0xFFD9C53C, 'hover': 0xFF384A34,
}, _statusDark);

final _zeytoon = _mk(const {
  'bg': 0xFF323F2A, 'card': 0xFF3B4B32, 'line': 0xFF242E1D, 'ink': 0xFFECF1E9,
  'muted': 0xFF93A483, 'brand': 0xFFA9E789, 'onBrand': 0xFF2A351F, 'danger': 0xFFF26D6D,
  'dangerBg': 0xFF463028, 'warn': 0xFFE8A13C, 'soon': 0xFFD9C53C, 'hover': 0xFF43573B,
}, _statusDark);

final _nilofar = _mk(const {
  'bg': 0xFF293D40, 'card': 0xFF31494D, 'line': 0xFF1C2B2E, 'ink': 0xFFE9F0F1,
  'muted': 0xFF7D9AA1, 'brand': 0xFF7FD4EA, 'onBrand': 0xFF1F3134, 'danger': 0xFFF26D6D,
  'dangerBg': 0xFF463028, 'warn': 0xFFE8A13C, 'soon': 0xFFE8C53C, 'hover': 0xFF37565C,
}, _statusDark);

final _sepehr = _mk(const {
  'bg': 0xFFDADEEE, 'card': 0xFFE7EBF5, 'line': 0xFFB9C1DA, 'ink': 0xFF080B17,
  'muted': 0xFF5C6584, 'brand': 0xFF2442BC, 'onBrand': 0xFFFFFFFF, 'danger': 0xFFC62F3B,
  'dangerBg': 0xFFF6DFE2, 'warn': 0xFFB25E09, 'soon': 0xFF8A6D00, 'hover': 0xFFC9D1E8,
}, _statusLight);

final _linen = _mk(const {
  'bg': 0xFFEFECE7, 'card': 0xFFF7F4EF, 'line': 0xFFD8D0C2, 'ink': 0xFF171108,
  'muted': 0xFF7D7264, 'brand': 0xFF995D29, 'onBrand': 0xFFFFFFFF, 'danger': 0xFFB3341F,
  'dangerBg': 0xFFF3DDD3, 'warn': 0xFF9A5B00, 'soon': 0xFF7A6200, 'hover': 0xFFE3DACB,
}, _statusLight);

final _baran = _mk(const {
  'bg': 0xFFDFE3E9, 'card': 0xFFEAEEF3, 'line': 0xFFB6BECA, 'ink': 0xFF0C0F13,
  'muted': 0xFF5F6B78, 'brand': 0xFF2F79B1, 'onBrand': 0xFFFFFFFF, 'danger': 0xFFC62F3B,
  'dangerBg': 0xFFF2DBDA, 'warn': 0xFFA85E08, 'soon': 0xFF7D6700, 'hover': 0xFFC9D2DC,
}, _statusLight);

final _kahroba = _mk(const {
  'bg': 0xFFEEE5DA, 'card': 0xFFF5EEE4, 'line': 0xFFD6C6AE, 'ink': 0xFF171008,
  'muted': 0xFF7D6F5C, 'brand': 0xFFBC7A24, 'onBrand': 0xFFFFFFFF, 'danger': 0xFFB3341F,
  'dangerBg': 0xFFF3DDD3, 'warn': 0xFF9A5B00, 'soon': 0xFF7A6200, 'hover': 0xFFE1D4BF,
}, _statusLight);

/// Built-in themes, in the desktop order. Names are translation keys.
final builtinThemes = <AppTheme>[
  AppTheme(id: 'light', name: 'روشن', colors: _light, builtin: true),
  AppTheme(id: 'dark', name: 'تیره', colors: _dark, builtin: true),
  AppTheme(id: 'contrast', name: 'کنتراست بالا', colors: _contrast, builtin: true),
  AppTheme(id: 'firouzeh', name: 'فیروزه', colors: _firouzeh, builtin: true),
  AppTheme(id: 'anar', name: 'انار', colors: _anar, builtin: true),
  AppTheme(id: 'yasi', name: 'یاس', colors: _yasi, builtin: true),
  AppTheme(id: 'moss', name: 'خزه', colors: _moss, builtin: true),
  AppTheme(id: 'zeytoon', name: 'زیتون', colors: _zeytoon, builtin: true),
  AppTheme(id: 'nilofar', name: 'نیلوفر', colors: _nilofar, builtin: true),
  AppTheme(id: 'sepehr', name: 'سپهر', colors: _sepehr, builtin: true),
  AppTheme(id: 'linen', name: 'کتان', colors: _linen, builtin: true),
  AppTheme(id: 'baran', name: 'باران', colors: _baran, builtin: true),
  AppTheme(id: 'kahroba', name: 'کهربا', colors: _kahroba, builtin: true),
];

/// Slot labels (also translation keys), identical to the desktop studio.
const slotLabels = <String, String>{
  'bg': 'پس‌زمینه برنامه',
  'card': 'کارت‌ها و پنجره‌ها',
  'caseBg': 'پس‌زمینه کارت پرونده',
  'line': 'خطوط و حاشیه‌ها',
  'ink': 'رنگ متن',
  'muted': 'متن کم‌رنگ',
  'brand': 'رنگ اصلی (دکمه‌ها)',
  'onBrand': 'متن روی رنگ اصلی',
  'hover': 'حالت انتخاب / روی ماوس',
  'danger': 'فوری / خطر',
  'dangerBg': 'پس‌زمینه موارد فوری',
  'warn': 'سررسید گذشته',
  'soon': 'مهلت نزدیک',
  'stAll': 'رنگ «همه»',
  'stOpen': 'رنگ پرونده باز',
  'stUrgent': 'رنگ فوری',
  'stOverdue': 'رنگ سررسید گذشته',
  'stNoAction': 'رنگ اقدام‌نشده',
  'stUnpaid': 'رنگ دستمزد پرداخت‌نشده',
  'stDone': 'رنگ انجام‌شده',
  'stVisit': 'رنگ بازدید',
  'stSupplementary': 'رنگ نظریه تکمیلی',
};

const hcLabels = <String, String>{
  'line': 'خطوط و لبه‌ها',
  'ink': 'رنگ متن',
  'muted': 'متن کم‌رنگ',
  'bg': 'پس‌زمینه برنامه',
  'card': 'کارت‌ها',
  'brand': 'رنگ اصلی',
};

/// App-wide settings, remembered automatically in a small plain JSON file (nothing sensitive in it).
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  static const languages = ['fa', 'en'];
  static const pageSizes = [10, 20, 50, 100];

  /// Every editable colour slot and its default value (the light palette).
  static final Map<String, int> slotDefaults = _light;

  /// The status colours of the light theme (kept for older call sites).
  static const darkStatus = _statusDark;

  /// Accent swatches of the old single-accent themes; still accepted on load.
  static const accents = <int>[
    0xFF1F3A5F, 0xFF0F766E, 0xFF16A34A, 0xFFB45309, 0xFFB91C1C, 0xFF6D28D9, 0xFF374151,
  ];

  String language = 'fa';
  String themeId = 'light';
  int accent = accents.first; // legacy, unused by the palette themes
  int pageSize = 20;

  /// Stronger edges layered on top of any theme.
  bool highContrast = false;

  /// User-created themes: [{id, name, colors: {slot: 0xAARRGGBB}}].
  List<Map<String, Object?>> customThemes = [];

  /// Optional high-contrast colour overrides for [hcKeys].
  Map<String, int> hcColors = {};

  /// Legacy single custom palette (pre theme-studio builds); migrated on load.
  Map<String, int> customTheme = {};

  /// Font weights for the four text groups (100..900, desktop parity).
  int fontTitleWeight = 700;
  int fontSubtitleWeight = 600;
  int fontTextWeight = 400;
  int fontButtonWeight = 600;

  /// Imported device fonts: [{id, family, file}] (file lives in documents/fonts/).
  List<Map<String, String>> fonts = [];

  /// Per-element font family: '' = bundled Dana, else a font id from [fonts].
  String fontTitleFamily = '';
  String fontTextFamily = '';
  String fontButtonFamily = '';

  final _loaded = <String>{};

  bool get isFa => language == 'fa';

  /// All themes: the built-in ones followed by the user's.
  List<AppTheme> get themes => [
        ...builtinThemes,
        for (final m in customThemes)
          AppTheme(
            id: '${m['id']}',
            name: '${m['name']}',
            colors: {
              for (final e in ((m['colors'] as Map?) ?? const {}).entries)
                if (e.value is int) '${e.key}': e.value as int,
            },
          ),
      ];

  AppTheme themeById(String id) {
    for (final t in themes) {
      if (t.id == id) return t;
    }
    return builtinThemes.first;
  }

  String? _cachedId;
  Map<String, int>? _cachedColors;

  void _invalidate() {
    _cachedId = null;
    _cachedColors = null;
  }

  /// The colours of a theme, gaps filled from the light palette.
  Map<String, int> colorsOf(String id) {
    final cached = _cachedColors;
    if (cached != null && _cachedId == id) return cached;
    final base = themeById(id).colors;
    final out = {
      for (final k in themeKeys) k: base[k] ?? slotDefaults[k]!,
    };
    if (id == themeId) {
      _cachedId = id;
      _cachedColors = out;
    }
    return out;
  }

  /// The colour for a slot of the active theme.
  int colorOf(String slot) => colorsOf(themeId)[slot] ?? slotDefaults[slot] ?? 0xFF000000;

  Color color(String slot) => Color(colorOf(slot));

  /// Effective high-contrast colours: strong edges by default, user overrides win.
  Map<String, int> highContrastColors([Map<String, int>? colors]) {
    final c = colors ?? colorsOf(themeId);
    final dark = _isDark(c['bg'] ?? 0xFFFFFFFF);
    final out = <String, int>{
      'line': dark ? 0xFFFFFFFF : 0xFF000000,
      'ink': dark ? 0xFFFFFFFF : 0xFF000000,
      'muted': dark ? 0xFFD8DEE6 : 0xFF222222,
      'bg': c['bg']!,
      'card': c['card']!,
      'brand': c['brand']!,
    };
    for (final k in hcKeys) {
      final v = hcColors[k];
      if (v != null) out[k] = v;
    }
    return out;
  }

  static bool _isDark(int argb) =>
      (0.299 * ((argb >> 16) & 0xFF) + 0.587 * ((argb >> 8) & 0xFF) + 0.114 * (argb & 0xFF)) / 255 < 0.5;

  static String newThemeId() =>
      'c-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${(DateTime.now().microsecond % 1296).toRadixString(36)}';

  static String hex(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  static int? parseHex(String s) {
    final m = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(s.trim());
    if (m == null) return null;
    return 0xFF000000 | int.parse(m.group(1)!, radix: 16);
  }

  Future<File> _file() async =>
      File(p.join((await getApplicationDocumentsDirectory()).path, 'settings.json'));

  static String fontFamilyName(String id) => 'mox-user-$id';

  Future<void> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      if (languages.contains(j['language'])) language = j['language'] as String;
      if (j['theme'] is String) themeId = j['theme'] as String;
      if (j['accent'] is int) accent = j['accent'] as int;
      if (j['pageSize'] is int) pageSize = (j['pageSize'] as int).clamp(5, 200);
      if (j['highContrast'] == true) highContrast = true;

      Map<String, int> colorMap(Object? raw) => {
            for (final e in (raw is Map ? raw.entries : const <MapEntry>[]))
              if (e.key is String && e.value is int && slotLabels.containsKey(e.key))
                e.key as String: e.value as int,
          };

      final legacy = colorMap(j['customTheme']);
      if (legacy.isNotEmpty) customTheme = legacy;
      final ct = j['customThemes'];
      if (ct is List) {
        customThemes = [
          for (final raw in ct.take(100))
            if (raw is Map && raw['id'] is String && raw['name'] is String)
              {
                'id': raw['id'] as String,
                'name': raw['name'] as String,
                'colors': colorMap(raw['colors']),
              }
        ];
      }
      // Old builds kept a single editable palette under the id "custom".
      if (customTheme.isNotEmpty && !customThemes.any((t) => t['id'] == 'custom')) {
        customThemes = [
          ...customThemes,
          {'id': 'custom', 'name': 'پوستهٔ سفارشی', 'colors': customTheme},
        ];
      }
      hcColors = {
        for (final e in ((j['hcColors'] as Map?) ?? const {}).entries)
          if (e.key is String && hcKeys.contains(e.key) && e.value is int) e.key as String: e.value as int,
      };
      final fl = j['fonts'];
      if (fl is List) {
        fonts = [
          for (final raw in fl.take(100))
            if (raw is Map && raw['id'] is String && raw['family'] is String && raw['file'] is String)
              {
                'id': raw['id'] as String,
                'family': raw['family'] as String,
                'file': raw['file'] as String,
              }
        ];
      }
      String fam(Object? v) {
        final s = v is String ? v : '';
        return fonts.any((f) => f['id'] == s) ? s : '';
      }

      // Older files used per-element families but no weight fields.
      fontTitleFamily = fam(j['fontTitleFamily']);
      fontTextFamily = fam(j['fontTextFamily']);
      fontButtonFamily = fam(j['fontButtonFamily']);
      int weight(Object? v, int dflt) => v is int ? v.clamp(100, 900) : dflt;
      fontTitleWeight = weight(j['fontTitleWeight'], 700);
      fontSubtitleWeight = weight(j['fontSubtitleWeight'], 600);
      fontTextWeight = weight(j['fontTextWeight'], 400);
      fontButtonWeight = weight(j['fontButtonWeight'], 600);
      if (!themes.any((t) => t.id == themeId)) themeId = 'light';
      _invalidate();
    } catch (_) {
      // unreadable settings file: keep defaults
    }
  }

  Future<void> _save() async {
    try {
      await (await _file()).writeAsString(jsonEncode({
        'language': language,
        'theme': themeId,
        'accent': accent,
        'pageSize': pageSize,
        'highContrast': highContrast,
        'customThemes': customThemes,
        'hcColors': hcColors,
        'fonts': fonts,
        'fontTitleFamily': fontTitleFamily,
        'fontTextFamily': fontTextFamily,
        'fontButtonFamily': fontButtonFamily,
        'fontTitleWeight': fontTitleWeight,
        'fontSubtitleWeight': fontSubtitleWeight,
        'fontTextWeight': fontTextWeight,
        'fontButtonWeight': fontButtonWeight,
      }));
    } catch (_) {}
  }

  Future<void> update({
    String? language,
    String? themeId,
    int? accent,
    int? pageSize,
    bool? highContrast,
    List<Map<String, Object?>>? customThemes,
    Map<String, int>? hcColors,
    List<Map<String, String>>? fonts,
    String? fontTitleFamily,
    String? fontTextFamily,
    String? fontButtonFamily,
    int? fontTitleWeight,
    int? fontSubtitleWeight,
    int? fontTextWeight,
    int? fontButtonWeight,
  }) async {
    if (language != null && languages.contains(language)) this.language = language;
    // themes must be in place before a new theme id can be validated
    if (customThemes != null) this.customThemes = customThemes;
    if (themeId != null && themes.any((t) => t.id == themeId)) this.themeId = themeId;
    if (accent != null) this.accent = accent;
    if (pageSize != null) this.pageSize = pageSize.clamp(5, 200);
    if (highContrast != null) this.highContrast = highContrast;
    if (hcColors != null) {
      this.hcColors = {
        for (final e in hcColors.entries)
          if (hcKeys.contains(e.key)) e.key: e.value
      };
    }
    if (fonts != null) this.fonts = fonts;
    // a removed font can no longer be selected for an element
    final ids = this.fonts.map((f) => f['id']).toSet();
    if (fontTitleFamily != null) this.fontTitleFamily = ids.contains(fontTitleFamily) ? fontTitleFamily : '';
    if (fontTextFamily != null) this.fontTextFamily = ids.contains(fontTextFamily) ? fontTextFamily : '';
    if (fontButtonFamily != null) this.fontButtonFamily = ids.contains(fontButtonFamily) ? fontButtonFamily : '';
    if (!ids.contains(this.fontTitleFamily)) this.fontTitleFamily = '';
    if (!ids.contains(this.fontTextFamily)) this.fontTextFamily = '';
    if (!ids.contains(this.fontButtonFamily)) this.fontButtonFamily = '';
    if (fontTitleWeight != null) this.fontTitleWeight = fontTitleWeight.clamp(100, 900);
    if (fontSubtitleWeight != null) this.fontSubtitleWeight = fontSubtitleWeight.clamp(100, 900);
    if (fontTextWeight != null) this.fontTextWeight = fontTextWeight.clamp(100, 900);
    if (fontButtonWeight != null) this.fontButtonWeight = fontButtonWeight.clamp(100, 900);
    if (!themes.any((t) => t.id == this.themeId)) this.themeId = 'light';
    _invalidate();
    notifyListeners();
    await _save();
  }

  /// Saves [colors] as the active theme. Editing a built-in creates a personal copy,
  /// exactly like the desktop studio's «نسخه من».
  Future<String> saveTheme({required Map<String, int> colors, String? name, bool apply = true}) async {
    final current = themeById(themeId);
    final isBuiltin = current.builtin;
    final cleanName = (name ?? (isBuiltin ? '${current.name} (نسخه من)' : current.name)).trim();
    final id = isBuiltin ? newThemeId() : current.id;
    final theme = <String, Object?>{
      'id': id,
      'name': cleanName.isEmpty ? 'پوسته جدید' : cleanName.substring(0, cleanName.length.clamp(0, 60)),
      'colors': {
        for (final k in themeKeys) k: colors[k] ?? slotDefaults[k]!
      },
    };
    final next = isBuiltin
        ? [...customThemes, theme]
        : [for (final t in customThemes) t['id'] == id ? theme : t];
    await update(customThemes: next, themeId: apply ? id : themeId);
    return id;
  }

  /// Copies the active theme into a new custom one and makes it active.
  Future<String> duplicateTheme() async {
    final current = themeById(themeId);
    final copy = <String, Object?>{
      'id': newThemeId(),
      'name': '${current.name} (نسخه من)',
      'colors': colorsOf(current.id),
    };
    await update(customThemes: [...customThemes, copy], themeId: '${copy['id']}');
    return '${copy['id']}';
  }

  Future<void> deleteTheme(String id) async {
    if (themeById(id).builtin) return;
    await update(
      customThemes: customThemes.where((t) => t['id'] != id).toList(),
      themeId: themeId == id ? 'light' : themeId,
    );
  }

  /// Parses a theme file (`moxarea-theme`, v1). Returns the error text or null.
  Future<String?> importTheme(String text) async {
    try {
      final v = jsonDecode(text);
      if (v is! Map || v['format'] != 'moxarea-theme' || v['name'] is! String) return 'INVALID_THEME';
      final name = (v['name'] as String).trim();
      final src = v['colors'] is Map ? v['colors'] as Map : const {};
      final colors = <String, int>{
        for (final k in themeKeys)
          if (src[k] is String && parseHex(src[k] as String) != null) k: parseHex(src[k] as String)!
      };
      if (name.isEmpty || colors.isEmpty) return 'INVALID_THEME';
      final theme = <String, Object?>{
        'id': newThemeId(),
        'name': name.length > 60 ? name.substring(0, 60) : name,
        'colors': {
          for (final k in themeKeys) k: colors[k] ?? _light[k]!
        },
      };
      await update(customThemes: [...customThemes, theme], themeId: '${theme['id']}');
      return null;
    } catch (_) {
      return 'INVALID_THEME';
    }
  }

  /// The active theme as a portable JSON file body.
  String exportTheme([String? id]) {
    final t = themeById(id ?? themeId);
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'moxarea-theme',
      'version': 1,
      'name': t.name,
      'colors': {for (final k in themeKeys) k: hex(colorsOf(t.id)[k]!)},
    });
  }

  /// Deletes the settings file and every remembered value (used by "delete everything").
  Future<void> reset() async {
    language = 'fa';
    themeId = 'light';
    accent = accents.first;
    pageSize = 20;
    highContrast = false;
    customThemes = [];
    hcColors = {};
    customTheme = {};
    fontTitleWeight = 700;
    fontSubtitleWeight = 600;
    fontTextWeight = 400;
    fontButtonWeight = 600;
    fonts = [];
    fontTitleFamily = '';
    fontTextFamily = '';
    fontButtonFamily = '';
    _loaded.clear();
    _invalidate();
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
      final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'fonts'));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    notifyListeners();
  }

  Future<Directory> _fontsDir() async {
    final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'fonts'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> fontFile(String file) async => File(p.join((await _fontsDir()).path, file));

  /// Registers all imported fonts with Flutter (FontLoader) so themes can name them.
  Future<void> loadFonts() async {
    for (final f in fonts) {
      final id = f['id']!;
      final name = fontFamilyName(id);
      if (_loaded.contains(name)) continue;
      try {
        final file = await fontFile(f['file']!);
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        final loader = FontLoader(name)
          ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
        await loader.load();
        _loaded.add(name);
      } catch (_) {
        // a broken font file only means it is skipped
      }
    }
  }

  /// Copies a picked font into app storage, remembers it and loads it. Returns an error text or null.
  Future<String?> importFont(String srcPath, String originalName) async {
    try {
      final ext = p.extension(originalName).toLowerCase().replaceFirst('.', '');
      if (!['ttf', 'otf', 'woff', 'woff2'].contains(ext)) return 'UNSUPPORTED_FONT';
      final id = 'u${DateTime.now().millisecondsSinceEpoch}';
      final file = '$id.$ext';
      await (await fontFile(file)).writeAsBytes(await File(srcPath).readAsBytes());
      final family = p.basenameWithoutExtension(originalName).trim();
      await update(fonts: [
        ...fonts,
        {'id': id, 'family': family.isEmpty ? id : family, 'file': file},
      ]);
      await loadFonts();
      notifyListeners();
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<void> removeFont(String id) async {
    final f = fonts.where((x) => x['id'] == id).toList();
    await update(fonts: fonts.where((x) => x['id'] != id).toList());
    for (final x in f) {
      try {
        final file = await fontFile(x['file']!);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}

FontWeight fontWeightOf(int w) {
  final i = (w ~/ 100).clamp(1, 9);
  return FontWeight.values[i - 1];
}

/// Builds the Material theme for the active palette (any built-in theme or a
/// user-made one), with the optional high-contrast overlay, font families and
/// the four font weights from the desktop settings.
ThemeData buildTheme(AppSettings s) {
  const dana = 'Dana';
  final tFam = s.fontTitleFamily.isEmpty ? dana : AppSettings.fontFamilyName(s.fontTitleFamily);
  final xFam = s.fontTextFamily.isEmpty ? dana : AppSettings.fontFamilyName(s.fontTextFamily);
  final bFam = s.fontButtonFamily.isEmpty ? dana : AppSettings.fontFamilyName(s.fontButtonFamily);

  var g = s.colorsOf(s.themeId);
  if (s.highContrast) g = {...g, ...s.highContrastColors(g)};

  final bg = Color(g['bg']!);
  final scheme = ColorScheme(
    brightness: AppSettings._isDark(g['bg']!) ? Brightness.dark : Brightness.light,
    primary: Color(g['brand']!),
    onPrimary: Color(g['onBrand']!),
    secondary: Color(g['brand']!),
    onSecondary: Color(g['onBrand']!),
    error: Color(g['danger']!),
    onError: const Color(0xFFFFFFFF),
    surface: Color(g['card']!),
    onSurface: Color(g['ink']!),
    surfaceContainerHighest: Color(g['hover']!),
    surfaceContainerLow: Color(g['caseBg']!),
    onSurfaceVariant: Color(g['muted']!),
    outline: Color(g['line']!),
    outlineVariant: Color(g['line']!),
    shadow: const Color(0x33000000),
    scrim: const Color(0x99000000),
    inverseSurface: Color(g['ink']!),
    onInverseSurface: Color(g['bg']!),
    inversePrimary: Color(g['onBrand']!),
    surfaceTint: Color(g['brand']!),
  );

  final radius = BorderRadius.circular(12);
  final borderSide = BorderSide(color: Color(g['line']!), width: s.highContrast ? 1.6 : 1);
  var base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    canvasColor: Color(g['card']!),
    cardColor: Color(g['card']!),
    dividerColor: Color(g['line']!),
    appBarTheme: AppBarTheme(
      backgroundColor: Color(g['brand']!),
      foregroundColor: Color(g['onBrand']!),
    ),
    // TabBars only ever sit in the brand-coloured app bar (notes/tasks), so
    // their labels and indicator must use the app bar's foreground colour.
    tabBarTheme: TabBarThemeData(
      labelColor: Color(g['onBrand']!),
      unselectedLabelColor: Color(g['onBrand']!).withValues(alpha: 0.72),
      indicatorColor: Color(g['onBrand']!),
      dividerColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: Color(g['caseBg']!),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: radius, side: borderSide),
    ),
    dialogTheme: DialogThemeData(backgroundColor: Color(g['card']!), surfaceTintColor: Colors.transparent),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: Color(g['card']!), surfaceTintColor: Colors.transparent),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Color(g['card']!),
      indicatorColor: Color(g['hover']!),
    ),
    dividerTheme: DividerThemeData(color: Color(g['line']!), thickness: s.highContrast ? 1.5 : 1, space: 1.5),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: borderSide),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: borderSide),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: Color(g['brand']!), width: 2),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Color(g['brand']!)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Color(g['ink']!),
      contentTextStyle: TextStyle(color: Color(g['bg']!)),
      behavior: SnackBarBehavior.floating,
    ),
  );

  // text everywhere uses the chosen text family; titles and buttons can differ
  final text = base.textTheme.apply(fontFamily: xFam, bodyColor: Color(g['ink']!), displayColor: Color(g['ink']!));
  TextStyle? fam(TextStyle? st, String f, int w) =>
      st?.copyWith(fontFamily: f, fontWeight: fontWeightOf(w));
  final tw = s.fontTitleWeight, sw = s.fontSubtitleWeight, xw = s.fontTextWeight, bw = s.fontButtonWeight;
  return base.copyWith(
    textTheme: text.copyWith(
      displayLarge: fam(text.displayLarge, tFam, tw),
      displayMedium: fam(text.displayMedium, tFam, tw),
      displaySmall: fam(text.displaySmall, tFam, tw),
      headlineLarge: fam(text.headlineLarge, tFam, tw),
      headlineMedium: fam(text.headlineMedium, tFam, tw),
      headlineSmall: fam(text.headlineSmall, tFam, tw),
      titleLarge: fam(text.titleLarge, tFam, tw),
      titleMedium: fam(text.titleMedium, tFam, sw),
      titleSmall: fam(text.titleSmall, tFam, sw),
      bodyLarge: fam(text.bodyLarge, xFam, xw),
      bodyMedium: fam(text.bodyMedium, xFam, xw),
      bodySmall: fam(text.bodySmall, xFam, xw),
      labelLarge: fam(text.labelLarge, bFam, bw),
      labelMedium: fam(text.labelMedium, bFam, bw),
      labelSmall: fam(text.labelSmall, bFam, bw),
    ),
  );
}
