import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'player_shared.dart';
import 'theme.dart';
import 'video_pip_service.dart';

/// media_kit implementation used on Android and Windows desktop.
class UniversalPlayerScreen extends StatefulWidget {
  final int fileId;
  final String title;
  final String baseUrl;
  final String? fileName;
  final bool isAudio;
  final double startAtSec;
  final List<String> subtitles;
  final List<Map<String, dynamic>> playlist;
  final int currentIndex;

  const UniversalPlayerScreen({
    super.key,
    required this.fileId,
    required this.title,
    required this.baseUrl,
    this.fileName,
    required this.isAudio,
    required this.startAtSec,
    required this.subtitles,
    this.playlist = const [],
    this.currentIndex = 0,
  });

  @override
  State<UniversalPlayerScreen> createState() => _UniversalPlayerScreenState();
}

class _UniversalPlayerScreenState extends State<UniversalPlayerScreen> {
  Player? _player;
  VideoController? _controller;
  Timer? _progressTimer;
  StreamSubscription<void>? _errorSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _completedSub;
  final FocusNode _focusNode = FocusNode();

  late int _fileId;
  late String _title;
  late double _startAtSec;
  late List<String> _subs;
  int _index = 0;

  bool _autoplay = true;
  bool _isFullscreen = false;
  bool _isPlaying = false;
  bool _isMuted = false;
  double _volume = 100;
  final ValueNotifier<double> _positionListenable = ValueNotifier(0);
  final ValueNotifier<double> _durationListenable = ValueNotifier(0);
  double get _positionSec => _positionListenable.value;
  double get _durationSec => _durationListenable.value;
  double playbackRate = 1.0;
  double subOffsetSec = 0.0;
  String? activeSub;
  late List<String> availableSubs;
  String? playerError;

  String get _streamUrl => '${widget.baseUrl}/stream/$_fileId';
  bool get _hasNext => _index < widget.playlist.length - 1;
  bool get _hasPrevious => _index > 0;

