import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// PhonoFilm poster tile used across Home shelves and Library views.
/// Clean 2:3 poster, rating badge, optional quick-action overlay.
class PosterTile extends StatelessWidget {
  final Map<String, dynamic> item;
  final String baseUrl;
  final double width;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onToggleWatchlist;
  final VoidCallback? onToggleWatched;
  final VoidCallback? onPreview;
  final bool showActions;

  const PosterTile({
    super.key,
    required this.item,
    required this.baseUrl,
    required this.onTap,
    this.width = 132,
    this.onLongPress,
    this.onToggleWatchlist,
    this.onToggleWatched,
    this.onPreview,
    this.showActions = true,
  });

  @override
  Widget build(BuildContext context) {
    final isWatched = (item['is_watched'] ?? 0) == 1;
    final inWatchlist = (item['in_watchlist'] ?? 0) == 1;
    final hasPoster = item['has_poster'] == true;
    final isMusic = item['media_type'] == 'music';
    final isOnline = item['is_online'] != false;

    return RepaintBoundary(
      child: Opacity(
        opacity: !isOnline ? 0.4 : (isWatched ? 0.62 : 1.0),
        child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: width,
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
                      if (hasPoster)
                        Image.network(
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
                      else
                        ArtFallback(isMusic: isMusic),
                      if (showActions)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Column(
                            children: [
                              if (onToggleWatchlist != null)
                                _CircleAction(
                                  icon: inWatchlist
                                      ? Icons.bookmark
                                      : Icons.bookmark_border,
                                  active: inWatchlist,
                                  tooltip: 'Watchlist / Remind',
                                  onTap: onToggleWatchlist!,
                                ),
                              if (onToggleWatched != null) ...[
                                const SizedBox(height: 5),
                                _CircleAction(
                                  icon: isWatched
                                      ? Icons.visibility
                                      : Icons.visibility_outlined,
                                  active: isWatched,
                                  tooltip: 'Mark Watched',
                                  onTap: onToggleWatched!,
                                ),
                              ],
                              if (onPreview != null) ...[
                                const SizedBox(height: 5),
                                _CircleAction(
                                  icon: Icons.play_arrow_rounded,
                                  active: false,
                                  tooltip: 'Quick Preview',
                                  onTap: onPreview!,
                                ),
                              ],
                            ],
                          ),
                        ),
                      if ((item['rating'] ?? 0) > 0)
                        Positioned(
                          bottom: 6,
                          left: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '★ ${item['rating']}',
                              style: TextStyle(
                                fontSize: 11,
                                color: kGoldColor,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                item['title'] ?? 'Untitled',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: mbP.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _subtitle(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: mbP.textSecondary),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  String _subtitle() {
    final parts = <String>[];
    if (item['year'] != null) parts.add('${item['year']}');
    if ((item['runtime_min'] ?? 0) > 0) parts.add('${item['runtime_min']}m');
    if ((item['parental_rating'] ?? '').toString().isNotEmpty) {
      parts.add(item['parental_rating']);
    }
    if (parts.isEmpty && item['media_type'] == 'music') {
      return (item['artist'] ?? 'Music').toString();
    }
    if (parts.isEmpty) return (item['category'] ?? '').toString();
    return parts.join(' • ');
  }
}

class _CircleAction extends StatelessWidget {
  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;

  const _CircleAction({
    required this.icon,
    required this.active,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: active ? mbP.primary : Colors.black.withValues(alpha: 0.72),
            shape: BoxShape.circle,
            border: Border.all(color: mbP.border),
          ),
          child: Icon(
            icon,
            size: 15,
            color: active ? Colors.white : mbP.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// Curated shelf heading (PhonoFilm style).
class PhonoShelf extends StatelessWidget {
  final String title;
  final Widget child;
  const PhonoShelf({super.key, required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: mbP.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// Horizontal row of poster tiles for a shelf.
class PosterRow extends StatelessWidget {
  final List<dynamic> items;
  final String baseUrl;
  final void Function(Map<String, dynamic>) onTap;
  final void Function(Map<String, dynamic>)? onLongPress;
  final void Function(Map<String, dynamic>)? onToggleWatchlist;
  final void Function(Map<String, dynamic>)? onToggleWatched;
  final void Function(Map<String, dynamic>)? onPreview;
  final bool showActions;

  const PosterRow({
    super.key,
    required this.items,
    required this.baseUrl,
    required this.onTap,
    this.onLongPress,
    this.onToggleWatchlist,
    this.onToggleWatched,
    this.onPreview,
    this.showActions = true,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 250,
      child: HorizontalScrollControls(
        child: ListView.separated(
          primary: true,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (_, i) {
            final it = items[i];
            return PosterTile(
              item: it,
              baseUrl: baseUrl,
              onTap: () => onTap(it),
              onLongPress: onLongPress != null ? () => onLongPress!(it) : null,
              onToggleWatchlist: onToggleWatchlist != null
                  ? () => onToggleWatchlist!(it)
                  : null,
              onToggleWatched: onToggleWatched != null
                  ? () => onToggleWatched!(it)
                  : null,
              onPreview: onPreview != null ? () => onPreview!(it) : null,
              showActions: showActions,
            );
          },
        ),
      ),
    );
  }
}

class HorizontalScrollControls extends StatefulWidget {
  final Widget child;

  const HorizontalScrollControls({super.key, required this.child});

  @override
  State<HorizontalScrollControls> createState() =>
      _HorizontalScrollControlsState();
}

class _HorizontalScrollControlsState extends State<HorizontalScrollControls> {
  final ScrollController _controller = ScrollController();
  final ValueNotifier<int> _scrollTick = ValueNotifier<int>(0);
  bool _hovering = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    _controller.removeListener(_onScroll);
    _controller.dispose();
    _scrollTick.dispose();
    super.dispose();
  }

  void _onScroll() {
    _scrollTick.value++;
  }

  void _setHovering(bool value) {
    if (_hovering == value) return;
    _hovering = value;
    _scrollTick.value++;
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = event.scrollDelta.dx != 0
        ? event.scrollDelta.dx
        : HardwareKeyboard.instance.isShiftPressed
        ? event.scrollDelta.dy
        : 0.0;
    if (delta == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final position = _controller.position;
      final offset = (position.pixels + delta)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      _controller.jumpTo(offset);
    });
  }

  void _scrollBy(double direction) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    _controller.animateTo(
      (position.pixels + direction * position.viewportDimension * 0.75)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble(),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = kIsWeb && MediaQuery.sizeOf(context).width >= 900;
    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: PrimaryScrollController(
        controller: _controller,
        child: MouseRegion(
          onEnter: (_) => _setHovering(true),
          onExit: (_) => _setHovering(false),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              widget.child,
              Positioned.fill(
                child: ValueListenableBuilder<int>(
                  valueListenable: _scrollTick,
                  builder: (context, _, _) {
                    final canScroll =
                        _controller.hasClients &&
                        _controller.position.maxScrollExtent > 0;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        if (desktop &&
                            canScroll &&
                            _hovering &&
                            _controller.position.pixels > 0)
                          Positioned(
                            left: 4,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: _CarouselArrow(
                                icon: Icons.chevron_left,
                                onTap: () => _scrollBy(-1),
                              ),
                            ),
                          ),
                        if (desktop &&
                            canScroll &&
                            _hovering &&
                            _controller.position.pixels <
                                _controller.position.maxScrollExtent)
                          Positioned(
                            right: 4,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: _CarouselArrow(
                                icon: Icons.chevron_right,
                                onTap: () => _scrollBy(1),
                              ),
                            ),
                          ),
                      ],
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

class _CarouselArrow extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _CarouselArrow({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.68),
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 58,
          child: Icon(icon, size: 26, color: Colors.white),
        ),
      ),
    );
  }
}
