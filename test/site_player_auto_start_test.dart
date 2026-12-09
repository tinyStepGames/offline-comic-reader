import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/site_video_browser_page.dart';

void main() {
  testWidgets('configured normal viewing starts without the introduction', (
    tester,
  ) async {
    final pending = Completer<WebViewEnvironment?>();
    var calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SiteVideoBrowserPage(
          url: 'https://example.com/episode/1',
          title: 'Selected episode',
          playerSelector: 'iframe[data-player]',
          environmentLoader: () {
            calls++;
            return pending.future;
          },
        ),
      ),
    );
    await tester.pump();

    expect(calls, 1);
    expect(find.text('掲載ページを表示する'), findsNothing);
    expect(find.text('プレーヤーを準備しています…'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('site-video-browser-webview')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(null);
    await tester.pump();
  });

  testWidgets('settings verification retains the explicit introduction', (
    tester,
  ) async {
    var calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SiteVideoBrowserPage(
          url: 'https://example.com/episode/1',
          title: 'Settings verification',
          playerSelector: 'iframe[data-player]',
          verifySettings: true,
          environmentLoader: () async {
            calls++;
            return null;
          },
        ),
      ),
    );
    await tester.pump();

    expect(calls, 0);
    expect(find.text('掲載ページを表示する'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('unconfigured browser retains the introduction', (tester) async {
    var calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SiteVideoBrowserPage(
          url: 'https://example.com/episode/1',
          title: 'Unconfigured',
          environmentLoader: () async {
            calls++;
            return null;
          },
        ),
      ),
    );
    await tester.pump();

    expect(calls, 0);
    expect(find.text('掲載ページを表示する'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('invalid initial URL does not start the browser', (tester) async {
    var calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SiteVideoBrowserPage(
          url: 'http://example.com/episode/1',
          title: 'Invalid',
          playerSelector: 'iframe',
          environmentLoader: () async {
            calls++;
            return null;
          },
        ),
      ),
    );
    await tester.pump();

    expect(calls, 0);
    expect(find.textContaining('掲載ページのURLを確認できませんでした'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