  @override
  void initState() {
    super.initState();
    _fileId = widget.fileId;
    _title = widget.title;
    _startAtSec = widget.startAtSec;
    _subs = List<String>.from(widget.subtitles);
    _index = widget.currentIndex;
    if (widget.playlist.isEmpty) {
      _subs = List<String>.from(widget.subtitles);
    }
    availableSubs = List<String>.from(_subs);
    if (availableSubs.isNotEmpty) activeSub = availableSubs.first;

    if (!widget.isAudio) {
      _player = Player();
      _controller = VideoController(_player!);
      _errorSub = _player!.stream.error.listen((e) {
        if (mounted) setState(() => playerError = e);
      });
      _posSub = _player!.stream.position.listen((p) {
        if (mounted) _positionListenable.value = p.inMilliseconds / 1000.0;
      });
      _durSub = _player!.stream.duration.listen((d) {
        if (mounted) _durationListenable.value = d.inMilliseconds / 1000.0;
      });
      _playingSub = _player!.stream.playing.listen((playing) {
        if (mounted) setState(() => _isPlaying = playing);
      });
      _completedSub = _player!.stream.completed.listen((completed) {
        if (completed) _onEnded();
      });
      _openCurrent();
      if (activeSub != null) _attachNativeSubtitle();
    }

    // Auto-save watch progress every 5s (backend auto-marks watched at 88%)
    _progressTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _syncProgress(),
    );
  }

  void _openCurrent() {
    if (_player == null) return;
    playerError = null;
    _positionListenable.value = 0;
    _durationListenable.value = 0;
    _player!.open(Media(_streamUrl));
    if (_startAtSec > 5) {
      Future.delayed(const Duration(milliseconds: 800), () {
        _player?.seek(Duration(seconds: _startAtSec.toInt()));
      });
    }
  }

  void _onEnded() {
    if (_autoplay && _hasNext) _advance();
  }

  void _advance() {
    if (!_hasNext) return;
    _syncProgress();
    setState(() {
      _index += 1;
      final next = widget.playlist[_index];
      _fileId = next['fileId'] as int;
      _title = next['title'] as String? ?? _title;
      _startAtSec = (next['startAtSec'] as num?)?.toDouble() ?? 0;
      _subs = List<String>.from(next['subtitles'] ?? const []);
      availableSubs = _subs;
      activeSub = _subs.isNotEmpty ? _subs.first : null;
      subOffsetSec = 0;
    });
    _openCurrent();
    if (activeSub != null) _attachNativeSubtitle();
  }

  void _rewind() {
    if (!_hasPrevious) return;
    _syncProgress();
    setState(() {
      _index -= 1;
      final prev = widget.playlist[_index];
      _fileId = prev['fileId'] as int;
      _title = prev['title'] as String? ?? _title;
      _startAtSec = 0;
      _subs = List<String>.from(prev['subtitles'] ?? const []);
      availableSubs = _subs;
      activeSub = _subs.isNotEmpty ? _subs.first : null;
      subOffsetSec = 0;
    });
    _openCurrent();
    if (activeSub != null) _attachNativeSubtitle();
  }

  void _attachNativeSubtitle() {
    if (_player == null || activeSub == null) return;
    final subUrl =
        '${widget.baseUrl}/subtitles/$_fileId?filename=${Uri.encodeComponent(activeSub!)}&offset_sec=$subOffsetSec';
    _player!.setSubtitleTrack(SubtitleTrack.uri(subUrl));
  }

  Future<void> _syncProgress() async {
    if (_player == null || _positionSec <= 0) return;
    try {
      await http.post(
        Uri.parse('${widget.baseUrl}/files/$_fileId/progress'),
        headers: {'Content-Type': 'application/json'},
        body:
            '{"position_sec": ${_positionSec.toStringAsFixed(1)}, "duration_sec": ${_durationSec.toStringAsFixed(1)}}',
      );
    } catch (_) {}
  }

  void _setSpeed(double rate) {
    setState(() => playbackRate = rate);
    _player?.setRate(rate);
  }

  void _skip(int sec) {
    final p = _player;
    if (p == null) return;
    p.seek(p.state.position + Duration(seconds: sec));
  }

  void _togglePlay() {
    final p = _player;
    if (p == null) return;
    p.state.playing ? p.pause() : p.play();
  }

  void _setVolume(double v) {
    _volume = v.clamp(0.0, 100.0);
    _player?.setVolume(_volume);
    setState(() => _isMuted = _volume <= 0);
  }

  void _toggleMute() {
    if (_isMuted) {
      _setVolume(_volume <= 0 ? 100 : _volume);
    } else {
      _volume = _player?.state.volume ?? 100;
      _player?.setVolume(0);
      setState(() => _isMuted = true);
    }
  }

  void _shiftSubOffset(double delta) {
    setState(
      () => subOffsetSec = double.parse(
        (subOffsetSec + delta).toStringAsFixed(1),
      ),
    );
    _attachNativeSubtitle();
  }

  void _openSubtitleSearch() {
    showSubtitleSearchDialog(
      context,
      baseUrl: widget.baseUrl,
      fileId: _fileId,
      initialQuery: _title.split('•').first.trim(),
      onDownloaded: (savedAs) {
        setState(() {
          availableSubs.add(savedAs);
          activeSub = savedAs;
        });
        _attachNativeSubtitle();
      },
    );
  }

  void _minimizeVideo() {
    final player = _player;
    final controller = _controller;
    if (player == null || controller == null) return;
    VideoPipService.instance.retain(
      player,
      controller,
      widget.baseUrl,
      _fileId,
      _title,
    );
    Navigator.of(context).pop();
  }

  Future<void> _openInVlc() async {
    try {
      final res = await http.post(
        Uri.parse('${widget.baseUrl}/files/$_fileId/open-vlc'),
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
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Could not reach server')));
      }
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    return handlePlayerKeyEvent(
      event,
      isFullscreen: _isFullscreen,
      onPlayPause: _togglePlay,
      onSkipBack: () => _skip(-10),
      onSkipForward: () => _skip(10),
      onSkipIntro: () => _skip(85),
      onNext: _advance,
      onPrevious: _rewind,
      onToggleFullscreen: () => setState(() => _isFullscreen = !_isFullscreen),
      onVolumeUp: () => _setVolume(_volume + 10),
      onVolumeDown: () => _setVolume(_volume - 10),
      onToggleMute: _toggleMute,
      onSubMinus: () => _shiftSubOffset(-0.5),
      onSubPlus: () => _shiftSubOffset(0.5),
    );
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _errorSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playingSub?.cancel();
    _completedSub?.cancel();
    _positionListenable.dispose();
    _durationListenable.dispose();
    _syncProgress();
    if (_player != null && !VideoPipService.instance.owns(_player!)) {
      _player!.dispose();
    }
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final videoArea = Center(
      child: playerError != null
          ? buildPlayerErrorBody(playerError)
          : widget.isAudio
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.album_rounded,
                  size: 120,
                  color: Colors.white24,
                ),
                const SizedBox(height: 20),
                Text(
                  _title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            )
          : (_controller != null
                ? Video(controller: _controller!, controls: NoVideoControls)
                : CircularProgressIndicator(color: kGoldColor)),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: _isFullscreen
          ? null
          : AppBar(
              backgroundColor: Colors.black87,
              title: Text(_title, style: const TextStyle(fontSize: 14)),
              actions: [
                if (_hasPrevious)
                  IconButton(
                    tooltip: 'Previous Episode (Shift+P)',
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: _rewind,
                  ),
                if (_hasNext)
                  IconButton(
                    tooltip: 'Next Episode (N)',
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: _advance,
                  ),
              ],
            ),
      body: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Column(
          children: [
            Expanded(child: videoArea),
            if (!_isFullscreen)
              buildPlayerDock(
                context: context,
                isPlaying: _isPlaying,
                isAudio: widget.isAudio,
                autoplay: _autoplay,
                hasNext: _hasNext,
                hasPrevious: _hasPrevious,
                isFullscreen: _isFullscreen,
                isMuted: _isMuted,
                playbackRate: playbackRate,
                positionListenable: _positionListenable,
                durationListenable: _durationListenable,
                subOffsetSec: subOffsetSec,
                activeSub: activeSub,
                subtitles: availableSubs,
                onPlayPause: _togglePlay,
                onSkipBack: () => _skip(-10),
                onSkipForward: () => _skip(10),
                onSkipIntro: () => _skip(85),
                onNext: _advance,
                onPrevious: _rewind,
                onToggleAutoplay: () => setState(() => _autoplay = !_autoplay),
                onToggleFullscreen: () =>
                    setState(() => _isFullscreen = !_isFullscreen),
                onToggleMute: _toggleMute,
                onSubMinus: () => _shiftSubOffset(-0.5),
                onSubPlus: () => _shiftSubOffset(0.5),
                onOpenSubSearch: _openSubtitleSearch,
                onOpenVlc: _openInVlc,
                onSetSpeed: _setSpeed,
                onSelectSub: (s) {
                  setState(() => activeSub = s);
                  if (s != null) {
                    _attachNativeSubtitle();
                  } else {
                    _player?.setSubtitleTrack(SubtitleTrack.no());
                  }
                },
                onSeek: (v) =>
                    _player?.seek(Duration(milliseconds: (v * 1000).toInt())),
                refocusPlayer: _focusNode.requestFocus,
                onMinimizeVideo: widget.isAudio ? null : _minimizeVideo,
              ),
          ],
        ),
      ),
    );
  }
}
