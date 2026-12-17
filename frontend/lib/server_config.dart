import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

class ServerConfig {
  static const _serverUrlKey = 'mediabox_server_url';

  static String get defaultUrl => !kIsWeb && Platform.isAndroid
      ? 'http://10.0.2.2:8000'
      : 'http://127.0.0.1:8000';

  static Future<String> load() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(_serverUrlKey) ?? defaultUrl;
  }

  static Future<void> save(String url) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_serverUrlKey, url);
  }
}
