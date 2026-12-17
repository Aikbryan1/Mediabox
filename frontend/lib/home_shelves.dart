import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cards.dart';
import 'detail_screen.dart' show openPlayerWithPlaylist;
import 'theme.dart';

/// Formats a minute count as "2h 04m" (or "45m" under an hour).
String _formatRuntime(int min) => min >= 60
    ? '${min ~/ 60}h ${(min % 60).toString().padLeft(2, '0')}m'
    : '${min}m';

/// Home tab: PhonoFilm-style curated shelves + clickable Spotlight hero.
class HomeTab extends StatefulWidget {
  final String baseUrl;
  final void Function(Map<String, dynamic> item) onOpenDetails;
  final void Function(Map<String, dynamic> entry) onResume;
  final void Function({
    String? genre,
    String? person,
    String? studio,
    String? collection,
  })
  onFilterSelected;
  final void Function(Map<String, dynamic> item)? onToggleWatchlist;
  final void Function(Map<String, dynamic> item)? onToggleWatched;

  const HomeTab({
    super.key,
    required this.baseUrl,
    required this.onOpenDetails,
    required this.onResume,
    required this.onFilterSelected,
    this.onToggleWatchlist,
    this.onToggleWatched,
  });

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  bool loading = true;
  String? errorMsg;
  List<dynamic> all = [];
  List<dynamic> newDrops = [];
  List<dynamic> continueWatching = [];
  List<dynamic> reminders = [];
  List<dynamic> shortSeries = [];
  List<dynamic> quickWatches = [];
  List<dynamic> history = [];
  List<dynamic> curatedFranchises = [];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  List<dynamic> _spotlightItems = [];
  List<dynamic> get _heroPool => _spotlightItems.isNotEmpty
      ? _spotlightItems
      : all
            .where(
              (i) =>
                  i['media_type'] != 'music' &&
                  (i['has_backdrop'] == true || i['has_poster'] == true),
            )
            .take(10)
            .toList();

  Future<List<dynamic>> _fetch(String path) async {
    final res = await http
        .get(Uri.parse('${widget.baseUrl}$path'))
        .timeout(const Duration(seconds: 8));
    if (res.statusCode == 200) return jsonDecode(res.body) as List<dynamic>;
    return [];
  }

