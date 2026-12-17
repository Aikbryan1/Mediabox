import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'local_media_screen.dart';
import 'theme.dart';

/// Settings: three stacked cards from the Figma frame —
///  1. Appearance & Navigation (Dark/Light + Expanded/Collapsed/Top-Bar)
///  2. Library Paths & Metadata Sync (extra roots, Rescan, Sync)
///  3. Smart Duplicate Detection (drive-side-by-side groups, Keep Best /
///     Delete Duplicate)
class SettingsScreen extends StatefulWidget {
  final String baseUrl;
  final Future<void> Function(String url) onServerUrlChanged;
  const SettingsScreen({
    super.key,
    required this.baseUrl,
    required this.onServerUrlChanged,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Map<String, dynamic> config = {};
  List<dynamic> dupGroups = [];
  bool dupsLoading = true;
  bool rescanning = false;
  bool syncing = false;
  int syncRemaining = 0;
  Timer? _syncPoll;
  List<String> extraRoots = [];
  late final TextEditingController _serverUrlController;
  bool savingServerUrl = false;

  @override
  void initState() {
    super.initState();
    _serverUrlController = TextEditingController(text: widget.baseUrl);
    _loadConfig();
    _loadDuplicates();
    _pollSync();
    _syncPoll = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _pollSync(),
    );
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baseUrl != widget.baseUrl &&
        _serverUrlController.text == oldWidget.baseUrl) {
      _serverUrlController.text = widget.baseUrl;
    }
  }

  @override
  void dispose() {
    _syncPoll?.cancel();
    _serverUrlController.dispose();
    super.dispose();
  }

