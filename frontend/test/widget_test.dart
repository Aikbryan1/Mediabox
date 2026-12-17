// Compile smoke test: imports the app shell and checks the root widget
// class exists. Full UI tests are skipped because the shell performs HTTP
// calls on startup, which need a live backend.

import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/main.dart';

void main() {
  test('Mediabox root widget class exists', () {
    expect(MediaboxApp, isNotNull);
  });
}
