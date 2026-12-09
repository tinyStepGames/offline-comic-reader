import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/html_probe.dart';
import 'package:offline_comic_reader/services/list_extraction_rule.dart';
import 'package:offline_comic_reader/services/site_import_comparison.dart';
import 'package:offline_comic_reader/services/site_reading_settings.dart';
import 'package:offline_comic_reader/services/site_rule_bundle.dart';
import 'package:offline_comic_reader/services/site_rule_store.dart';
import 'package:offline_comic_reader/services/video_source.dart';

const siteVideo = VideoSourceSettings(
  pageUrl: 'https://example.com/episode/sample',
  playbackMode: VideoPlaybackMode.sitePlayer,
  playerSelector: 'iframe[data-litespeed-src]',
);

ListExtractionRule workRule() {
  final fields = defaultListFields();
  fields['title'] = const ListFieldRule(selector: '.title');
  fields['url'] = const ListFieldRule(
    selector: 'a',
    mode: ListValueMode.attribute,
    attribute: 'href',
  );
  return ListExtractionRule(
    pageUrl: 'https://example.com/list',
    groupSelector: '.item',
    fields: fields,
  );
}

SavedSiteRule exampleSite({VideoSourceSettings? video = siteVideo}) =>
    SavedSiteRule(
      id: 'AAAAAAAAAAAAAAAAAAAAAA',
      name: 'Site player test',
      updatedAt: DateTime.utc(2026, 12, 9),
      rules: {'works': workRule()},
      readingSettings: SiteReadingSettings(
        mode: SiteReadingMode.direct,
        video: video,
      ),
    );

