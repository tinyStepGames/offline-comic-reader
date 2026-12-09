import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/list_extraction_rule.dart';
import 'package:offline_comic_reader/services/site_reading_settings.dart';
import 'package:offline_comic_reader/services/site_rule_store.dart';
import 'package:offline_comic_reader/services/video_source.dart';
import 'package:offline_comic_reader/site_video_browser_page.dart';
import 'package:offline_comic_reader/video_source_editor_page.dart';

SavedSiteRule makeSite({bool savedVideo = false}) {
  final fields = defaultListFields();
  fields['title'] = const ListFieldRule(selector: '.title');
  fields['url'] = const ListFieldRule(
    selector: 'a',
    mode: ListValueMode.attribute,
    attribute: 'href',
  );
  return SavedSiteRule(
    id: 'AAAAAAAAAAAAAAAAAAAAAA',
    name: 'Editor test',
    updatedAt: DateTime.utc(2026, 12, 9),
    rules: {
      'works': ListExtractionRule(
        pageUrl: 'https://example.com/list',
        groupSelector: '.item',
        fields: fields,
      ),
    },
    readingSettings: SiteReadingSettings(
      mode: SiteReadingMode.direct,
      video: savedVideo
          ? const VideoSourceSettings(
              pageUrl: 'https://example.com/episode/selected',
              playbackMode: VideoPlaybackMode.sitePlayer,
              playerSelector: 'iframe[data-player]',
            )
          : null,
    ),
  );
}

class MemorySiteRuleStore extends SiteRuleStore {
  MemorySiteRuleStore(this.current)
    : super(Directory('unused-site-player-editor-tests/comics'));

  SavedSiteRule current;
  int writes = 0;
  bool fail = false;

  @override
  Future<SavedSiteRule> saveReadingSettings({
    required String id,
    required SiteReadingSettings? settings,
    required DateTime expectedUpdatedAt,
  }) async {
    if (fail) throw StateError('test save failure');
    if (id != current.id || expectedUpdatedAt != current.updatedAt) {
      throw StateError('unexpected save target');
    }
    settings?.validateFor(current.rules.values);
    final data = current.toJson();
    if (settings == null) {
      data.remove('readingSettings');
    } else {
      data['readingSettings'] = settings.toJson();
    }
    current = SavedSiteRule.fromJson(data);
    writes++;
    return current;
  }
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  final list = find.byKey(const ValueKey('video-settings-list'));
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;

  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: scrollable,
    maxScrolls: 40,
  );
  await tester.pumpAndSettle();
}

Future<void> launch(
  WidgetTester tester,
  MemorySiteRuleStore store, {
  SitePlayerPreviewBuilder? builder,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => VideoSourceEditorPage(
                  repository: store,
                  site: store.current,
                  sitePlayerPreviewBuilder: builder,
                ),
              ),
            ),
            child: const Text('open editor'),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open editor'));
  await tester.pumpAndSettle();
}

Future<void> chooseSiteMode(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('video-playback-mode')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('サイト内プレーヤーで再生').last);
  await tester.pumpAndSettle();
}

Widget fakePreview(bool confirmed) => Builder(
  builder: (context) => Scaffold(
    body: FilledButton(
      onPressed: () => Navigator.of(context).pop(confirmed),
      child: const Text('finish preview'),
    ),
  ),
);

