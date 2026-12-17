import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'theme.dart';

class FranchisesScreen extends StatefulWidget {
  final String baseUrl;
  final ValueChanged<Map<String, dynamic>> onOpenDetails;

  const FranchisesScreen({
    super.key,
    required this.baseUrl,
    required this.onOpenDetails,
  });

  @override
  State<FranchisesScreen> createState() => _FranchisesScreenState();
}

class _FranchisesScreenState extends State<FranchisesScreen> {
  List<dynamic> franchises = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await http
          .get(Uri.parse('${widget.baseUrl}/franchises'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }
      if (!mounted) return;
      setState(() {
        franchises = jsonDecode(response.body) as List<dynamic>;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = 'Unable to load franchises: $e';
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Center(child: CircularProgressIndicator(color: kPrimaryColor));
    }
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (franchises.isEmpty) {
      return Center(
        child: Text(
          'No verified collections yet. Sync metadata to discover franchises.',
          textAlign: TextAlign.center,
          style: TextStyle(color: mbP.textSecondary),
        ),
      );
    }

    return RefreshIndicator(
      color: kPrimaryColor,
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.maxWidth / 300)
              .floor()
              .clamp(1, 5)
              .toInt();
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Text(
                        'Franchises & Collections',
                        style: TextStyle(
                          color: mbP.textPrimary,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: () => _editFranchise(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('+ Add / Edit Franchise'),
                      ),
                      const SizedBox(width: 14),
                      Text(
                        '${franchises.length} collections',
                        style: TextStyle(color: mbP.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 30),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                    mainAxisExtent: 295,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final franchise = franchises[index] as Map<String, dynamic>;
                    return _FranchiseCard(
                      franchise: franchise,
                      baseUrl: widget.baseUrl,
                      onTap: () => _showEntries(franchise),
                      onEdit: () => _editFranchise(franchise),
                    );
                  }, childCount: franchises.length),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _editFranchise([Map<String, dynamic>? franchise]) async {
    final titleController = TextEditingController(
      text: franchise?['title']?.toString() ?? '',
    );
    final entries = (franchise?['entries'] as List<dynamic>? ?? [])
        .map(
          (entry) => <String, dynamic>{
            ...(entry as Map<String, dynamic>),
            '_editorKey': Object(),
          },
        )
        .toList();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: kSurfaceColor,
          title: Text(franchise == null ? 'Add Franchise' : 'Edit Franchise'),
          content: SizedBox(
            width: 760,
            height: 600,
            child: Column(
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(
                    labelText: 'Franchise title',
                  ),
                  autofocus: true,
                  onChanged: (_) => setDialogState(() {}),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      '${entries.length} ordered titles',
                      style: TextStyle(color: mbP.textSecondary),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () => setDialogState(
                        () => entries.add({
                          '_editorKey': Object(),
                          'title': '',
                          'year': null,
                          'media_type': 'movie',
                          'owned': false,
                          'aliases': <String>[],
                        }),
                      ),
                      icon: const Icon(Icons.add),
                      label: const Text('Add title'),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView.separated(
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => Divider(color: mbP.border),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return Row(
                        key: ValueKey(entry['_editorKey']),
                        children: [
                          Checkbox(
                            value: entry['owned'] == true,
                            onChanged: (value) => setDialogState(
                              () => entry['owned'] = value == true,
                            ),
                          ),
                          Expanded(
                            flex: 5,
                            child: TextFormField(
                              initialValue: entry['title']?.toString() ?? '',
                              decoration: const InputDecoration(
                                labelText: 'Title',
                                isDense: true,
                              ),
                              onChanged: (value) => entry['title'] = value,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 86,
                            child: TextFormField(
                              initialValue: entry['year']?.toString() ?? '',
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Year',
                                isDense: true,
                              ),
                              onChanged: (value) {
                                entry['year'] = int.tryParse(value);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 112,
                            child: DropdownButtonFormField<String>(
                              initialValue: entry['media_type'] == 'tv'
                                  ? 'tv'
                                  : 'movie',
                              decoration: const InputDecoration(
                                labelText: 'Type',
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'movie',
                                  child: Text('Movie'),
                                ),
                                DropdownMenuItem(
                                  value: 'tv',
                                  child: Text('Series'),
                                ),
                              ],
                              onChanged: (value) => setDialogState(
                                () => entry['media_type'] = value,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove title',
                            onPressed: () =>
                                setDialogState(() => entries.removeAt(index)),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (franchise != null)
              TextButton.icon(
                onPressed: () => Navigator.pop(dialogContext, false),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete'),
                style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, null),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: titleController.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final title = titleController.text.trim();
    titleController.dispose();

    if (!mounted || saved == null) return;
    if (saved == false) {
      await _deleteFranchise(franchise!);
      return;
    }

    final payload = {
      'title': title,
      'entries': entries.map((entry) {
        final clean = Map<String, dynamic>.from(entry)..remove('_editorKey');
        return clean;
      }).toList(),
    };
    try {
      final uri = franchise == null
          ? Uri.parse('${widget.baseUrl}/franchises')
          : Uri.parse(
              '${widget.baseUrl}/franchises/${Uri.encodeComponent(franchise['id'].toString())}',
            );
      final response = franchise == null
          ? await http.post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(payload),
            )
          : await http.put(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(payload),
            );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Server returned ${response.statusCode}: ${response.body}',
        );
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Unable to save franchise: $e')));
    }
  }

  Future<void> _deleteFranchise(Map<String, dynamic> franchise) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: const Text('Delete franchise?'),
        content: Text('Remove "${franchise['title']}" and its custom entries?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final response = await http.delete(
        Uri.parse(
          '${widget.baseUrl}/franchises/${Uri.encodeComponent(franchise['id'].toString())}',
        ),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Server returned ${response.statusCode}: ${response.body}',
        );
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Unable to delete franchise: $e')));
    }
  }

  void _showEntries(Map<String, dynamic> franchise) {
    final entries = franchise['entries'] as List<dynamic>? ?? [];
    final missing = franchise['missing_titles'] as List<dynamic>? ?? [];
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: Text(franchise['title']?.toString() ?? 'Collection'),
        content: SizedBox(
          width: 520,
          height: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${franchise['owned_count'] ?? 0}/${franchise['total_count'] ?? 0} owned'
                '${missing.isNotEmpty ? ' • Missing: ${missing.join(', ')}' : ''}',
                style: TextStyle(color: mbP.textSecondary),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => Divider(color: mbP.border),
                  itemBuilder: (_, index) {
                    final entry = entries[index] as Map<String, dynamic>;
                    final owned = entry['owned'] == true;
                    final year =
                        entry['year_label']?.toString().isNotEmpty == true
                        ? entry['year_label'].toString()
                        : entry['year']?.toString();
                    final mediaItem = entry['media_item'];
                    return InkWell(
                      onTap: () {
                        if (owned && mediaItem is Map<String, dynamic>) {
                          Navigator.pop(dialogContext);
                          widget.onOpenDetails(mediaItem);
                        } else {
                          _showMissingPreview(entry);
                        }
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        children: [
                          _EntryPoster(
                            entry: entry,
                            baseUrl: widget.baseUrl,
                            width: 42,
                            height: 62,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry['title']?.toString() ?? 'Untitled',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (year != null) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    year,
                                    style: TextStyle(
                                      color: mbP.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (owned && mediaItem is! Map<String, dynamic>)
                            Tooltip(
                              message: 'Not indexed in the scanned library',
                              child: Icon(
                                Icons.warning_amber_rounded,
                                size: 18,
                                color: kGoldColor,
                              ),
                            ),
                          Chip(
                            label: Text(owned ? 'Owned' : 'Missing'),
                            avatar: Icon(
                              owned
                                  ? Icons.check_circle
                                  : Icons.add_circle_outline,
                              size: 16,
                            ),
                            backgroundColor: owned
                                ? const Color(
                                    0xFF34D399,
                                  ).withValues(alpha: 0.14)
                                : kGoldColor.withValues(alpha: 0.14),
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _showMissingPreview(Map<String, dynamic> entry) {
    final year = entry['year_label']?.toString().isNotEmpty == true
        ? entry['year_label'].toString()
        : entry['year']?.toString() ?? '';
    final overview = entry['overview']?.toString().trim() ?? '';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: kSurfaceColor,
      builder: (context) => SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _EntryPoster(
                    entry: {...entry, 'owned': false, 'media_id': null},
                    baseUrl: widget.baseUrl,
                    width: 132,
                    height: 198,
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry['title']?.toString() ?? 'Untitled',
                          style: TextStyle(
                            color: mbP.textPrimary,
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (year.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            year,
                            style: TextStyle(color: mbP.textSecondary),
                          ),
                        ],
                        const SizedBox(height: 12),
                        const Chip(
                          label: Text('Missing from library'),
                          avatar: Icon(Icons.remove_circle_outline, size: 16),
                          visualDensity: VisualDensity.compact,
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 140,
                          child: SingleChildScrollView(
                            child: SelectableText(
                              overview.isEmpty
                                  ? 'Overview is not available yet.'
                                  : overview,
                              style: TextStyle(
                                color: mbP.textSecondary,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FranchiseCard extends StatelessWidget {
  final Map<String, dynamic> franchise;
  final String baseUrl;
  final VoidCallback onTap;
  final VoidCallback onEdit;

  const _FranchiseCard({
    required this.franchise,
    required this.baseUrl,
    required this.onTap,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final entries = franchise['entries'] as List<dynamic>? ?? [];
    final owned = (franchise['owned_count'] as num?)?.toInt() ?? 0;
    final total = (franchise['total_count'] as num?)?.toInt() ?? 0;
    final start = franchise['start_year']?.toString();
    final end = franchise['end_year']?.toString();
    final yearSpan = start == null
        ? 'Release years unavailable'
        : start == end
        ? start
        : '$start–${end ?? start}';

    return Material(
      color: kSurfaceColor,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: mbP.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final shown = entries.take(5).toList();
                    const posterWidth = 72.0;
                    const posterHeight = 108.0;
                    return Stack(
                      clipBehavior: Clip.hardEdge,
                      children: [
                        for (var i = 0; i < shown.length; i++)
                          Positioned(
                            left:
                                (constraints.maxWidth - posterWidth) / 2 +
                                (i - (shown.length - 1) / 2) * 28,
                            top: 8 + (i.isOdd ? 4 : 0),
                            child: Transform.rotate(
                              angle: (i - (shown.length - 1) / 2) * 0.065,
                              child: _EntryPoster(
                                entry: shown[i] as Map<String, dynamic>,
                                baseUrl: baseUrl,
                                width: posterWidth,
                                height: posterHeight,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      franchise['title']?.toString() ?? 'Collection',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: mbP.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit franchise',
                    visualDensity: VisualDensity.compact,
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 17),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$total titles • $yearSpan',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: mbP.textSecondary,
                      ),
                    ),
                  ),
                  Text(
                    '$owned/$total owned',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: owned == total
                          ? const Color(0xFF34D399)
                          : kGoldColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: total == 0 ? 0 : owned / total,
                  minHeight: 6,
                  backgroundColor: mbP.border,
                  color: owned == total
                      ? const Color(0xFF34D399)
                      : kPrimaryColor,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '${(franchise['missing_titles'] as List<dynamic>? ?? []).length} missing • View titles',
                style: TextStyle(fontSize: 10.5, color: mbP.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryPoster extends StatelessWidget {
  final Map<String, dynamic> entry;
  final String baseUrl;
  final double width;
  final double height;

  const _EntryPoster({
    required this.entry,
    required this.baseUrl,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final owned = entry['owned'] == true;
    final mediaId = entry['media_id'];
    final imageUrl = owned && mediaId != null
        ? '$baseUrl/poster/$mediaId?v=${entry['poster_version'] ?? 0}'
        : _imageUrl(entry['poster_preview']?.toString() ?? '');
    final fallback = Container(
      color: kCardColor,
      child: Icon(
        Icons.local_movies_outlined,
        color: mbP.textSecondary,
        size: 24,
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imageUrl.isNotEmpty)
              Image.network(
                imageUrl,
                fit: BoxFit.cover,
                cacheWidth: 140,
                cacheHeight: 210,
                loadingBuilder: (context, child, progress) => progress == null
                    ? child
                    : const ColoredBox(color: Color(0xFF151515)),
                errorBuilder: (_, _, _) => fallback,
              )
            else
              fallback,
            if (!owned) ColoredBox(color: Colors.black.withValues(alpha: 0.55)),
            Positioned(
              right: 4,
              top: 4,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: owned ? 5 : 6,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: owned
                      ? const Color(0xFF087F5B)
                      : Colors.black.withValues(alpha: 0.82),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: owned
                    ? const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 12,
                      )
                    : const Text(
                        'MISSING',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 7,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _imageUrl(String value) {
    if (value.isEmpty ||
        value.startsWith('http://') ||
        value.startsWith('https://')) {
      return value;
    }
    return '$baseUrl$value';
  }
}
