import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

class MusicAudioEngine {
  final web.HTMLAudioElement _audio = web.HTMLAudioElement();
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _duration =
      StreamController<Duration>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();
  final StreamController<bool> _completed = StreamController<bool>.broadcast();
  final List<web.EventListener> _listeners = [];

  MusicAudioEngine() {
    _listen(
      'timeupdate',
      ((web.Event _) => _position.add(_seconds(_audio.currentTime))).toJS,
    );
    _listen(
      'loadedmetadata',
      ((web.Event _) => _duration.add(_seconds(_audio.duration))).toJS,
    );
    _listen('play', ((web.Event _) => _playing.add(true)).toJS);
    _listen('pause', ((web.Event _) => _playing.add(false)).toJS);
    _listen('ended', ((web.Event _) => _completed.add(true)).toJS);
  }

  Stream<Duration> get positionStream => _position.stream;
  Stream<Duration> get durationStream => _duration.stream;
  Stream<bool> get playingStream => _playing.stream;
  Stream<bool> get completedStream => _completed.stream;

  void _listen(String event, web.EventListener listener) {
    _listeners.add(listener);
    _audio.addEventListener(event, listener);
  }

  Duration _seconds(double value) => value.isFinite && value > 0
      ? Duration(milliseconds: (value * 1000).round())
      : Duration.zero;

  Future<void> play(String url, {Duration startAt = Duration.zero}) async {
    _audio.src = url;
    if (startAt > Duration.zero) {
      _audio.currentTime = startAt.inMilliseconds / 1000;
    }
    await _audio.play().toDart;
  }

  Future<void> pause() async {
    _audio.pause();
  }

  Future<void> resume() async {
    await _audio.play().toDart;
  }

  Future<void> seek(Duration position) async {
    _audio.currentTime = position.inMilliseconds / 1000;
  }

  Future<void> dispose() async {
    for (final listener in _listeners) {
      _audio.removeEventListener('timeupdate', listener);
      _audio.removeEventListener('loadedmetadata', listener);
      _audio.removeEventListener('play', listener);
      _audio.removeEventListener('pause', listener);
      _audio.removeEventListener('ended', listener);
    }
    _audio.pause();
    _audio.removeAttribute('src');
    await _position.close();
    await _duration.close();
    await _playing.close();
    await _completed.close();
  }
}
