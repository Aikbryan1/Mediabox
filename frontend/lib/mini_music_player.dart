import 'package:flutter/material.dart';

import 'music_playback_service.dart';
import 'theme.dart';

Widget _playbackSlider(MusicPlaybackService playback) {
  return AnimatedBuilder(
    animation: Listenable.merge([
      playback.positionListenable,
      playback.durationListenable,
    ]),
    builder: (context, _) {
      final totalMs = playback.durationListenable.value.inMilliseconds;
      final positionMs = playback.positionListenable.value.inMilliseconds.clamp(
        0,
        totalMs > 0 ? totalMs : 0,
      );
      return Slider(
        value: totalMs == 0 ? 0 : positionMs.toDouble(),
        max: totalMs > 0 ? totalMs.toDouble() : 1,
        onChanged: totalMs > 0
            ? (value) => playback.seek(Duration(milliseconds: value.round()))
            : null,
      );
    },
  );
}

class MiniMusicPlayer extends StatelessWidget {
  final MusicPlaybackService playback;
  final String baseUrl;

  const MiniMusicPlayer({
    super.key,
    required this.playback,
    required this.baseUrl,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: playback,
      builder: (context, _) {
        final track = playback.currentTrack;
        if (track == null) return const SizedBox.shrink();
        final fileId = track['file_id'];
        return Material(
          color: mbP.surface,
          child: Container(
            height: 80,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: mbP.border)),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: Image.network(
                    '$baseUrl/music/art/$fileId',
                    width: 52,
                    height: 52,
                    fit: BoxFit.cover,
                    cacheWidth: 156,
                    cacheHeight: 156,
                    errorBuilder: (_, _, _) => Container(
                      width: 52,
                      height: 52,
                      color: kCardColor,
                      child: Icon(Icons.music_note, color: mbP.textSecondary),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 190,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track['title']?.toString() ?? 'Unknown track',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mbP.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        track['artist']?.toString() ?? 'Unknown artist',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mbP.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Previous track',
                  onPressed: playback.playPrevious,
                  icon: const Icon(Icons.skip_previous_rounded),
                ),
                IconButton.filledTonal(
                  tooltip: playback.isPlaying ? 'Pause' : 'Play',
                  onPressed: playback.togglePlayPause,
                  icon: Icon(
                    playback.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                  ),
                ),
                IconButton(
                  tooltip: 'Next track',
                  onPressed: playback.playNext,
                  icon: const Icon(Icons.skip_next_rounded),
                ),
                const SizedBox(width: 8),
                Expanded(child: _playbackSlider(playback)),
                IconButton(
                  tooltip: 'Queue',
                  onPressed: () => showMusicQueueSheet(context, playback),
                  icon: const Icon(Icons.queue_music_rounded),
                ),
                IconButton(
                  tooltip: 'Expand player',
                  onPressed: () =>
                      showExpandedMusicPlayer(context, playback, baseUrl),
                  icon: const Icon(Icons.keyboard_arrow_up_rounded),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> showExpandedMusicPlayer(
    BuildContext context,
    MusicPlaybackService playback,
    String baseUrl,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kSurfaceColor,
      builder: (context) => SafeArea(
        child: AnimatedBuilder(
          animation: playback,
          builder: (context, _) {
            final track = playback.currentTrack;
            if (track == null) return const SizedBox.shrink();
            return SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.82,
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          'Now Playing',
                          style: TextStyle(
                            color: mbP.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Close expanded player',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        ),
                      ],
                    ),
                    const Spacer(),
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: 340,
                        maxHeight: 340,
                      ),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Image.network(
                            '$baseUrl/music/art/${track['file_id']}',
                            fit: BoxFit.cover,
                            cacheWidth: 720,
                            cacheHeight: 720,
                            errorBuilder: (_, _, _) => ColoredBox(
                              color: kCardColor,
                              child: Icon(
                                Icons.album_rounded,
                                size: 100,
                                color: mbP.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      track['title']?.toString() ?? 'Unknown track',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: mbP.textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      track['artist']?.toString() ?? 'Unknown artist',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: mbP.textSecondary),
                    ),
                    const SizedBox(height: 16),
                    _playbackSlider(playback),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Previous track',
                          onPressed: playback.playPrevious,
                          icon: const Icon(
                            Icons.skip_previous_rounded,
                            size: 34,
                          ),
                        ),
                        const SizedBox(width: 14),
                        IconButton.filled(
                          tooltip: playback.isPlaying ? 'Pause' : 'Play',
                          onPressed: playback.togglePlayPause,
                          icon: Icon(
                            playback.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                        ),
                        const SizedBox(width: 14),
                        IconButton(
                          tooltip: 'Next track',
                          onPressed: playback.playNext,
                          icon: const Icon(Icons.skip_next_rounded, size: 34),
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          tooltip: 'Open queue',
                          onPressed: () =>
                              showMusicQueueSheet(context, playback),
                          icon: const Icon(Icons.queue_music_rounded),
                        ),
                      ],
                    ),
                    const Spacer(),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

Future<void> showMusicQueueSheet(
  BuildContext context,
  MusicPlaybackService playback,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: kSurfaceColor,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: AnimatedBuilder(
          animation: playback,
          builder: (context, _) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                child: Row(
                  children: [
                    Text(
                      'Queue • ${playback.queue.length} tracks',
                      style: TextStyle(
                        color: mbP.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Close queue',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ReorderableListView.builder(
                  itemCount: playback.queue.length,
                  onReorderItem: playback.reorder,
                  itemBuilder: (context, index) {
                    final track = playback.queue[index];
                    return ListTile(
                      key: ValueKey('${track['file_id']}:$index'),
                      leading: Icon(
                        index == playback.currentIndex
                            ? Icons.volume_up
                            : Icons.music_note,
                        color: index == playback.currentIndex
                            ? mbP.primary
                            : mbP.textSecondary,
                      ),
                      title: Text(
                        track['title']?.toString() ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        track['artist']?.toString() ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () =>
                          playback.playQueue(playback.queue, startIndex: index),
                      trailing: IconButton(
                        tooltip: 'Remove from queue',
                        onPressed: () => playback.removeAt(index),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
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
