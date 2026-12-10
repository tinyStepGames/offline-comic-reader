import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/site_player_presentation.dart';

class _PaintProbe extends CustomPainter {
  _PaintProbe(this.onPaint);

  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.red);
  }

  @override
  bool shouldRepaint(covariant _PaintProbe oldDelegate) => true;
}

Widget _host({
  required bool concealed,
  required bool keepChildPainted,
  required Widget child,
  bool waiting = true,
  VoidCallback? onRetry,
  VoidCallback? onShowPage,
}) => MaterialApp(
  home: Scaffold(
    body: SitePlayerPresentation(
      concealed: concealed,
      waiting: waiting,
      keepChildPainted: keepChildPainted,
      message: 'test failure',
      onRetry: onRetry ?? () {},
      onShowPage: onShowPage ?? () {},
      child: child,
    ),
  ),
);

void main() {
  testWidgets('legacy mode still skips concealed child painting', (
    tester,
  ) async {
    var paints = 0;

    await tester.pumpWidget(
      _host(
        concealed: true,
        keepChildPainted: false,
        child: CustomPaint(
          painter: _PaintProbe(() => paints++),
          child: const SizedBox.expand(),
        ),
      ),
    );

    expect(paints, 0);
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0);
    expect(
      find.byKey(const ValueKey('site-player-loading-cover')),
      findsOneWidget,
    );
  });

  testWidgets('iOS mode paints child behind an opaque black cover', (
    tester,
  ) async {
    var paints = 0;
    final childKey = GlobalKey();

    await tester.pumpWidget(
      _host(
        concealed: true,
        keepChildPainted: true,
        child: CustomPaint(
          key: childKey,
          painter: _PaintProbe(() => paints++),
          child: const SizedBox.expand(),
        ),
      ),
    );

    expect(paints, greaterThan(0));
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);

    final size = tester.getSize(find.byKey(childKey));
    expect(size.width, greaterThan(0));
    expect(size.height, greaterThan(0));

    final cover = tester.widget<ColoredBox>(
      find.byKey(const ValueKey('site-player-loading-cover')),
    );

    expect(cover.color, Colors.black);
    expect(find.text('プレーヤーを準備しています…'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS concealed child is retained and cannot receive taps', (
    tester,
  ) async {
    var taps = 0;
    final childKey = GlobalKey();

    final child = SizedBox.expand(
      key: childKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => taps++,
        child: const ColoredBox(color: Colors.red),
      ),
    );

    await tester.pumpWidget(
      _host(concealed: true, keepChildPainted: true, child: child),
    );

    final originalElement = childKey.currentContext;
    final originalSize = tester.getSize(find.byKey(childKey));

    await tester.tapAt(tester.getCenter(find.byKey(childKey)));
    await tester.pump();

    expect(taps, 0);

    await tester.pumpWidget(
      _host(concealed: false, keepChildPainted: true, child: child),
    );

    expect(identical(childKey.currentContext, originalElement), true);
    expect(tester.getSize(find.byKey(childKey)), originalSize);
    expect(
      find.byKey(const ValueKey('site-player-loading-cover')),
      findsNothing,
    );

    await tester.tapAt(tester.getCenter(find.byKey(childKey)));
    await tester.pump();

    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS failure controls remain usable above the cover', (
    tester,
  ) async {
    var retries = 0;
    var showPageCalls = 0;

    await tester.pumpWidget(
      _host(
        concealed: true,
        waiting: false,
        keepChildPainted: true,
        onRetry: () => retries++,
        onShowPage: () => showPageCalls++,
        child: const SizedBox.expand(),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('site-player-reveal-retry')));
    await tester.pump();

    await tester.tap(
      find.byKey(const ValueKey('site-player-reveal-show-page')),
    );
    await tester.pump();

    expect(retries, 1);
    expect(showPageCalls, 1);
    expect(tester.takeException(), isNull);
  });
}
