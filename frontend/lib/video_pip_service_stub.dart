import 'package:flutter/material.dart';

class VideoPipService extends ChangeNotifier {
  static final VideoPipService instance = VideoPipService._();
  VideoPipService._();

  bool get active => false;
  bool owns(Object player) => false;
  Widget? buildOverlay() => null;
  void retain(
    Object player,
    Object controller,
    String baseUrl,
    int fileId,
    String title,
  ) {}
  void close() {}
}
