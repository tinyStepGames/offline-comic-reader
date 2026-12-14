import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:offline_comic_reader/inspector_copyable_text.dart';
import 'package:offline_comic_reader/inspector_tabs.dart';
import 'package:offline_comic_reader/services/pdftoshokan_link_capture.dart';
import 'package:offline_comic_reader/services/rendered_rule_capture.dart';

String encodeLink(String url, String key) {
  return List.generate(
    url.length,
    (index) => (url.codeUnitAt(index) ^ key.codeUnitAt(index % key.length))
        .toRadixString(16)
        .padLeft(2, '0'),
  ).join();
}

String article(String id, {String name = 'c8935', String key = 'm888196'}) {
  final encoded = encodeLink('https://pdftoshokan.com/manga/$id', key);

  return '<article><h3 class="entry-title">'
      '<a $name="$encoded">作品$id</a>'
      '</h3></article>';
}

String normalize(String source) => normalizePdftoshokanWorkLinks(
  source,
  pageUri: Uri.parse('https://pdftoshokan.com/'),
);

List<String?> links(String source) => html_parser
    .parse(source)
    .querySelectorAll('article .entry-title a')
    .map((anchor) => anchor.attributes['href'])
    .toList();

void main() {
  test('確認済み旧サンプルの互換を維持する', () {
    const source =
        '<article><h3 class="entry-title">'
        '<a s1603="104d404342031b5749505545564710565f525f175717541b5e50575319160007030a07">'
        '作品</a></h3></article>';

    expect(links(normalize(source)), ['https://pdftoshokan.com/manga/44233']);
  });

  test('新しい属性名とキーの合成データを複数作品で確認する', () {
    final source = [article('44233'), article('44232')].join();

    expect(links(normalize(source)), [
      'https://pdftoshokan.com/manga/44233',
      'https://pdftoshokan.com/manga/44232',
    ]);
  });

  test('属性名とキーが別の組み合わせでも成立条件を確認する', () {
    final source = [
      article('14246', name: 'z4567', key: 'r123456'),
      article('4973674', name: 'z4567', key: 'r123456'),
    ].join();

    expect(links(normalize(source)), [
      'https://pdftoshokan.com/manga/14246',
      'https://pdftoshokan.com/manga/4973674',
    ]);
  });

  test('未知形式が1作品だけなら補完しない', () {
    final source = article('44233');
    expect(normalize(source), source);
  });

  test('同じURLの重複は2作品の確認とみなさない', () {
    final source = [article('44233'), article('44233')].join();

    expect(normalize(source), source);
  });

  test('作品ごとに異なるキーしか成立しない場合は補完しない', () {
    final source = [
      article('44233', key: 'a123456'),
      article('44232', key: 'b654321'),
    ].join();

    expect(normalize(source), source);
  });

  test('既存のhrefを空文字も含め維持する', () {
    final source = [
      article('44233'),
      article('44232'),
      '<article><h3 class="entry-title">'
          '<a href="/manga/999">通常</a>'
          '</h3></article>',
      '<article><h3 class="entry-title">'
          '<a href="">空</a>'
          '</h3></article>',
    ].join();

    expect(links(normalize(source)), [
      'https://pdftoshokan.com/manga/44233',
      'https://pdftoshokan.com/manga/44232',
      '/manga/999',
      '',
    ]);
  });

  test('複数の異なるURLが成立する要素は補完しない', () {
    String ambiguous(String first, String second) {
      final firstEncoded = encodeLink(
        'https://pdftoshokan.com/manga/$first',
        'm888196',
      );

      final secondEncoded = encodeLink(
        'https://pdftoshokan.com/manga/$second',
        'r123456',
      );

      return '<article><h3 class="entry-title"><a '
          'c8935="$firstEncoded" '
          'd1234="$secondEncoded">'
          '作品</a></h3></article>';
    }

    final source = [
      ambiguous('44233', '14246'),
      ambiguous('44232', '4973674'),
    ].join();

    expect(normalize(source), source);
  });

  test('対象外サイトは加工しない', () {
    final source = [article('44233'), article('44232')].join();

    for (final url in [
      'https://example.com/',
      'https://pdftoshokan.com.example.com/',
      'http://pdftoshokan.com/',
      'https://user@pdftoshokan.com/',
    ]) {
      expect(
        normalizePdftoshokanWorkLinks(source, pageUri: Uri.parse(url)),
        source,
      );
    }
  });

  test('別サイトURLやクエリ付きURLは補完しない', () {
    for (final url in [
      'https://example.com/manga/44233',
      'https://pdftoshokan.com/manga/44233?x=1',
      'https://pdftoshokan.com/manga/44233#x',
      'javascript:alert(1)',
    ]) {
      final encoded = encodeLink(url, 'm888196');

      final source =
          '<article><h3 class="entry-title">'
          '<a c8935="$encoded">作品</a>'
          '</h3></article>';

      expect(normalize(source), source);
    }
  });

  test('補完済みHTMLへの再適用は結果を変えない', () {
    final source = [article('44233'), article('44232')].join();

    final result = normalize(source);
    expect(normalize(result), result);
  });

  test('背景画像の取得用属性を維持する', () {
    final source = [
      article('44233'),
      article('44232'),
      '<r24u33 data-ocr-background-url="https://example.com/cover.jpg">'
          '</r24u33>',
    ].join();

    final result = html_parser.parse(normalize(source));

    expect(
      result.querySelector('r24u33')!.attributes['data-ocr-background-url'],
      'https://example.com/cover.jpg',
    );
  });

  test('表示後HTMLの共通デコードにも反映される', () {
    final source = [article('44233'), article('44232')].join();

    final page = decodeRenderedRulePage(
      jsonEncode({'url': 'https://pdftoshokan.com/', 'source': source}),
      allowedOrigin: 'https://pdftoshokan.com',
    );

    expect(links(page.source), [
      'https://pdftoshokan.com/manga/44233',
      'https://pdftoshokan.com/manga/44232',
    ]);

    expect(page.bytes, utf8.encode(page.source).length);
  });

  test('選択情報だけがコピー対応表示に接続されている', () {
    final source = File('lib/element_inspector_page.dart').readAsStringSync();

    final start = source.indexOf('  Widget _details() {');
    expect(start, greaterThanOrEqualTo(0));

    final end = source.indexOf('  @override', start);
    expect(end, greaterThan(start));

    final details = source.substring(start, end);

    expect(details, isNot(contains('SelectableText(')));

    expect(RegExp(r'InspectorCopyableText\(').allMatches(details).length, 3);

    expect(source, contains('inspector-copyable-details-v2'));
    expect(source, contains('computed_background_capture.dart'));
    expect(source, contains('inspector-auth-stage1-v1'));
  });

  testWidgets('表示内容をコピーできる', (tester) async {
    String? copied;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }

        return null;
      },
    );

    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: InspectorCopyableText('<a c8935="sample">作品</a>')),
      ),
    );

    await tester.tap(find.text('コピー'));
    await tester.pump();

    expect(copied, '<a c8935="sample">作品</a>');
    expect(tester.takeException(), isNull);
  });

  testWidgets('タブ切替とHTML表示更新を繰り返せる', (tester) async {
    late StateSetter update;
    var selected = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;

              return InspectorTabs(
                browser: const Center(child: Text('ページ')),
                tree: const Center(child: Text('ツリー')),
                details: ListView(
                  key: ValueKey('details-$selected'),
                  children: [
                    InspectorCopyableText('作品$selected'),
                    ExpansionTile(
                      title: const Text('選択要素のHTMLを見る'),
                      children: [
                        InspectorCopyableText(
                          '<a c8935="value$selected">作品$selected</a>',
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );

    for (var index = 1; index <= 4; index++) {
      await tester.tap(find.byKey(const ValueKey('inspector-tab-details')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('選択要素のHTMLを見る'));
      await tester.pumpAndSettle();

      update(() => selected = index);
      await tester.pumpAndSettle();

      await tester.tap(find.text('選択要素のHTMLを見る'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('inspector-tab-tree')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
