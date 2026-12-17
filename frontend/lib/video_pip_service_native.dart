import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class VideoPipService extends ChangeNotifier {
  static final VideoPipService instance = VideoPipService._();
  VideoPipService._();

  Player? _player;
  VideoController? _controller;
  String _baseUrl = '';
  String _title = '';
  int _fileId = 0;
  Timer? _progressTimer;

  bool get active => _player != null && _controller != null;

  bool owns(Object player) => identical(_player, player);

  void retain(
    Object player,
    Object controller,
    String baseUrl,
    int fileId,
    String title,
  ) {
    if (player is! Player || controller is! VideoController) return;
    _player = player;
    _controller = controller;
    _baseUrl = baseUrl;
    _fileId = fileId;
    _title = title;
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _syncProgress(),
    );
    notifyListeners();
  }

  Future<void> _syncProgress() async {
    final player = _player;
    if (player == null) return;
    final position = player.state.position.inMilliseconds / 1000;
    final duration = player.state.duration.inMilliseconds / 1000;
    if (position <= 0 || duration <= 0) return;
    try {
      await http.post(
        Uri.parse('$_baseUrl/files/$_fileId/progress'),
        headers: {'Content-Type': 'application/json'},
        body: '{"position_sec": $position, "duration_sec": $duration}',
      );
    } catch (exception) {
      debugPrint('PiP progress update failed: $exception');
    }
  }

  Widget buildOverlay() => _VideoPipOverlay(service: this);

  Future<void> close() async {
    final player = _player;
    _progressTimer?.cancel();
    _progressTimer = null;
    _player = null;
    _controller = null;
    notifyListeners();
    await _syncProgressWith(player);
    await player?.dispose();
  }

  Future<void> _syncProgressWith(Player? player) async {
    if (player == null) return;
    final position = player.state.position.inMilliseconds / 1000;
    final duration = player.state.duration.inMilliseconds / 1000;
    if (position <= 0 || duration <= 0) return;
    try {
      await http.post(
        Uri.parse('$_baseUrl/files/$_fileId/progress'),
        headers: {'Content-Type': 'application/json'},
        body: '{"position_sec": $position, "duration_sec": $duration}',
      );
    } catch (exception) {
      debugPrint('PiP progress update failed: $exception');
    }
  }

  Widget _buildWindow(ValueChanged<Offset> onDrag) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return Material(
      elevation: 18,
      color: Colors.black,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            onPanUpdate: (details) => onDrag(details.delta),
            child: Container(
              height: 34,
              color: Colors.black87,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  const Icon(Icons.picture_in_picture_alt, size: 15),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close mini-player',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    onPressed: close,
                    icon: const Icon(Icons.close, size: 17),
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: Video(controller: controller)),
        ],
      ),
    );
  }
}

class _VideoPipOverlay extends StatefulWidget {
  final VideoPipService service;
  const _VideoPipOverlay({required this.service});

  static Offset _position = const Offset(900, 600);

  @override
  State<_VideoPipOverlay> createState() => _VideoPipOverlayState();
}

class _VideoPipOverlayState extends State<_VideoPipOverlay> {
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.service,
      builder: (context, _) {
        if (!widget.service.active) return const SizedBox.shrink();
        return LayoutBuilder(
          builder: (context, constraints) {
            const width = 340.0;
            const height = 225.0;
            final maxX = math.max(0.0, constraints.maxWidth - width);
            final maxY = math.max(0.0, constraints.maxHeight - height);
            final current = _VideoPipOverlay._position;
            final left = current.dx.clamp(0.0, maxX);
            final top = current.dy.clamp(0.0, maxY);
            _VideoPipOverlay._position = Offset(left, top);
            return Positioned(
              left: left,
              top: top,
              width: width,
              height: height,
              child: widget.service._buildWindow(
                (delta) => setState(() => _VideoPipOverlay._position += delta),
              ),
            );
          },
        );
      },
    );
  }
}
