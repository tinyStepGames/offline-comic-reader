import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/inspector_selector_editor.dart';
import 'package:offline_comic_reader/services/computed_background_capture.dart';
import 'package:offline_comic_reader/services/html_probe.dart';
import 'package:offline_comic_reader/services/list_extraction_rule.dart';
import 'package:offline_comic_reader/services/rendered_rule_capture.dart';
import 'package:offline_comic_reader/services/selector_check.dart';

const sampleHtml = '''
<html><body><main id="main">
<article class="category-a">
  <h3><a href="/manga/1">作品1</a></h3>
  <div class="entry-content"><p>
    <r24u33 data-ocr-background-url="https://images.example/1.jpg"></r24u33>
  </p></div>
</article>
<article class="category-b">
  <h3><a href="/manga/2">作品2</a></h3>
  <div class="entry-content"><p>
    <r99u44 data-ocr-background-url="https://images.example/2.jpg"></r99u44>
  </p></div>
</article>
</main></body></html>
''';

Widget dialogHost({
  required Future<int> Function(String) onCheck,
  ValueChanged<String?>? onResult,
}) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          final result = await showDialog<String>(
            context: context,
            builder: (_) => InspectorSelectorEditor(
              initialSelector: 'article',
              onCheck: onCheck,
            ),
          );
          onResult?.call(result);
        },
        child: const Text('open'),
      ),
    ),
  ),
);

void main() {
  test('tag-only and ancestor selectors remain valid inputs', () {
    expect(checkedInspectorSelector(' article '), 'article');
    expect(checkedInspectorSelector('#main article'), '#main article');
  });

  test('empty, oversized and control-character inputs are rejected', () {
    for (final value in ['', ' ', 'article\nspan', 'a' * 2049]) {
      expect(() => checkedInspectorSelector(value), throwsFormatException);
    }
  });

  test(
    'broad selectors match articles with different category classes',
    () async {
      final results = await checkSelectorCandidates(
        source: sampleHtml,
        selectors: ['article', '#main article', 'article.category-a'],
      );

      expect(results.map((value) => value['count']), [2, 2, 1]);
      expect(results.every((value) => value['error'] == ''), true);
    },
  );

  test('computed background attribute works through existing list rules', () {
    final page = decodeRenderedRulePage(
      jsonEncode({'url': 'https://example.com/list', 'source': sampleHtml}),
      allowedOrigin: 'https://example.com',
    );

    final fields = defaultListFields();
    fields['title'] = const ListFieldRule(selector: 'h3 a');
    fields['url'] = const ListFieldRule(
      selector: 'h3 a',
      mode: ListValueMode.attribute,
      attribute: 'href',
    );
    fields['thumbnail'] = const ListFieldRule(
      selector: '.entry-content > p > *',
      mode: ListValueMode.attribute,
      attribute: computedBackgroundAttribute,
    );

    final rule = ListExtractionRule(
      pageUrl: page.uri.toString(),
      groupSelector: 'article',
      acquisition: 'renderedDom',
      fields: fields,
    );

    final restored = ListExtractionRule.parse(rule.encodeJson());
    final report = extractListRows(page, restored);

    expect(report.total, 2);
    expect(report.rows[0].values['thumbnail'], 'https://images.example/1.jpg');
    expect(report.rows[1].values['thumbnail'], 'https://images.example/2.jpg');
    expect(report.rows[0].values['url'], 'https://example.com/manga/1');
    expect(report.rows[1].values['url'], 'https://example.com/manga/2');
  });

  test('thumbnail preview can read the captured attribute', () {
    final page = HtmlProbePage(
      uri: Uri.parse('https://example.com/list'),
      source: sampleHtml,
      bytes: utf8.encode(sampleHtml).length,
    );

    final values = extractProbeValues(
      page: page,
      selector: '.entry-content > p > *',
      mode: HtmlValueMode.attribute,
      attribute: computedBackgroundAttribute,
    );

    expect(values.values, [
      'https://images.example/1.jpg',
      'https://images.example/2.jpg',
    ]);
  });

  test('all supplied rendered HTML producers use the same capture helper', () {
    // 接続漏れを検出するソース配線テスト。
    // ブラウザー上でのgetComputedStyle実行テストではない。
    for (final path in [
      'lib/element_inspector_page.dart',
      'lib/rendered_rule_page.dart',
      'lib/services/headless_download_page.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        contains('computed_background_capture.dart'),
        reason: path,
      );
      expect(source, contains('ocrCaptureBackgroundHtml('), reason: path);
    }
  });

  testWidgets('manual selector requires checking before apply', (tester) async {
    String? selected;

    await tester.pumpWidget(
      dialogHost(
        onCheck: (_) async => 2,
        onResult: (value) => selected = value,
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final apply = find.byKey(const ValueKey('inspector-custom-selector-apply'));

    expect(tester.widget<FilledButton>(apply).onPressed, isNull);

    await tester.tap(
      find.byKey(const ValueKey('inspector-custom-selector-check')),
    );
    await tester.pumpAndSettle();

    expect(find.text('現在の表示DOMで2件一致'), findsOneWidget);
    expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);

    await tester.tap(apply);
    await tester.pumpAndSettle();

    expect(selected, 'article');
  });

  testWidgets('changing the selector invalidates the previous check', (
    tester,
  ) async {
    await tester.pumpWidget(dialogHost(onCheck: (_) async => 2));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('inspector-custom-selector-check')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('inspector-custom-selector-input')),
      '#main article',
    );
    await tester.pump();

    final apply = tester.widget<FilledButton>(
      find.byKey(const ValueKey('inspector-custom-selector-apply')),
    );

    expect(apply.onPressed, isNull);
  });

  testWidgets('zero matches cannot be applied', (tester) async {
    await tester.pumpWidget(dialogHost(onCheck: (_) async => 0));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('inspector-custom-selector-check')),
    );
    await tester.pumpAndSettle();

    expect(find.text('一致する要素がありません'), findsOneWidget);

    final apply = tester.widget<FilledButton>(
      find.byKey(const ValueKey('inspector-custom-selector-apply')),
    );

    expect(apply.onPressed, isNull);
  });
}
