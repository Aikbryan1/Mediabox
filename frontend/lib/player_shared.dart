import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'theme.dart';

/// Playback failure screen shown when the underlying player reports an error.
Widget buildPlayerErrorBody(String? playerError, {String? hint}) {
  return Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline, size: 48, color: Colors.redAccent),
        const SizedBox(height: 12),
        const Text(
          'Playback failed',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          playerError ?? 'Unknown player error',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        if (hint != null) ...[
          const SizedBox(height: 12),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white38, fontSize: 12),
          ),
        ],
      ],
    ),
  );
}

/// Custom playback speed input (e.g. 1.15, 1.85) for the VLC-style speed menu.
Future<double?> showCustomSpeedDialog(BuildContext context, double current) {
  final ctrl = TextEditingController(text: current.toStringAsFixed(2));
  return showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: kSurfaceColor,
      title: const Text('Custom Speed'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(hintText: '0.1 - 4.0 (e.g. 1.15)'),
        onSubmitted: (v) => Navigator.pop(ctx, double.tryParse(v)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text)),
          child: const Text('Apply'),
        ),
      ],
    ),
  );
}

/// Handles a speed-menu selection; the -1 sentinel opens the custom input.
Future<void> handleSpeedSelection(
  BuildContext context,
  double value,
  ValueChanged<double> onSet,
) async {
  if (value < 0) {
    final custom = await showCustomSpeedDialog(context, 1.0);
    if (custom != null && custom > 0) onSet(custom.clamp(0.1, 4.0));
  } else {
    onSet(value);
  }
}

