import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/site_player_ios_audio.dart';
import 'package:offline_comic_reader/services/site_player_webview_settings.dart';
import 'package:offline_comic_reader/site_player_view_menu.dart';

Widget menuHost({
  required bool busy,
  required bool concealed,
  required ValueChanged<String> onSelected,
}) => MaterialApp(
  home: Scaffold(
    appBar: AppBar(
      actions: [
        PopupMenuButton<String>(
          onSelected: onSelected,
          itemBuilder: (_) =>
              sitePlayerViewMenuItems(busy: busy, concealed: concealed),
        ),
      ],
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('view switches are hidden until the overflow menu opens', (
    tester,
  ) async {
    String? selected;

    await tester.pumpWidget(
      menuHost(
        busy: false,
        concealed: false,
        onSelected: (value) => selected = value,
      ),
    );

    expect(find.text('プレーヤーのみ表示'), findsNothing);
    expect(find.text('ページ全体を表示'), findsNothing);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();

    expect(find.text('プレーヤーのみ表示'), findsOneWidget);
    expect(find.text('ページ全体を表示'), findsOneWidget);

    await tester.tap(find.text('プレーヤーのみ表示'));
    await tester.pumpAndSettle();

    expect(selected, 'player-focus');
  });

  testWidgets('full page action remains selectable while concealed', (
    tester,
  ) async {
    String? selected;

    await tester.pumpWidget(
      menuHost(
        busy: false,
        concealed: true,
        onSelected: (value) => selected = value,
      ),
    );

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();

    final focus = tester.widget<PopupMenuItem<String>>(
      find.byKey(const ValueKey('site-player-focus')),
    );
    final restore = tester.widget<PopupMenuItem<String>>(
      find.byKey(const ValueKey('site-player-restore')),
    );

    expect(focus.enabled, false);
    expect(restore.enabled, true);

    await tester.tap(find.text('ページ全体を表示'));
    await tester.pumpAndSettle();

    expect(selected, 'player-restore');
  });

  test('both menu actions are disabled while busy', () {
    final items = sitePlayerViewMenuItems(
      busy: true,
      concealed: false,
    ).whereType<PopupMenuItem<String>>();

    expect(items.length, 2);
    expect(items.every((item) => !item.enabled), true);
  });

  test('iOS explicitly allows native PiP in both display modes', () {
    for (final desktop in [false, true]) {
      final settings = buildSitePlayerWebViewSettings(
        isIOS: true,
        desktopMode: desktop,
      );

      expect(settings.allowsPictureInPictureMediaPlayback, true);
      expect(settings.mediaPlaybackRequiresUserGesture, true);
      expect(settings.incognito, true);
    }
  });

  test('non-iOS settings remain identical to the legacy settings', () {
    final legacy = InAppWebViewSettings(
      javaScriptEnabled: true,
      useShouldOverrideUrlLoading: true,
      mediaPlaybackRequiresUserGesture: true,
      allowsInlineMediaPlayback: true,
      javaScriptCanOpenWindowsAutomatically: false,
      supportMultipleWindows: true,
      allowFileAccessFromFileURLs: false,
      allowUniversalAccessFromFileURLs: false,
      useOnDownloadStart: true,
      incognito: true,
    );

    for (final desktop in [false, true]) {
      final actual = buildSitePlayerWebViewSettings(
        isIOS: false,
        desktopMode: desktop,
      );

      expect(actual.toMap(), legacy.toMap());
    }
  });

  const channel = MethodChannel('test/site-player-ios-audio');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('non-iOS does not call the native audio channel', () async {
    final calls = <MethodCall>[];

    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });

    final audio = SitePlayerIosAudio(ios: false, channel: channel);

    await audio.prepare();
    await audio.close();

    expect(calls, isEmpty);
  });

  test('audio prepare and release are idempotent and share an owner', () async {
    final calls = <MethodCall>[];

    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });

    final audio = SitePlayerIosAudio(ios: true, channel: channel);

    await audio.prepare();
    await audio.prepare();
    await audio.close();
    await audio.close();
    await audio.prepare();

    expect(calls.map((call) => call.method), ['prepare', 'release']);
    expect(calls.first.arguments, calls.last.arguments);
  });

  test('closing during native prepare releases it after completion', () async {
    final entered = Completer<void>();
    final prepared = Completer<bool>();
    final calls = <String>[];

    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'prepare') {
        entered.complete();
        return prepared.future;
      }
      return true;
    });

    final audio = SitePlayerIosAudio(ios: true, channel: channel);
    final preparing = audio.prepare();

    await entered.future;

    final closing = audio.close();
    prepared.complete(true);

    await preparing;
    await closing;

    expect(calls, ['prepare', 'release']);
  });

  test(
    'native audio failure does not prevent ordinary playback setup',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'UNAVAILABLE');
      });

      final audio = SitePlayerIosAudio(ios: true, channel: channel);

      await expectLater(audio.prepare(), completes);
      await expectLater(audio.close(), completes);
    },
  );
}
