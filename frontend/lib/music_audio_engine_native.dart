import 'package:media_kit/media_kit.dart';

class MusicAudioEngine {
  late final Player player;

  MusicAudioEngine() {
    MediaKit.ensureInitialized();
    player = Player();
  }

  Stream<Duration> get positionStream => player.stream.position;
  Stream<Duration> get durationStream => player.stream.duration;
  Stream<bool> get playingStream => player.stream.playing;
  Stream<bool> get completedStream => player.stream.completed;

  Future<void> play(String url, {Duration startAt = Duration.zero}) async {
    await player.open(Media(url), play: true);
    if (startAt > Duration.zero) {
      await player.seek(startAt);
    }
  }

  Future<void> pause() => player.pause();
  Future<void> resume() => player.play();
  Future<void> seek(Duration position) => player.seek(position);
  Future<void> dispose() => player.dispose();
}
