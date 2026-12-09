import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/js_video_probe.dart';

void main() {
  test('HTTPS public domain is accepted and fragment is removed', () {
    expect(
      jsVideoUri('https://media.example.org/a.m3u8?token=abc#part').toString(),
      'https://media.example.org/a.m3u8?token=abc',
    );
  });

  test('unsafe and unsupported URLs are rejected', () {
    for (final value in [
      'http://media.example.org/a.mp4',
      'blob:https://media.example.org/id',
      'file:///tmp/a.mp4',
      'javascript:alert(1)',
      'https://user:pass@media.example.org/a.mp4',
      'https://localhost/a',
      'https://device.local/a',
      'https://127.0.0.1/a',
      'https://[::1]/a',
      'https://media.example.org:8443/a',
    ]) {
      expect(() => jsVideoUri(value), throwsFormatException, reason: value);
    }
  });

  test('snapshot filters blob and duplicate media candidates', () {
    final snapshot = JsVideoSnapshot.decode(
      jsonEncode({
        'page': 'https://page.example.org/episode-1/',
        'hasBlob': true,
        'media': [
          {'url': 'https://media.example.org/a.m3u8', 'source': 'JW Player'},
          {'url': 'https://media.example.org/a.m3u8', 'source': 'video'},
          {'url': 'blob:https://media.example.org/id', 'source': 'video'},
        ],
        'frames': [
          {'url': 'https://player.example.org/e/1', 'source': 'iframe'},
        ],
      }),
    );

    expect(snapshot.media, hasLength(1));
    expect(snapshot.frames, hasLength(1));
    expect(snapshot.hasBlob, isTrue);
    expect(snapshot.page.host, 'page.example.org');
  });

  test('malformed or excessive snapshots are rejected', () {
    expect(() => JsVideoSnapshot.decode('not json'), throwsFormatException);

    expect(
      () => JsVideoSnapshot.decode(
        jsonEncode({
          'page': 'https://page.example.org/',
          'media': List.generate(
            25,
            (index) => {
              'url': 'https://media.example.org/$index.mp4',
              'source': 'video',
            },
          ),
          'frames': [],
        }),
      ),
      throwsFormatException,
    );
  });
}
