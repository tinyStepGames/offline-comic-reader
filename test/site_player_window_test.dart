import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/site_player_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('offline_reader/site_player_window');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('enter and close restore original non-fullscreen state', () async {
    final values = <bool>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isFullscreen') return false;
          values.add(call.arguments as bool);
          return true;
        });

    final session = SitePlayerWindow(windows: true);
    await session.enter();
    expect(session.active, isTrue);

    await session.close();
    expect(session.active, isFalse);
    expect(values, [true, false]);
  });

  test('original fullscreen is restored even after explicit exit', () async {
    final values = <bool>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isFullscreen') return true;
          values.add(call.arguments as bool);
          return true;
        });

    final session = SitePlayerWindow(windows: true);
    await session.enter();
    await session.exit();
    await session.close();

    expect(values, [true, false, true]);
    expect(session.active, isTrue);
  });

  test(
    'close during pending enter restores after the pending operation',
    () async {
      final entered = Completer<void>();
      final unblock = Completer<void>();
      final values = <bool>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'isFullscreen') return false;
            final value = call.arguments as bool;
            values.add(value);

            if (value) {
              entered.complete();
              await unblock.future;
            }
            return true;
          });

      final session = SitePlayerWindow(windows: true);
      final opening = session.enter();
      await entered.future;

      final closing = session.close();
      unblock.complete();

      await opening;
      await closing;

      expect(values, [true, false]);
      expect(session.active, isFalse);
    },
  );

  test('closing before entry never enters fullscreen', () async {
    var calls = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls++;
          return false;
        });

    final session = SitePlayerWindow(windows: true);
    await session.close();
    await session.enter();

    expect(calls, 0);
  });

  test('close is idempotent', () async {
    final values = <bool>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isFullscreen') return false;
          values.add(call.arguments as bool);
          return true;
        });

    final session = SitePlayerWindow(windows: true);
    await session.enter();
    await session.close();
    await session.close();

    expect(values, [true, false]);
  });

  test('non-Windows session sends no native calls', () async {
    var calls = 0;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls++;
          return true;
        });

    final session = SitePlayerWindow(windows: false);
    await session.enter();
    await session.exit();
    await session.close();

    expect(calls, 0);
  });

  test('failed native entry can still restore on close', () async {
    final values = <bool>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isFullscreen') return false;
          final value = call.arguments as bool;
          values.add(value);

          if (value) throw PlatformException(code: 'test_failure');
          return true;
        });

    final session = SitePlayerWindow(windows: true);

    await expectLater(session.enter(), throwsA(isA<PlatformException>()));
    await session.close();

    expect(values, [true, false]);
  });
}
