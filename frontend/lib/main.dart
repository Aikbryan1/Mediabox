import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'detail_screen.dart'
    show MediaDetailScreen, QuickPreviewDialog, openPlayerWithPlaylist;
import 'franchises_screen.dart';
import 'home_shelves.dart';
import 'keyboard_shortcuts_modal.dart';
import 'library_view.dart';
import 'mini_music_player.dart';
import 'music_hub.dart';
import 'music_playback_service.dart';

import 'profile_screen.dart';
import 'server_config.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'video_pip_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ThemeController.instance.load();
  runApp(const MediaboxApp());
}

class _MediaboxScrollBehavior extends MaterialScrollBehavior {
  const _MediaboxScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
  };
}

class MediaboxApp extends StatelessWidget {
  const MediaboxApp({super.key});

  @override
  Widget build(BuildContext context) {
    final ctl = ThemeController.instance;
    return ListenableBuilder(
      listenable: ctl,
      builder: (_, _) => MaterialApp(
        title: 'Mediabox',
        debugShowCheckedModeBanner: false,
        theme: ctl.buildTheme(),
        scrollBehavior: const _MediaboxScrollBehavior(),
        home: const SelectionArea(child: AppShell()),
      ),
    );
  }
}

class _NavItem {
  final String label;
  final String preset; // 'settings' and 'music' are special-cased in the shell
  final IconData icon;
  const _NavItem(this.label, this.preset, this.icon);
}

const _navItems = [
  _NavItem('Home', 'home', LucideIcons.house),
  _NavItem('Movies', 'movie', LucideIcons.film),
  _NavItem('Series', 'series', LucideIcons.tvMinimalPlay),
  _NavItem('Anime', 'anime', LucideIcons.sparkles),
  _NavItem('Franchises', 'franchises', Icons.collections_bookmark_outlined),
  _NavItem('Music', 'music', LucideIcons.music),
  _NavItem('Watchlist', 'watchlist', LucideIcons.bookmark),
  _NavItem('History', 'watched', LucideIcons.history),
  _NavItem('Settings', 'settings', LucideIcons.settings),
];

/// App shell: three navigation modes from the Figma frames —
/// 210px expanded pill rail, 68px collapsed icon rail, or a top-bar navbar.
/// The header carries the search pill, an inline "• Synced" indicator and
/// Surprise Me (animated dice). Rescan + server address live in Settings.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

// v7: Navigation entry for proper back-stack management
class _NavigationEntry {
  final String type;
  final int? tabIndex;
  final Map<String, dynamic>? item;
  final String? profileType;
  final String? profileName;

  const _NavigationEntry({
    required this.type,
    this.tabIndex,
    this.item,
    this.profileType,
    this.profileName,
  });
}

class _AppShellState extends State<AppShell> {
  String baseUrl = ServerConfig.defaultUrl;

  int selectedNav = 0;
  late final MusicPlaybackService musicPlayback;

  int syncRemaining = 0;
  bool syncRunning = false;

  // v7: Proper navigation history stack
  final List<_NavigationEntry> _navigationStack = [];
  bool _showShortcutsModal = false;

  // v7: Inline search state
  bool _searchFocused = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  List<Map<String, dynamic>> _searchResults = [];
  bool _searchLoading = false;
  Timer? _searchDebounce;

  // Navigation entry types
  static const String _navTab = 'tab';
  static const String _navDetails = 'details';
  static const String _navProfile = 'profile';
  static const String _navSettings = 'settings';
  static const String _navMusic = 'music';

  Timer? _syncPoll;
  Timer? _reminderTimer;
  final Set<int> notifiedReminderIds = {};
  int seedVersion = 0;
  Map<String, dynamic>? seedFilter;

