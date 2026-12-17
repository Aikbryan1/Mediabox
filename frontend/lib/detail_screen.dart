import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

import 'cards.dart';
import 'player_screen.dart';
import 'theme.dart';

/// Builds the ordered episode playlist passed to the player for autoplay-next.
List<Map<String, dynamic>> buildPlaylist(
  String mediaTitle,
  List<dynamic> files,
) {
  return files.map<Map<String, dynamic>>((f) {
    final season = (f['season'] as num?)?.toInt() ?? 1;
    final ep = (f['track_or_ep'] as num?)?.toInt() ?? 0;
    final epTitle = (f['episode_title'] ?? f['title'] ?? '').toString();
    return {
      'fileId': f['id'],
      'fileName': f['raw_filename']?.toString(),
      'title': ep > 0
          ? '$mediaTitle • S${season.toString().padLeft(2, '0')}E${ep.toString().padLeft(2, '0')} • $epTitle'
          : '$mediaTitle • $epTitle',
      'startAtSec': (f['position_sec'] as num?)?.toDouble() ?? 0,
      'subtitles': List<String>.from(f['subtitles'] ?? const []),
    };
  }).toList();
}

Future<void> openPlayerWithPlaylist(
  BuildContext context, {
  required String baseUrl,
  required Map<String, dynamic> item,
  required List<dynamic> files,
  required Map<String, dynamic> file,
  String? titleOverride,
}) {
  final playlist = buildPlaylist(item['title'] ?? '', files);
  var index = playlist.indexWhere((e) => e['fileId'] == file['id']);
  if (index < 0) index = 0;
  return Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => UniversalPlayerScreen(
        fileId: file['id'],
        title:
            titleOverride ??
            (playlist.isNotEmpty
                ? playlist[index]['title'] as String
                : item['title'] ?? ''),
        baseUrl: baseUrl,
        fileName: file['raw_filename']?.toString(),
        isAudio: item['media_type'] == 'music',
        startAtSec: (file['position_sec'] as num?)?.toDouble() ?? 0,
        subtitles: List<String>.from(file['subtitles'] ?? const []),
        playlist: playlist,
        currentIndex: index,
      ),
    ),
  );
}

/// Netflix-Style Long-Press Preview Modal
class QuickPreviewDialog extends StatefulWidget {
  final Map<String, dynamic> item;
  final String baseUrl;
  final VoidCallback onToggleWatchlist;
  final VoidCallback onToggleWatched;
  final VoidCallback onOpenDetails;

  const QuickPreviewDialog({
    super.key,
    required this.item,
    required this.baseUrl,
    required this.onToggleWatchlist,
    required this.onToggleWatched,
    required this.onOpenDetails,
  });

  @override
  State<QuickPreviewDialog> createState() => _QuickPreviewDialogState();
}

class _QuickPreviewDialogState extends State<QuickPreviewDialog> {
  List<dynamic> files = [];

