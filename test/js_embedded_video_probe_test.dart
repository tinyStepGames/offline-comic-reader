import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/js_embedded_video_probe.dart';

void main() {
  Map<String, Object?> packet({
    Object? count = 2,
    List<Object?>? media,
    bool blob = false,
  }) => {
    'page': 'https://example.com/episode/7',
    'media':
        media ??
        [
          {
            'url': 'https://cdn.example.net/video/master.m3u8',
            'source': 'player.example.net / JW Player source',
          },
        ],
    'frames': [
      {'url': 'https://player.example.net/embed/7', 'source': 'iframe'},
    ],
    'hasBlob': blob,
    'frameReports': count,
  };

  test('embedded candidates use the existing URL validator', () {
    final result = JsEmbeddedProbeResult.decode(jsonEncode(packet()));
    expect(result.frameReports, 2);
    expect(result.snapshot.media.single.url.host, 'cdn.example.net');
    expect(result.snapshot.frames.single.url.host, 'player.example.net');
  });

  test('supports doubly encoded WebView results', () {
    final raw = jsonEncode(jsonEncode(packet()));
    expect(JsEmbeddedProbeResult.decode(raw).frameReports, 2);
  });

  test('blob is diagnostic only and never a playback candidate', () {
    final result = JsEmbeddedProbeResult.decode(
      packet(
        blob: true,
        media: [
          {'url': 'blob:https://example.com/id', 'source': 'video.src'},
          {'url': 'http://example.com/a.mp4', 'source': 'video.src'},
          {'url': 'https://127.0.0.1/a.mp4', 'source': 'video.src'},
          {'url': 'https://host.local/a.mp4', 'source': 'video.src'},
        ],
      ),
    );
    expect(result.snapshot.hasBlob, isTrue);
    expect(result.snapshot.media, isEmpty);
  });

  test('deduplicates candidates from different frame reports', () {
    final item = {'url': 'https://cdn.example.net/a.mp4', 'source': 'frame'};
    final result = JsEmbeddedProbeResult.decode(packet(media: [item, item]));
    expect(result.snapshot.media, hasLength(1));
  });

  test('rejects invalid response counts', () {
    for (final value in <Object?>[-1, 25, '2', null, 1.5]) {
      expect(
        () => JsEmbeddedProbeResult.decode(packet(count: value)),
        throwsFormatException,
      );
    }
  });

  test('rejects oversized encoded reports', () {
    expect(
      () => JsEmbeddedProbeResult.decode(' ' * (512 * 1024 + 1)),
      throwsFormatException,
    );
  });

  test('rejects oversized candidate arrays', () {
    expect(
      () => JsEmbeddedProbeResult.decode(
        packet(
          media: List.generate(
            25,
            (index) => {
              'url': 'https://cdn.example.net/$index.mp4',
              'source': 'frame',
            },
          ),
        ),
      ),
      throwsFormatException,
    );
  });

  test('embedded script keeps collection separate from native actions', () {
    expect(jsEmbeddedFrameScript, contains("kind: 'reports'"));
    expect(
      jsEmbeddedFrameScript,
      contains('frame.contentWindow === event.source'),
    );
    expect(jsEmbeddedFrameScript, contains('first.origin !== event.origin'));
    expect(jsEmbeddedFrameScript, isNot(contains('callHandler(')));
    expect(jsEmbeddedFrameScript, isNot(contains('document.cookie')));
    expect(jsEmbeddedFrameScript, isNot(contains('XMLHttpRequest')));
    expect(jsEmbeddedSnapshotScript, contains('probe.snapshot()'));
  });
}