  Future<void> _loadAll() async {
    setState(() {
      loading = true;
      errorMsg = null;
    });
    try {
      // v7: Use dedicated /spotlight endpoint for 7-10 items
      final spotlightRes = await http
          .get(Uri.parse('${widget.baseUrl}/spotlight'))
          .timeout(const Duration(seconds: 8));
      final results = await Future.wait([
        _fetch('/library'),
        _fetch('/library?sort=release_date'),
        _fetch('/continue-watching'),
        _fetch('/library?has_reminder=1'),
        _fetch('/library?media_type=series&max_episodes=10'),
        _fetch('/library?media_type=movie&max_runtime=100'),
        _fetch('/library?watched=1&sort=recent'),
        _fetch('/franchises'),
      ]);
      if (!mounted) return;

      List<dynamic> spotlightItems = [];
      if (spotlightRes.statusCode == 200) {
        final data = jsonDecode(spotlightRes.body) as Map<String, dynamic>;
        spotlightItems = (data['items'] as List<dynamic>? ?? [])
            .take(10)
            .toList();
      }

      setState(() {
        all = results[0];
        newDrops = results[1].take(14).toList();
        continueWatching = results[2];
        reminders = results[3];
        _spotlightItems = spotlightItems;
        shortSeries = results[4].take(14).toList();
        quickWatches = results[5].take(14).toList();
        history = results[6].take(14).toList();
        curatedFranchises = results[7];
        loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          errorMsg = 'Cannot reach Mediabox server\n($e)';
          loading = false;
        });
      }
    }
  }

  // v4 curated rails, computed from the full library payload.
  List<dynamic> get _top10 {
    final pool = all
        .where(
          (i) =>
              i['media_type'] != 'music' &&
              ((i['rating'] as num?)?.toDouble() ?? 0) > 0,
        )
        .toList();
    pool.sort(
      (a, b) => ((b['rating'] as num?)?.toDouble() ?? 0).compareTo(
        (a['rating'] as num?)?.toDouble() ?? 0,
      ),
    );
    return pool.take(10).toList();
  }

  List<dynamic> get _acclaimed => all
      .where(
        (i) =>
            i['media_type'] != 'music' &&
            ((i['rating'] as num?)?.toDouble() ?? 0) >= 8.0,
      )
      .take(14)
      .toList();

  bool _hasGenre(Map<String, dynamic> it, List<String> wanted) {
    final genres = (it['genres'] as List<dynamic>? ?? []).map(
      (g) => g.toString().toLowerCase(),
    );
    return genres.any((g) => wanted.any((w) => g.contains(w)));
  }

  List<dynamic> get _adrenaline => all
      .where(
        (i) =>
            i['media_type'] != 'music' &&
            _hasGenre(i, ['action', 'thriller', 'adventure']),
      )
      .take(14)
      .toList();

  List<dynamic> get _dateNight => all
      .where(
        (i) =>
            i['media_type'] != 'music' && _hasGenre(i, ['romance', 'comedy']),
      )
      .take(14)
      .toList();

  /// Hero Play: fetch the title's files and jump straight into the player.
  Future<void> _playHero(
    BuildContext context,
    Map<String, dynamic> item,
  ) async {
    try {
      final filesRes = await http
          .get(Uri.parse('${widget.baseUrl}/media/${item['id']}/files'))
          .timeout(const Duration(seconds: 6));
      if (filesRes.statusCode != 200 || !context.mounted) return;
      final files = jsonDecode(filesRes.body) as List<dynamic>;
      if (files.isEmpty || !context.mounted) return;
      openPlayerWithPlaylist(
        context,
        baseUrl: widget.baseUrl,
        item: item,
        files: files,
        file: files.first as Map<String, dynamic>,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No playable file found for this title.'),
          ),
        );
      }
    }
  }

  Future<void> _removeReminder(Map<String, dynamic> item) async {
    try {
      final response = await http.delete(
        Uri.parse('${widget.baseUrl}/media/${item['id']}/reminder'),
      );
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }
      if (mounted) {
        setState(
          () => reminders.removeWhere((entry) => entry['id'] == item['id']),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not remove reminder: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Center(child: CircularProgressIndicator(color: kPrimaryColor));
    }
    if (errorMsg != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 48, color: Colors.redAccent),
            const SizedBox(height: 12),
            Text(errorMsg!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: _loadAll, child: const Text('Retry')),
          ],
        ),
      );
    }

    final heroPool = _heroPool;
    final franchises = curatedFranchises
        .where(
          (raw) => (raw['entries'] as List<dynamic>? ?? []).any(
            (entry) =>
                entry['owned'] == true &&
                entry['media_item'] is Map<String, dynamic>,
          ),
        )
        .take(12)
        .toList();
    final top10 = _top10;
    final acclaimed = _acclaimed;
    final adrenaline = _adrenaline;
    final dateNight = _dateNight;

    return RefreshIndicator(
      color: kPrimaryColor,
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          if (heroPool.isNotEmpty)
            SpotlightHero(
              items: heroPool,
              currentIndex: 0,
              baseUrl: widget.baseUrl,
              onIndexChanged: (_) {},
              onOpen: widget.onOpenDetails,
              onToggleWatchlist: widget.onToggleWatchlist,
              onPlay: (it) => _playHero(context, it),
            ),

          if (top10.length >= 3)
            PhonoShelf(
              title: 'Top 10 in Your Library',
              child: HorizontalScrollControls(
                child: SizedBox(
                  height: 230,
                  child: ListView.separated(
                    primary: true,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: top10.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, i) {
                      final it = top10[i];
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // Poster offset 64px so the stroked rank number overlaps it.
                          Padding(
                            padding: const EdgeInsets.only(left: 64),
                            child: PosterTile(
                              item: it,
                              baseUrl: widget.baseUrl,
                              width: 130,
                              onTap: () => widget.onOpenDetails(it),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            bottom: 0,
                            child: Text(
                              '${i + 1}',
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 96,
                                height: 1.0,
                                fontWeight: FontWeight.w900,
                                foreground: Paint()
                                  ..style = PaintingStyle.stroke
                                  ..strokeWidth = 1.5
                                  ..color = mbP.secondary,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),

          if (acclaimed.isNotEmpty)
            PhonoShelf(
              title: 'Critically Acclaimed (★ 8.0+)',
              child: PosterRow(
                items: acclaimed,
                baseUrl: widget.baseUrl,
                onTap: widget.onOpenDetails,
                showActions: false,
              ),
            ),

          if (adrenaline.isNotEmpty)
            PhonoShelf(
              title: 'Adrenaline & Thrills',
              child: PosterRow(
                items: adrenaline,
                baseUrl: widget.baseUrl,
                onTap: widget.onOpenDetails,
                showActions: false,
              ),
            ),

          if (dateNight.isNotEmpty)
            PhonoShelf(
              title: 'Date-Night Romance & Comedy',
              child: PosterRow(
                items: dateNight,
                baseUrl: widget.baseUrl,
                onTap: widget.onOpenDetails,
                showActions: false,
              ),
            ),

          if (continueWatching.isNotEmpty)
            PhonoShelf(
              title: 'Continue Watching',
              child: HorizontalScrollControls(
                child: SizedBox(
                  height: 248,
                  child: ListView.separated(
                    primary: true,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: continueWatching.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, i) {
                      final e = continueWatching[i];
                      final pos = (e['position_sec'] as num?)?.toDouble() ?? 0;
                      final dur = (e['duration_sec'] as num?)?.toDouble() ?? 1;
                      final pct = (pos / (dur > 0 ? dur : 1))
                          .clamp(0.05, 1.0)
                          .toDouble();
                      final remainingMin = dur > pos
                          ? ((dur - pos) / 60).round()
                          : 0;
                      final isEpisode = e['media_type'] == 'series';
                      final artUrl = isEpisode
                          ? '${widget.baseUrl}/still/${e['id']}'
                          : '${widget.baseUrl}/poster/${e['media_id']}?backdrop=true&v=${e['poster_version'] ?? 0}';
                      return InkWell(
                        onTap: () => widget.onResume(e),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 320,
                          decoration: BoxDecoration(
                            color: kCardColor,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // 16:9 art panel (episode still or backdrop)
                              SizedBox(
                                height: 180,
                                width: 320,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.network(
                                      artUrl,
                                      fit: BoxFit.cover,
                                      cacheWidth: 640,
                                      cacheHeight: 360,
                                      errorBuilder: (_, _, _) => Container(
                                        color: kSurfaceColor,
                                        child: Icon(
                                          Icons.movie_rounded,
                                          color: mbP.primary.withValues(
                                            alpha: 0.4,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Center(
                                      child: Container(
                                        width: 44,
                                        height: 44,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: Colors.black.withValues(
                                            alpha: 0.45,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.play_arrow_rounded,
                                          color: Colors.white,
                                          size: 30,
                                        ),
                                      ),
                                    ),
                                    if (isEpisode)
                                      Positioned(
                                        top: 6,
                                        left: 6,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(
                                              alpha: 0.75,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            'S${(e['season'] as num?)?.toInt() ?? 1}E${(e['track_or_ep'] as num?)?.toInt() ?? 1}',
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                    Positioned(
                                      left: 0,
                                      right: 0,
                                      bottom: 0,
                                      child: LinearProgressIndicator(
                                        value: pct,
                                        backgroundColor: Colors.white24,
                                        color: mbP.primary,
                                        minHeight: 4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  8,
                                  10,
                                  8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      e['media_title'] ?? '',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: mbP.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      remainingMin > 0
                                          ? isEpisode
                                                ? 'S${(e['season'] as num?)?.toInt() ?? 1}:E${(e['track_or_ep'] as num?)?.toInt() ?? 1} • ${remainingMin}m left'
                                                : remainingMin >= 60
                                                ? '${remainingMin ~/ 60}h ${remainingMin % 60}m left'
                                                : '${remainingMin}m left'
                                          : 'Finishing up',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: mbP.textSecondary,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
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

          if (reminders.isNotEmpty)
            PhonoShelf(
              title: 'Upcoming Reminders',
              child: HorizontalScrollControls(
                child: SizedBox(
                  height: 104,
                  child: ListView.separated(
                    primary: true,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: reminders.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, i) {
                      final it = reminders[i];
                      final when = DateTime.tryParse(
                        it['reminder_at']?.toString() ?? '',
                      );
                      final whenTxt = when != null
                          ? '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')} '
                                '${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}'
                          : 'Set date';
                      return Container(
                        width: 220,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: kSurfaceColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: mbP.border),
                        ),
                        child: InkWell(
                          onTap: () => widget.onOpenDetails(it),
                          borderRadius: BorderRadius.circular(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.alarm,
                                    color: mbP.primary,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      whenTxt,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: mbP.primary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove reminder',
                                    icon: const Icon(
                                      Icons.notifications_off_outlined,
                                      size: 18,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 28,
                                      height: 28,
                                    ),
                                    onPressed: () => _removeReminder(
                                      Map<String, dynamic>.from(it),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Expanded(
                                child: Text(
                                  it['title'] ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: mbP.textPrimary,
                                  ),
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

          if (newDrops.isNotEmpty)
            PhonoShelf(
              title: 'New Drops',
              child: PosterRow(
                items: newDrops,
                baseUrl: widget.baseUrl,
                onTap: widget.onOpenDetails,
                showActions: false,
              ),
            ),

          if (shortSeries.isNotEmpty)
            PhonoShelf(
              title: 'Start Friday, Finish Sunday',
              child: PosterRow(
                items: shortSeries,
                baseUrl: widget.baseUrl,
                onTap: widget.onOpenDetails,
                showActions: false,
              ),
            ),

          if (franchises.isNotEmpty)
            PhonoShelf(
              title: 'Franchises',
              child: HorizontalScrollControls(
                child: SizedBox(
                  height: 205,
                  child: ListView.separated(
                    primary: true,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: franchises.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (_, i) {
                      final franchise =
                          franchises[i] as Map<String, dynamic>;
                      final entries =
                          franchise['entries'] as List<dynamic>? ?? [];
                      final representative = entries.firstWhere(
                        (entry) =>
                            entry['owned'] == true &&
                            entry['media_item'] is Map<String, dynamic>,
                      ) as Map<String, dynamic>;
                      final item =
                          representative['media_item'] as Map<String, dynamic>;
                      final imageUrl = representative['poster_preview']
                              ?.toString()
                              .startsWith('/artwork/') ==
                          true
                          ? '${widget.baseUrl}${representative['poster_preview']}'
                          : item['has_poster'] == true
                          ? '${widget.baseUrl}/poster/${item['id']}?v=${item['poster_version'] ?? 0}'
                          : '';
                      final owned = franchise['owned_count'] ?? 0;
                      final total = franchise['total_count'] ?? 0;
                      return InkWell(
                        onTap: () => widget.onOpenDetails(item),
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 128,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: kCardColor,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (imageUrl.isNotEmpty)
                                        Image.network(
                                          imageUrl,
                                          fit: BoxFit.cover,
                                          cacheWidth: 360,
                                          cacheHeight: 540,
                                          errorBuilder: (_, _, _) =>
                                              const ArtFallback(isMusic: false),
                                        )
                                      else
                                        const ArtFallback(isMusic: false),
                                      Positioned(
                                        top: 6,
                                        left: 6,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(
                                              alpha: 0.78,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '$owned/$total owned',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: Container(
                                          padding: const EdgeInsets.fromLTRB(
                                            8,
                                            18,
                                            8,
                                            8,
                                          ),
                                          decoration: const BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: [
                                                Colors.transparent,
                                                Colors.black87,
                                              ],
                                            ),
                                          ),
                                          child: Text(
                                            franchise['title']?.toString() ??
                                                '',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 12,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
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

          if (quickWatches.isNotEmpty)
            PhonoShelf(
              title: 'Quick Watches (< 100 mins)',
              child: PosterRow(
                items: quickWatches,
                baseUrl: widget.baseUrl,
                onTap: widget.onOpenDetails,
                showActions: false,
              ),
            ),

          if (history.isNotEmpty)
            PhonoShelf(
              title: 'Recently Watched',
              child: PosterRow(
                items: history,
                baseUrl: widget.baseUrl,
                onTap: widget.onOpenDetails,
                showActions: false,
              ),
            ),
        ],
      ),
    );
  }
}

/// Frameless full-bleed Spotlight hero: the backdrop bleeds to every edge and
/// fades into the canvas; tapping anywhere opens the title.
class SpotlightHero extends StatefulWidget {
  final List<dynamic> items;
  final int currentIndex;
  final String baseUrl;
  final ValueChanged<int> onIndexChanged;
  final ValueChanged<Map<String, dynamic>> onOpen;
  final void Function(Map<String, dynamic> item)? onToggleWatchlist;
  final void Function(Map<String, dynamic> item)? onPlay;

  const SpotlightHero({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.baseUrl,
    required this.onIndexChanged,
    required this.onOpen,
    this.onToggleWatchlist,
    this.onPlay,
  });

  @override
  State<SpotlightHero> createState() => _SpotlightHeroState();
}

class _SpotlightHeroState extends State<SpotlightHero> {
  late final PageController _pageController;
  Timer? _autoAdvance;
  int _activeIndex = 0;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _activeIndex = widget.items.isEmpty
        ? 0
        : widget.currentIndex.clamp(0, widget.items.length - 1);
    _pageController = PageController(initialPage: _activeIndex);
    _resumeAutoAdvance();
  }

  @override
  void didUpdateWidget(covariant SpotlightHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.items.isEmpty) return;
    if (oldWidget.items.length != widget.items.length) {
      _activeIndex = _activeIndex.clamp(0, widget.items.length - 1);
      if (_pageController.hasClients) _pageController.jumpToPage(_activeIndex);
      _resumeAutoAdvance();
    } else if (oldWidget.currentIndex != widget.currentIndex &&
        widget.currentIndex != _activeIndex) {
      _goTo(widget.currentIndex);
    }
  }

  @override
  void dispose() {
    _autoAdvance?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _resumeAutoAdvance() {
    _autoAdvance?.cancel();
    if (_paused || widget.items.length <= 1) return;
    _autoAdvance = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && !_paused && _pageController.hasClients) {
        _goTo((_activeIndex + 1) % widget.items.length);
      }
    });
  }

  void _setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (paused) {
      _autoAdvance?.cancel();
    } else {
      _resumeAutoAdvance();
    }
  }

  void _goTo(int index) {
    if (widget.items.length <= 1 || !_pageController.hasClients) return;
    final target = index.clamp(0, widget.items.length - 1);
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeInOutCubic,
    );
  }

  void _onPageChanged(int index) {
    if (!mounted || index == _activeIndex) return;
    setState(() => _activeIndex = index);
    widget.onIndexChanged(index);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final items = widget.items;
    final currentIndex = _activeIndex;
    final baseUrl = widget.baseUrl;
    final onOpen = widget.onOpen;
    final onPlay = widget.onPlay;
    final onToggleWatchlist = widget.onToggleWatchlist;
    final item = items[currentIndex];
    final genres = (item['genres'] as List<dynamic>? ?? []).take(3).join(' • ');
    final inWatchlist = (item['in_watchlist'] ?? 0) == 1;
    final hasMultiple = items.length > 1;

    return MouseRegion(
      onEnter: (_) => _setPaused(true),
      onExit: (_) => _setPaused(false),
      child: Listener(
        onPointerDown: (_) => _setPaused(true),
        onPointerUp: (_) => _setPaused(false),
        onPointerCancel: (_) => _setPaused(false),
        child: SizedBox(
          height: 400,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: _pageController,
                itemCount: items.length,
                onPageChanged: _onPageChanged,
                itemBuilder: (context, index) {
                  final pageItem = items[index] as Map<String, dynamic>;
                  final pageUrl = pageItem['has_backdrop'] == true
                      ? '$baseUrl/poster/${pageItem['id']}?backdrop=true&v=${pageItem['poster_version'] ?? 0}'
                      : '$baseUrl/poster/${pageItem['id']}?v=${pageItem['poster_version'] ?? 0}';
                  return GestureDetector(
                    onTap: () => onOpen(pageItem),
                    child: Image.network(
                      pageUrl,
                      fit: BoxFit.cover,
                      alignment: Alignment.centerRight,
                      cacheWidth: 1440,
                      cacheHeight: 810,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  );
                },
              ),
              // Keep the remaining hero overlay above the swipeable artwork.
              // Fade the art into the canvas on the left and bottom.
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    stops: const [0.0, 0.45, 0.75],
                    colors: [
                      kBgColor,
                      kBgColor.withValues(alpha: 0.85),
                      kBgColor.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.45, 1.0],
                    colors: [kBgColor.withValues(alpha: 0.0), kBgColor],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: kGoldColor,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '#${currentIndex + 1} Spotlight',
                        style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Geometric 38px heading.
                    Text(
                      item['title'] ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 38,
                        fontWeight: FontWeight.w900,
                        height: 1.05,
                        letterSpacing: -0.5,
                        color: mbP.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Metadata: parental rating, runtime, gold star rating.
                    Row(
                      children: [
                        if ((item['parental_rating'] ?? '')
                            .toString()
                            .isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: mbP.textPrimary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              item['parental_rating'].toString(),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: mbP.textPrimary,
                              ),
                            ),
                          ),
                        if (((item['runtime_min'] ?? 0) as num) > 0) ...[
                          const SizedBox(width: 10),
                          Text(
                            _formatRuntime(
                              (item['runtime_min'] as num).toInt(),
                            ),
                            style: TextStyle(
                              color: mbP.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ],
                        if ((item['rating'] ?? 0) > 0) ...[
                          const SizedBox(width: 10),
                          Text(
                            '★ ${item['rating']}',
                            style: TextStyle(
                              color: kGoldColor,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                        if (genres.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              genres,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: mbP.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 520,
                      child: Text(
                        item['overview'] ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mbP.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        // Glowing #2563EB Play pill.
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(26),
                            boxShadow: [
                              BoxShadow(
                                color: kPrimaryColor.withValues(alpha: 0.55),
                                blurRadius: 22,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: kPrimaryColor,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 13,
                              ),
                            ),
                            onPressed: onPlay != null
                                ? () => onPlay(item)
                                : null,
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 22,
                            ),
                            label: const Text(
                              'Play',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ),
                        if (onToggleWatchlist != null) ...[
                          const SizedBox(width: 12),
                          // Glass + Watchlist pill (single + prefix, never doubled).
                          InkWell(
                            borderRadius: BorderRadius.circular(24),
                            onTap: () => onToggleWatchlist(item),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: mbP.textPrimary.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: mbP.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    inWatchlist ? Icons.check : Icons.add,
                                    size: 18,
                                    color: mbP.textPrimary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    inWatchlist ? 'In Watchlist' : 'Watchlist',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                      color: mbP.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 12),
                        // Info opens the DetailScreen.
                        InkWell(
                          borderRadius: BorderRadius.circular(24),
                          onTap: () => onOpen(item),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: mbP.textPrimary.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(color: mbP.border),
                            ),
                            child: Text(
                              'Info',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                                color: mbP.textPrimary,
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          color: mbP.textPrimary,
                          icon: const Icon(Icons.chevron_left),
                          onPressed: () => _goTo(
                            (currentIndex - 1 + items.length) % items.length,
                          ),
                        ),
                        IconButton(
                          color: mbP.textPrimary,
                          icon: const Icon(Icons.chevron_right),
                          onPressed: () =>
                              _goTo((currentIndex + 1) % items.length),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // v7: Pagination dots for carousel
              if (hasMultiple)
                Positioned(
                  bottom: 16,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(
                        items.length,
                        (index) => InkWell(
                          onTap: () => _goTo(index),
                          borderRadius: BorderRadius.circular(12),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            width: index == currentIndex ? 18 : 8,
                            height: 8,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              color: index == currentIndex
                                  ? mbP.primary
                                  : mbP.textSecondary.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
