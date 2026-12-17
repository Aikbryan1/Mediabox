import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cards.dart';
import 'home_shelves.dart' show SpotlightHero;
import 'theme.dart';

/// Library browser: preset tab (Movies/Series/Anime/Music/Watchlist/Watched/All)
/// + multi-facet filter bar (Category, Genre, Decade, Maturity, Status, Sort),
/// 3 view modes (Poster Grid / Compact Grid / Detailed List) and a dynamic
/// spotlight hero for content tabs. Watchlist/History toggles remove items
/// from the active view instantly.
class LibraryTab extends StatefulWidget {
  final String baseUrl;
  final String
  preset; // all | movie | series | anime | music | watchlist | watched
  final String searchQuery;

  /// Incoming filter chips from the detail screen (person/studio/genre/collection).
  final Map<String, dynamic>? seed;
  final int seedVersion;
  final void Function(Map<String, dynamic> item) onOpenDetails;
  final void Function(Map<String, dynamic> item) onOpenPreview;
  final void Function({
    String? genre,
    String? person,
    String? studio,
    String? collection,
  })
  onFilterSelected;

  const LibraryTab({
    super.key,
    required this.baseUrl,
    required this.preset,
    required this.searchQuery,
    this.seed,
    this.seedVersion = 0,
    required this.onOpenDetails,
    required this.onOpenPreview,
    required this.onFilterSelected,
  });

