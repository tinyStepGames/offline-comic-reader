import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/site_player_chrome.dart';

Widget host({
  bool immersive = true,
  bool pinned = false,
  VoidCallback? playerTap,
  VoidCallback? topTap,
  VoidCallback? bottomTap,
}) => MaterialApp(
  home: Scaffold(
    body: SitePlayerChrome(
      immersive: immersive,
      pinned: pinned,
      top: SizedBox(
        height: 56,
        child: FilledButton(
          key: const ValueKey('tap-test-top'),
          onPressed: topTap ?? () {},
          child: const Text('top'),
        ),
      ),
      bottom: SizedBox(
        height: 80,
        child: FilledButton(
          key: const ValueKey('tap-test-bottom'),
          onPressed: bottomTap ?? () {},
          child: const Text('bottom'),
        ),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: playerTap,
        child: const ColoredBox(color: Colors.black),
      ),
    ),
  ),
);

double opacity(WidgetTester tester, String area) => tester
    .widget<Opacity>(find.byKey(ValueKey('site-player-$area-opacity')))
    .opacity;

void expectVisible(WidgetTester tester, bool visible) {
  expect(opacity(tester, 'top'), visible ? 1 : 0);
  expect(opacity(tester, 'bottom'), visible ? 1 : 0);
}

Future<void> tapPlayer(WidgetTester tester) async {
  await tester.tapAt(const Offset(400, 300));
  await tester.pump();
}

void main() {
  testWidgets('player taps reveal hide and reveal both bars', (tester) async {
    await tester.pumpWidget(host());
    expectVisible(tester, false);

    await tapPlayer(tester);
    expectVisible(tester, true);

    await tapPlayer(tester);
    expectVisible(tester, false);

    await tapPlayer(tester);
    expectVisible(tester, true);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('default timeout is 1500 milliseconds', (tester) async {
    await tester.pumpWidget(host());
    await tapPlayer(tester);

    await tester.pump(const Duration(milliseconds: 1499));
    expectVisible(tester, true);

    await tester.pump(const Duration(milliseconds: 2));
    expectVisible(tester, false);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('player keeps receiving taps when bars toggle', (tester) async {
    var calls = 0;
    await tester.pumpWidget(host(playerTap: () => calls++));

    await tapPlayer(tester);
    await tapPlayer(tester);

    expect(calls, 2);
    expectVisible(tester, false);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('top and bottom actions do not toggle bars off', (tester) async {
    var topCalls = 0;
    var bottomCalls = 0;

    await tester.pumpWidget(
      host(topTap: () => topCalls++, bottomTap: () => bottomCalls++),
    );

    await tapPlayer(tester);

    await tester.tap(find.byKey(const ValueKey('tap-test-top')));
    await tester.pump();
    expect(topCalls, 1);
    expectVisible(tester, true);

    await tester.tap(find.byKey(const ValueKey('tap-test-bottom')));
    await tester.pump();
    expect(bottomCalls, 1);
    expectVisible(tester, true);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('drag does not toggle controls', (tester) async {
    await tester.pumpWidget(host());

    await tester.dragFrom(const Offset(400, 300), const Offset(100, 0));
    await tester.pump();
    expectVisible(tester, false);

    await tapPlayer(tester);
    expectVisible(tester, true);

    await tester.dragFrom(const Offset(400, 300), const Offset(100, 0));
    await tester.pump();
    expectVisible(tester, true);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cancelled pointer does not toggle controls', (tester) async {
    await tester.pumpWidget(host());

    final gesture = await tester.startGesture(const Offset(400, 300));
    await gesture.cancel();
    await tester.pump();

    expectVisible(tester, false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('multiple pointers do not toggle controls', (tester) async {
    await tester.pumpWidget(host());

    final first = await tester.startGesture(const Offset(350, 300), pointer: 1);
    final second = await tester.startGesture(
      const Offset(450, 300),
      pointer: 2,
    );

    await second.up();
    await first.up();
    await tester.pump();

    expectVisible(tester, false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('long press is not a visibility toggle', (tester) async {
    await tester.pumpWidget(host());

    final pointer = TestPointer(11, PointerDeviceKind.touch);
    await tester.sendEventToBinding(
      pointer.down(
        const Offset(400, 300),
        timeStamp: const Duration(seconds: 1),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendEventToBinding(
      pointer.up(timeStamp: const Duration(milliseconds: 1600)),
    );
    await tester.pump();

    expectVisible(tester, false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ordinary and pinned modes stay visible on player tap', (
    tester,
  ) async {
    await tester.pumpWidget(host(immersive: false));
    await tapPlayer(tester);
    await tester.pump(const Duration(seconds: 2));
    expectVisible(tester, true);

    await tester.pumpWidget(host(pinned: true));
    await tapPlayer(tester);
    await tester.pump(const Duration(seconds: 2));
    expectVisible(tester, true);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mouse hover reveals bars and timeout hides them', (
    tester,
  ) async {
    await tester.pumpWidget(host());

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 200));
    await mouse.moveTo(const Offset(400, 300));
    await tester.pump();

    expectVisible(tester, true);

    await tester.pump(const Duration(milliseconds: 1501));
    expectVisible(tester, false);

    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
