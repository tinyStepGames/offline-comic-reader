import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:offline_comic_reader/services/pdftoshokan_link_capture.dart';
import 'package:offline_comic_reader/services/rendered_rule_capture.dart';

String encodeFixture(String value) {
  const key = 'x943194';

  return List.generate(value.length, (index) {
    final byte = value.codeUnitAt(index) ^ key.codeUnitAt(index % key.length);
    return byte.toRadixString(16).padLeft(2, '0');
  }).join();
}

String workMarkup(String encoded, {String extra = ''}) {
  return '<article><h3 class="entry-title">'
      '<a s1603="$encoded" $extra>作品名</a>'
      '</h3></article>';
}

void main() {
  final pageUri = Uri.parse('https://pdftoshokan.com/page/2');

  String normalize(String source) {
    return normalizePdftoshokanWorkLinks(source, pageUri: pageUri);
  }

  test('確認済みの実サンプルを作品リンクに補完する', () {
    const encoded =
        '104d404342031b5749505545564710565f525f175717541b5e50575319160007030a07';

    final source = workMarkup(encoded);
    final result = normalize(source);
    final anchor = html_parser.parse(result).querySelector('.entry-title a')!;

    expect(anchor.attributes['href'], 'https://pdftoshokan.com/manga/44233');
    expect(anchor.attributes['s1603'], encoded);
    expect(anchor.text, '作品名');
    expect(source, isNot(contains('href=')));
  });

  test('報告された10件のURLを使ったテストデータをまとめて補完できる', () {
    const ids = [
      '44233',
      '44232',
      '44231',
      '44230',
      '44229',
      '44228',
      '44227',
      '44226',
      '14246',
      '4973674',
    ];

    final urls = ids.map((id) => 'https://pdftoshokan.com/manga/$id').toList();

    final source = urls.map((url) => workMarkup(encodeFixture(url))).join();

    final document = html_parser.parse(normalize(source));

    expect(
      document
          .querySelectorAll('article .entry-title a')
          .map((anchor) => anchor.attributes['href'])
          .toList(),
      urls,
    );
  });

  test('通常のhrefは上書きしない', () {
    final source = workMarkup(
      encodeFixture('https://pdftoshokan.com/manga/44233'),
      extra: 'href="/manga/999"',
    );

    expect(normalize(source), source);
  });

  test('空のhrefも上書きしない', () {
    final source = workMarkup(
      encodeFixture('https://pdftoshokan.com/manga/44233'),
      extra: 'href=""',
    );

    expect(normalize(source), source);
  });

  test('対象外サイトのHTMLは変更しない', () {
    final source = workMarkup(
      encodeFixture('https://pdftoshokan.com/manga/44233'),
    );

    for (final url in [
      'https://example.com/',
      'https://pdftoshokan.com.example.com/',
      'http://pdftoshokan.com/',
      'https://pdftoshokan.com:444/',
      'https://user@pdftoshokan.com/',
    ]) {
      expect(
        normalizePdftoshokanWorkLinks(source, pageUri: Uri.parse(url)),
        source,
        reason: url,
      );
    }
  });

  test('不正な属性値や別形式のURLは採用しない', () {
    final invalidValues = [
      '',
      '0',
      'zz',
      '0' * 2050,
      encodeFixture('https://example.com/manga/44233'),
      encodeFixture('http://pdftoshokan.com/manga/44233'),
      encodeFixture('https://pdftoshokan.com/manga/abc'),
      encodeFixture('https://pdftoshokan.com/manga/44233?x=1'),
      encodeFixture('https://pdftoshokan.com/manga/44233#x'),
      encodeFixture('https://pdftoshokan.com:443/manga/44233'),
      encodeFixture('https://user@pdftoshokan.com/manga/44233'),
      encodeFixture('javascript:alert(1)'),
    ];

    for (final value in invalidValues) {
      final source = workMarkup(value);
      expect(normalize(source), source, reason: value);
    }
  });

  test('確認した作品リンクの位置以外は対象にしない', () {
    final encoded = encodeFixture('https://pdftoshokan.com/manga/44233');

    final source = '<div><a s1603="$encoded">対象外</a></div>';

    expect(normalize(source), source);
  });

  test('再適用しても結果を変えない', () {
    final source = workMarkup(
      encodeFixture('https://pdftoshokan.com/manga/44233'),
    );

    final result = normalize(source);

    expect(normalize(result), result);
  });

  test('背景画像の取得用属性を維持する', () {
    final encoded = encodeFixture('https://pdftoshokan.com/manga/44233');

    final source =
        '''
<article>
  <h3 class="entry-title">
    <a s1603="$encoded">作品名</a>
  </h3>
  <div class="entry-content"><p>
    <r24u33 data-ocr-background-url="https://example.com/cover.jpg"></r24u33>
  </p></div>
</article>
''';

    final document = html_parser.parse(normalize(source));

    expect(
      document.querySelector('r24u33')!.attributes['data-ocr-background-url'],
      'https://example.com/cover.jpg',
    );
  });

  test('共通の表示後HTMLデコードでもリンクが補完される', () {
    final source = workMarkup(
      encodeFixture('https://pdftoshokan.com/manga/44233'),
    );

    final raw = jsonEncode({'url': pageUri.toString(), 'source': source});

    final page = decodeRenderedRulePage(raw, allowedOrigin: pageUri.origin);

    expect(
      html_parser
          .parse(page.source)
          .querySelector('.entry-title a')!
          .attributes['href'],
      'https://pdftoshokan.com/manga/44233',
    );

    expect(page.bytes, utf8.encode(page.source).length);
  });

  test('共通デコードの取得元チェックは維持する', () {
    final raw = jsonEncode({
      'url': 'https://example.com/',
      'source': '<article>test</article>',
    });

    expect(
      () => decodeRenderedRulePage(raw, allowedOrigin: pageUri.origin),
      throwsFormatException,
    );
  });
}
