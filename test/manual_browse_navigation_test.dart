import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/manual_browse_navigation_menu.dart';
import 'package:offline_comic_reader/services/browse_webview_state.dart';
import 'package:offline_comic_reader/services/raw_search_request.dart';

void main() {
  test('home is restricted to the original validated origin', () {
    final request = manualSearchEntryRequest(
      input: 'https://example.com/search/魔法%20学園/page/2?sort=new',
      allowedOrigin: 'https://example.com',
      openHome: true,
    );

    expect(request.toString(), 'https://example.com/');
  });

  test('original request preserves Japanese spaces and page number', () {
    const input = 'https://example.com/search/魔法%20学園/page/2?sort=new';

    final request = manualSearchEntryRequest(
      input: input,
      allowedOrigin: 'https://example.com',
      openHome: false,
    );

    expect(request.toString(), input);
    expect(request.toString(), isNot(contains('%2520')));
  });

  test('invalid and cross-origin requests remain rejected', () {
    for (final openHome in [false, true]) {
      for (final input in [
        'http://example.com/search/test',
        'https://user:password@example.com/search/test',
        'https://other.example/search/test',
        'https://example.com/search/魔法#fragment',
      ]) {
        expect(
          () => manualSearchEntryRequest(
            input: input,
            allowedOrigin: 'https://example.com',
            openHome: openHome,
          ),
          throwsFormatException,
        );
      }
    }
  });

  test('persistent browsing is enabled on Windows iOS and Android', () {
    for (final platform in ['windows', 'ios', 'android']) {
      expect(
        usePersistentBrowseWebView(
          requested: true,
          isWindows: platform == 'windows',
          isIOS: platform == 'ios',
          isAndroid: platform == 'android',
        ),
        isTrue,
      );

      expect(
        usePersistentBrowseWebView(
          requested: false,
          isWindows: platform == 'windows',
          isIOS: platform == 'ios',
          isAndroid: platform == 'android',
        ),
        isFalse,
      );
    }
  });

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets('manual menu works with ${platform.name} theme', (
      tester,
    ) async {
      final selections = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform),
          home: Scaffold(
            appBar: AppBar(
              actions: [
                ManualBrowseNavigationMenu(
                  enabled: true,
                  onSelected: selections.add,
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('サイト内の移動'));
      await tester.pumpAndSettle();
      expect(find.text('サイトトップから操作'), findsOneWidget);
      expect(find.text('元の取得先URLを開く'), findsOneWidget);

      await tester.tap(find.text('サイトトップから操作'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('サイト内の移動'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('元の取得先URLを開く'));
      await tester.pumpAndSettle();

      expect(selections, [true, false]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('menu is disabled while navigation is unavailable', (
    tester,
  ) async {
    final selections = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              ManualBrowseNavigationMenu(
                enabled: false,
                onSelected: selections.add,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('サイト内の移動'));
    await tester.pumpAndSettle();

    expect(find.text('サイトトップから操作'), findsNothing);
    expect(selections, isEmpty);
  });

  test('reader wires the menu without a Windows-only gate', () {
    final source = File('lib/rendered_rule_page.dart').readAsStringSync();

    final start = source.indexOf(
      '  Widget _buildBrowser(BuildContext context)',
    );
    expect(start, greaterThanOrEqualTo(0));

    final end = source.indexOf('    body: SafeArea(', start);
    expect(end, greaterThan(start));

    final appBar = source.substring(start, end);

    expect(appBar, contains('if (widget.manualCapture)'));
    expect(appBar, contains('ManualBrowseNavigationMenu('));
    expect(appBar, isNot(contains('Platform.isWindows')));
    expect(source, contains('_manualNavigationBusy ||'));
    expect(
      source,
      contains('controller.loadUrl(urlRequest: URLRequest(url: request))'),
    );
    expect(source, contains('incognito: !usePersistentBrowseWebView('));
  });
}
