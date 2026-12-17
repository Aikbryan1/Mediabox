import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'player_shared.dart';

@JS()
extension type _PictureInPictureVideo(web.HTMLVideoElement _)
    implements web.HTMLVideoElement {
  external JSPromise<JSAny?> requestPictureInPicture();
}

/// HTML5 <video> implementation used on Chrome (Flutter Web).
/// Plays directly from the FastAPI byte-range /stream endpoint with zero
/// external downloads, so it works fully offline.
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
  web.HTMLVideoElement? _video;
  String? _viewType;
  Timer? _progressTimer;
  final FocusNode _focusNode = FocusNode();
  final List<web.EventListener> _listeners = [];

  late int _fileId;
  late String _title;
  late String _fileName;
  late double _startAtSec;
  int _index = 0;

  bool _autoplay = true;
  bool _isFullscreen = false;
  bool _isPlaying = false;
  bool _isMuted = false;
  double _volume = 1.0;
  final ValueNotifier<double> _positionListenable = ValueNotifier(0);
  final ValueNotifier<double> _durationListenable = ValueNotifier(0);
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
    _fileName = widget.fileName ?? '';
    _startAtSec = widget.startAtSec;
    availableSubs = List<String>.from(widget.subtitles);
    if (availableSubs.isNotEmpty) activeSub = availableSubs.first;

    _viewType =
        'mediabox-video-${widget.fileId}-${DateTime.now().millisecondsSinceEpoch}';
    final video = web.HTMLVideoElement()
      ..src = _streamUrl
      ..controls = false
      ..autoplay = true
      ..style.setProperty('width', '100%')
      ..style.setProperty('height', '100%')
      ..style.setProperty('background-color', 'black');

    _listen(
      video,
      'loadedmetadata',
      ((web.Event _) {
        if (_startAtSec > 5) video.currentTime = _startAtSec;
        video.play();
      }).toJS,
    );
    _listen(
      video,
      'timeupdate',
      ((web.Event _) {
        if (mounted) {
          _positionListenable.value = video.currentTime.toDouble();
        }
      }).toJS,
    );
    _listen(
      video,
      'durationchange',
      ((web.Event _) {
        if (mounted) {
          _durationListenable.value = video.duration.isNaN
              ? 0
              : video.duration.toDouble();
        }
      }).toJS,
    );
    _listen(
      video,
      'play',
      ((web.Event _) {
        if (mounted) setState(() => _isPlaying = true);
      }).toJS,
    );
    _listen(
      video,
      'pause',
      ((web.Event _) {
        if (mounted) setState(() => _isPlaying = false);
      }).toJS,
    );
    _listen(
      video,
      'ended',
      ((web.Event _) {
        _onEnded();
      }).toJS,
    );
    _listen(
      video,
      'error',
      ((web.Event _) {
        final extension = _fileName.split('.').last.toLowerCase();
        final error = extension == 'mkv'
            ? 'This browser cannot decode MKV containers. Use Open in VLC below or choose a browser-compatible MP4/WebM file.'
            : 'The browser could not load or decode this file.';
        if (mounted) setState(() => playerError = error);
      }).toJS,
    );

    _video = video;
    _attachWebSubtitle();
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType!,
      (int _) => video,
    );

    // Auto-save watch progress every 5s (backend auto-marks watched at 88%)
    _progressTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _syncProgress(),
    );
  }

  void _listen(
    web.HTMLVideoElement v,
    String type,
    web.EventListener listener,
  ) {
    final cb = listener;
    _listeners.add(cb);
    v.addEventListener(type, cb);
  }

  void _onEnded() {
    if (_autoplay && _hasNext) _advance();
  }

  void _advance() {
    final v = _video;
    if (v == null || !_hasNext) return;
    _syncProgress();
    setState(() {
      _index += 1;
      final next = widget.playlist[_index];
      _fileId = next['fileId'] as int;
      _title = next['title'] as String? ?? _title;
      _fileName = next['fileName'] as String? ?? _fileName;
      _startAtSec = (next['startAtSec'] as num?)?.toDouble() ?? 0;
      availableSubs = List<String>.from(next['subtitles'] ?? const []);
      activeSub = availableSubs.isNotEmpty ? availableSubs.first : null;
      subOffsetSec = 0;
      playerError = null;
      _positionListenable.value = 0;
      _durationListenable.value = 0;
    });
    v.src = _streamUrl;
    v.playbackRate = playbackRate;
    _attachWebSubtitle();
  }

  void _rewind() {
    final v = _video;
    if (v == null || !_hasPrevious) return;
    _syncProgress();
    setState(() {
      _index -= 1;
      final prev = widget.playlist[_index];
      _fileId = prev['fileId'] as int;
      _title = prev['title'] as String? ?? _title;
      _fileName = prev['fileName'] as String? ?? _fileName;
      _startAtSec = 0;
      availableSubs = List<String>.from(prev['subtitles'] ?? const []);
      activeSub = availableSubs.isNotEmpty ? availableSubs.first : null;
      subOffsetSec = 0;
      playerError = null;
      _positionListenable.value = 0;
      _durationListenable.value = 0;
    });
    v.src = _streamUrl;
    v.playbackRate = playbackRate;
    _attachWebSubtitle();
  }

  void _attachWebSubtitle() {
    final v = _video;
    if (v == null) return;
    while (v.firstChild != null) {
      v.removeChild(v.firstChild!);
    }
    if (activeSub == null) return;
    final subUrl =
        '${widget.baseUrl}/subtitles/$_fileId?filename=${Uri.encodeComponent(activeSub!)}&offset_sec=$subOffsetSec';
    final track = web.HTMLTrackElement()
      ..kind = 'subtitles'
      ..label = activeSub!
      ..srclang = 'en'
      ..src = subUrl
      ..default_ = true;
    v.appendChild(track);
  }

  Future<void> _syncProgress() async {
    final v = _video;
    if (v == null) return;
    final pos = v.currentTime;
    final dur = v.duration;
    if (pos <= 0 || dur.isNaN) return;
    try {
      await http.post(
        Uri.parse('${widget.baseUrl}/files/$_fileId/progress'),
        headers: {'Content-Type': 'application/json'},
        body: '{"position_sec": $pos, "duration_sec": $dur}',
      );
    } catch (_) {}
  }

  void _setSpeed(double rate) {
    setState(() => playbackRate = rate);
    _video?.playbackRate = rate;
  }

  void _skip(int sec) {
    final v = _video;
    if (v == null) return;
    final target = v.currentTime + sec;
    v.currentTime = target < 0 ? 0 : target;
  }

  void _togglePlay() {
    final v = _video;
    if (v == null) return;
    v.paused ? v.play() : v.pause();
  }

  void _setVolume(double v) {
    final vid = _video;
    if (vid == null) return;
    _volume = v.clamp(0.0, 1.0);
    vid.volume = _volume;
    vid.muted = _volume <= 0;
    setState(() => _isMuted = _volume <= 0);
  }

  void _toggleMute() {
    final v = _video;
    if (v == null) return;
    if (_isMuted) {
      v.muted = false;
      if (_volume <= 0) _volume = 1.0;
      v.volume = _volume;
      setState(() => _isMuted = false);
    } else {
      _volume = v.volume;
      v.muted = true;
      setState(() => _isMuted = true);
    }
  }

  void _shiftSubOffset(double delta) {
    setState(
      () => subOffsetSec = double.parse(
        (subOffsetSec + delta).toStringAsFixed(1),
      ),
    );
    _attachWebSubtitle();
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
        _attachWebSubtitle();
      },
    );
  }

  Future<void> _requestPictureInPicture() async {
    final video = _video;
    if (video == null) return;
    try {
      await (video as _PictureInPictureVideo).requestPictureInPicture().toDart;
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Picture-in-Picture unavailable: $exception')),
        );
      }
    }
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
      onVolumeUp: () => _setVolume(_volume + 0.1),
      onVolumeDown: () => _setVolume(_volume - 0.1),
      onToggleMute: _toggleMute,
      onSubMinus: () => _shiftSubOffset(-0.5),
      onSubPlus: () => _shiftSubOffset(0.5),
    );
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _syncProgress();
    _focusNode.dispose();
    _positionListenable.dispose();
    _durationListenable.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
            Expanded(
              child: Center(
                child: playerError != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          buildPlayerErrorBody(playerError),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _openInVlc,
                            icon: const Icon(Icons.open_in_new),
                            label: const Text('Open in VLC'),
                          ),
                        ],
                      )
                    : SizedBox.expand(
                        child: HtmlElementView(viewType: _viewType!),
                      ),
              ),
            ),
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
                  _attachWebSubtitle();
                },
                onSeek: (v) {
                  final vid = _video;
                  if (vid != null) vid.currentTime = v;
                },
                refocusPlayer: _focusNode.requestFocus,
                onPictureInPicture: widget.isAudio
                    ? null
                    : _requestPictureInPicture,
              ),
          ],
        ),
      ),
    );
  }
}
