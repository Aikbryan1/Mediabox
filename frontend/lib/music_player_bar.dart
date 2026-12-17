import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'theme.dart';

/// Dedicated Audio Now-Playing Bar & Expandable Mini-Player
/// Completely distinct UI from the video player
class MusicPlayerBar extends StatefulWidget {
  final String baseUrl;
  final Map<String, dynamic>? currentTrack;
  final List<Map<String, dynamic>> playlist;
  final int currentIndex;
  final VoidCallback onPlayNext;
  final VoidCallback onPlayPrevious;
  final ValueChanged<int> onSeek;
  final ValueChanged<bool> onPlayPause;
  final ValueChanged<bool> onToggleShuffle;
  final ValueChanged<int> onChangeRepeat;
  final ValueChanged<double> onVolumeChange;

  const MusicPlayerBar({
    super.key,
    required this.baseUrl,
    this.currentTrack,
    this.playlist = const [],
    this.currentIndex = 0,
    required this.onPlayNext,
    required this.onPlayPrevious,
    required this.onSeek,
    required this.onPlayPause,
    required this.onToggleShuffle,
    required this.onChangeRepeat,
    required this.onVolumeChange,
  });

  @override
  State<MusicPlayerBar> createState() => _MusicPlayerBarState();
}

class _MusicPlayerBarState extends State<MusicPlayerBar>
    with SingleTickerProviderStateMixin {
  late AnimationController _expandController;
  bool _isExpanded = false;
  bool _isPlaying = false;
  bool _isShuffling = false;
  int _repeatMode = 0; // 0: no repeat, 1: repeat all, 2: repeat one
  double _volume = 0.7;
  Duration _currentPosition = Duration.zero;
  Duration _totalDuration = Duration.zero;
  Timer? _progressTimer;
  bool _isSeeking = false;

  @override
  void initState() {
    super.initState();
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _startProgressTimer();
  }

  @override
  void didUpdateWidget(MusicPlayerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentTrack != widget.currentTrack) {
      _resetTrackProgress();
    }
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _expandController.dispose();
    super.dispose();
  }

  void _startProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted && _isPlaying && !_isSeeking) {
        setState(() {
          _currentPosition = _currentPosition + const Duration(seconds: 1);
          if (_currentPosition >= _totalDuration) {
            _currentPosition = _totalDuration;
            widget.onPlayNext();
          }
        });
      }
    });
  }

  void _resetTrackProgress() {
    _currentPosition = Duration.zero;
    _totalDuration = Duration.zero;
  }

  void _toggleExpand() {
    setState(() {
      _isExpanded = !_isExpanded;
      if (_isExpanded) {
        _expandController.forward();
      } else {
        _expandController.reverse();
      }
    });
  }

  void _togglePlayPause() {
    setState(() => _isPlaying = !_isPlaying);
    widget.onPlayPause(!_isPlaying);
    if (_isPlaying) {
      _startProgressTimer();
    }
  }

  void _toggleShuffle() {
    setState(() => _isShuffling = !_isShuffling);
    widget.onToggleShuffle(_isShuffling);
  }

  void _cycleRepeat() {
    setState(() => _repeatMode = (_repeatMode + 1) % 3);
    widget.onChangeRepeat(_repeatMode);
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.currentTrack;
    if (track == null) return const SizedBox(height: 72);

    return AnimatedSize(
      duration: const Duration(milliseconds: 300),
      child: Container(
        decoration: BoxDecoration(
          color: mbP.surface,
          border: Border(top: BorderSide(color: mbP.border)),
        ),
        child: _isExpanded ? _buildExpandedPlayer() : _buildCollapsedBar(),
      ),
    );
  }

  Widget _buildCollapsedBar() {
    final track = widget.currentTrack!;
    final hasAlbumArt = track['cover'] != null;
    final title = track['title'] as String? ?? 'Unknown';
    final artist = track['artist'] as String? ?? 'Unknown Artist';

    return SizedBox(
      height: 72,
      child: Row(
        children: [
          // Expand button and album art
          InkWell(
            onTap: _toggleExpand,
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(12),
            ),
            child: SizedBox(
              width: 72,
              height: 72,
              child: hasAlbumArt
                  ? Image.network(
                      '${widget.baseUrl}/music/art/${track['file_id']}',
                      fit: BoxFit.cover,
                      cacheWidth: 216,
                      cacheHeight: 216,
                      errorBuilder: (_, _, _) => _buildAlbumArtFallback(72),
                    )
                  : _buildAlbumArtFallback(72),
            ),
          ),
          const SizedBox(width: 12),
          // Track info
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: mbP.textPrimary,
                  ),
                ),
                Text(
                  artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: mbP.textSecondary),
                ),
              ],
            ),
          ),
          // Controls
          Row(
            children: [
              IconButton(
                icon: Icon(LucideIcons.skipBack, size: 18),
                color: mbP.textSecondary,
                onPressed: widget.onPlayPrevious,
              ),
              IconButton(
                icon: Icon(
                  _isPlaying ? LucideIcons.pauseCircle : LucideIcons.playCircle,
                  size: 24,
                ),
                color: mbP.primary,
                onPressed: _togglePlayPause,
              ),
              IconButton(
                icon: Icon(LucideIcons.skipForward, size: 18),
                color: mbP.textSecondary,
                onPressed: widget.onPlayNext,
              ),
              // Expand button
              IconButton(
                icon: Icon(LucideIcons.chevronUp, size: 16),
                color: mbP.textSecondary,
                onPressed: _toggleExpand,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedPlayer() {
    final track = widget.currentTrack!;
    final title = track['title'] as String? ?? 'Unknown';
    final artist = track['artist'] as String? ?? 'Unknown Artist';
    final album = track['album'] as String? ?? 'Unknown Album';
    final albumKind = track['album_kind'] as String? ?? '';
    final trackId = track['file_id'] as int? ?? 0;
    final hasAlbumArt = track['cover'] != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header with collapse button
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              IconButton(
                icon: Icon(LucideIcons.chevronDown, size: 20),
                color: mbP.textSecondary,
                onPressed: _toggleExpand,
              ),
              const SizedBox(width: 8),
              Text(
                'Now Playing',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: mbP.textPrimary,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(LucideIcons.x, size: 20),
                color: mbP.textSecondary,
                onPressed: _toggleExpand,
              ),
            ],
          ),
        ),

        // Main player content
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            children: [
              // Album art
              Center(
                child: Container(
                  width: 280,
                  height: 280,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.2),
                        blurRadius: 20,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: hasAlbumArt
                        ? Image.network(
                            '${widget.baseUrl}/music/art/$trackId',
                            fit: BoxFit.cover,
                            cacheWidth: 840,
                            cacheHeight: 840,
                            errorBuilder: (_, _, _) =>
                                _buildAlbumArtFallback(280),
                          )
                        : _buildAlbumArtFallback(280),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Track info
              Column(
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: mbP.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: mbP.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  // Album pill
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: mbP.card,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: mbP.border),
                    ),
                    child: Text(
                      albumKind.isNotEmpty ? albumKind : album,
                      style: TextStyle(fontSize: 12, color: mbP.textSecondary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Progress scrubber with waveform animation
              Column(
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackShape: _CustomTrackShape(),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 8,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 16,
                      ),
                    ),
                    child: Slider(
                      value: _isSeeking
                          ? _currentPosition.inSeconds.toDouble()
                          : _currentPosition.inSeconds
                                .clamp(0, _totalDuration.inSeconds.toDouble())
                                .toDouble(),
                      min: 0,
                      max: _totalDuration.inSeconds > 0
                          ? _totalDuration.inSeconds.toDouble()
                          : 1,
                      onChanged: (value) {
                        setState(() {
                          _isSeeking = true;
                          _currentPosition = Duration(seconds: value.toInt());
                        });
                      },
                      onChangeEnd: (value) {
                        _isSeeking = false;
                        widget.onSeek(value.toInt());
                      },
                      activeColor: mbP.primary,
                      inactiveColor: mbP.border,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        Text(
                          _formatDuration(_currentPosition),
                          style: TextStyle(
                            fontSize: 11,
                            color: mbP.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _formatDuration(_totalDuration),
                          style: TextStyle(
                            fontSize: 11,
                            color: mbP.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Control buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Shuffle
                  IconButton(
                    icon: Icon(LucideIcons.shuffle, size: 20),
                    color: _isShuffling ? mbP.primary : mbP.textSecondary,
                    onPressed: _toggleShuffle,
                  ),
                  const SizedBox(width: 8),
                  // Previous
                  IconButton(
                    icon: Icon(LucideIcons.skipBack, size: 24),
                    color: mbP.textPrimary,
                    onPressed: widget.onPlayPrevious,
                  ),
                  const SizedBox(width: 8),
                  // Play/Pause with circular background
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: mbP.primary,
                    ),
                    child: IconButton(
                      icon: Icon(
                        _isPlaying ? LucideIcons.pause : LucideIcons.play,
                        size: 20,
                      ),
                      color: Colors.white,
                      onPressed: _togglePlayPause,
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Next
                  IconButton(
                    icon: Icon(LucideIcons.skipForward, size: 24),
                    color: mbP.textPrimary,
                    onPressed: widget.onPlayNext,
                  ),
                  const SizedBox(width: 8),
                  // Repeat
                  IconButton(
                    icon: Icon(
                      _repeatMode == 0
                          ? LucideIcons.repeat
                          : _repeatMode == 1
                          ? LucideIcons.repeat
                          : LucideIcons.repeat1,
                      size: 20,
                    ),
                    color: _repeatMode > 0 ? mbP.primary : mbP.textSecondary,
                    onPressed: _cycleRepeat,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Volume slider
              Row(
                children: [
                  Icon(
                    _volume > 0.5
                        ? LucideIcons.volume2
                        : _volume > 0
                        ? LucideIcons.volume1
                        : LucideIcons.volumeX,
                    size: 16,
                    color: mbP.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Slider(
                      value: _volume,
                      min: 0,
                      max: 1,
                      onChanged: (value) {
                        setState(() => _volume = value);
                        widget.onVolumeChange(value);
                      },
                      activeColor: mbP.primary,
                      inactiveColor: mbP.border,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAlbumArtFallback(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: mbP.card,
        borderRadius: BorderRadius.circular(_isExpanded ? 16 : 0),
      ),
      child: Icon(
        LucideIcons.music,
        size: size * 0.4,
        color: mbP.textSecondary,
      ),
    );
  }
}

/// Custom track shape for the progress scrubber with waveform effect
class _CustomTrackShape extends RoundedRectSliderTrackShape {
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 4;
    final trackLeft = offset.dx;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    final trackRight = trackLeft + parentBox.size.width;
    return Rect.fromLTRB(
      trackLeft,
      trackTop,
      trackRight,
      trackTop + trackHeight,
    );
  }
}