void main() {
  test('site mode needs no extracted URL or media origin', () {
    siteVideo.validateFor(['https://example.com/list']);
    expect(siteVideo.allowedOrigins, isEmpty);
    expect(siteVideo.usesSitePlayer, isTrue);
    expect(siteVideo.toJson().keys.toSet(), {
      'version',
      'pageUrl',
      'playbackMode',
      'playerSelector',
    });
  });

  test('direct mode retains its existing version and validation', () {
    const settings = VideoSourceSettings(
      pageUrl: 'https://example.com/episode/1',
      allowedOrigins: ['https://media.example.com'],
    );
    final json = settings.toJson();
    expect(json['version'], 1);
    expect(json.containsKey('playbackMode'), isFalse);
    expect(
      VideoSourceSettings.fromJson(json).playbackMode,
      VideoPlaybackMode.direct,
    );
    expect(
      () => const VideoSourceSettings(
        pageUrl: 'https://example.com/episode/1',
      ).validate(),
      throwsFormatException,
    );
  });

  test('site selectors reject empty internal newline and oversized values', () {
    for (final selector in [
      '',
      '   ',
      'iframe\nvideo',
      List.filled(513, 'x').join(),
    ]) {
      expect(
        () => VideoSourceSettings(
          pageUrl: 'https://example.com/episode/1',
          playbackMode: VideoPlaybackMode.sitePlayer,
          playerSelector: selector,
        ).validate(),
        throwsFormatException,
      );
    }
  });

  test('site mode validates sample origin and secure URL', () {
    expect(
      () => siteVideo.validateFor(['https://other.example.com/list']),
      throwsFormatException,
    );
    expect(
      () => const VideoSourceSettings(
        pageUrl: 'http://example.com/episode/1',
        playbackMode: VideoPlaybackMode.sitePlayer,
      ).validate(),
      throwsFormatException,
    );
  });

  test('site mode round trips with trimmed selector', () {
    const settings = VideoSourceSettings(
      pageUrl: 'https://example.com/episode/1',
      playbackMode: VideoPlaybackMode.sitePlayer,
      playerSelector: '  iframe[data-player]  ',
    );
    final restored = VideoSourceSettings.fromJson(settings.toJson());
    expect(restored.playerSelector, 'iframe[data-player]');
    expect(restored.usesSitePlayer, isTrue);
  });

  test('unknown mode and extra keys are rejected', () {
    for (final data in [
      {...siteVideo.toJson(), 'playbackMode': 'unknown'},
      {...siteVideo.toJson(), 'cookies': 'not-allowed'},
      {...siteVideo.toJson(), 'version': 1},
    ]) {
      expect(() => VideoSourceSettings.fromJson(data), throwsFormatException);
    }
  });

  test('reading version 3 preserves opening mode and can remove video', () {
    final reading = const SiteReadingSettings(
      mode: SiteReadingMode.direct,
    ).withVideo(siteVideo);
    final restored = SiteReadingSettings.fromJson(reading.toJson());
    expect(reading.toJson()['version'], 3);
    expect(restored.mode, SiteReadingMode.direct);
    expect(restored.video!.toJson(), siteVideo.toJson());
    expect(restored.withVideo(null).toJson(), {'version': 1, 'mode': 'direct'});

    final disguised = reading.toJson()..['version'] = 2;
    expect(
      () => SiteReadingSettings.fromJson(disguised),
      throwsFormatException,
    );
  });

  test('site JSON and QR preserve mode and player selector', () {
    final bundle = SiteRuleBundle.fromSite(exampleSite());
    expect(bundle.toJson()['version'], 7);

    for (final encoded in [bundle.encodeJson(), bundle.encodeQr()]) {
      final restored = SiteRuleBundle.parse(encoded).site;
      expect(restored.readingSettings!.video!.toJson(), siteVideo.toJson());
      expect(restored.readingSettings!.mode, SiteReadingMode.direct);
    }
  });

  test('new playback mode cannot masquerade as an old bundle', () {
    final data = SiteRuleBundle.fromSite(exampleSite()).toJson()
      ..['version'] = 6;
    expect(() => SiteRuleBundle.parse(jsonEncode(data)), throwsFormatException);
  });

  test('unchanged direct playback retains existing bundle version', () {
    const direct = VideoSourceSettings(
      pageUrl: 'https://example.com/episode/sample',
      allowedOrigins: ['https://media.example.com'],
    );
    final bundle = SiteRuleBundle.fromSite(exampleSite(video: direct));
    expect(bundle.toJson()['version'], 5);
    expect(
      SiteRuleBundle.parse(
        bundle.encodeJson(),
      ).site.readingSettings!.video!.usesSitePlayer,
      isFalse,
    );
  });

  test('import comparison detects playback mode changes', () {
    const direct = VideoSourceSettings(
      pageUrl: 'https://example.com/episode/sample',
      allowedOrigins: ['https://media.example.com'],
    );
    final changed = SiteImportComparison.compare(
      incoming: exampleSite(),
      target: exampleSite(video: direct),
    );
    expect(
      changed.changes.singleWhere((change) => change.key == 'reading').kind,
      SiteImportChangeKind.changed,
    );
    final same = SiteImportComparison.compare(
      incoming: exampleSite(),
      target: exampleSite(),
    );
    expect(same.hasChanges, isFalse);
  });

  test('source client refuses site mode before any HTTP request', () async {
    var calls = 0;
    final client = VideoSourceClient(
      fetcher: (input, {required cancelToken, required allowedOrigin}) async {
        calls++;
        return HtmlProbePage(uri: Uri.parse(input), source: '', bytes: 0);
      },
    );
    addTearDown(client.close);

    await expectLater(
      client.load(
        settings: siteVideo,
        targetUrl: 'https://example.com/episode/selected',
        cancelToken: CancelToken(),
      ),
      throwsUnsupportedError,
    );
    expect(calls, 0);
  });

  test('site mode persists without overwriting list or reading mode', () async {
    final sandbox = await Directory.systemTemp.createTemp(
      'offline-reader-site-player-',
    );
    addTearDown(() => sandbox.delete(recursive: true));

    final comics = Directory('${sandbox.path}/comics');
    await comics.create();

    final store = SiteRuleStore(comics);
    final original = await store.save(name: 'Original', rule: workRule());

    final saved = await store.saveReadingSettings(
      id: original.id,
      settings: const SiteReadingSettings(
        mode: SiteReadingMode.direct,
        video: siteVideo,
      ),
      expectedUpdatedAt: original.updatedAt,
    );

    final reopened = (await SiteRuleStore(comics).load()).single;
    expect(reopened.id, original.id);
    expect(reopened.name, original.name);
    expect(
      reopened.rules['works']!.toJson(),
      original.rules['works']!.toJson(),
    );
    expect(reopened.readingSettings!.video!.toJson(), siteVideo.toJson());

    final removed = await store.saveReadingSettings(
      id: saved.id,
      settings: reopened.readingSettings!.withVideo(null),
      expectedUpdatedAt: saved.updatedAt,
    );
    expect(removed.readingSettings!.mode, SiteReadingMode.direct);
    expect(removed.readingSettings!.video, isNull);
  });
}
