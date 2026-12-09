import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/site_player_presentation.dart';

class RetainedProbe extends StatefulWidget {
  const RetainedProbe({
    super.key,
    required this.onCreated,
    required this.onTap,
  });

  final VoidCallback onCreated;
  final VoidCallback onTap;

  @override
  State<RetainedProbe> createState() => _RetainedProbeState();
}

class _RetainedProbeState extends State<RetainedProbe> {
  @override
  void initState() {
    super.initState();
    widget.onCreated();
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: Center(
      child: FilledButton(
        key: const ValueKey('underlying-player-button'),
        onPressed: widget.onTap,
        child: const Text('underlying player'),
      ),
    ),
  );
}

Widget host({
  required bool concealed,
  required bool waiting,
  required Widget child,
  VoidCallback? retry,
  VoidCallback? showPage,
}) => MaterialApp(
  home: Scaffold(
    body: SitePlayerPresentation(
      concealed: concealed,
      waiting: waiting,
      message: 'test failure',
      onRetry: retry ?? () {},
      onShowPage: showPage ?? () {},
      child: child,
    ),
  ),
);

void main() {
  testWidgets('hidden child retains size and is not recreated on reveal', (
    tester,
  ) async {
    var creations = 0;
    final probeKey = GlobalKey();
    final probe = RetainedProbe(
      key: probeKey,
      onCreated: () => creations++,
      onTap: () {},
    );

    await tester.pumpWidget(host(concealed: true, waiting: true, child: probe));
    await tester.pump();

    final hiddenSize = tester.getSize(find.byKey(probeKey));
    expect(hiddenSize.width, greaterThan(0));
    expect(hiddenSize.height, greaterThan(0));
    expect(creations, 1);
    expect(
      find.byKey(const ValueKey('site-player-loading-cover')),
      findsOneWidget,
    );

    final opacity = find.descendant(
      of: find.byType(SitePlayerPresentation),
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(opacity).opacity, 0);

    await tester.pumpWidget(
      host(concealed: false, waiting: false, child: probe),
    );
    await tester.pump();

    expect(tester.getSize(find.byKey(probeKey)), hiddenSize);
    expect(creations, 1);
    expect(tester.widget<Opacity>(opacity).opacity, 1);
    expect(
      find.byKey(const ValueKey('site-player-loading-cover')),
      findsNothing,
    );
  });

  testWidgets('concealed child ignores input and fallback remains usable', (
    tester,
  ) async {
    var taps = 0;
    var showPageCalls = 0;
    var retryCalls = 0;

    await tester.pumpWidget(
      host(
        concealed: true,
        waiting: false,
        child: RetainedProbe(onCreated: () {}, onTap: () => taps++),
        retry: () => retryCalls++,
        showPage: () => showPageCalls++,
      ),
    );
    await tester.pump();

    final underlying = find.byKey(const ValueKey('underlying-player-button'));
    await tester.tap(underlying, warnIfMissed: false);
    await tester.pump();

    expect(taps, 0);

    await tester.tap(find.byKey(const ValueKey('site-player-reveal-retry')));
    await tester.pump();
    expect(retryCalls, 1);

    await tester.tap(
      find.byKey(const ValueKey('site-player-reveal-show-page')),
    );
    await tester.pump();
    expect(showPageCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('waiting shows only loading message without fallback controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(concealed: true, waiting: true, child: const SizedBox.expand()),
    );
    await tester.pump();

    expect(find.text('プレーヤーを準備しています…'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('site-player-reveal-show-page')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('site-player-reveal-retry')),
      findsNothing,
    );
  });

  testWidgets('revealed child accepts normal player input', (tester) async {
    var taps = 0;

    await tester.pumpWidget(
      host(
        concealed: false,
        waiting: false,
        child: RetainedProbe(onCreated: () {}, onTap: () => taps++),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('underlying-player-button')));
    await tester.pump();

    expect(taps, 1);
  });

  testWidgets('fallback fits a narrow screen without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      host(concealed: true, waiting: false, child: const SizedBox.expand()),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
