import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cards.dart';
import 'detail_screen.dart';
import 'theme.dart';

/// Dedicated Actor / Director / Studio / Franchise (Saga) / Artist profile.
/// Actors resolve through the /actors/{name} endpoint (circular portrait,
/// per-type counts, character roles); everything else uses /profile.
/// The back button lives in the top app bar only — never duplicated in the
/// body. Franchise sagas are ordered chronologically by the backend.
class ProfileScreen extends StatefulWidget {
  final String baseUrl;
  final String type; // person | studio | collection | artist
  final String name;
  final Map<String, dynamic>? artistItem;
  final VoidCallback? onBack;

  const ProfileScreen({
    super.key,
    required this.baseUrl,
    required this.type,
    required this.name,
    this.artistItem,
    this.onBack,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? data;
  bool loading = true;
  String? error;
  bool isActor = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      http.Response res;
      if (widget.type == 'person') {
        // Actor endpoint first: per-type counts + roles. Fall back to the
        // generic /profile view when the name matches nothing in cast JSON.
        res = await http
            .get(Uri.parse(
                '${widget.baseUrl}/actors/${Uri.encodeComponent(widget.name)}'))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200 && mounted) {
          setState(() {
            data = jsonDecode(res.body) as Map<String, dynamic>;
            isActor = true;
            loading = false;
          });
          return;
        }
      }
      final uri = Uri.parse('${widget.baseUrl}/profile').replace(queryParameters: {
        'type': widget.type,
        'name': widget.name,
      });
      res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        setState(() {
          data = jsonDecode(res.body) as Map<String, dynamic>;
          loading = false;
        });
      } else {
        setState(() {
          error = 'Server error ${res.statusCode}';
          loading = false;
        });
      }
    } catch (e) {
      setState(() {
        error = 'Cannot reach Mediabox server\n($e)';
        loading = false;
      });
    }
  }

  IconData get _emblem {
    switch (widget.type) {
      case 'collection':
        return Icons.collections_bookmark_rounded;
      case 'studio':
        return Icons.business_rounded;
      case 'artist':
        return Icons.mic_rounded;
      default:
        return Icons.person_rounded;
    }
  }

  String get _subtitleLabel {
    if (isActor) {
      final character = (data?['character'] ?? '').toString();
      if (character.isNotEmpty) return character;
      return 'Actor';
    }
    switch (widget.type) {
      case 'collection':
        return 'Saga • every chapter in your library';
      case 'studio':
        return 'Studio filmography';
      case 'artist':
        return 'Artist';
      default:
        return 'Filmography in your library';
    }
  }

  List<Widget> _countRow() {
    if (!isActor) {
      final count = (data!['count'] as num?)?.toInt() ?? 0;
      return [
        Text(
          '$count title${count == 1 ? '' : 's'} found in your library',
          style: TextStyle(color: mbP.textSecondary, fontSize: 13),
        ),
      ];
    }
    final movies = (data!['movies_count'] as num?)?.toInt() ?? 0;
    final series = (data!['series_count'] as num?)?.toInt() ?? 0;
    final anime = (data!['anime_count'] as num?)?.toInt() ?? 0;
    Widget cell(String label, int n) {
      if (n == 0) return const SizedBox.shrink();
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: kCardColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: mbP.border),
        ),
        child: Text(
          '$n $label',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: mbP.textPrimary,
          ),
        ),
      );
    }
    return [
      cell('Movies', movies),
      const SizedBox(width: 8),
      cell('Series', series),
      const SizedBox(width: 8),
      cell('Anime', anime),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // Back button lives in the top bar only.
    return Scaffold(
      backgroundColor: kBgColor,
      appBar: AppBar(
        backgroundColor: kBgColor,
        title: const Text(''),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: loading
          ? Center(child: CircularProgressIndicator(color: kPrimaryColor))
          : error != null
              ? Center(child: Text(error!, textAlign: TextAlign.center))
              : Builder(builder: (_) {
                  final items = (data!['items'] as List<dynamic>? ?? []);
                final appearsOn = (data!['appears_on'] as List<dynamic>? ?? []);
                  final imageUrl = data!['image_url'] as String?;
                  final fullImageUrl =
                      (imageUrl != null && imageUrl.startsWith('/'))
                          ? '${widget.baseUrl}$imageUrl'
                          : imageUrl;

                  return CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 8, 24, 22),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              // Circular portrait
                              Container(
                                width: 116,
                                height: 116,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: kCardColor,
                                  border: Border.all(
                                    color: isActor
                                        ? kPrimaryColor
                                        : mbP.border,
                                    width: 2.5,
                                  ),
                                  image: fullImageUrl != null
                                      ? DecorationImage(
                                          image: NetworkImage(fullImageUrl),
                                          fit: BoxFit.cover,
                                        )
                                      : null,
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: fullImageUrl == null
                                    ? Icon(_emblem,
                                        size: 48, color: mbP.textSecondary)
                                    : null,
                              ),
                              const SizedBox(width: 22),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 26,
                                        fontWeight: FontWeight.w900,
                                        color: mbP.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _subtitleLabel,
                                      style: TextStyle(
                                        color: kPrimaryColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(children: _countRow()),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(24, 0, 24, 10),
                          child: Text(
                            'Filmography',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 30),
                        sliver: SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final w = constraints.crossAxisExtent;
                            final cols = w > 1300 ? 6 : (w > 1000 ? 5 : (w > 700 ? 4 : 2));
                            const gap = 14.0;
                            final tileW = (w - gap * (cols - 1)) / cols;
                            return SliverGrid(
                              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: cols,
                                crossAxisSpacing: gap,
                                mainAxisSpacing: 14,
                                mainAxisExtent: tileW * 1.5 + 44,
                              ),
                              delegate: SliverChildBuilderDelegate(
                                (context, i) {
                                  final it = items[i];
                                  return PosterTile(
                                    item: it,
                                    baseUrl: widget.baseUrl,
                                    width: tileW,
                                    onTap: () => _openDetails(context, it),
                                  );
                                },
                                childCount: items.length,
                              ),
                            );
                          },
                        ),
                      ),
                      if (widget.type == 'artist' && appearsOn.isNotEmpty) ...[
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(24, 0, 24, 10),
                            child: Text(
                              'Appears On',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(24, 0, 24, 30),
                          sliver: SliverList.builder(
                            itemCount: appearsOn.length,
                            itemBuilder: (context, index) {
                              final track =
                                  appearsOn[index] as Map<String, dynamic>;
                              final mediaItem =
                                  track['media_item'] as Map<String, dynamic>;
                              final trackId =
                                  (track['track_id'] as num).toInt();
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.network(
                                    '${widget.baseUrl}/music/art/$trackId',
                                    width: 48,
                                    height: 48,
                                    fit: BoxFit.cover,
                                    cacheWidth: 144,
                                    cacheHeight: 144,
                                    errorBuilder: (_, _, _) => const Icon(
                                      Icons.music_note_rounded,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  track['title']?.toString() ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${track['artist']} • ${track['album']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () => _openDetails(context, mediaItem),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  );
                }),
    );
  }

  void _openDetails(BuildContext context, Map<String, dynamic> it) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MediaDetailScreen(
          item: it,
          baseUrl: widget.baseUrl,
          onFilterSelected: ({genre, person, studio, collection}) {
            Navigator.pop(context);
            if (person != null || studio != null || collection != null) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ProfileScreen(
                    baseUrl: widget.baseUrl,
                    type: person != null
                        ? 'person'
                        : studio != null
                            ? 'studio'
                            : 'collection',
                    name: person ?? studio ?? collection ?? '',
                  ),
                ),
              );
            }
          },
        ),
      ),
    );
  }
}