  @override
  State<LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<LibraryTab> {
  List<dynamic> items = [];
  bool isLoading = true;
  String? errorMsg;
  bool showFilters = false;
  bool heroReady = false;

  String category = 'All';
  String genre = 'All';
  String decade = 'All';
  String maturity = 'All';
  String status = 'All';
  String? selectedFranchiseId;
  List<dynamic> curatedFranchises = [];
  String sortBy = 'title';
  String viewMode = 'poster'; // poster | compact | list

  String? activePerson;
  String? activeStudio;
  String? activeCollection;

  @override
  void initState() {
    super.initState();
    fetchLibrary();
    _loadGenres();
    _loadFranchises();
  }

  @override
  void didUpdateWidget(covariant LibraryTab old) {
    super.didUpdateWidget(old);
    if (widget.seed != null && widget.seedVersion != old.seedVersion) {
      final s = widget.seed!;
      activePerson = s['person'] as String?;
      activeStudio = s['studio'] as String?;
      activeCollection = s['collection'] as String?;
      if (s['genre'] is String) {
        final g = s['genre'] as String;
        if (g == 'Anime') {
          category = 'Anime';
        } else {
          genre = g;
        }
      }
    }
    if (old.preset != widget.preset ||
        old.searchQuery != widget.searchQuery ||
        old.seedVersion != widget.seedVersion) {
      fetchLibrary();
      if (old.preset != widget.preset) {
        _loadGenres();
        _loadFranchises();
      }
    }
    if (old.baseUrl != widget.baseUrl) _loadFranchises();
  }

  Future<void> fetchLibrary() async {
    setState(() {
      isLoading = true;
      errorMsg = null;
    });

    final params = <String, String>{'sort': sortBy};
    switch (widget.preset) {
      case 'movie':
        params['media_type'] = 'movie';
      case 'series':
        params['media_type'] = 'series';
      case 'anime':
        params['category'] = 'Anime';
      case 'music':
        params['media_type'] = 'music';
      case 'watchlist':
        params['watchlist'] = '1';
      case 'watched':
        params['watched'] = '1';
    }
    if (category == 'Animation' || category == 'Live Action') {
      params['genre'] = category;
    }
    if (category == 'Anime') params['category'] = 'Anime';
    if (genre != 'All') params['genre'] = genre;
    if (decade != 'All') params['decade'] = decade;
    if (maturity != 'All') params['parental_rating'] = maturity;
    if (status == 'Unwatched') params['watched'] = '0';
    if (status == 'Watched') params['watched'] = '1';
    if (status == 'In Progress') params['in_progress'] = '1';
    if (activePerson != null) params['person'] = activePerson!;
    if (activeStudio != null) params['studio'] = activeStudio!;
    if (activeCollection != null) params['collection'] = activeCollection!;
    if (widget.searchQuery.trim().isNotEmpty) {
      params['q'] = widget.searchQuery.trim();
    }

    final uri = Uri.parse(
      '${widget.baseUrl}/library',
    ).replace(queryParameters: params);
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() {
          items = jsonDecode(res.body) as List<dynamic>;
          isLoading = false;
          heroReady = false;
        });
        // Reveal the hero after first frame so backdrop loads without a jump.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => heroReady = true);
        });
      } else {
        setState(() {
          errorMsg = 'Server error ${res.statusCode}';
          isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        errorMsg = 'Cannot reach Mediabox server\n($e)';
        isLoading = false;
      });
    }
  }

  bool get hasActiveFilters =>
      category != 'All' ||
      genre != 'All' ||
      decade != 'All' ||
      maturity != 'All' ||
      status != 'All' ||
      activePerson != null ||
      activeStudio != null ||
      activeCollection != null;

  void resetFilters() {
    setState(() {
      category = 'All';
      genre = 'All';
      decade = 'All';
      maturity = 'All';
      status = 'All';
      selectedFranchiseId = null;
      activePerson = null;
      activeStudio = null;
      activeCollection = null;
    });
    fetchLibrary();
  }

  void setChip({String? person, String? studio, String? collection}) {
    setState(() {
      activePerson = person;
      activeStudio = studio;
      activeCollection = collection;
    });
    fetchLibrary();
  }

  void applyChip({String? g, String? p, String? s, String? c}) {
    setState(() {
      if (g != null) genre = g;
      if (p != null) activePerson = p;
      if (s != null) activeStudio = s;
      if (c != null) activeCollection = c;
    });
    fetchLibrary();
  }

  Future<void> toggleFlag(Map<String, dynamic> item, String field) async {
    final current = (item[field] ?? 0) == 1;
    final nextVal = current ? 0 : 1;
    final inDynamicTab =
        (widget.preset == 'watchlist' && field == 'in_watchlist') ||
        (widget.preset == 'watched' && field == 'is_watched');
    setState(() {
      if (inDynamicTab && nextVal == 0) {
        items.removeWhere((i) => i['id'] == item['id']);
      } else {
        item[field] = nextVal;
      }
    });
    try {
      await http.post(
        Uri.parse('${widget.baseUrl}/media/${item['id']}/flags'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({field: nextVal}),
      );
    } catch (_) {}
  }

  Set<String> _allGenres = {};

  Set<String> get genreChoices => _allGenres;

  Future<void> _loadGenres() async {
    try {
      final res = await http
          .get(Uri.parse('${widget.baseUrl}/genres'))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final genres = (data['genres'] as List<dynamic>? ?? []).cast<String>();
        setState(() => _allGenres = genres.toSet());
      }
    } catch (_) {}
  }

  Future<void> _loadFranchises() async {
    try {
      final response = await http
          .get(Uri.parse('${widget.baseUrl}/franchises'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200 || !mounted) return;
      setState(() {
        curatedFranchises = jsonDecode(response.body) as List<dynamic>;
      });
    } catch (_) {}
  }

  List<dynamic> get visibleItems {
    if (selectedFranchiseId == null) return items;
    final selected = curatedFranchises.cast<Map<String, dynamic>>().firstWhere(
      (franchise) => franchise['id'].toString() == selectedFranchiseId,
      orElse: () => <String, dynamic>{},
    );
    final ids = (selected['entries'] as List<dynamic>? ?? [])
        .where(
          (entry) =>
              entry['owned'] == true &&
              entry['media_id'] is num,
        )
        .map((entry) => (entry['media_id'] as num).toInt())
        .toSet();
    return items.where((item) => ids.contains(item['id'])).toList();
  }

  bool get showFranchiseChips =>
      ['all', 'movie', 'series', 'anime'].contains(widget.preset);

  bool get showHero =>
      heroReady &&
      !hasActiveFilters &&
      widget.searchQuery.trim().isEmpty &&
      [
        'all',
        'movie',
        'series',
        'anime',
        'watchlist',
      ].contains(widget.preset) &&
      items.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return Center(child: CircularProgressIndicator(color: kPrimaryColor));
    }
    if (errorMsg != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 44, color: Colors.redAccent),
            const SizedBox(height: 10),
            Text(errorMsg!, textAlign: TextAlign.center),
            const SizedBox(height: 14),
            FilledButton(onPressed: fetchLibrary, child: const Text('Retry')),
          ],
        ),
      );
    }

    final heroPool = items
        .where(
          (i) =>
              i['media_type'] != 'music' &&
              (i['has_backdrop'] == true || i['has_poster'] == true),
        )
        .take(6)
        .toList();

    return RefreshIndicator(
      color: kPrimaryColor,
      onRefresh: fetchLibrary,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showHero && heroPool.isNotEmpty)
                  SpotlightHero(
                    items: heroPool,
                    currentIndex: 0,
                    baseUrl: widget.baseUrl,
                    onIndexChanged: (_) {},
                    onOpen: widget.onOpenDetails,
                  ),
                if (showFranchiseChips)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _FranchiseChip(
                          label: 'All',
                          active: selectedFranchiseId == null,
                          onTap: () =>
                              setState(() => selectedFranchiseId = null),
                        ),
                        for (final raw in curatedFranchises)
                          _FranchiseChip(
                            label:
                                (raw as Map<String, dynamic>)['title']
                                    ?.toString() ??
                                '',
                            active:
                                raw['id']?.toString() == selectedFranchiseId,
                            onTap: () => setState(
                              () => selectedFranchiseId = raw['id'].toString(),
                            ),
                          ),
                      ],
                    ),
                  ),
                _Toolbar(
                  count: visibleItems.length,
                  showFilters: showFilters,
                  sortBy: sortBy,
                  viewMode: viewMode,
                  activeGenre: genre,
                  genreChoices: genreChoices,
                  activePerson: activePerson,
                  activeStudio: activeStudio,
                  activeCollection: activeCollection,
                  onToggleFilters: () =>
                      setState(() => showFilters = !showFilters),
                  onSort: (v) {
                    setState(() => sortBy = v);
                    fetchLibrary();
                  },
                  onViewMode: (v) => setState(() => viewMode = v),
                  onReset: resetFilters,
                ),
                if (showFilters)
                  FilterBar(
                    category: category,
                    genre: genre,
                    decade: decade,
                    maturity: maturity,
                    status: status,
                    genreChoices: genreChoices,
                    onCategory: (v) {
                      setState(() {
                        category = v;
                        if (v != 'All') genre = 'All';
                      });
                      fetchLibrary();
                    },
                    onGenre: (v) {
                      setState(() => genre = v);
                      fetchLibrary();
                    },
                    onDecade: (v) {
                      setState(() => decade = v);
                      fetchLibrary();
                    },
                    onMaturity: (v) {
                      setState(() => maturity = v);
                      fetchLibrary();
                    },
                    onStatus: (v) {
                      setState(() => status = v);
                      fetchLibrary();
                    },
                  ),
                if (activePerson != null ||
                    activeStudio != null ||
                    activeCollection != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        if (activePerson != null)
                          InputChip(
                            avatar: Icon(
                              Icons.person,
                              size: 15,
                              color: kPrimaryColor,
                            ),
                            label: Text(activePerson!),
                            onDeleted: () => setChip(person: null),
                          ),
                        if (activeStudio != null)
                          InputChip(
                            avatar: Icon(
                              Icons.business,
                              size: 15,
                              color: kPrimaryColor,
                            ),
                            label: Text(activeStudio!),
                            onDeleted: () => setChip(studio: null),
                          ),
                        if (activeCollection != null)
                          InputChip(
                            avatar: Icon(
                              Icons.collections_bookmark,
                              size: 15,
                              color: kPrimaryColor,
                            ),
                            label: Text(activeCollection!),
                            onDeleted: () => setChip(collection: null),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (visibleItems.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'Nothing here yet.',
                  style: TextStyle(color: Colors.white38),
                ),
              ),
            )
          else ...[
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
            if (viewMode == 'list')
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
                sliver: SliverList.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _DetailRow(
                    item: visibleItems[i],
                    baseUrl: widget.baseUrl,
                    onTap: () => widget.onOpenDetails(items[i]),
                    onToggleWatchlist: () =>
                        toggleFlag(items[i], 'in_watchlist'),
                    onToggleWatched: () => toggleFlag(items[i], 'is_watched'),
                    onPreview: () => widget.onOpenPreview(items[i]),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.crossAxisExtent;
                    final cols = viewMode == 'compact'
                        ? (w > 1400 ? 8 : (w > 1100 ? 7 : (w > 850 ? 6 : 4)))
                        : (w > 1300 ? 6 : (w > 1000 ? 5 : (w > 700 ? 4 : 2)));
                    const gap = 14.0;
                    final tileW = (w - gap * (cols - 1)) / cols;
                    return SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        crossAxisSpacing: gap,
                        mainAxisSpacing: 14,
                        // Poster is 2:3 (tileW * 1.5) + two text lines (~38px).
                        mainAxisExtent: tileW * 1.5 + 44,
                      ),
                      delegate: SliverChildBuilderDelegate((context, i) {
                        final it = visibleItems[i];
                        return PosterTile(
                          item: it,
                          baseUrl: widget.baseUrl,
                          width: tileW,
                          onTap: () => widget.onOpenDetails(it),
                          onLongPress: () => widget.onOpenPreview(it),
                          onToggleWatchlist: () =>
                              toggleFlag(it, 'in_watchlist'),
                          onToggleWatched: () => toggleFlag(it, 'is_watched'),
                          onPreview: () => widget.onOpenPreview(it),
                        );
                      }, childCount: visibleItems.length),
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  final int count;
  final bool showFilters;
  final String sortBy;
  final String viewMode;
  final String activeGenre;
  final Set<String> genreChoices;
  final String? activePerson;
  final String? activeStudio;
  final String? activeCollection;
  final VoidCallback onToggleFilters;
  final ValueChanged<String> onSort;
  final ValueChanged<String> onViewMode;
  final VoidCallback onReset;

  const _Toolbar({
    required this.count,
    required this.showFilters,
    required this.sortBy,
    required this.viewMode,
    required this.activeGenre,
    required this.genreChoices,
    this.activePerson,
    this.activeStudio,
    this.activeCollection,
    required this.onToggleFilters,
    required this.onSort,
    required this.onViewMode,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final bool filtered =
        sortBy != 'title' ||
        activeGenre != 'All' ||
        activePerson != null ||
        activeStudio != null ||
        activeCollection != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 6,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$count titles',
                style: TextStyle(color: mbP.textSecondary, fontSize: 13),
              ),
              const SizedBox(width: 10),
              ActionChip(
                avatar: Icon(
                  Icons.tune,
                  size: 16,
                  color: showFilters ? mbP.primary : mbP.textSecondary,
                ),
                label: Text(showFilters ? 'Hide Filters' : 'Filters'),
                backgroundColor: showFilters
                    ? mbP.primary.withValues(alpha: 0.14)
                    : kSurfaceColor,
                onPressed: onToggleFilters,
              ),
              if (filtered)
                TextButton.icon(
                  onPressed: onReset,
                  icon: const Icon(Icons.restart_alt, size: 16),
                  label: const Text('Reset'),
                ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<String>(
                showSelectedIcon: false,
                selected: {viewMode},
                onSelectionChanged: (s) => onViewMode(s.first),
                segments: const [
                  ButtonSegment(
                    value: 'poster',
                    icon: Icon(Icons.grid_view_rounded, size: 17),
                    tooltip: 'Poster Grid',
                  ),
                  ButtonSegment(
                    value: 'compact',
                    icon: Icon(Icons.apps_rounded, size: 17),
                    tooltip: 'Compact Grid',
                  ),
                  ButtonSegment(
                    value: 'list',
                    icon: Icon(Icons.view_list_rounded, size: 17),
                    tooltip: 'Detailed List',
                  ),
                ],
              ),
              const SizedBox(width: 10),
              PopupMenuButton<String>(
                tooltip: 'Sort By',
                onSelected: onSort,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'release_date',
                    child: Text('Newest Release Date'),
                  ),
                  PopupMenuItem(value: 'rating', child: Text('Highest Rated')),
                  PopupMenuItem(value: 'recent', child: Text('Recently Added')),
                  PopupMenuItem(value: 'title', child: Text('A–Z Title')),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: kSurfaceColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.sort_rounded, size: 17, color: mbP.primary),
                      const SizedBox(width: 6),
                      Text(
                        _sortLabel(sortBy),
                        style: TextStyle(fontSize: 13, color: mbP.textPrimary),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _sortLabel(String s) {
    switch (s) {
      case 'release_date':
        return 'Newest Release';
      case 'rating':
        return 'Top Rated';
      case 'recent':
        return 'Recently Added';
      default:
        return 'A–Z';
    }
  }
}

class FilterBar extends StatelessWidget {
  final String category;
  final String genre;
  final String decade;
  final String maturity;
  final String status;
  final Set<String> genreChoices;
  final ValueChanged<String> onCategory;
  final ValueChanged<String> onGenre;
  final ValueChanged<String> onDecade;
  final ValueChanged<String> onMaturity;
  final ValueChanged<String> onStatus;

  const FilterBar({
    super.key,
    required this.category,
    required this.genre,
    required this.decade,
    required this.maturity,
    required this.status,
    required this.genreChoices,
    required this.onCategory,
    required this.onGenre,
    required this.onDecade,
    required this.onMaturity,
    required this.onStatus,
  });

  Widget _row(
    String label,
    List<String> choices,
    String selected,
    ValueChanged<String> onPick,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: mbP.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: choices.map((c) {
                final active = selected == c;
                return ChoiceChip(
                  label: Text(c, style: const TextStyle(fontSize: 12.5)),
                  selected: active,
                  selectedColor: mbP.primary,
                  labelStyle: TextStyle(
                    color: active ? Colors.white : mbP.textPrimary,
                  ),
                  showCheckmark: false,
                  onSelected: (_) => onPick(c),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
      decoration: BoxDecoration(
        color: kSurfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: mbP.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _row(
            'Category',
            const ['All', 'Live Action', 'Animation', 'Anime'],
            category,
            onCategory,
          ),
          _row(
            'Genre',
            ['All', ...genreChoices.toList()..sort()],
            genre,
            onGenre,
          ),
          _row(
            'Decade',
            const ['All', '2020s', '2010s', '2000s', '1990s'],
            decade,
            (v) {
              onDecade(v == 'All' ? 'All' : v.substring(0, 4));
            },
          ),
          _row(
            'Maturity',
            const ['All', 'PG', 'PG-13', 'R', 'TV-14', 'TV-MA'],
            maturity,
            onMaturity,
          ),
          _row(
            'Status',
            const ['All', 'Unwatched', 'In Progress', 'Watched'],
            status,
            onStatus,
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final Map<String, dynamic> item;
  final String baseUrl;
  final VoidCallback onTap;
  final VoidCallback onToggleWatchlist;
  final VoidCallback onToggleWatched;
  final VoidCallback onPreview;

  const _DetailRow({
    required this.item,
    required this.baseUrl,
    required this.onTap,
    required this.onToggleWatchlist,
    required this.onToggleWatched,
    required this.onPreview,
  });

  @override
  Widget build(BuildContext context) {
    final isWatched = (item['is_watched'] ?? 0) == 1;
    final inWatchlist = (item['in_watchlist'] ?? 0) == 1;
    final isMusic = item['media_type'] == 'music';
    final genres = (item['genres'] as List<dynamic>? ?? []).take(3).join(', ');
    final cast = (item['cast_json'] as List<dynamic>? ?? [])
        .take(3)
        .map((c) => c['name'])
        .join(', ');
    final hasPoster = item['has_poster'] == true;

    return Card(
      color: kSurfaceColor,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 62,
                  height: 93,
                  child: hasPoster
                      ? Image.network(
                          '$baseUrl/poster/${item['id']}?v=${item['poster_version'] ?? 0}',
                          fit: BoxFit.cover,
                          cacheWidth: 360,
                          cacheHeight: 540,
                          loadingBuilder: (context, child, progress) =>
                              progress == null
                              ? child
                              : const ColoredBox(color: Color(0xFF151515)),
                          errorBuilder: (_, _, _) =>
                              ArtFallback(isMusic: isMusic),
                        )
                      : ArtFallback(isMusic: isMusic),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item['title'] ?? 'Untitled',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15.5,
                              color: mbP.textPrimary,
                            ),
                          ),
                        ),
                        if ((item['rating'] ?? 0) > 0)
                          Text(
                            '★ ${item['rating']}',
                            style: TextStyle(
                              color: kGoldColor,
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (item['year'] != null) '${item['year']}',
                        if ((item['parental_rating'] ?? '')
                            .toString()
                            .isNotEmpty)
                          item['parental_rating'],
                        if ((item['runtime_min'] ?? 0) > 0)
                          '${item['runtime_min']}m',
                        if (genres.isNotEmpty) genres,
                      ].join('  •  '),
                      style: TextStyle(
                        fontSize: 12,
                        color: mbP.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if ((item['overview'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item['overview'],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: mbP.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ],
                    if (cast.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Cast: $cast',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: mbP.textSecondary.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                children: [
                  IconButton(
                    tooltip: 'Quick Preview',
                    icon: const Icon(Icons.play_circle_outline, size: 20),
                    color: mbP.primary,
                    onPressed: onPreview,
                  ),
                  IconButton(
                    tooltip: inWatchlist ? 'Remove Watchlist' : 'Add Watchlist',
                    icon: Icon(
                      inWatchlist ? Icons.bookmark : Icons.bookmark_border,
                      size: 19,
                    ),
                    color: inWatchlist ? mbP.primary : mbP.textSecondary,
                    onPressed: onToggleWatchlist,
                  ),
                  IconButton(
                    tooltip: isWatched ? 'Mark Unwatched' : 'Mark Watched',
                    icon: Icon(
                      isWatched ? Icons.visibility : Icons.visibility_outlined,
                      size: 19,
                    ),
                    color: isWatched
                        ? const Color(0xFF34D399)
                        : mbP.textSecondary,
                    onPressed: onToggleWatched,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Franchise filter chip row entry (All / Unwatched / Incomplete / Tie-ins).
class _FranchiseChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _FranchiseChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? mbP.primary : kSurfaceColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: active ? mbP.primary : mbP.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? Colors.white : mbP.textSecondary,
          ),
        ),
      ),
    );
  }
}