/// VLC-style bottom control dock rendered BELOW the video viewport.
Widget buildPlayerDock({
  required BuildContext context,
  required bool isPlaying,
  required bool isAudio,
  required bool autoplay,
  required bool hasNext,
  required bool hasPrevious,
  required bool isFullscreen,
  required bool isMuted,
  required double playbackRate,
  required ValueListenable<double> positionListenable,
  required ValueListenable<double> durationListenable,
  required double subOffsetSec,
  required String? activeSub,
  required List<String> subtitles,
  required VoidCallback onPlayPause,
  required VoidCallback onSkipBack,
  required VoidCallback onSkipForward,
  required VoidCallback onSkipIntro,
  required VoidCallback onNext,
  required VoidCallback onPrevious,
  required VoidCallback onToggleAutoplay,
  required VoidCallback onToggleFullscreen,
  required VoidCallback onToggleMute,
  required VoidCallback onSubMinus,
  required VoidCallback onSubPlus,
  required VoidCallback onOpenSubSearch,
  required VoidCallback onOpenVlc,
  required ValueChanged<double> onSetSpeed,
  required ValueChanged<String?> onSelectSub,
  required ValueChanged<double> onSeek,
  required VoidCallback refocusPlayer,
  VoidCallback? onPictureInPicture,
  VoidCallback? onMinimizeVideo,
}) {
  String fmt(double s) {
    if (s.isNaN || s <= 0) return '0:00';
    final m = (s / 60).floor();
    final sec = (s % 60).floor().toString().padLeft(2, '0');
    return '$m:$sec';
  }

  // v4: frosted translucent dock floating over the theater canvas.
  return ClipRRect(
    borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
      child: Container(
        color: Colors.black.withValues(alpha: 0.55),
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: Listenable.merge([
                positionListenable,
                durationListenable,
              ]),
              builder: (context, _) {
                final durationSec = durationListenable.value;
                final positionSec = positionListenable.value;
                final pos = positionSec
                    .clamp(0.0, durationSec > 0 ? durationSec : positionSec)
                    .toDouble();
                return Row(
                  children: [
                    Text(
                      fmt(pos),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white54,
                      ),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                        ),
                        child: Slider(
                          value: durationSec > 0 ? pos : 0,
                          max: durationSec > 0 ? durationSec : 1,
                          activeColor: kGoldColor,
                          onChanged: (v) {
                            onSeek(v);
                            refocusPlayer();
                          },
                        ),
                      ),
                    ),
                    Text(
                      fmt(durationSec),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white54,
                      ),
                    ),
                  ],
                );
              },
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (hasPrevious)
                    IconButton(
                      tooltip: 'Previous Episode (Shift+P)',
                      icon: Icon(
                        Icons.skip_previous_rounded,
                        color: kGoldColor,
                      ),
                      onPressed: () {
                        onPrevious();
                        refocusPlayer();
                      },
                    ),
                  IconButton(
                    tooltip: isPlaying ? 'Pause (Space)' : 'Play (Space)',
                    icon: Icon(
                      isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: kGoldColor,
                    ),
                    onPressed: () {
                      onPlayPause();
                      refocusPlayer();
                    },
                  ),
                  IconButton(
                    tooltip: 'Back 10s (Left)',
                    icon: const Icon(Icons.replay_10),
                    onPressed: () {
                      onSkipBack();
                      refocusPlayer();
                    },
                  ),
                  IconButton(
                    tooltip: 'Forward 10s (Right)',
                    icon: const Icon(Icons.forward_10),
                    onPressed: () {
                      onSkipForward();
                      refocusPlayer();
                    },
                  ),
                  TextButton.icon(
                    onPressed: () {
                      onSkipIntro();
                      refocusPlayer();
                    },
                    icon: Icon(Icons.fast_forward, size: 16, color: kGoldColor),
                    label: const Text(
                      'Skip Intro +85s',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  if (hasNext)
                    IconButton(
                      tooltip: 'Next Episode (N)',
                      icon: Icon(Icons.skip_next_rounded, color: kGoldColor),
                      onPressed: () {
                        onNext();
                        refocusPlayer();
                      },
                    ),
                  IconButton(
                    tooltip: autoplay
                        ? 'Autoplay Next: ON'
                        : 'Autoplay Next: OFF',
                    icon: Icon(
                      autoplay
                          ? Icons.autorenew_rounded
                          : Icons.autorenew_outlined,
                      color: autoplay ? kGoldColor : Colors.white38,
                    ),
                    onPressed: () {
                      onToggleAutoplay();
                      refocusPlayer();
                    },
                  ),
                  if (!isAudio && onPictureInPicture != null)
                    IconButton(
                      tooltip: 'Picture-in-Picture',
                      icon: const Icon(Icons.picture_in_picture_alt, size: 18),
                      onPressed: onPictureInPicture,
                    ),
                  if (!isAudio && onMinimizeVideo != null)
                    IconButton(
                      tooltip: 'Minimize to floating player',
                      icon: const Icon(Icons.picture_in_picture, size: 18),
                      onPressed: onMinimizeVideo,
                    ),
                  PopupMenuButton<double>(
                    tooltip: 'Playback Speed',
                    onSelected: (v) async {
                      await handleSpeedSelection(context, v, onSetSpeed);
                      refocusPlayer();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 0.5, child: Text('0.5x')),
                      PopupMenuItem(value: 0.75, child: Text('0.75x')),
                      PopupMenuItem(value: 1.0, child: Text('1.0x (Normal)')),
                      PopupMenuItem(value: 1.25, child: Text('1.25x')),
                      PopupMenuItem(value: 1.5, child: Text('1.5x')),
                      PopupMenuItem(value: 2.0, child: Text('2.0x')),
                      PopupMenuItem(value: -1, child: Text('Custom Speed...')),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        '${playbackRate.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}x',
                        style: TextStyle(
                          color: kGoldColor,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  if (!isAudio && subtitles.isNotEmpty)
                    PopupMenuButton<String>(
                      tooltip: 'Subtitle Track',
                      onSelected: (v) {
                        onSelectSub(v == '__none__' ? null : v);
                        refocusPlayer();
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: '__none__',
                          child: Text('None'),
                        ),
                        ...subtitles.map(
                          (s) => PopupMenuItem(
                            value: s,
                            child: Text(s, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.subtitles_outlined,
                              size: 18,
                              color: kGoldColor,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              activeSub ?? 'Subs',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white70,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (!isAudio) ...[
                    IconButton(
                      tooltip: 'Subtitle Delay -0.5s (G)',
                      icon: const Icon(Icons.exposure_neg_1, size: 18),
                      onPressed: () {
                        onSubMinus();
                        refocusPlayer();
                      },
                    ),
                    Text(
                      'Sub ${subOffsetSec >= 0 ? '+' : ''}${subOffsetSec}s',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white54,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Subtitle Delay +0.5s (H)',
                      icon: const Icon(Icons.exposure_plus_1, size: 18),
                      onPressed: () {
                        onSubPlus();
                        refocusPlayer();
                      },
                    ),
                    IconButton(
                      tooltip: 'Search / Download Subtitles',
                      icon: Icon(
                        Icons.travel_explore,
                        size: 18,
                        color: kGoldColor,
                      ),
                      onPressed: () {
                        onOpenSubSearch();
                        refocusPlayer();
                      },
                    ),
                  ],
                  IconButton(
                    tooltip: isMuted ? 'Unmute (M)' : 'Mute (M)',
                    icon: Icon(isMuted ? Icons.volume_off : Icons.volume_up),
                    onPressed: () {
                      onToggleMute();
                      refocusPlayer();
                    },
                  ),
                  IconButton(
                    tooltip: 'Open in VLC',
                    icon: const Icon(Icons.open_in_new, size: 18),
                    onPressed: () {
                      onOpenVlc();
                      refocusPlayer();
                    },
                  ),
                  IconButton(
                    tooltip: isFullscreen
                        ? 'Exit Fullscreen (F / Esc)'
                        : 'Fullscreen (F)',
                    icon: Icon(
                      isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    ),
                    onPressed: () {
                      onToggleFullscreen();
                      refocusPlayer();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// OpenSubtitles.com search & download dialog (requires API key on the backend).
Future<void> showSubtitleSearchDialog(
  BuildContext context, {
  required String baseUrl,
  required int fileId,
  required String initialQuery,
  required void Function(String savedAs) onDownloaded,
}) {
  final qCtrl = TextEditingController(text: initialQuery);
  List<dynamic> results = [];
  String status = '';

  return showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) => AlertDialog(
        backgroundColor: kSurfaceColor,
        title: const Text('Search & Download Subtitles'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: qCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Movie or episode name...',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () async {
                      setModalState(
                        () => status = 'Searching OpenSubtitles...',
                      );
                      try {
                        final res = await http.get(
                          Uri.parse(
                            '$baseUrl/subtitles/search?query=${Uri.encodeComponent(qCtrl.text)}',
                          ),
                        );
                        final body = jsonDecode(res.body);
                        setModalState(() {
                          if (body is Map && body['error'] != null) {
                            status = body['error'].toString();
                            results = [];
                          } else {
                            results = (body is Map ? body['data'] : null) ?? [];
                            status = '${results.length} subtitles found';
                          }
                        });
                      } catch (e) {
                        setModalState(() => status = 'Search failed: $e');
                      }
                    },
                    child: const Text('Search'),
                  ),
                ],
              ),
              if (status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    status,
                    style: TextStyle(color: kGoldColor, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 8),
              SizedBox(
                height: 220,
                child: ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (_, i) {
                    final attrs =
                        (results[i]['attributes'] ?? {})
                            as Map<dynamic, dynamic>;
                    final filesList = attrs['files'] as List<dynamic>? ?? [];
                    final osFileId = filesList.isNotEmpty
                        ? filesList.first['file_id']
                        : null;
                    return ListTile(
                      title: Text(
                        attrs['release']?.toString() ?? 'Subtitle #${i + 1}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        'Downloads: ${attrs['download_count'] ?? 0}',
                      ),
                      trailing: osFileId != null
                          ? IconButton(
                              icon: Icon(Icons.download, color: kGoldColor),
                              onPressed: () async {
                                final dl = await http.post(
                                  Uri.parse(
                                    '$baseUrl/subtitles/$fileId/download',
                                  ),
                                  headers: {'Content-Type': 'application/json'},
                                  body: jsonEncode({'os_file_id': osFileId}),
                                );
                                if (dl.statusCode == 200) {
                                  final savedAs = jsonDecode(
                                    dl.body,
                                  )['saved_as'].toString();
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  onDownloaded(savedAs);
                                }
                              },
                            )
                          : null,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Key handler shared by both player implementations (Space, arrows, M, F, N, Shift+P, G/H).
KeyEventResult handlePlayerKeyEvent(
  KeyEvent event, {
  required bool isFullscreen,
  required VoidCallback onPlayPause,
  required VoidCallback onSkipBack,
  required VoidCallback onSkipForward,
  required VoidCallback onSkipIntro,
  required VoidCallback onNext,
  required VoidCallback onPrevious,
  required VoidCallback onToggleFullscreen,
  required VoidCallback onVolumeUp,
  required VoidCallback onVolumeDown,
  required VoidCallback onToggleMute,
  required VoidCallback onSubMinus,
  required VoidCallback onSubPlus,
}) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }
  final shift = HardwareKeyboard.instance.isShiftPressed;
  final k = event.logicalKey;
  if (k == LogicalKeyboardKey.space) {
    onPlayPause();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.arrowLeft) {
    onSkipBack();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.arrowRight) {
    if (shift) {
      onSkipIntro();
    } else {
      onSkipForward();
    }
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.arrowUp) {
    onVolumeUp();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.arrowDown) {
    onVolumeDown();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.keyM) {
    onToggleMute();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.keyF) {
    onToggleFullscreen();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.keyN) {
    onNext();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.keyP && shift) {
    onPrevious();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.keyG) {
    onSubMinus();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.keyH) {
    onSubPlus();
    return KeyEventResult.handled;
  }
  if (k == LogicalKeyboardKey.escape && isFullscreen) {
    onToggleFullscreen();
    return KeyEventResult.handled;
  }
  return KeyEventResult.ignored;
}
