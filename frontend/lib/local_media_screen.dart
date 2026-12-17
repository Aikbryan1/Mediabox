import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _LocalMediaFile {
  const _LocalMediaFile(this.file, this.isAudio);

  final File file;
  final bool isAudio;
}

class LocalMediaScreen extends StatefulWidget {
  const LocalMediaScreen({super.key});

  @override
  State<LocalMediaScreen> createState() => _LocalMediaScreenState();
}

class _LocalMediaScreenState extends State<LocalMediaScreen> {
  static const _permissionChannel = MethodChannel(
    'mediabox/media_permissions',
  );
  static const _videoExtensions = {
    '.mp4',
    '.mkv',
    '.avi',
    '.mov',
    '.webm',
    '.m4v',
    '.mpeg',
    '.mpg',
    '.ts',
  };
  static const _audioExtensions = {
    '.mp3',
    '.flac',
    '.wav',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
  };

  List<_LocalMediaFile> _files = [];
  bool _scanning = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scanDefaultFolders();
  }

  Future<bool> _requestPermissions() async {
    try {
      return await _permissionChannel.invokeMethod<bool>(
            'requestMediaPermissions',
          ) ??
          false;
    } on PlatformException catch (error) {
      _error = error.message ?? 'Media permissions could not be requested.';
      return false;
    }
  }

  Future<void> _scanDefaultFolders() async {
    final granted = await _requestPermissions();
    if (!granted) {
      if (mounted) {
        setState(() {
          _error ??= 'Allow video and audio access to scan /Movies and /Music.';
        });
      }
      return;
    }
    await _scanDirectories([
      Directory('/storage/emulated/0/Movies'),
      Directory('/storage/emulated/0/Music'),
    ]);
  }

  Future<void> _scanDirectories(List<Directory> roots) async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    final found = <String, _LocalMediaFile>{};
    var readableRoots = 0;
    for (final root in roots) {
      try {
        if (!await root.exists()) continue;
        readableRoots++;
        await for (final entity in root.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final dot = entity.path.lastIndexOf('.');
          if (dot < 0) continue;
          final extension = entity.path.substring(dot).toLowerCase();
          final isAudio = _audioExtensions.contains(extension);
          if (isAudio || _videoExtensions.contains(extension)) {
            found[entity.path] = _LocalMediaFile(entity, isAudio);
          }
        }
      } on FileSystemException catch (error) {
        _error = error.message;
      }
    }
    if (!mounted) return;
    setState(() {
      _files = found.values.toList()
        ..sort((a, b) => a.file.path.toLowerCase().compareTo(b.file.path.toLowerCase()));
      _scanning = false;
      if (_files.isEmpty && _error == null) {
        _error = readableRoots == 0
            ? 'The default /Movies and /Music folders were not found.'
            : 'No supported local media files were found.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('On-Device Media'),
        actions: [
          IconButton(
            tooltip: 'Rescan local folders',
            onPressed: _scanning ? null : _scanDefaultFolders,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _scanning
          ? const Center(child: CircularProgressIndicator())
          : _files.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.folder_off_outlined, size: 44),
                    const SizedBox(height: 12),
                    Text(_error ?? 'No local media found.', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _scanDefaultFolders,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Scan Again'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              itemCount: _files.length,
              itemBuilder: (context, index) {
                final entry = _files[index];
                return ListTile(
                  leading: Icon(
                    entry.isAudio ? Icons.music_note : Icons.movie_outlined,
                  ),
                  title: Text(
                    entry.file.uri.pathSegments.isEmpty
                        ? entry.file.path
                        : Uri.decodeComponent(entry.file.uri.pathSegments.last),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    entry.file.parent.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _LocalMediaPlayer(file: entry),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _LocalMediaPlayer extends StatefulWidget {
  const _LocalMediaPlayer({required this.file});

  final _LocalMediaFile file;

  @override
  State<_LocalMediaPlayer> createState() => _LocalMediaPlayerState();
}

class _LocalMediaPlayerState extends State<_LocalMediaPlayer> {
  late final Player _player;
  late final VideoController _videoController;
  final ValueNotifier<Duration> _position = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> _duration = ValueNotifier(Duration.zero);
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration>? _durationSubscription;

  @override
  void initState() {
    super.initState();
    MediaKit.ensureInitialized();
    _player = Player();
    _videoController = VideoController(_player);
    _positionSubscription = _player.stream.position.listen((value) {
      _position.value = value;
    });
    _durationSubscription = _player.stream.duration.listen((value) {
      _duration.value = value;
    });
    _player.open(Media(widget.file.file.path));
  }

  @override
  void dispose() {
    _positionSubscription?.cancel();
    _durationSubscription?.cancel();
    _position.dispose();
    _duration.dispose();
    _player.dispose();
    super.dispose();
  }

  String _format(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = value.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  void _skip(Duration delta) {
    final target = (_position.value + delta).inMilliseconds
        .clamp(0, _duration.value.inMilliseconds);
    _player.seek(Duration(milliseconds: target));
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.file.file.uri.pathSegments.isEmpty
        ? widget.file.file.path
        : Uri.decodeComponent(widget.file.file.uri.pathSegments.last);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Column(
        children: [
          Expanded(
            child: widget.file.isAudio
                ? const Center(
                    child: Icon(
                      Icons.music_note_rounded,
                      size: 96,
                      color: Colors.white70,
                    ),
                  )
                : Video(
                    controller: _videoController,
                    controls: NoVideoControls,
                  ),
          ),
          AnimatedBuilder(
            animation: Listenable.merge([_position, _duration]),
            builder: (context, _) {
              final total = _duration.value.inMilliseconds.toDouble();
              final current = _position.value.inMilliseconds
                  .clamp(0, _duration.value.inMilliseconds)
                  .toDouble();
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                child: Column(
                  children: [
                    Slider(
                      value: total > 0 ? current : 0,
                      max: total > 0 ? total : 1,
                      onChanged: total <= 0
                          ? null
                          : (value) => _player.seek(
                              Duration(milliseconds: value.round()),
                            ),
                    ),
                    Row(
                      children: [
                        Text(
                          _format(_position.value),
                          style: const TextStyle(color: Colors.white70),
                        ),
                        const Spacer(),
                        IconButton(
                          color: Colors.white,
                          onPressed: () => _skip(const Duration(seconds: -10)),
                          icon: const Icon(Icons.replay_10),
                        ),
                        StreamBuilder<bool>(
                          stream: _player.stream.playing,
                          builder: (context, snapshot) => IconButton(
                            color: Colors.white,
                            onPressed: _player.playOrPause,
                            icon: Icon(
                              snapshot.data == true
                                  ? Icons.pause
                                  : Icons.play_arrow,
                            ),
                          ),
                        ),
                        IconButton(
                          color: Colors.white,
                          onPressed: () => _skip(const Duration(seconds: 10)),
                          icon: const Icon(Icons.forward_10),
                        ),
                        const Spacer(),
                        Text(
                          _format(_duration.value),
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
