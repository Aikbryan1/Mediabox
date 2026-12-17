import 'dart:async';

import 'package:flutter/foundation.dart';

import 'music_audio_engine.dart';

class MusicPlaybackService extends ChangeNotifier {
  MusicPlaybackService({required this.baseUrl}) {
    _positionSub = _engine.positionStream.listen((value) {
      position = value;
      positionListenable.value = value;
    });
    _durationSub = _engine.durationStream.listen((value) {
      duration = value;
      durationListenable.value = value;
    });
    _playingSub = _engine.playingStream.listen((value) {
      isPlaying = value;
      notifyListeners();
    });
    _completedSub = _engine.completedStream.listen((completed) {
      if (completed) playNext();
    });
  }

  String baseUrl;
  final MusicAudioEngine _engine = MusicAudioEngine();
  final ValueNotifier<Duration> positionListenable = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> durationListenable = ValueNotifier(Duration.zero);
  final List<Map<String, dynamic>> queue = [];
  int currentIndex = -1;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool isPlaying = false;
  String? error;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _completedSub;

  Map<String, dynamic>? get currentTrack =>
      currentIndex >= 0 && currentIndex < queue.length
      ? queue[currentIndex]
      : null;

  Future<void> playQueue(
    List<Map<String, dynamic>> tracks, {
    int startIndex = 0,
  }) async {
    final nextQueue = tracks.map(Map<String, dynamic>.from).toList();
    queue
      ..clear()
      ..addAll(nextQueue);
    if (queue.isEmpty) {
      currentIndex = -1;
      position = Duration.zero;
      duration = Duration.zero;
      positionListenable.value = position;
      durationListenable.value = duration;
      await _engine.pause();
      notifyListeners();
      return;
    }
    currentIndex = startIndex.clamp(0, queue.length - 1);
    await _playCurrent();
  }

  Future<void> _playCurrent() async {
    final track = currentTrack;
    if (track == null) return;
    error = null;
    position = Duration.zero;
    duration = Duration.zero;
    positionListenable.value = position;
    durationListenable.value = duration;
    notifyListeners();
    try {
      await _engine.play(
        '$baseUrl/stream/${track['file_id']}',
        startAt: Duration(
          seconds: ((track['position_sec'] as num?)?.toDouble() ?? 0).round(),
        ),
      );
    } catch (exception) {
      error = 'Unable to play this track: $exception';
      isPlaying = false;
      notifyListeners();
    }
  }

  Future<void> togglePlayPause() async {
    if (currentTrack == null) return;
    if (isPlaying) {
      await _engine.pause();
    } else {
      await _engine.resume();
    }
  }

  Future<void> playNext() async {
    if (currentIndex + 1 >= queue.length) {
      isPlaying = false;
      notifyListeners();
      return;
    }
    currentIndex += 1;
    await _playCurrent();
  }

  Future<void> playPrevious() async {
    if (currentIndex <= 0) {
      await _engine.seek(Duration.zero);
      return;
    }
    currentIndex -= 1;
    await _playCurrent();
  }

  Future<void> seek(Duration value) => _engine.seek(value);

  void addNext(Map<String, dynamic> track) {
    final insertAt = currentIndex < 0 ? 0 : currentIndex + 1;
    queue.insert(insertAt, Map<String, dynamic>.from(track));
    if (currentIndex < 0) {
      currentIndex = 0;
      _playCurrent();
    } else if (insertAt <= currentIndex) {
      currentIndex += 1;
    }
    notifyListeners();
  }

  void addToQueue(Map<String, dynamic> track) {
    queue.add(Map<String, dynamic>.from(track));
    if (currentIndex < 0) {
      currentIndex = 0;
      _playCurrent();
    }
    notifyListeners();
  }

  void reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= queue.length) return;
    final track = queue.removeAt(oldIndex);
    queue.insert(newIndex.clamp(0, queue.length), track);
    if (oldIndex == currentIndex) {
      currentIndex = newIndex;
    } else if (oldIndex < currentIndex && newIndex >= currentIndex) {
      currentIndex -= 1;
    } else if (oldIndex > currentIndex && newIndex <= currentIndex) {
      currentIndex += 1;
    }
    notifyListeners();
  }

  void removeAt(int index) {
    if (index < 0 || index >= queue.length) return;
    queue.removeAt(index);
    if (queue.isEmpty) {
      currentIndex = -1;
      _engine.pause();
    } else if (index < currentIndex) {
      currentIndex -= 1;
    } else if (index == currentIndex) {
      currentIndex = currentIndex.clamp(0, queue.length - 1);
      _playCurrent();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _playingSub?.cancel();
    _completedSub?.cancel();
    positionListenable.dispose();
    durationListenable.dispose();
    _engine.dispose();
    super.dispose();
  }
}
