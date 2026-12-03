import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxarea/settings.dart';

void main() {
  test('all 13 built-in palettes define every colour slot', () {
    expect(builtinThemes.length, 13);
    for (final t in builtinThemes) {
      final colors = AppSettings.instance.colorsOf(t.id);
      for (final k in themeKeys) {
        expect(colors.containsKey(k), isTrue, reason: '${t.id} is missing $k');
        expect(colors[k]! & 0xFF000000, 0xFF000000, reason: '${t.id}/$k must be opaque');
      }
    }
  });

  test('buildTheme works for every palette and with the contrast overlay', () {
    final s = AppSettings.instance;
    for (final t in builtinThemes) {
      s.themeId = t.id;
      final theme = buildTheme(s);
      expect(theme.colorScheme.primary, Color(s.colorsOf(t.id)['brand']!));
      expect(theme.scaffoldBackgroundColor, Color(s.colorsOf(t.id)['bg']!));
    }
    s.themeId = 'dark';
    s.highContrast = true;
    final hc = buildTheme(s);
    expect(hc.dividerColor, const Color(0xFFFFFFFF));
    s.highContrast = false;
  });

  test('theme files import and export in the desktop format', () async {
    final s = AppSettings.instance;
    s.themeId = 'light';
    final before = s.customThemes.length;
    final json = jsonEncode({
      'format': 'moxarea-theme',
      'version': 1,
      'name': 'پوسته آزمایشی',
      'colors': {'bg': '#101010', 'card': '#202020', 'brand': '#123456'},
    });
    expect(await s.importTheme(json), isNull);
    expect(s.customThemes.length, before + 1);
    expect(s.themeId, startsWith('c-'));
    expect(s.colorsOf(s.themeId)['bg'], 0xFF101010);
    final out = jsonDecode(s.exportTheme()) as Map<String, dynamic>;
    expect(out['format'], 'moxarea-theme');
    expect((out['colors'] as Map)['bg'], '#101010');
    expect(await s.importTheme('{"format":"nope"}'), 'INVALID_THEME');
    await s.deleteTheme(s.themeId);
    expect(s.customThemes.length, before);
  });
}