  Future<void> _saveServerUrl() async {
    final value = _serverUrlController.text.trim().replaceAll(RegExp(r'/+$'), '');
    final parsed = Uri.tryParse(value);
    if (parsed == null ||
        !{'http', 'https'}.contains(parsed.scheme) ||
        parsed.host.isEmpty ||
        parsed.hasQuery ||
        parsed.hasFragment) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid server URL, e.g. http://192.168.1.20:8000'),
        ),
      );
      return;
    }
    setState(() => savingServerUrl = true);
    try {
      await widget.onServerUrlChanged(value);
      final response = await http
          .get(Uri.parse('$value/health'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connected to Mediabox server.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not reach this server: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => savingServerUrl = false);
    }
  }

  Future<void> _loadConfig() async {
    try {
      final res = await http
          .get(Uri.parse('${widget.baseUrl}/config'))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200 && mounted) {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          config = (body['config'] as Map<String, dynamic>? ?? {});
          extraRoots = (config['extra_roots'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _patchConfig(Map<String, dynamic> patch) async {
    setState(() => config.addAll(patch));
    try {
      await http.post(
        Uri.parse('${widget.baseUrl}/config'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(patch),
      );
    } catch (_) {}
  }

  Future<void> _pollSync() async {
    try {
      final res = await http
          .get(Uri.parse('${widget.baseUrl}/sync-status'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200 && mounted) {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          syncing = body['running'] == true;
          syncRemaining = (body['remaining'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  Future<void> _rescan() async {
    setState(() => rescanning = true);
    try {
      await http
          .post(Uri.parse('${widget.baseUrl}/rescan'))
          .timeout(const Duration(seconds: 60));
    } catch (_) {}
    if (mounted) {
      setState(() => rescanning = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Rescan finished.')),
      );
    }
  }

  Future<void> _syncMetadata() async {
    try {
      await http
          .post(Uri.parse('${widget.baseUrl}/sync-metadata'))
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
    _pollSync();
  }

  Future<void> _addRoot() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: const Text('Add Library Path'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: r'D:\Media',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty && mounted) {
      final next = [...extraRoots, ctrl.text.trim()];
      setState(() => extraRoots = next);
      await _patchConfig({'extra_roots': next});
    }
  }

  Future<void> _removeRoot(String path) async {
    final next = extraRoots.where((r) => r != path).toList();
    setState(() => extraRoots = next);
    await _patchConfig({'extra_roots': next});
  }

  Future<void> _loadDuplicates() async {
    try {
      final res = await http
          .get(Uri.parse('${widget.baseUrl}/duplicates'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && mounted) {
        setState(() {
          dupGroups = jsonDecode(res.body) as List<dynamic>;
          dupsLoading = false;
        });
      } else if (mounted) {
        setState(() => dupsLoading = false);
      }
    } catch (_) {
      if (mounted) setState(() => dupsLoading = false);
    }
  }

  Future<void> _keepBest(Map<String, dynamic> group) async {
    final ids = (group['entries'] as List<dynamic>? ?? [])
        .map((e) => (e as Map<String, dynamic>)['file_id'] as int)
        .toList();
    try {
      await http.post(
        Uri.parse('${widget.baseUrl}/duplicates/keep-best'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'file_ids': ids, 'delete_others': true}),
      );
    } catch (_) {}
    _loadDuplicates();
  }

  Future<void> _deleteDuplicate(int fileId) async {
    try {
      await http.delete(
        Uri.parse('${widget.baseUrl}/duplicates/item'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'file_id': fileId, 'delete_from_disk': true}),
      );
    } catch (_) {}
    _loadDuplicates();
  }

  @override
  Widget build(BuildContext context) {
    final ctl = ThemeController.instance;
    return ListenableBuilder(
      listenable: ctl,
      builder: (_, _) => ListView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
        children: [
          _cardTitle('Settings'),
          const SizedBox(height: 16),
          _appearanceCard(ctl),
          const SizedBox(height: 16),
          _connectionCard(),
          if (!kIsWeb && Platform.isAndroid) ...[
            const SizedBox(height: 16),
            _localMediaCard(),
          ],
          const SizedBox(height: 16),
          _pathsCard(),
          const SizedBox(height: 16),
          _duplicatesCard(),
        ],
      ),
    );
  }

  Widget _connectionCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Server Connection'),
          TextField(
            controller: _serverUrlController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Server URL',
              hintText: 'http://192.168.1.20:8000',
              prefixIcon: Icon(Icons.link),
            ),
            onSubmitted: (_) => _saveServerUrl(),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: savingServerUrl ? null : _saveServerUrl,
              icon: savingServerUrl
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined, size: 18),
              label: Text(savingServerUrl ? 'Connecting...' : 'Save & Connect'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _localMediaCard() {
    return _card(
      child: Row(
        children: [
          Icon(LucideIcons.smartphone, size: 20, color: kPrimaryColor),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'On-Device Media',
                  style: TextStyle(
                    color: mbP.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Browse and play local videos and music when the server is offline.',
                  style: TextStyle(color: mbP.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const LocalMediaScreen(),
              ),
            ),
            icon: const Icon(Icons.folder_open_outlined, size: 17),
            label: const Text('Scan Local'),
          ),
        ],
      ),
    );
  }

  Widget _cardTitle(String text) => Text(
        text,
        style: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w900,
          color: mbP.textPrimary,
        ),
      );

  Widget _sectionLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
            color: mbP.textSecondary,
          ),
        ),
      );

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: kCardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: mbP.border),
      ),
      child: child,
    );
  }

  // ------------------------------------------------ 1. Appearance & Nav

  Widget _appearanceCard(ThemeController ctl) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.palette, size: 18, color: kPrimaryColor),
              const SizedBox(width: 10),
              Text(
                'Appearance & Navigation',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: mbP.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _sectionLabel('Theme'),
          _segmented(
            options: const [('dark', 'Dark'), ('light', 'Light')],
            selected: ctl.themeMode,
            onSelect: (v) => ctl.setMode(theme: v),
          ),
          const SizedBox(height: 16),
          _sectionLabel('Navigation Layout'),
          _segmented(
            options: const [
              ('expanded', 'Expanded'),
              ('collapsed', 'Collapsed'),
              ('topBar', 'Top Bar'),
            ],
            selected: ctl.navModeLabel,
            onSelect: (v) => ctl.setMode(
              nav: switch (v) {
                'topBar' => MbNavMode.topBar,
                'collapsed' => MbNavMode.collapsed,
                _ => MbNavMode.expanded,
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _segmented({
    required List<(String, String)> options,
    required String selected,
    required ValueChanged<String> onSelect,
  }) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: mbP.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mbP.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (value, label) in options) ...[
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () => onSelect(value),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: selected == value ? kPrimaryColor : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          selected == value ? FontWeight.w700 : FontWeight.w500,
                      color: selected == value ? Colors.white : mbP.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // --------------------------------------- 2. Library Paths & Sync

  Widget _pathsCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.folderOpen, size: 18, color: kPrimaryColor),
              const SizedBox(width: 10),
              Text(
                'Library Paths & Metadata Sync',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: mbP.textPrimary,
                ),
              ),
              const Spacer(),
              // Inline sync status dot
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: syncing || syncRemaining > 0
                          ? kGoldColor
                          : const Color(0xFF34D399),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    syncing || syncRemaining > 0
                        ? 'Syncing • $syncRemaining left'
                        : '• Synced',
                    style: TextStyle(fontSize: 12, color: mbP.textSecondary),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          _sectionLabel('Extra Scan Roots'),
          if (extraRoots.isEmpty)
            Text(
              'No extra roots — the scanner discovers media on every mounted drive automatically.',
              style: TextStyle(fontSize: 12.5, color: mbP.textSecondary),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final root in extraRoots)
                  InputChip(
                    label: Text(root),
                    labelStyle: TextStyle(
                        fontSize: 12.5, color: mbP.textPrimary),
                    backgroundColor: mbP.surface,
                    onDeleted: () => _removeRoot(root),
                  ),
              ],
            ),
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: _addRoot,
            icon: Icon(LucideIcons.plus, size: 16),
            label: const Text('Add Path'),
          ),
          Divider(color: mbP.border),
          Row(
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: kPrimaryColor,
                  foregroundColor: Colors.white,
                ),
                onPressed: rescanning ? null : _rescan,
                icon: rescanning
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : Icon(LucideIcons.refreshCw, size: 16),
                label: Text(rescanning ? 'Scanning...' : 'Rescan Drives'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: syncing ? null : _syncMetadata,
                icon: Icon(LucideIcons.cloudDownload, size: 16),
                label: const Text('Sync Metadata Now'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ------------------------------------ 3. Smart Duplicate Detection

  Widget _duplicatesCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.copy, size: 18, color: kPrimaryColor),
              const SizedBox(width: 10),
              Text(
                'Smart Duplicate Detection',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: mbP.textPrimary,
                ),
              ),
              const Spacer(),
              Text(
                dupsLoading
                    ? 'Scanning...'
                    : '${dupGroups.length} duplicate group${dupGroups.length == 1 ? '' : 's'}',
                style: TextStyle(fontSize: 12, color: mbP.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (dupsLoading)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: CircularProgressIndicator(color: kPrimaryColor),
              ),
            )
          else if (dupGroups.isEmpty)
            Text(
              'No duplicates found. Every title exists once per drive.',
              style: TextStyle(fontSize: 12.5, color: mbP.textSecondary),
            )
          else
            ...dupGroups.map(_duplicateGroup),
        ],
      ),
    );
  }

  Widget _duplicateGroup(dynamic raw) {
    final group = raw as Map<String, dynamic>;
    final entries =
        (group['entries'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: mbP.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mbP.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  group['label'] ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: mbP.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => _keepBest(group),
                icon: Icon(LucideIcons.badgeCheck, size: 15),
                label: const Text('Keep Best'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Side-by-side drive cards
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final e in entries)
                  _driveCard(e),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _driveCard(Map<String, dynamic> e) {
    final isBest = e['is_best_quality'] == true;
    final online = e['is_online'] != false;
    return Container(
      width: 250,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isBest ? kPrimaryColor : mbP.border,
          width: isBest ? 1.6 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.hardDrive, size: 15, color: mbP.textSecondary),
              const SizedBox(width: 7),
              Text(
                'Drive ${e['drive_letter'] ?? '?'}:',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: mbP.textPrimary,
                ),
              ),
              const Spacer(),
              if (isBest)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: kPrimaryColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'BEST',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: kPrimaryColor,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            e['raw_filename'] ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: mbP.textSecondary),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _metaPill((e['resolution'] ?? '').toString().toUpperCase()),
              const SizedBox(width: 6),
              _metaPill(e['size_label'] ?? ''),
              if (!online) ...[
                const SizedBox(width: 6),
                _metaPill('OFFLINE'),
              ],
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.5)),
                padding: const EdgeInsets.symmetric(vertical: 6),
              ),
              onPressed: online
                  ? () => _deleteDuplicate((e['file_id'] as num).toInt())
                  : null,
              icon: Icon(LucideIcons.trash2, size: 14),
              label: Text('Delete Duplicate',
                  style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaPill(String label) {
    if (label.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: mbP.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: mbP.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: mbP.textSecondary,
        ),
      ),
    );
  }
}
