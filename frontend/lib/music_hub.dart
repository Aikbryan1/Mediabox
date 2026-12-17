import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'music_playback_service.dart';
import 'mini_music_player.dart' show showMusicQueueSheet;
import 'profile_screen.dart';
import 'theme.dart';

/// Music Hub: All Tracks (default) | Albums | Artists. Tracks render as a
/// # / TITLE / ALBUM / TIME table with kind pills; a custom player dock
/// sits at the bottom showing the currently selected track.
class MusicHubScreen extends StatefulWidget {
  final String baseUrl;
  final MusicPlaybackService playback;

  const MusicHubScreen({
    super.key,
    required this.baseUrl,
    required this.playback,
  });

  @override
  State<MusicHubScreen> createState() => _MusicHubScreenState();
}

class _MusicHubScreenState extends State<MusicHubScreen> {
  Map<String, dynamic>? hub;
  bool loading = true;
  String? error;
  String subTab = 'tracks'; // tracks | albums | artists — All Tracks first
  String artistFilter = '';
  List<dynamic> playlists = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await http
          .get(Uri.parse('${widget.baseUrl}/music/hub'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && mounted) {
        setState(() {
          hub = jsonDecode(res.body) as Map<String, dynamic>;
          loading = false;
        });
        await _loadPlaylists();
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

  Future<void> _loadPlaylists() async {
    try {
      final response = await http
          .get(Uri.parse('${widget.baseUrl}/playlists'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 || !mounted) return;
      setState(() => playlists = jsonDecode(response.body) as List<dynamic>);
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load playlists: $exception')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Center(child: CircularProgressIndicator(color: kPrimaryColor));
    }
    if (error != null) {
      return Center(child: Text(error!, textAlign: TextAlign.center));
    }

    final tracks = hub!['tracks'] as List<dynamic>? ?? [];

    return Column(
      children: [
        // Sub-tab row: pill-style, All Tracks first.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          child: Row(
            children: [
              for (final tab in const [
                ('tracks', 'All Tracks'),
                ('albums', 'Albums'),
                ('artists', 'Artists'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => setState(() => subTab = tab.$1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: subTab == tab.$1 ? mbP.primary : kSurfaceColor,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: subTab == tab.$1 ? mbP.primary : mbP.border,
                        ),
                      ),
                      child: Text(
                        tab.$2,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: subTab == tab.$1
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: subTab == tab.$1
                              ? Colors.white
                              : mbP.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => showMusicQueueSheet(context, widget.playback),
                icon: const Icon(Icons.queue_music),
                label: const Text('Queue'),
              ),
              TextButton.icon(
                onPressed: _createPlaylist,
                icon: const Icon(Icons.playlist_add),
                label: const Text('Create Playlist'),
              ),
              if (subTab == 'tracks' && tracks.isNotEmpty)
                Text(
                  '${tracks.length} tracks',
                  style: TextStyle(fontSize: 12, color: mbP.textSecondary),
                ),
            ],
          ),
        ),
        Expanded(
          child: subTab == 'tracks'
              ? _trackTable()
              : subTab == 'albums'
              ? _albumsGrid()
              : _artistsGrid(),
        ),
      ],
    );
  }

  String _trackCover(int fileId) => '${widget.baseUrl}/poster/file/$fileId';

  String _artistPhoto(List<dynamic> mediaIds) {
    if (mediaIds.isEmpty) return '';
    return '${widget.baseUrl}/poster/artist/${(mediaIds.first as num).toInt()}';
  }

  String _fmt(int sec) =>
      '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';

  // ------------------------------ Track table ------------------------------

  Widget _trackTable() {
    var tracks = (hub!['tracks'] as List<dynamic>? ?? []);
    if (artistFilter.isNotEmpty) {
      tracks = tracks
          .where((t) => (t as Map<String, dynamic>)['artist'] == artistFilter)
          .toList();
    }
    if (tracks.isEmpty) {
      return Center(
        child: Text(
          'No tracks indexed yet.',
          style: TextStyle(color: mbP.textSecondary),
        ),
      );
    }

    const numW = 44.0;
    const timeW = 64.0;

    Widget headerCell(String label, {double? width, bool expanded = false}) {
      final cell = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: mbP.textSecondary,
          ),
        ),
      );
      return expanded
          ? Expanded(child: cell)
          : SizedBox(width: width, child: cell);
    }

    return RefreshIndicator(
      color: kPrimaryColor,
      onRefresh: () async => _load(),
      child: LayoutBuilder(
        builder: (context, box) {
          final showAlbum = box.maxWidth > 620;
          return Column(
            children: [
              if (artistFilter.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                  child: Row(
                    children: [
                      FilterChip(
                        label: Text(artistFilter),
                        selected: true,
                        onSelected: (_) => setState(() => artistFilter = ''),
                      ),
                    ],
                  ),
                ),
              // Table header: # / TITLE / ALBUM / TIME
              Container(
                margin: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: mbP.border)),
                ),
                child: Row(
                  children: [
                    headerCell('#', width: numW),
                    headerCell('TITLE', expanded: true),
                    if (showAlbum) headerCell('ALBUM', expanded: true),
                    headerCell('TIME', width: timeW),
                    const SizedBox(width: 96), // kind pill + actions column
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                  itemCount: tracks.length,
                  itemBuilder: (_, i) {
                    final t = tracks[i] as Map<String, dynamic>;
                    final coverUrl = _trackCover((t['file_id'] as num).toInt());
                    final isCurrent =
                        widget.playback.currentTrack?['file_id'] ==
                        t['file_id'];
                    final kind = (t['album_kind'] ?? 'album').toString();
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _playTrack(t),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? mbP.primary.withValues(alpha: 0.10)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: numW,
                              child: Text(
                                '${(t['track_no'] as num?)?.toInt() ?? i + 1}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: mbP.textSecondary,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: Image.network(
                                      coverUrl,
                                      width: 40,
                                      height: 40,
                                      fit: BoxFit.cover,
                                      cacheWidth: 120,
                                      cacheHeight: 120,
                                      errorBuilder: (_, _, _) => Container(
                                        width: 40,
                                        height: 40,
                                        color: kCardColor,
                                        child: Icon(
                                          LucideIcons.music,
                                          size: 18,
                                          color: mbP.textSecondary,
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
                                          t['title'] ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: isCurrent
                                                ? mbP.primary
                                                : mbP.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          t['artist'] ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: mbP.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (showAlbum)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: Text(
                                    t['album'] ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: mbP.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            SizedBox(
                              width: timeW,
                              child: Text(
                                _fmt((t['duration_sec'] as num?)?.toInt() ?? 0),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: mbP.textSecondary,
                                ),
                              ),
                            ),
                            // Kind pill: Single vs partial/full Album.
                            Container(
                              width: 56,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: kind == 'single'
                                    ? mbP.cyan.withValues(alpha: 0.14)
                                    : mbP.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                kind == 'single' ? 'Single' : 'Album',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: kind == 'single'
                                      ? mbP.cyan
                                      : mbP.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 30,
                              child: PopupMenuButton<String>(
                                tooltip: 'Track actions',
                                icon: Icon(
                                  Icons.more_vert,
                                  size: 18,
                                  color: isCurrent
                                      ? mbP.primary
                                      : mbP.textSecondary,
                                ),
                                onSelected: (action) {
                                  if (action == 'next') {
                                    widget.playback.addNext(t);
                                  } else if (action == 'queue') {
                                    widget.playback.addToQueue(t);
                                  } else if (action == 'playlist') {
                                    _addTrackToPlaylist(t);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'next',
                                    child: Text('Play Next'),
                                  ),
                                  PopupMenuItem(
                                    value: 'queue',
                                    child: Text('Add to Queue'),
                                  ),
                                  PopupMenuItem(
                                    value: 'playlist',
                                    child: Text('Add to Playlist'),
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
            ],
          );
        },
      ),
    );
  }

  // ------------------------------ Albums ------------------------------

  Widget _albumsGrid() {
    final albums = (hub!['albums'] as List<dynamic>? ?? []);
    if (albums.isEmpty) {
      return Center(
        child: Text(
          'No albums found.',
          style: TextStyle(color: mbP.textSecondary),
        ),
      );
    }
    // First track's file_id per album key so we can show per-song art.
    final tracks = hub!['tracks'] as List<dynamic>? ?? [];
    final albumArt = <String, int>{};
    for (final t in tracks) {
      final tt = t as Map<String, dynamic>;
      final k = '${tt['artist']}::${tt['album']}';
      albumArt.putIfAbsent(k, () => (tt['file_id'] as num).toInt());
    }
    return RefreshIndicator(
      color: kPrimaryColor,
      onRefresh: () async => _load(),
      child: GridView.builder(
        padding: const EdgeInsets.all(18),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 190,
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
          childAspectRatio: 0.62,
        ),
        itemCount: albums.length,
        itemBuilder: (_, i) {
          final al = albums[i] as Map<String, dynamic>;
          final key = '${al['artist']}::${al['album']}';
          final fileId = albumArt[key];
          final coverUrl = fileId != null ? _trackCover(fileId) : '';
          final kindLabel = (al['kind_label'] ?? '').toString();
          return Stack(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() {
                  artistFilter = al['artist'];
                  subTab = 'tracks';
                }),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: kCardColor,
                          border: Border.all(color: mbP.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: coverUrl.isNotEmpty
                            ? Image.network(
                                coverUrl,
                                fit: BoxFit.cover,
                                cacheWidth: 420,
                                cacheHeight: 420,
                                errorBuilder: (_, _, _) => Center(
                                  child: Icon(
                                    LucideIcons.disc3,
                                    size: 44,
                                    color: mbP.textSecondary.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ),
                              )
                            : Center(
                                child: Icon(
                                  LucideIcons.disc3,
                                  size: 44,
                                  color: mbP.textSecondary.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      al['album_title'] ?? al['album'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: mbP.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      al['artist'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: mbP.textSecondary),
                    ),
                    if (kindLabel.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: al['kind'] == 'single'
                              ? mbP.cyan.withValues(alpha: 0.14)
                              : mbP.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          kindLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: al['kind'] == 'single'
                                ? mbP.cyan
                                : mbP.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filledTonal(
                  tooltip: 'Play Album',
                  onPressed: () => _playAlbum(al),
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ------------------------------ Artists ------------------------------

  Widget _artistsGrid() {
    final artists = (hub!['artists'] as List<dynamic>? ?? []);
    if (artists.isEmpty) {
      return Center(
        child: Text(
          'No music indexed yet. Rescan your music folders.',
          style: TextStyle(color: mbP.textSecondary),
        ),
      );
    }
    return RefreshIndicator(
      color: kPrimaryColor,
      onRefresh: () async => _load(),
      child: GridView.builder(
        padding: const EdgeInsets.all(18),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 170,
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
          childAspectRatio: 0.82,
        ),
        itemCount: artists.length,
        itemBuilder: (_, i) {
          final a = artists[i] as Map<String, dynamic>;
          final photo = _artistPhoto(a['media_ids'] as List<dynamic>? ?? []);
          return InkWell(
            borderRadius: BorderRadius.circular(100),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ProfileScreen(
                  baseUrl: widget.baseUrl,
                  type: 'artist',
                  name: a['name'],
                ),
              ),
            ),
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: kCardColor,
                      border: Border.all(color: mbP.border, width: 2),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: photo.isNotEmpty
                        ? Image.network(
                            photo,
                            fit: BoxFit.cover,
                            cacheWidth: 240,
                            cacheHeight: 240,
                            errorBuilder: (_, _, _) => Icon(
                              LucideIcons.mic,
                              size: 40,
                              color: mbP.textSecondary,
                            ),
                          )
                        : Icon(
                            LucideIcons.mic,
                            size: 40,
                            color: mbP.textSecondary,
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  a['name'],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: mbP.textPrimary,
                  ),
                ),
                Text(
                  '${a['track_count']} tracks',
                  style: TextStyle(fontSize: 11, color: mbP.textSecondary),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<dynamic> tracks() => (hub?['tracks'] as List<dynamic>? ?? []);

  Future<void> _playTrack(Map<String, dynamic> t) async {
    final allTracks = tracks().cast<Map<String, dynamic>>();
    final index = allTracks.indexWhere(
      (track) => track['file_id'] == t['file_id'],
    );
    await widget.playback.playQueue(
      allTracks,
      startIndex: index < 0 ? 0 : index,
    );
  }

  Future<void> _playAlbum(Map<String, dynamic> album) async {
    final albumTracks =
        tracks()
            .cast<Map<String, dynamic>>()
            .where(
              (track) =>
                  track['artist'] == album['artist'] &&
                  track['album'] == album['album'],
            )
            .toList()
          ..sort(
            (a, b) => ((a['track_no'] as num?)?.toInt() ?? 0).compareTo(
              (b['track_no'] as num?)?.toInt() ?? 0,
            ),
          );
    if (albumTracks.isNotEmpty) {
      await widget.playback.playQueue(albumTracks);
    }
  }

  Future<void> _createPlaylist() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: const Text('Create Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Playlist name'),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty) return;
    try {
      final response = await http.post(
        Uri.parse('${widget.baseUrl}/playlists'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'name': name.trim()}),
      );
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }
      await _loadPlaylists();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to create playlist: $exception')),
      );
    }
  }

  Future<void> _addTrackToPlaylist(Map<String, dynamic> track) async {
    if (playlists.isEmpty) await _loadPlaylists();
    if (!mounted) return;
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: const Text('Add to Playlist'),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final playlist in playlists)
                ListTile(
                  title: Text(playlist['name'].toString()),
                  onTap: () =>
                      Navigator.pop(context, playlist as Map<String, dynamic>),
                ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(context, {'create': true}),
            icon: const Icon(Icons.add),
            label: const Text('Create Playlist'),
          ),
        ],
      ),
    );
    if (selected == null) return;
    if (selected['create'] == true) {
      await _createPlaylist();
      return _addTrackToPlaylist(track);
    }
    try {
      final response = await http.post(
        Uri.parse('${widget.baseUrl}/playlists/${selected['id']}/items'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'track_id': track['file_id']}),
      );
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }
      await _loadPlaylists();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to add track: $exception')),
      );
    }
  }
}
