import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/site_player_chrome.dart';

Widget host({
  required bool immersive,
  bool pinned = false,
  Widget? child,
  VoidCallback? action,
}) => MaterialApp(
  home: Scaffold(
    body: SitePlayerChrome(
      immersive: immersive,
      pinned: pinned,
      top: SizedBox(
        height: 56,
        child: FilledButton(
          onPressed: action ?? () {},
          child: const Text('top action'),
        ),
      ),
      bottom: const SizedBox(height: 80, child: Text('bottom controls')),
      child: child ?? const ColoredBox(color: Colors.black),
    ),
  ),
);

double topOpacity(WidgetTester tester) => tester
    .widget<Opacity>(find.byKey(const ValueKey('site-player-top-opacity')))
    .opacity;

void main() {
  testWidgets('ordinary mode leaves controls visible', (tester) async {
    await tester.pumpWidget(host(immersive: false));
    await tester.pump(const Duration(seconds: 4));

    expect(topOpacity(tester), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('immersive mode starts with hidden controls', (tester) async {
    await tester.pumpWidget(host(immersive: true));

    expect(topOpacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('touch reveals controls then timeout hides them', (tester) async {
    await tester.pumpWidget(host(immersive: true));

    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    expect(topOpacity(tester), 1);

    await tester.pump(const Duration(seconds: 4));

    expect(topOpacity(tester), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hidden controls do not consume a player tap', (tester) async {
    var actions = 0;

    await tester.pumpWidget(host(immersive: true, action: () => actions++));

    await tester.tapAt(const Offset(400, 25));
    await tester.pump();

    expect(actions, 0);
    expect(topOpacity(tester), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pinned controls do not disappear while menu is in use', (
    tester,
  ) async {
    await tester.pumpWidget(host(immersive: true, pinned: true));
    await tester.pump(const Duration(seconds: 5));

    expect(topOpacity(tester), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('control visibility does not change player dimensions', (
    tester,
  ) async {
    final playerKey = GlobalKey();
    final child = SizedBox.expand(key: playerKey);

    await tester.pumpWidget(host(immersive: false, child: child));
    final before = tester.getSize(find.byKey(playerKey));

    await tester.pumpWidget(host(immersive: true, child: child));
    await tester.pump();

    expect(tester.getSize(find.byKey(playerKey)), before);

    await tester.tapAt(const Offset(400, 300));
    await tester.pump();

    expect(tester.getSize(find.byKey(playerKey)), before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('narrow screen has no layout exception', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(host(immersive: true, pinned: true));
    await tester.pump();

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