  @override
  void initState() {
    super.initState();
    http
        .get(Uri.parse('${widget.baseUrl}/media/${widget.item['id']}/files'))
        .then((res) {
          if (res.statusCode == 200 && mounted) {
            setState(() => files = jsonDecode(res.body) as List<dynamic>);
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final firstFile = files.isNotEmpty ? files.first : null;
    final genres = (item['genres'] as List<dynamic>? ?? []).take(3).join(' • ');

    return Dialog(
      backgroundColor: kSurfaceColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 210,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.network(
                    '${widget.baseUrl}/poster/${item['id']}?backdrop=true&v=${item['poster_version'] ?? 0}',
                    fit: BoxFit.cover,
                    cacheWidth: 640,
                    cacheHeight: 300,
                    errorBuilder: (_, _, _) =>
                        ArtFallback(isMusic: item['media_type'] == 'music'),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, kSurfaceColor],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 12,
                    left: 16,
                    right: 16,
                    child: Text(
                      item['title'] ?? '',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (firstFile != null)
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: kGoldColor,
                            foregroundColor: Colors.black,
                          ),
                          icon: const Icon(Icons.play_arrow_rounded),
                          onPressed: () {
                            Navigator.pop(context);
                            openPlayerWithPlaylist(
                              context,
                              baseUrl: widget.baseUrl,
                              item: item,
                              files: files,
                              file: firstFile,
                            );
                          },
                        ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        icon: Icon(
                          (item['in_watchlist'] ?? 0) == 1
                              ? Icons.check
                              : Icons.add,
                        ),
                        tooltip: 'Watchlist',
                        onPressed: () {
                          widget.onToggleWatchlist();
                          setState(() {});
                        },
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        icon: Icon(
                          (item['is_watched'] ?? 0) == 1
                              ? Icons.visibility
                              : Icons.visibility_outlined,
                        ),
                        tooltip: 'Mark Watched',
                        onPressed: () {
                          widget.onToggleWatched();
                          setState(() {});
                        },
                      ),
                      const Spacer(),
                      FilledButton.tonalIcon(
                        onPressed: widget.onOpenDetails,
                        icon: const Icon(Icons.expand_more),
                        label: const Text('Seasons & Info'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (genres.isNotEmpty)
                    Text(
                      genres,
                      style: TextStyle(
                        color: kGoldColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    item['overview'] ?? 'No overview cached yet.',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Deep PhonoFilm + Netflix Detail Page (Season Cards, Episode Grid, Cast, Fix Match)
class MediaDetailScreen extends StatefulWidget {
  final Map<String, dynamic> item;
  final String baseUrl;
  final void Function({
    String? genre,
    String? person,
    String? studio,
    String? collection,
  })
  onFilterSelected;
  final VoidCallback? onBack;

  const MediaDetailScreen({
    super.key,
    required this.item,
    required this.baseUrl,
    required this.onFilterSelected,
    this.onBack,
  });

  @override
  State<MediaDetailScreen> createState() => _MediaDetailScreenState();
}

class _MediaDetailScreenState extends State<MediaDetailScreen> {
  late Map<String, dynamic> item;
  List<dynamic> files = [];
  List<dynamic> similar = [];
  List<dynamic> watchOrder = [];
  String franchiseStatus = '';
  List<dynamic> missingCompanions = [];
  int selectedSeason = 1;
  bool loading = true;
  bool episodeGrid = true;

  @override
  void initState() {
    super.initState();
    item = Map<String, dynamic>.from(widget.item);
    _loadData();
  }

  Future<void> _loadData() async {
    final filesRes = await http.get(
      Uri.parse('${widget.baseUrl}/media/${item['id']}/files'),
    );
    final simRes = await http.get(
      Uri.parse('${widget.baseUrl}/media/${item['id']}/similar'),
    );
    final orderRes = await http.get(
      Uri.parse('${widget.baseUrl}/media/${item['id']}/watch-order'),
    );
    if (!mounted) return;
    setState(() {
      if (filesRes.statusCode == 200) {
        files = jsonDecode(filesRes.body) as List<dynamic>;
        if (files.isNotEmpty) {
          final firstMainSeason = files.cast<Map<String, dynamic>>().firstWhere(
            (file) => ((file['season'] as num?)?.toInt() ?? 1) > 0,
            orElse: () => files.first as Map<String, dynamic>,
          );
          selectedSeason = (firstMainSeason['season'] as num?)?.toInt() ?? 1;
        }
      }
      if (simRes.statusCode == 200) {
        similar = jsonDecode(simRes.body) as List<dynamic>;
      }
      if (orderRes.statusCode == 200) {
        final orderData = jsonDecode(orderRes.body) as Map<String, dynamic>;
        watchOrder = orderData['watch_order'] as List<dynamic>? ?? [];
        franchiseStatus = (orderData['franchise_status'] ?? '').toString();
        missingCompanions =
            orderData['missing_companions'] as List<dynamic>? ?? [];
      }
      loading = false;
    });
  }

  Future<void> _showFixMatchDialog() async {
    final queryCtrl = TextEditingController(text: item['title'] ?? '');
    final yearCtrl = TextEditingController();
    final type = item['media_type'] == 'movie' ? 'movie' : 'tv';
    List<dynamic> matches = [];
    Map<String, dynamic>? selected;
    PlatformFile? localPoster;
    List<int>? localPosterBytes;
    String? error;
    var searching = false;
    var saving = false;

    Future<void> search(StateSetter setModalState) async {
      final query = queryCtrl.text.trim();
      if (query.isEmpty) {
        setModalState(() => error = 'Enter a title to search.');
        return;
      }
      setModalState(() {
        searching = true;
        error = null;
        selected = null;
      });
      try {
        final uri =
            Uri.parse(
              '${widget.baseUrl}/media/${item['id']}/metadata-search',
            ).replace(
              queryParameters: {
                'query': query,
                'type': type,
                if (int.tryParse(yearCtrl.text.trim()) != null)
                  'year': yearCtrl.text.trim(),
              },
            );
        final response = await http.get(uri);
        if (response.statusCode != 200) {
          throw Exception('Server returned ${response.statusCode}');
        }
        setModalState(
          () => matches = jsonDecode(response.body) as List<dynamic>,
        );
      } catch (e) {
        setModalState(() => error = 'Search failed: $e');
      } finally {
        setModalState(() => searching = false);
      }
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: kSurfaceColor,
          title: const Text('Edit Match / Change Poster'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: queryCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Search TMDb',
                        ),
                        onSubmitted: (_) => search(setModalState),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 112,
                      child: TextField(
                        controller: yearCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Year (optional)',
                          hintText: 'Any year',
                          suffixIcon: yearCtrl.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear year',
                                  onPressed: () {
                                    yearCtrl.clear();
                                    setModalState(() {});
                                  },
                                  icon: const Icon(Icons.clear, size: 18),
                                ),
                        ),
                        onChanged: (_) => setModalState(() {}),
                        onSubmitted: (_) => search(setModalState),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Search TMDb',
                      onPressed: searching ? null : () => search(setModalState),
                      icon: searching
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.search),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            final result = await FilePicker.pickFile(
                              type: FileType.image,
                            );
                            if (result != null) {
                              final bytes = await result.readAsBytes();
                              setModalState(() {
                                localPoster = result;
                                localPosterBytes = bytes;
                                error = null;
                              });
                            }
                          },
                    icon: const Icon(Icons.upload_file),
                    label: Text(
                      localPoster == null
                          ? 'Upload local poster'
                          : localPoster!.name,
                    ),
                  ),
                ),
                if (error != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      error!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 300,
                  child: matches.isEmpty
                      ? Center(
                          child: Text(
                            selected == null
                                ? 'Search for a title, then choose the correct match.'
                                : 'Selected: ${selected!['title']}',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: mbP.textSecondary),
                          ),
                        )
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (_, index) {
                            final match =
                                matches[index] as Map<String, dynamic>;
                            final isSelected =
                                selected?['tmdb_id'] == match['tmdb_id'];
                            return ListTile(
                              selected: isSelected,
                              leading: SizedBox(
                                width: 42,
                                height: 62,
                                child: match['poster_preview'] == null
                                    ? const Icon(Icons.movie_outlined)
                                    : Image.network(
                                        match['poster_preview'].toString(),
                                        fit: BoxFit.cover,
                                        cacheWidth: 126,
                                        cacheHeight: 186,
                                        errorBuilder: (_, _, _) => const Icon(
                                          Icons.broken_image_outlined,
                                        ),
                                      ),
                              ),
                              title: Text(
                                '${match['title']} ${match['year'] ?? ''}'
                                    .trim(),
                              ),
                              subtitle: Text(
                                (match['overview'] ?? '').toString(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: isSelected
                                  ? const Icon(
                                      Icons.check_circle,
                                      color: Colors.green,
                                    )
                                  : null,
                              onTap: () =>
                                  setModalState(() => selected = match),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving || (selected == null && localPoster == null)
                  ? null
                  : () async {
                      setModalState(() => saving = true);
                      try {
                        final id = item['id'];
                        http.Response response;
                        if (localPosterBytes != null) {
                          final request = http.MultipartRequest(
                            'POST',
                            Uri.parse(
                              '${widget.baseUrl}/media/$id/override-metadata',
                            ),
                          );
                          if (selected != null) {
                            request.fields.addAll({
                              'tmdb_id': selected!['tmdb_id'].toString(),
                              'media_type': type,
                              'title': selected!['title'].toString(),
                            });
                            if (selected!['poster_preview'] != null) {
                              request.fields['poster_url'] =
                                  selected!['poster_preview'].toString();
                            }
                          }
                          request.files.add(
                            http.MultipartFile.fromBytes(
                              'image',
                              localPosterBytes!,
                              filename: localPoster!.name,
                            ),
                          );
                          final streamed = await request.send();
                          response = await http.Response.fromStream(streamed);
                        } else {
                          response = await http.post(
                            Uri.parse(
                              '${widget.baseUrl}/media/$id/override-metadata',
                            ),
                            headers: {'Content-Type': 'application/json'},
                            body: jsonEncode({
                              'tmdb_id': selected!['tmdb_id'],
                              'media_type': type,
                              'title': selected!['title'],
                              'poster_url': selected!['poster_preview'],
                            }),
                          );
                        }
                        if (response.statusCode != 200) {
                          throw Exception(
                            'Server returned ${response.statusCode}: ${response.body}',
                          );
                        }
                        final result =
                            jsonDecode(response.body) as Map<String, dynamic>;
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (!mounted) return;
                        setState(() {
                          if (selected != null) {
                            item['title'] = selected!['title'];
                            item['year'] = int.tryParse('${selected!['year']}');
                          }
                          item['poster_version'] = result['poster_version'];
                        });
                        await _loadData();
                      } catch (e) {
                        setModalState(() {
                          saving = false;
                          error = 'Could not save metadata: $e';
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Apply'),
            ),
          ],
        ),
      ),
    );
  }

  void _showRenameDialog() {
    final ctrl = TextEditingController(text: item['title'] ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: const Text('Rename Display Title (Disk Untouched)'),
        content: TextField(controller: ctrl),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final newTitle = ctrl.text.trim();
              Navigator.pop(ctx);
              if (newTitle.isEmpty) return;
              await http.post(
                Uri.parse('${widget.baseUrl}/media/${item['id']}/flags'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({'title': newTitle}),
              );
              setState(() => item['title'] = newTitle);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  /// Date picker followed immediately by time picker; saves full ISO datetime.
  void _setReminder() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (pickedDate == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (pickedTime == null || !mounted) return;
    final dt = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );
    final iso = dt.toIso8601String();
    final messenger = ScaffoldMessenger.of(context);
    await http.post(
      Uri.parse('${widget.baseUrl}/media/${item['id']}/flags'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'reminder_at': iso, 'in_watchlist': 1}),
    );
    if (!mounted) return;
    setState(() {
      item['reminder_at'] = iso;
      item['in_watchlist'] = 1;
    });
    messenger.showSnackBar(
      SnackBar(content: Text('Reminder set for ${dt.toLocal()}')),
    );
  }

  Future<void> _removeReminder() async {
    final response = await http.delete(
      Uri.parse('${widget.baseUrl}/media/${item['id']}/reminder'),
    );
    if (response.statusCode != 200) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not remove reminder (${response.statusCode}).',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => item['reminder_at'] = null);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Reminder removed')));
  }

  void _playFile(Map<String, dynamic> f, {bool startFromBeginning = false}) {
    if (item['is_online'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Drive ${item['drive_letter']}: is disconnected.'),
        ),
      );
      return;
    }
    final file = startFromBeginning ? {...f, 'position_sec': 0} : f;
    openPlayerWithPlaylist(
      context,
      baseUrl: widget.baseUrl,
      item: item,
      files: files,
      file: file,
    ).then((_) => _loadData());
  }

  Future<void> _openInVlc(Map<String, dynamic> f) async {
    try {
      final res = await http.post(
        Uri.parse('${widget.baseUrl}/files/${f['id']}/open-vlc'),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res.statusCode == 200
                  ? 'Opened in VLC'
                  : 'VLC not found on this machine',
            ),
          ),
        );
      }
    } catch (_) {}
  }

  void _showFileInfo(Map<String, dynamic> f) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: const Text('File Info'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Raw filename:',
              style: TextStyle(color: mbP.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 4),
            SelectableText(
              f['raw_filename'] ?? '',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            Text(
              'Drive: ${item['drive_letter']}:',
              style: TextStyle(color: mbP.textSecondary, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isSeries = item['media_type'] == 'series';
    final bool isMusic = item['media_type'] == 'music';
    final genres = List<String>.from(item['genres'] ?? []);
    final tags = List<String>.from(item['tags'] ?? []);
    final studios = List<String>.from(item['studios'] ?? []);
    final cast = List<Map<String, dynamic>>.from(item['cast_json'] ?? []);
    final seasonPosters = Map<String, dynamic>.from(
      item['season_posters_json'] ?? {},
    );

    // Group episodes by season number
    final seasons = <int, List<dynamic>>{};
    for (final f in files) {
      final s = (f['season'] as num?)?.toInt() ?? 1;
      seasons.putIfAbsent(s, () => []).add(f);
    }
    final activeFiles = isSeries ? (seasons[selectedSeason] ?? files) : files;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: kBgColor,
        title: SelectableText(item['title'] ?? ''),
        actions: [
          if ((item['reminder_at'] ?? '').toString().isNotEmpty)
            TextButton.icon(
              onPressed: _removeReminder,
              icon: const Icon(Icons.notifications_off_outlined),
              label: const Text('Remove Reminder'),
            )
          else
            IconButton(
              tooltip: 'Set Watch Reminder',
              icon: const Icon(Icons.notifications_active_outlined),
              onPressed: _setReminder,
            ),
          IconButton(
            tooltip: 'Rename Display Title',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _showRenameDialog,
          ),
          if (!isMusic)
            TextButton.icon(
              onPressed: _showFixMatchDialog,
              icon: Icon(Icons.auto_fix_high, color: kPrimaryColor, size: 18),
              label: Text(
                'Edit Match / Change Poster',
                style: TextStyle(color: kPrimaryColor),
              ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Top Poster + Metadata Grid
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 160,
                  height: 240,
                  child: Image.network(
                    '${widget.baseUrl}/poster/${item['id']}?v=${item['poster_version'] ?? 0}',
                    fit: BoxFit.cover,
                    cacheWidth: 480,
                    cacheHeight: 720,
                    errorBuilder: (_, _, _) => ArtFallback(isMusic: isMusic),
                  ),
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      item['title'] ?? '',
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if ((item['parental_rating'] ?? '')
                            .toString()
                            .isNotEmpty)
                          _BadgeChip(label: item['parental_rating']),
                        if (item['year'] != null)
                          _BadgeChip(label: '${item['year']}'),
                        if ((item['rating'] ?? 0) > 0)
                          _BadgeChip(
                            label: '★ ${item['rating']}',
                            highlight: true,
                          ),
                        if (((item['runtime_min'] ?? 0) as num) > 0)
                          _BadgeChip(label: '${item['runtime_min']} min'),
                        if (((item['episode_count'] ?? 0) as num) > 0)
                          _BadgeChip(
                            label: '${item['episode_count']} episodes',
                          ),
                        _BadgeChip(label: 'Drive ${item['drive_letter']}:'),
                        if ((item['country'] ?? '').toString().isNotEmpty)
                          _BadgeChip(label: item['country']),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (genres.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: genres
                            .map(
                              (g) => ActionChip(
                                label: Text(g),
                                backgroundColor: kSurfaceColor,
                                onPressed: () =>
                                    widget.onFilterSelected(genre: g),
                              ),
                            )
                            .toList(),
                      ),
                    const SizedBox(height: 12),
                    if ((item['overview'] ?? '').toString().isNotEmpty)
                      SelectableText(
                        item['overview'],
                        style: TextStyle(
                          color: mbP.textSecondary,
                          height: 1.45,
                        ),
                      ),
                    if (item['release_date'] != null &&
                        item['release_date'].toString().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Released: ${item['release_date']}',
                        style: TextStyle(
                          color: mbP.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    if (item['collection_name'] != null) ...[
                      const SizedBox(height: 12),
                      ActionChip(
                        avatar: Icon(
                          Icons.collections_bookmark,
                          color: kPrimaryColor,
                          size: 18,
                        ),
                        label: Text('Franchise: ${item['collection_name']}'),
                        onPressed: () => widget.onFilterSelected(
                          collection: item['collection_name'],
                        ),
                      ),
                    ],
                    if (franchiseStatus.isNotEmpty ||
                        missingCompanions.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        [
                          if (franchiseStatus.isNotEmpty) franchiseStatus,
                          if (missingCompanions.isNotEmpty)
                            'Missing companion: ${missingCompanions.join(', ')}',
                        ].join(' • '),
                        style: TextStyle(
                          color: mbP.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          // PhonoFilm Tags Row
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'TAGS',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.2,
                color: mbP.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              tags.join(', '),
              style: TextStyle(color: mbP.textSecondary, fontSize: 13),
            ),
          ],

          // Season zero is reserved for anime OVAs and specials.
          if (isSeries && seasons.isNotEmpty) ...[
            const SizedBox(height: 24),
            const Text(
              'Seasons',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            HorizontalScrollControls(
              child: SizedBox(
                height: 165,
                child: ListView(
                  primary: true,
                  scrollDirection: Axis.horizontal,
                  children: seasons.entries.map((entry) {
                    final sNum = entry.key;
                    final isSel = sNum == selectedSeason;
                    final hasSArt = seasonPosters.containsKey('$sNum');
                    return GestureDetector(
                      onTap: () => setState(() => selectedSeason = sNum),
                      child: Container(
                        width: 115,
                        margin: const EdgeInsets.only(right: 12),
                        decoration: BoxDecoration(
                          color: kCardColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSel ? kPrimaryColor : mbP.border,
                            width: isSel ? 2 : 1,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Expanded(
                              child: Image.network(
                                hasSArt
                                    ? '${widget.baseUrl}/poster/${item['id']}?season=$sNum&v=${item['poster_version'] ?? 0}'
                                    : '${widget.baseUrl}/poster/${item['id']}?v=${item['poster_version'] ?? 0}',
                                fit: BoxFit.cover,
                                width: double.infinity,
                                cacheWidth: 230,
                                cacheHeight: 330,
                                errorBuilder: (_, _, _) =>
                                    const ArtFallback(isMusic: false),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(6),
                              child: Text(
                                '${sNum == 0 ? 'Specials' : 'Season $sNum'} (${entry.value.length})',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: isSel
                                      ? kPrimaryColor
                                      : mbP.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],

          // Episodes / Tracks / Movie File List (Grid or List)
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(
                  isMusic
                      ? 'Tracks'
                      : (isSeries
                            ? (selectedSeason == 0
                                  ? 'Specials'
                                  : 'Season $selectedSeason Episodes')
                            : 'Playback & Subtitles'),
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (isSeries && seasons.isNotEmpty)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.grid_view, size: 16),
                      label: Text('Grid'),
                    ),
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.view_list, size: 16),
                      label: Text('List'),
                    ),
                  ],
                  selected: {episodeGrid},
                  onSelectionChanged: (s) =>
                      setState(() => episodeGrid = s.first),
                  style: SegmentedButton.styleFrom(
                    selectedBackgroundColor: kPrimaryColor,
                    selectedForegroundColor: Colors.white,
                  ),
                ),
            ],
          ),
          Divider(color: mbP.border),
          if (loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(),
              ),
            )
          else if (episodeGrid && isSeries)
            _EpisodeGrid(
              files: activeFiles,
              baseUrl: widget.baseUrl,
              backdropFallback:
                  '${widget.baseUrl}/poster/${item['id']}?backdrop=true&v=${item['poster_version'] ?? 0}',
              onPlay: _playFile,
              onInfo: _showFileInfo,
              onVlc: _openInVlc,
            )
          else
            ...activeFiles.map((f) {
              final pos = (f['position_sec'] as num?)?.toDouble() ?? 0;
              final watched = (f['is_watched'] ?? 0) == 1;
              final subs = List<String>.from(f['subtitles'] ?? []);
              final epTitle = (f['episode_title'] ?? '').toString();
              return Card(
                color: kSurfaceColor,
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: Icon(
                    isMusic
                        ? Icons.music_note
                        : (watched
                              ? Icons.check_circle
                              : Icons.play_circle_fill),
                    color: watched ? const Color(0xFF34D399) : kPrimaryColor,
                  ),
                  title: Text(
                    isMusic
                        ? '${f['track_or_ep']}. ${f['title']}'
                        : (epTitle.isNotEmpty ? epTitle : f['title']),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    [
                      if (isMusic && (f['artist'] ?? '').toString().isNotEmpty)
                        f['artist'],
                      if (!isMusic) 'File: ${f['raw_filename']}',
                      if (pos > 15 && !watched)
                        'Resume at ${(pos / 60).floor()}m',
                      if (subs.isNotEmpty) 'Subs: ${subs.length}',
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: mbP.textSecondary),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Open in VLC',
                        icon: const Icon(Icons.open_in_new, size: 18),
                        onPressed: () => _openInVlc(f),
                      ),
                      if (pos > 15)
                        TextButton(
                          onPressed: () =>
                              _playFile(f, startFromBeginning: true),
                          child: const Text('Restart'),
                        ),
                    ],
                  ),
                  onTap: () => _playFile(f),
                ),
              );
            }),

          // Director, Studios & Actors (PhonoFilm Layout — All Clickable)
          if ((item['director'] ?? '').toString().isNotEmpty ||
              studios.isNotEmpty) ...[
            const SizedBox(height: 24),
            Wrap(
              spacing: 24,
              runSpacing: 16,
              children: [
                if ((item['director'] ?? '').toString().isNotEmpty)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '| Director',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ActionChip(
                        avatar: Icon(
                          Icons.movie_creation,
                          size: 16,
                          color: kPrimaryColor,
                        ),
                        label: Text(item['director']),
                        backgroundColor: kSurfaceColor,
                        onPressed: () => widget.onFilterSelected(
                          person: item['director'].split(',').first.trim(),
                        ),
                      ),
                    ],
                  ),
                if (studios.isNotEmpty)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '| Studios',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: studios
                            .map(
                              (s) => ActionChip(
                                avatar: Icon(
                                  Icons.business,
                                  size: 15,
                                  color: kPrimaryColor,
                                ),
                                label: Text(s),
                                backgroundColor: kSurfaceColor,
                                onPressed: () =>
                                    widget.onFilterSelected(studio: s),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                  ),
              ],
            ),
          ],

          if (cast.isNotEmpty) ...[
            const SizedBox(height: 24),
            const Text(
              '| Actors',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 10),
            HorizontalScrollControls(
              child: SizedBox(
                height: 155,
                child: ListView.separated(
                  primary: true,
                  scrollDirection: Axis.horizontal,
                  itemCount: cast.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final actor = cast[i];
                    return GestureDetector(
                      onTap: () =>
                          widget.onFilterSelected(person: actor['name']),
                      child: SizedBox(
                        width: 100,
                        child: Column(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                width: 96,
                                height: 110,
                                color: kCardColor,
                                child: actor['profile'] != null
                                    ? Image.network(
                                        actor['profile'],
                                        fit: BoxFit.cover,
                                        cacheWidth: 192,
                                        cacheHeight: 220,
                                      )
                                    : Icon(
                                        Icons.person,
                                        size: 40,
                                        color: mbP.textSecondary.withValues(
                                          alpha: 0.4,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              actor['name'] ?? '',
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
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

          // Franchise Watch Order (from /media/{id}/watch-order)
          if (watchOrder.length > 1) ...[
            const SizedBox(height: 26),
            Row(
              children: [
                Text(
                  'Watch Order',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                    color: mbP.textPrimary,
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: kPrimaryColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${watchOrder.length} titles',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: kPrimaryColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            HorizontalScrollControls(
              child: SizedBox(
                height: 208,
                child: ListView.separated(
                  primary: true,
                  scrollDirection: Axis.horizontal,
                  itemCount: watchOrder.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final w = watchOrder[i] as Map<String, dynamic>;
                    final isCurrent = w['is_current'] == true;
                    final kind = (w['kind'] ?? '').toString();
                    final kindLabel = kind == 'movie'
                        ? 'Movie'
                        : kind == 'special'
                        ? 'Special'
                        : 'Series';
                    return GestureDetector(
                      onTap: () => Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MediaDetailScreen(
                            item: w,
                            baseUrl: widget.baseUrl,
                            onFilterSelected: widget.onFilterSelected,
                          ),
                        ),
                      ),
                      child: Container(
                        width: 122,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: kSurfaceColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isCurrent ? kPrimaryColor : mbP.border,
                            width: isCurrent ? 2 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.network(
                                      '${widget.baseUrl}/poster/${w['id']}?v=${w['poster_version'] ?? 0}',
                                      fit: BoxFit.cover,
                                      cacheWidth: 244,
                                      cacheHeight: 366,
                                      errorBuilder: (_, _, _) =>
                                          const ArtFallback(isMusic: false),
                                    ),
                                    Positioned(
                                      top: 4,
                                      left: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: kPrimaryColor,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: Text(
                                          '${i + 1}',
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.white,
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
                              w['title'] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: mbP.textPrimary,
                              ),
                            ),
                            Text(
                              isCurrent
                                  ? 'This title  -  $kindLabel'
                                  : kindLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: isCurrent
                                    ? kPrimaryColor
                                    : mbP.textSecondary,
                                fontWeight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w400,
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

          // "More Like This" Similar Suggestions
          if (similar.isNotEmpty) ...[
            const SizedBox(height: 26),
            const Text(
              'More Like This',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            HorizontalScrollControls(
              child: SizedBox(
                height: 210,
                child: ListView.separated(
                  primary: true,
                  scrollDirection: Axis.horizontal,
                  itemCount: similar.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final sim = similar[i];
                    return GestureDetector(
                      onTap: () => Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MediaDetailScreen(
                            item: sim,
                            baseUrl: widget.baseUrl,
                            onFilterSelected: widget.onFilterSelected,
                          ),
                        ),
                      ),
                      child: SizedBox(
                        width: 125,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.network(
                                  '${widget.baseUrl}/poster/${sim['id']}?v=${sim['poster_version'] ?? 0}',
                                  fit: BoxFit.cover,
                                  width: double.infinity,
                                  cacheWidth: 375,
                                  cacheHeight: 560,
                                  errorBuilder: (_, _, _) =>
                                      const ArtFallback(isMusic: false),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              sim['title'] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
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
        ],
      ),
    );
  }
}

/// Episode grid cards with TMDB stills, episode titles, synopses and progress.
class _EpisodeGrid extends StatelessWidget {
  final List<dynamic> files;
  final String baseUrl;
  final String backdropFallback;
  final void Function(Map<String, dynamic> f) onPlay;
  final void Function(Map<String, dynamic> f) onInfo;
  final void Function(Map<String, dynamic> f) onVlc;

  const _EpisodeGrid({
    required this.files,
    required this.baseUrl,
    required this.backdropFallback,
    required this.onPlay,
    required this.onInfo,
    required this.onVlc,
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 280,
        mainAxisExtent: 198,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: files.length,
      itemBuilder: (_, i) {
        final f = files[i];
        final epNum = (f['track_or_ep'] as num?)?.toInt() ?? (i + 1);
        final pos = (f['position_sec'] as num?)?.toDouble() ?? 0;
        final dur = (f['duration_sec'] as num?)?.toDouble() ?? 0;
        final watched = (f['is_watched'] ?? 0) == 1;
        final hasStill =
            f['still_path'] != null && f['still_path'].toString().isNotEmpty;
        final epTitle = (f['episode_title'] ?? '').toString();
        final overview = (f['episode_overview'] ?? '').toString();

        return InkWell(
          onTap: () => onPlay(f),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(
              color: kSurfaceColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: mbP.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Still image with progress + quick actions
                SizedBox(
                  height: 92,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        hasStill
                            ? '$baseUrl/still/${f['id']}'
                            : backdropFallback,
                        fit: BoxFit.cover,
                        cacheWidth: 460,
                        cacheHeight: 184,
                        errorBuilder: (_, _, _) =>
                            const ArtFallback(isMusic: false),
                      ),
                      if (dur > 0 && pos > 5 && !watched)
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 6,
                          child: LinearProgressIndicator(
                            value: (pos / dur).clamp(0.0, 1.0),
                            backgroundColor: Colors.white24,
                            color: kPrimaryColor,
                            minHeight: 3,
                          ),
                        ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Row(
                          children: [
                            if (watched)
                              const Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(
                                  Icons.check_circle,
                                  color: Colors.greenAccent,
                                  size: 18,
                                ),
                              )
                            else
                              _MiniAction(
                                icon: Icons.play_arrow_rounded,
                                tooltip: 'Preview Scene',
                                onTap: () => onPlay(f),
                              ),
                            _MiniAction(
                              icon: Icons.open_in_new,
                              tooltip: 'Open in VLC',
                              onTap: () => onVlc(f),
                            ),
                            _MiniAction(
                              icon: Icons.info_outline,
                              tooltip: 'File Info',
                              onTap: () => onInfo(f),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'E${epNum.toString().padLeft(2, '0')} • ${epTitle.isNotEmpty ? epTitle : f['title']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                          color: mbP.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        overview.isNotEmpty
                            ? overview
                            : 'No synopsis cached yet. Run Sync Metadata when online.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mbP.textSecondary,
                          fontSize: 10.5,
                          height: 1.3,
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
    );
  }
}

class _MiniAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _MiniAction({
    required this.icon,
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
          margin: const EdgeInsets.only(left: 4),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.65),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 14, color: Colors.white),
        ),
      ),
    );
  }
}

class _BadgeChip extends StatelessWidget {
  final String label;
  final bool highlight;
  const _BadgeChip({required this.label, this.highlight = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlight ? kGoldColor.withValues(alpha: 0.18) : kSurfaceColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: highlight ? kGoldColor : mbP.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: highlight ? kGoldColor : mbP.textPrimary,
        ),
      ),
    );
  }
}