Future<void> finishPreview(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('video-site-player-preview'));
  await reveal(tester, button);
  await tester.tap(button);
  await tester.pumpAndSettle();
  await tester.tap(find.text('finish preview'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('site mode needs no URL extraction or media origin field', (
    tester,
  ) async {
    final store = MemorySiteRuleStore(makeSite());
    await launch(tester, store);
    await chooseSiteMode(tester);

    expect(find.text('動画URLを抽出'), findsNothing);
    expect(find.text('最初の動画URLの許可元'), findsNothing);

    final save = find.byKey(const ValueKey('video-settings-save'));
    await reveal(tester, save);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(store.writes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('verified site preview enables saving without extracted URLs', (
    tester,
  ) async {
    final store = MemorySiteRuleStore(makeSite());
    String? opened;
    String? selector;

    await launch(
      tester,
      store,
      builder: (url, css) {
        opened = url;
        selector = css;
        return fakePreview(true);
      },
    );
    await chooseSiteMode(tester);
    await finishPreview(tester);

    expect(opened, 'https://example.com/list');
    expect(selector, 'iframe[data-litespeed-src]');

    final save = find.byKey(const ValueKey('video-settings-save'));
    await reveal(tester, save);
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('video-settings-confirm-save')));
    await tester.pumpAndSettle();

    expect(store.writes, 1);
    expect(store.current.readingSettings!.mode, SiteReadingMode.direct);
    expect(store.current.readingSettings!.video!.usesSitePlayer, isTrue);
    expect(store.current.readingSettings!.video!.allowedOrigins, isEmpty);
    expect(find.byType(VideoSourceEditorPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelled preview does not enable save', (tester) async {
    final store = MemorySiteRuleStore(makeSite());
    await launch(tester, store, builder: (_, _) => fakePreview(false));
    await chooseSiteMode(tester);
    await finishPreview(tester);

    final save = find.byKey(const ValueKey('video-settings-save'));
    await reveal(tester, save);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(store.writes, 0);
  });

  testWidgets('changing selector invalidates previous confirmation', (
    tester,
  ) async {
    final store = MemorySiteRuleStore(makeSite());
    await launch(tester, store, builder: (_, _) => fakePreview(true));
    await chooseSiteMode(tester);
    await finishPreview(tester);

    final selector = find.byKey(const ValueKey('video-player-selector'));
    await reveal(tester, selector);
    await tester.enterText(selector, 'iframe#another');
    await tester.pumpAndSettle();

    final save = find.byKey(const ValueKey('video-settings-save'));
    await reveal(tester, save);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(store.writes, 0);
  });

  testWidgets('saved site mode restores selector without extracting video', (
    tester,
  ) async {
    final store = MemorySiteRuleStore(makeSite(savedVideo: true));
    await launch(tester, store);

    final selector = find.byKey(const ValueKey('video-player-selector'));
    await reveal(tester, selector);

    expect(
      tester.widget<TextField>(selector).controller!.text,
      'iframe[data-player]',
    );
    expect(find.text('動画URLを抽出'), findsNothing);
    expect(store.writes, 0);
  });

  testWidgets('save failure keeps editor and entered settings', (tester) async {
    final store = MemorySiteRuleStore(makeSite())..fail = true;
    await launch(tester, store, builder: (_, _) => fakePreview(true));
    await chooseSiteMode(tester);
    await finishPreview(tester);

    final save = find.byKey(const ValueKey('video-settings-save'));
    await reveal(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('video-settings-confirm-save')));
    await tester.pumpAndSettle();

    expect(find.byType(VideoSourceEditorPage), findsOneWidget);
    expect(store.writes, 0);

    final selector = find.byKey(const ValueKey('video-player-selector'));
    await reveal(tester, selector);
    expect(
      tester.widget<TextField>(selector).controller!.text,
      'iframe[data-litespeed-src]',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('site browser consent does not create WebView automatically', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SiteVideoBrowserPage(
          url: 'https://example.com/episode/selected',
          title: 'Selected episode',
          playerSelector: 'iframe[data-player]',
          verifySettings: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('掲載ページを表示する'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('site-video-browser-webview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('site-player-verification-complete')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('site mode editor fits narrow screens', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = MemorySiteRuleStore(makeSite(savedVideo: true));
    await launch(tester, store);
    final save = find.byKey(const ValueKey('video-settings-save'));
    await reveal(tester, save);

    expect(tester.takeException(), isNull);
    expect(store.writes, 0);
  });
}