  @override
  void initState() {
    super.initState();
    musicPlayback = MusicPlaybackService(baseUrl: baseUrl);
    ThemeController.instance.baseUrl = baseUrl;
    _restoreServerUrl();
    _pollSyncStatus();
    _syncPoll = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _pollSyncStatus(),
    );
    _reminderTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _checkReminders(),
    );
    Future.delayed(const Duration(seconds: 3), _checkReminders);

    // v7: Initialize search
    _searchFocusNode.addListener(_onSearchFocusChanged);
  }

  Future<void> _restoreServerUrl() async {
    final savedUrl = await ServerConfig.load();
    if (!mounted || savedUrl == baseUrl) return;
    setState(() => baseUrl = savedUrl);
    musicPlayback.baseUrl = savedUrl;
    ThemeController.instance.baseUrl = savedUrl;
  }

  Future<void> _setServerUrl(String url) async {
    setState(() => baseUrl = url);
    musicPlayback.baseUrl = url;
    ThemeController.instance.baseUrl = url;
    await ServerConfig.save(url);
    _pollSyncStatus();
  }

  @override
  void dispose() {
    musicPlayback.dispose();
    _syncPoll?.cancel();
    _reminderTimer?.cancel();
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onSearchFocusChanged() {
    setState(() => _searchFocused = _searchFocusNode.hasFocus);
    if (_searchFocusNode.hasFocus && _searchController.text.isEmpty) {
      // Start fresh search when focused
      setState(() => _searchResults = []);
    }
  }

  Future<void> _pollSyncStatus() async {
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/sync-status'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200 && mounted) {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          syncRunning = body['running'] == true;
          syncRemaining = (body['remaining'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  Future<void> _triggerSync() async {
    try {
      await http
          .post(Uri.parse('$baseUrl/sync-metadata'))
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
    _pollSyncStatus();
  }

  bool get _showSurpriseButton => const {0, 1, 2, 3, 5}.contains(selectedNav);

  String get _surpriseButtonLabel =>
      selectedNav == 5 ? 'Surprise Me (Shuffle)' : 'Surprise Me';

  /// Picks a title from the active library category, or shuffles music.
  Future<void> _surpriseMe() async {
    try {
      if (selectedNav == 5) {
        final response = await http
            .get(Uri.parse('$baseUrl/music/hub'))
            .timeout(const Duration(seconds: 10));
        if (response.statusCode != 200) {
          throw Exception('Server returned ${response.statusCode}');
        }
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final tracks = (data['tracks'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>()
            .toList();
        if (tracks.isEmpty) {
          throw StateError('No music tracks are indexed.');
        }
        tracks.shuffle(math.Random());
        await musicPlayback.playQueue(tracks);
        return;
      }

      final mediaType = switch (selectedNav) {
        1 => 'movie',
        2 => 'series',
        3 => 'anime',
        _ => null,
      };
      final uri = Uri.parse('$baseUrl/shuffle').replace(
        queryParameters: mediaType == null ? null : {'media_type': mediaType},
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200 || !mounted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Nothing available to shuffle right now.'),
            ),
          );
        }
        return;
      }
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      _openDetails(body['item'] as Map<String, dynamic>);
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No tracks or titles are available to shuffle.'),
          ),
        );
      }
    }
  }

  Future<void> _checkReminders() async {
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/library?has_reminder=1&sort=title'))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200 || !mounted) return;
      final items = jsonDecode(res.body) as List<dynamic>;
      for (final it in items) {
        final id = (it['id'] as num?)?.toInt();
        final at = DateTime.tryParse((it['reminder_at'] ?? '').toString());
        if (id == null || at == null) continue;
        if (at.isBefore(DateTime.now()) && !notifiedReminderIds.contains(id)) {
          notifiedReminderIds.add(id);
          _showReminderBanner(it);
          break; // one dialog at a time
        }
      }
    } catch (_) {}
  }

  void _showReminderBanner(Map<String, dynamic> item) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: Row(
          children: [
            Icon(Icons.notifications_active, color: kGoldColor),
            SizedBox(width: 10),
            Text('Time to Watch'),
          ],
        ),
        content: Text(
          '${item['title'] ?? 'This title'} is ready. Reminder reached — start it now?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Dismiss'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _openDetails(item);
            },
            child: const Text('Watch Now'),
          ),
        ],
      ),
    );
  }

  void _onGlobalKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _handleBack();
      return;
    }
    if (HardwareKeyboard.instance.isAltPressed) return;

    final label = event.logicalKey.keyLabel;
    if (label == '/') {
      _openSearchOverlay();
      return;
    }
    // Number keys switch tabs while respecting the navigation stack.
    if (!HardwareKeyboard.instance.isControlPressed &&
        label.length == 1 &&
        label.codeUnitAt(0) >= 0x31 &&
        label.codeUnitAt(0) <= 0x39) {
      final tabIndex = label.codeUnitAt(0) - 0x31;
      _navigateToTab(tabIndex);
    }
  }

  // v7: Proper navigation back-stack methods
  void _navigateToTab(int index) {
    // Add current state to stack if we're moving away
    if (selectedNav != index) {
      _addToStack(_NavigationEntry(type: _navTab, tabIndex: selectedNav));
    }
    setState(() => selectedNav = index);
  }

  void _addToStack(_NavigationEntry entry) {
    // Remove any forward entries if we're going back
    if (_navigationStack.isNotEmpty &&
        _navigationStack.last.type == _navTab &&
        entry.type == _navTab) {
      _navigationStack.removeLast();
    }
    _navigationStack.add(entry);
  }

  void _handleBack() {
    if (_navigationStack.isEmpty) return;

    final lastEntry = _navigationStack.removeLast();
    setState(() {
      switch (lastEntry.type) {
        case _navTab:
          selectedNav = lastEntry.tabIndex ?? 0;
          break;
        case _navDetails:
        case _navProfile:
        case _navSettings:
        case _navMusic:
          // Go back to previous tab
          if (_navigationStack.isNotEmpty) {
            final prevEntry = _navigationStack.last;
            if (prevEntry.type == _navTab) {
              selectedNav = prevEntry.tabIndex ?? 0;
            }
          } else {
            selectedNav = 0; // Default to Home
          }
          break;
      }
    });
  }

  void _clearStack() {
    _navigationStack.clear();
  }

  void _openSearchOverlay() {
    // v7: Focus the search bar directly instead of opening a separate overlay
    _searchFocusNode.requestFocus();
    setState(() => _searchFocused = true);
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      setState(() => _searchResults = []);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 250), _runSearch);
  }

  Future<void> _runSearch() async {
    final query = _searchController.text.trim();
    if (query.isEmpty) return;
    setState(() => _searchLoading = true);
    try {
      final res = await http
          .get(
            Uri.parse(
              '$baseUrl/library?q=${Uri.encodeComponent(query)}&sort=title',
            ),
          )
          .timeout(const Duration(seconds: 6));
      if (!mounted) return;
      if (res.statusCode == 200) {
        final items = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _searchResults = items.cast<Map<String, dynamic>>();
          _searchLoading = false;
        });
      } else {
        setState(() => _searchLoading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _searchLoading = false);
    }
  }

  void _closeSearch() {
    _searchController.clear();
    _searchResults = [];
    _searchFocusNode.unfocus();
    setState(() => _searchFocused = false);
  }

  void _openDetails(Map<String, dynamic> item) {
    // v7: Add to navigation stack
    _addToStack(_NavigationEntry(type: _navTab, tabIndex: selectedNav));
    _addToStack(_NavigationEntry(type: _navDetails, item: item));

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MediaDetailScreen(
          item: item,
          baseUrl: baseUrl,
          onFilterSelected: ({genre, person, studio, collection}) {
            Navigator.pop(context);
            if (person != null || studio != null || collection != null) {
              _openProfile(
                type: person != null
                    ? 'person'
                    : (studio != null ? 'studio' : 'collection'),
                name: person ?? studio ?? collection ?? '',
              );
            } else if (genre != null) {
              _applyChipFilter(genre: genre);
            }
          },
          onBack: () {
            _handleBack();
            Navigator.pop(context);
          },
        ),
      ),
    );
  }

  /// Actor / Director / Studio / Franchise (Saga) profile view.
  void _openProfile({
    required String type,
    required String name,
    Map<String, dynamic>? artistItem,
  }) {
    // v7: Add to navigation stack
    _addToStack(_NavigationEntry(type: _navDetails, item: artistItem));
    _addToStack(
      _NavigationEntry(type: _navProfile, profileType: type, profileName: name),
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileScreen(
          baseUrl: baseUrl,
          type: type,
          name: name,
          artistItem: artistItem,
          onBack: () {
            _handleBack();
            Navigator.pop(context);
          },
        ),
      ),
    );
  }

  void _applyChipFilter({
    String? genre,
    String? person,
    String? studio,
    String? collection,
  }) {
    if (person != null || studio != null || collection != null) {
      _openProfile(
        type: person != null
            ? 'person'
            : (studio != null ? 'studio' : 'collection'),
        name: person ?? studio ?? collection ?? '',
      );
      return;
    }
    setState(() {
      if (selectedNav == 0) selectedNav = 1; // jump from Home to a library tab
      if (selectedNav == 7) selectedNav = 1;
      seedFilter = {
        ?genre: genre,
        ?person: person,
        ?studio: studio,
        ?collection: collection,
      };
      seedVersion++;
    });
  }

  void _openPreview(Map<String, dynamic> item) {
    showDialog(
      context: context,
      builder: (ctx) => QuickPreviewDialog(
        item: item,
        baseUrl: baseUrl,
        onToggleWatchlist: () => _postFlag(item['id'], 'in_watchlist', item),
        onToggleWatched: () => _postFlag(item['id'], 'is_watched', item),
        onOpenDetails: () {
          Navigator.pop(ctx);
          _openDetails(item);
        },
      ),
    );
  }

  Future<void> _postFlag(
    int? id,
    String field,
    Map<String, dynamic> item,
  ) async {
    if (id == null) return;
    final nextVal = ((item[field] ?? 0) == 1) ? 0 : 1;
    setState(() => item[field] = nextVal);
    try {
      await http.post(
        Uri.parse('$baseUrl/media/$id/flags'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({field: nextVal}),
      );
    } catch (_) {}
  }

  void _resumeFromContinue(Map<String, dynamic> entry) async {
    final mediaId = (entry['media_id'] as num?)?.toInt();
    final fileId = (entry['id'] as num?)?.toInt();
    if (mediaId == null || fileId == null) return;
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/media/$mediaId/files'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200 || !mounted) return;
      final files = jsonDecode(res.body) as List<dynamic>;
      final file = files.firstWhere(
        (f) => f['id'] == fileId,
        orElse: () => files.isNotEmpty ? files.first : null,
      );
      if (file == null) return;
      openPlayerWithPlaylist(
        context,
        baseUrl: baseUrl,
        item: entry,
        files: files,
        file: file,
      );
    } catch (_) {}
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final ctl = ThemeController.instance;
    return ListenableBuilder(
      listenable: ctl,
      builder: (_, _) => Stack(
        children: [
          FocusScope(
            autofocus: true,
            onKeyEvent: (node, event) {
              _onGlobalKey(node, event);
              return KeyEventResult.ignored;
            },
            child: Scaffold(
              body: ctl.navMode == MbNavMode.topBar
                  ? Column(
                      children: [
                        _buildTopBar(),
                        Expanded(child: _buildBody()),
                        MiniMusicPlayer(
                          playback: musicPlayback,
                          baseUrl: baseUrl,
                        ),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildRail(
                          collapsed: ctl.navMode == MbNavMode.collapsed,
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              _buildHeader(),
                              Expanded(child: _buildBody()),
                              MiniMusicPlayer(
                                playback: musicPlayback,
                                baseUrl: baseUrl,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          // v7: Keyboard shortcuts modal
          if (_showShortcutsModal)
            KeyboardShortcutsModal(
              onDismissed: () => setState(() => _showShortcutsModal = false),
              showOnFirstLaunch: false,
            ),
          AnimatedBuilder(
            animation: VideoPipService.instance,
            builder: (_, _) => VideoPipService.instance.active
                ? VideoPipService.instance.buildOverlay()!
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (selectedNav == 8) {
      return SettingsScreen(
        baseUrl: baseUrl,
        onServerUrlChanged: _setServerUrl,
      );
    }
    if (selectedNav == 5) {
      return MusicHubScreen(baseUrl: baseUrl, playback: musicPlayback);
    }
    if (selectedNav == 4) {
      return FranchisesScreen(baseUrl: baseUrl, onOpenDetails: _openDetails);
    }
    return selectedNav == 0
        ? HomeTab(
            baseUrl: baseUrl,
            onOpenDetails: _openDetails,
            onResume: _resumeFromContinue,
            onFilterSelected: _applyChipFilter,
            onToggleWatchlist: (it) => _postFlag(it['id'], 'in_watchlist', it),
            onToggleWatched: (it) => _postFlag(it['id'], 'is_watched', it),
          )
        : LibraryTab(
            baseUrl: baseUrl,
            preset: _navItems[selectedNav].preset,
            searchQuery: '',
            seed: seedFilter,
            seedVersion: seedVersion,
            onOpenDetails: _openDetails,
            onOpenPreview: _openPreview,
            onFilterSelected: _applyChipFilter,
          );
  }

  // ------------------------------------------------------------ app icon

  Widget _appIcon({required double size, required double radius}) {
    // v7: Transparent app logo with full alpha transparency
    // No solid white container/background - just the icon with transparency
    return Image.asset(
      'assets/images/logo_transparent.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: Colors.transparent,
        ),
        child: Icon(LucideIcons.film, size: size * 0.6, color: mbP.textPrimary),
      ),
    );
  }

  Widget _logo({required bool expanded}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _appIcon(size: expanded ? 34 : 40, radius: 10),
        if (expanded) ...[
          const SizedBox(width: 10),
          Text(
            'Mediabox',
            style: TextStyle(
              color: mbP.textPrimary,
              fontWeight: FontWeight.w900,
              fontSize: 16,
            ),
          ),
        ],
      ],
    );
  }

  // --------------------------------------------------------- sidebar rail

  Widget _buildRail({required bool collapsed}) {
    final ctl = ThemeController.instance;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: collapsed ? 68 : 210,
      color: mbP.rail,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(collapsed ? 8 : 16, 16, 8, 12),
            child: collapsed
                ? Center(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => ctl.setMode(nav: MbNavMode.expanded),
                      child: _appIcon(size: 40, radius: 10),
                    ),
                  )
                : Row(
                    children: [
                      _logo(expanded: true),
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => ctl.setMode(nav: MbNavMode.collapsed),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            LucideIcons.panelLeftClose,
                            size: 18,
                            color: mbP.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < _navItems.length; i++)
            _navTile(i, collapsed: collapsed),
          const Spacer(),
          if (!collapsed)
            Padding(
              padding: const EdgeInsets.all(14),
              child: InkWell(
                onTap: () => setState(() => _showShortcutsModal = true),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Text(
                    'Press ? for Keyboard Shortcuts',
                    style: TextStyle(fontSize: 11, color: mbP.cyan),
                  ),
                ),
              ),
            ),
          if (collapsed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => ctl.setMode(nav: MbNavMode.expanded),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    LucideIcons.panelLeftOpen,
                    size: 18,
                    color: mbP.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _navTile(int i, {required bool collapsed}) {
    final active = selectedNav == i;
    final pillColor = active ? mbP.primary : Colors.transparent;
    final fg = active ? Colors.white : mbP.textSecondary;

    final content = collapsed
        ? Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: pillColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(_navItems[i].icon, color: fg, size: 20),
          )
        : Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: pillColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(_navItems[i].icon, color: fg, size: 19),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    _navItems[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
                // v7: Removed numeric badges - now handled by keyboard shortcuts modal
              ],
            ),
          );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: collapsed ? 14 : 10,
        vertical: 3,
      ),
      child: Tooltip(
        message: collapsed ? _navItems[i].label : '',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => selectedNav = i),
          child: collapsed ? Center(child: content) : content,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- header

  /// Shared header row: search pill, inline sync indicator, Surprise Me.
  Widget _headerActions({bool compact = false}) {
    return Stack(
      fit: compact ? StackFit.loose : StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        Row(
          children: [
            // v7: Inline search with direct focus
            SizedBox(
              width: _searchFocused ? 300 : 180,
              child: Container(
                height: 38,
                decoration: BoxDecoration(
                  color: _searchFocused ? mbP.card : Colors.transparent,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: _searchFocused
                    ? TextField(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        textAlignVertical: TextAlignVertical.center,
                        style: TextStyle(fontSize: 14, color: mbP.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Search your library',
                          hintStyle: TextStyle(
                            fontSize: 13,
                            color: mbP.textSecondary.withValues(alpha: 0.5),
                          ),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 0,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22),
                            borderSide: BorderSide(color: mbP.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22),
                            borderSide: BorderSide(color: mbP.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22),
                            borderSide: BorderSide(color: mbP.primary),
                          ),
                          prefixIcon: Icon(
                            LucideIcons.search,
                            size: 16,
                            color: mbP.textSecondary,
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 32,
                          ),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_searchLoading)
                                SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: mbP.primary,
                                  ),
                                )
                              else if (_searchController.text.isNotEmpty)
                                IconButton(
                                  icon: Icon(LucideIcons.x, size: 16),
                                  color: mbP.textSecondary,
                                  padding: EdgeInsets.zero,
                                  onPressed: _closeSearch,
                                ),
                            ],
                          ),
                          suffixIconConstraints: const BoxConstraints(
                            minWidth: 32,
                          ),
                        ),
                        onChanged: (value) => _onSearchChanged(),
                        onSubmitted: (value) {
                          if (_searchResults.isNotEmpty) {
                            _openDetails(_searchResults.first);
                            _closeSearch();
                          }
                        },
                      )
                    : InkWell(
                        borderRadius: BorderRadius.circular(22),
                        onTap: _openSearchOverlay,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Icon(
                                LucideIcons.search,
                                size: 16,
                                color: mbP.textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Search',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: mbP.textSecondary,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: mbP.surface,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: mbP.border),
                                ),
                                child: Text(
                                  '/',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: mbP.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 14),
            // Inline sync indicator — plain text with a status dot, no pill.
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: _triggerSync,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: syncRunning || syncRemaining > 0
                            ? kGoldColor
                            : const Color(0xFF34D399),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      syncRunning || syncRemaining > 0
                          ? 'Syncing • $syncRemaining left'
                          : '• Synced',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: mbP.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (!compact && _showSurpriseButton) ...[
              const Spacer(),
              _SurpriseButton(label: _surpriseButtonLabel),
              const SizedBox(width: 14),
            ],
          ],
        ),
        // v7: Search results dropdown
        if (_searchFocused && _searchController.text.isNotEmpty)
          Positioned(
            top: 46,
            left: 0,
            right: 0,
            child: Material(
              color: Colors.transparent,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: mbP.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: mbP.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: _searchResults.isEmpty && !_searchLoading
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'No matches found',
                          style: TextStyle(
                            fontSize: 13,
                            color: mbP.textSecondary,
                          ),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: _searchResults.length.clamp(0, 12),
                        itemBuilder: (ctx, i) {
                          final it = _searchResults[i];
                          final id = (it['id'] as num?)?.toInt();
                          return InkWell(
                            onTap: () {
                              _openDetails(it);
                              _closeSearch();
                            },
                            hoverColor: mbP.card,
                            highlightColor: mbP.card,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: SizedBox(
                                      width: 36,
                                      height: 50,
                                      child: id == null
                                          ? Container(
                                              color: mbP.card,
                                              child: Icon(
                                                LucideIcons.image,
                                                color: mbP.textSecondary,
                                              ),
                                            )
                                          : Image.network(
                                              '$baseUrl/poster/$id?v=${it['poster_version'] ?? 0}',
                                              fit: BoxFit.cover,
                                              cacheWidth: 150,
                                              cacheHeight: 150,
                                              errorBuilder: (_, _, _) =>
                                                  Container(
                                                    color: mbP.card,
                                                    child: Icon(
                                                      LucideIcons.image,
                                                      color: mbP.textSecondary,
                                                    ),
                                                  ),
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          (it['title'] ?? '').toString(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: mbP.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          [
                                            _typeLabel(
                                              (it['media_type'] ?? '')
                                                  .toString(),
                                            ),
                                            if (it['year'] != null)
                                              '${it['year']}',
                                          ].join(' • '),
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: mbP.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    LucideIcons.chevronRight,
                                    size: 14,
                                    color: mbP.textSecondary.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
        // v7: Search results dropdown
        if (_searchFocused && _searchController.text.isNotEmpty)
          Positioned(
            top: 46,
            left: 0,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width - 36,
                maxHeight: 400,
              ),
              decoration: BoxDecoration(
                color: mbP.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: mbP.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: _searchResults.isEmpty && !_searchLoading
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No matches found',
                        style: TextStyle(
                          fontSize: 13,
                          color: mbP.textSecondary,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: _searchResults.length.clamp(0, 12),
                      itemBuilder: (ctx, i) {
                        final it = _searchResults[i];
                        final id = (it['id'] as num?)?.toInt();
                        return InkWell(
                          onTap: () {
                            _openDetails(it);
                            _closeSearch();
                          },
                          hoverColor: mbP.card,
                          highlightColor: mbP.card,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: SizedBox(
                                    width: 36,
                                    height: 50,
                                    child: id == null
                                        ? Container(
                                            color: mbP.card,
                                            child: Icon(
                                              LucideIcons.image,
                                              color: mbP.textSecondary,
                                            ),
                                          )
                                        : Image.network(
                                            '$baseUrl/poster/$id?v=${it['poster_version'] ?? 0}',
                                            fit: BoxFit.cover,
                                            cacheWidth: 108,
                                            cacheHeight: 150,
                                            errorBuilder: (_, _, _) =>
                                                Container(
                                                  color: mbP.card,
                                                  child: Icon(
                                                    LucideIcons.image,
                                                    color: mbP.textSecondary,
                                                  ),
                                                ),
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (it['title'] ?? '').toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: mbP.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        [
                                          _typeLabel(
                                            (it['media_type'] ?? '').toString(),
                                          ),
                                          if (it['year'] != null)
                                            '${it['year']}',
                                        ].join(' • '),
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: mbP.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  LucideIcons.chevronRight,
                                  size: 14,
                                  color: mbP.textSecondary.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
      ],
    );
  }

  Widget _buildHeader() {
    // v7: Check if we should show back button (not on Home tab or if stack has entries)
    final showBack = selectedNav != 0 || _navigationStack.isNotEmpty;

    return Container(
      height: 62,
      color: mbP.canvas,
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
      child: Row(
        children: [
          // v7: Back button for proper navigation
          if (showBack) ...[
            Row(
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _handleBack,
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: mbP.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: mbP.border),
                    ),
                    child: Icon(
                      LucideIcons.chevronLeft,
                      size: 18,
                      color: mbP.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Home button
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    _clearStack();
                    setState(() => selectedNav = 0);
                  },
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: mbP.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: mbP.border),
                    ),
                    child: Icon(
                      LucideIcons.house,
                      size: 18,
                      color: mbP.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ],
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _headerActions(),
            ),
          ),
        ],
      ),
    );
  }

  /// Top-bar navigation mode: logo + nav tiles + actions, protected from
  /// overflowing via a horizontal scroll strip for the tiles.
  Widget _buildTopBar() {
    return Container(
      height: 62,
      color: mbP.rail,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Row(
        children: [
          _logo(expanded: true),
          const SizedBox(width: 22),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _navItems.length; i++) _topNavTile(i),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          _headerActions(compact: true),
          if (_showSurpriseButton) ...[
            const SizedBox(width: 10),
            _SurpriseButton(label: _surpriseButtonLabel),
          ],
        ],
      ),
    );
  }

  Widget _topNavTile(int i) {
    final active = selectedNav == i;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => selectedNav = i),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: active ? mbP.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                _navItems[i].icon,
                size: 15,
                color: active ? Colors.white : mbP.textSecondary,
              ),
              const SizedBox(width: 7),
              Text(
                _navItems[i].label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? Colors.white : mbP.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------- Surprise Me button

/// Animated dice: spins on tap, then rolls a random title.
class _SurpriseButton extends StatefulWidget {
  final String label;

  const _SurpriseButton({required this.label});

  @override
  State<_SurpriseButton> createState() => _SurpriseButtonState();
}

class _SurpriseButtonState extends State<_SurpriseButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _roll() {
    _ctrl.forward(from: 0);
    Future.delayed(const Duration(milliseconds: 380), () {
      if (mounted) {
        context.findAncestorStateOfType<_AppShellState>()?._surpriseMe();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: _roll,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: mbP.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: mbP.border),
        ),
        child: Row(
          children: [
            AnimatedBuilder(
              animation: _ctrl,
              builder: (_, _) => Transform.rotate(
                angle: _ctrl.value * 2 * math.pi,
                child: Transform.scale(
                  scale: 1 + 0.18 * math.sin(math.pi * _ctrl.value),
                  child: Icon(LucideIcons.dices, size: 16, color: kGoldColor),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              widget.label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: mbP.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------ Active Search Overlay

String _typeLabel(String type) => switch (type) {
  'movie' => 'Movie',
  'series' => 'Series',
  'anime' => 'Anime',
  'music' => 'Music',
  _ => type,
};

/// Cyan-highlighted text for every case-insensitive occurrence of [query].
List<TextSpan> _highlightSpans(String text, String query) {
  if (query.isEmpty) return [TextSpan(text: text)];
  final lower = text.toLowerCase();
  final q = query.toLowerCase();
  final spans = <TextSpan>[];
  var start = 0;
  var idx = lower.indexOf(q);
  while (idx >= 0) {
    if (idx > start) spans.add(TextSpan(text: text.substring(start, idx)));
    spans.add(
      TextSpan(
        text: text.substring(idx, idx + q.length),
        style: TextStyle(color: mbP.cyan, fontWeight: FontWeight.w700),
      ),
    );
    start = idx + q.length;
    idx = lower.indexOf(q, start);
  }
  if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
  return spans;
}

/// Full active-search overlay: type-to-search across the whole library,
/// live results with cyan-highlighted matches, Enter opens the first hit.
class ActiveSearchOverlay extends StatefulWidget {
  final String baseUrl;
  final ValueChanged<Map<String, dynamic>> onOpen;

  const ActiveSearchOverlay({
    super.key,
    required this.baseUrl,
    required this.onOpen,
  });

  @override
  State<ActiveSearchOverlay> createState() => _ActiveSearchOverlayState();
}

class _ActiveSearchOverlayState extends State<ActiveSearchOverlay> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  List<Map<String, dynamic>> _results = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged() {
    _debounce?.cancel();
    final q = _ctrl.text.trim();
    if (q.isEmpty) {
      setState(() => _results = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), _runSearch);
  }

  Future<void> _runSearch() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    setState(() => _loading = true);
    try {
      final res = await http
          .get(
            Uri.parse(
              '${widget.baseUrl}/library?q=${Uri.encodeComponent(q)}&sort=title',
            ),
          )
          .timeout(const Duration(seconds: 6));
      if (!mounted) return;
      if (res.statusCode == 200) {
        final items = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _results = items.cast<Map<String, dynamic>>();
          _loading = false;
        });
      } else {
        setState(() => _loading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open(Map<String, dynamic> item) {
    widget.onOpen(item);
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardListener(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.of(context).pop();
        }
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 80, vertical: 90),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 640),
          decoration: BoxDecoration(
            color: mbP.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: mbP.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Search input row
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                child: Row(
                  children: [
                    Icon(LucideIcons.search, size: 18, color: mbP.cyan),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        autofocus: true,
                        style: TextStyle(fontSize: 16, color: mbP.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Search movies, series, anime, music...',
                          hintStyle: TextStyle(
                            fontSize: 15,
                            color: mbP.textSecondary.withValues(alpha: 0.55),
                          ),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onSubmitted: (_) {
                          if (_results.isNotEmpty) _open(_results.first);
                        },
                      ),
                    ),
                    if (_loading)
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: mbP.primary,
                        ),
                      )
                    else if (_ctrl.text.isNotEmpty)
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          _ctrl.clear();
                          _focus.requestFocus();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            LucideIcons.x,
                            size: 16,
                            color: mbP.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: mbP.border),
              // Results
              Flexible(
                child: _ctrl.text.trim().isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Type to search your entire library — press / anytime.',
                          style: TextStyle(
                            fontSize: 13,
                            color: mbP.textSecondary,
                          ),
                        ),
                      )
                    : _results.isEmpty && !_loading
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No matches in your library.',
                          style: TextStyle(
                            fontSize: 13,
                            color: mbP.textSecondary,
                          ),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: _results.length.clamp(0, 12),
                        itemBuilder: (ctx, i) {
                          final it = _results[i];
                          final id = (it['id'] as num?)?.toInt();
                          return InkWell(
                            onTap: () => _open(it),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 7,
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: SizedBox(
                                      width: 42,
                                      height: 58,
                                      child: id == null
                                          ? ArtFallback(isMusic: false)
                                          : Image.network(
                                              '${widget.baseUrl}/poster/$id?v=${it['poster_version'] ?? 0}',
                                              fit: BoxFit.cover,
                                              cacheWidth: 126,
                                              cacheHeight: 174,
                                              errorBuilder: (_, _, _) =>
                                                  ArtFallback(isMusic: false),
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        RichText(
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          text: TextSpan(
                                            style: TextStyle(
                                              fontSize: 14.5,
                                              color: mbP.textPrimary,
                                            ),
                                            children: _highlightSpans(
                                              (it['title'] ?? '').toString(),
                                              _ctrl.text.trim(),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          [
                                            _typeLabel(
                                              (it['media_type'] ?? '')
                                                  .toString(),
                                            ),
                                            if (it['year'] != null)
                                              '${it['year']}',
                                          ].join('  •  '),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: mbP.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    LucideIcons.chevronRight,
                                    size: 16,
                                    color: mbP.textSecondary.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
