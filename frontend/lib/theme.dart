import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Exact Mediabox design tokens (Components & Light Tokens frame).
/// No theme marketplace, no purple/violet overrides — one dark palette and
/// one light palette, read everywhere through the active [MbPalette].
class MbPalette {
  final Color canvas; // app background
  final Color rail; // sidebar / nav surface
  final Color surface; // header / large surfaces
  final Color card; // cards & tiles
  final Color primary; // #2563EB accent
  final Color secondary; // #3B82F6 accent
  final Color cyan; // #38BDF8 highlight (search matches, links)
  final Color gold; // #F5A623 — ratings & '#1 Spotlight' badge ONLY
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Brightness brightness;

  const MbPalette({
    required this.canvas,
    required this.rail,
    required this.surface,
    required this.card,
    required this.primary,
    required this.secondary,
    required this.cyan,
    required this.gold,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.brightness,
  });

  bool get isLight => brightness == Brightness.light;

  Color get onPrimary => Colors.white;
  Color get overlay => isLight ? Colors.white : Colors.black;
  Color text({double opacity = 1.0}) => textPrimary.withValues(alpha: opacity);
  Color subText({double opacity = 1.0}) =>
      textSecondary.withValues(alpha: opacity);
}

const mbDark = MbPalette(
  canvas: Color(0xFF090E1A),
  rail: Color(0xFF0D1424),
  surface: Color(0xFF111B2E),
  card: Color(0xFF111B2E),
  primary: Color(0xFF2563EB),
  secondary: Color(0xFF3B82F6),
  cyan: Color(0xFF38BDF8),
  gold: Color(0xFFF5A623),
  textPrimary: Color(0xFFF8FAFC),
  textSecondary: Color(0xFF94A3B8),
  border: Color(0xFF1E293B),
  brightness: Brightness.dark,
);

const mbLight = MbPalette(
  canvas: Color(0xFFF8FAFC),
  rail: Color(0xFFFFFFFF),
  surface: Color(0xFFFFFFFF),
  card: Color(0xFFFFFFFF),
  primary: Color(0xFF2563EB),
  secondary: Color(0xFF3B82F6),
  cyan: Color(0xFF0284C7),
  gold: Color(0xFFF5A623),
  textPrimary: Color(0xFF0F172A),
  textSecondary: Color(0xFF475569),
  border: Color(0xFFE2E8F0),
  brightness: Brightness.light,
);

enum MbNavMode { expanded, collapsed, topBar }

/// Single source of truth for theme + navigation state. All mutations go
/// through [setMode] / [update] which apply state first and notify once —
/// no getter ever notifies or rebuilds, so there is no recursion path
/// between _buildHeader and this controller (the old StackOverflowError).
class ThemeController extends ChangeNotifier {
  ThemeController._();
  static final ThemeController instance = ThemeController._();

  String baseUrl = 'http://127.0.0.1:8000';

  String themeMode = 'dark'; // 'dark' | 'light'
  MbNavMode navMode = MbNavMode.expanded;
  bool autoplayNext = true;
  int skipIntroSec = 85;
  bool loaded = false;

  bool get isLight => themeMode == 'light';
  MbPalette get palette => isLight ? mbLight : mbDark;

  ThemeData buildTheme() {
    final p = palette;
    final base = p.isLight
        ? ThemeData.light(useMaterial3: true)
        : ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: p.canvas,
      colorScheme: ColorScheme.fromSeed(
        seedColor: p.primary,
        primary: p.primary,
        secondary: p.secondary,
        brightness: p.brightness,
      ).copyWith(surface: p.surface),
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        elevation: 0,
      ),
      cardColor: p.card,
      dividerColor: p.border,
      dialogTheme: DialogThemeData(backgroundColor: p.surface),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.isLight ? p.textPrimary : p.surface,
        contentTextStyle: TextStyle(color: p.isLight ? p.canvas : p.textPrimary),
      ),
      textTheme: base.textTheme.apply(
        bodyColor: p.textPrimary,
        displayColor: p.textPrimary,
        fontFamily: 'Plus Jakarta Sans',
      ),
    );
  }

  Future<void> load() async {
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/config'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final cfg =
            (jsonDecode(res.body)['config'] as Map<String, dynamic>? ?? {});
        _apply(cfg);
      }
    } catch (_) {}
    loaded = true;
    notifyListeners();
  }

  void _apply(Map<String, dynamic> cfg) {
    final mode = (cfg['theme_mode'] as String?) ?? themeMode;
    themeMode = mode == 'light' ? 'light' : 'dark';
    final nav = (cfg['nav_mode'] as String?) ?? (cfg['nav_layout'] as String?);
    navMode = switch (nav) {
      'topBar' || 'top' => MbNavMode.topBar,
      'collapsed' => MbNavMode.collapsed,
      _ => MbNavMode.expanded,
    };
    autoplayNext = cfg['autoplay_next'] is bool ? cfg['autoplay_next'] : autoplayNext;
    skipIntroSec = (cfg['skip_intro_sec'] as num?)?.toInt() ?? skipIntroSec;
  }

  Future<void> update(Map<String, dynamic> patch) async {
    _apply(patch);
    notifyListeners();
    try {
      await http
          .post(
            Uri.parse('$baseUrl/config'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(patch),
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  void setMode({String? theme, MbNavMode? nav}) {
    final patch = <String, dynamic>{};
    if (theme != null && theme != themeMode) patch['theme_mode'] = theme;
    if (nav != null) {
      final v = switch (nav) {
        MbNavMode.topBar => 'topBar',
        MbNavMode.collapsed => 'collapsed',
        MbNavMode.expanded => 'expanded',
      };
      if (v != navModeLabel) patch['nav_mode'] = v;
    }
    if (patch.isEmpty) return;
    update(patch);
  }

  String get navModeLabel => switch (navMode) {
        MbNavMode.topBar => 'topBar',
        MbNavMode.collapsed => 'collapsed',
        MbNavMode.expanded => 'expanded',
      };
}

// Palette accessors used across every screen — always read from the ACTIVE
// theme so light mode never inherits hardcoded dark/white text.
MbPalette get mbP => ThemeController.instance.palette;
Color get kBgColor => mbP.canvas;
Color get kSurfaceColor => mbP.surface;
Color get kCardColor => mbP.card;
Color get kGoldColor => mbP.gold;
Color get kPrimaryColor => mbP.primary;

/// Placeholder art shown when a card has no cached poster/cover.
class ArtFallback extends StatelessWidget {
  final bool isMusic;
  const ArtFallback({super.key, required this.isMusic});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: mbP.isLight ? const Color(0xFFE2E8F0) : const Color(0xFF18233B),
      child: Center(
        child: Icon(
          isMusic ? LucideIcons.music : LucideIcons.film,
          size: 44,
          color: mbP.textSecondary.withValues(alpha: 0.35),
        ),
      ),
    );
  }
}
