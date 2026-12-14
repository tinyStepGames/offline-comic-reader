import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_document_readiness.dart';

void main() {
  test('固定の準備状態を整形する', () {
    final raw = jsonEncode({
      'focus': true,
      'visibility': 'visible',
      'ready': 'complete',
      'pdfApp': true,
      'pdfDocument': true,
      'pages': 122,
      'canvases': 3,
      'loadError': false,
    });

    expect(
      siteDocumentReadinessSummary(raw),
      'focus=true visibility=visible ready=complete '
      'pdfApp=true pdfDocument=true '
      'pages=122 canvases=3 loadError=false',
    );
  });

  test('サイトのLoad error表示を独立して記録する', () {
    final raw = jsonEncode({
      'focus': false,
      'visibility': 'visible',
      'ready': 'complete',
      'pdfApp': true,
      'pdfDocument': false,
      'pages': 0,
      'canvases': 0,
      'loadError': true,
    });

    final summary = siteDocumentReadinessSummary(raw);

    expect(summary, contains('pdfDocument=false'));
    expect(summary, contains('loadError=true'));
  });

  test('未知の文字列や追加フィールドは診断へ出さない', () {
    final raw = jsonEncode({
      'ready': 'PRIVATE_READY_VALUE',
      'visibility': 'PRIVATE_VISIBILITY',
      'url': 'https://example.com/?token=PRIVATE_TOKEN',
      'body': 'PRIVATE_BODY',
      'pages': 'PRIVATE_PAGES',
      'canvases': -1,
    });

    final summary = siteDocumentReadinessSummary(raw);

    expect(summary, contains('ready=unknown'));
    expect(summary, contains('pages=0 canvases=0'));
    expect(summary, isNot(contains('PRIVATE')));
    expect(summary, isNot(contains('https://')));
  });

  test('不正な応答を安全に扱う', () {
    expect(siteDocumentReadinessSummary(null), 'unavailable');
    expect(siteDocumentReadinessSummary(1), 'unavailable');
    expect(siteDocumentReadinessSummary('{broken'), 'unavailable');
    expect(siteDocumentReadinessSummary('[]'), 'unavailable');
    expect(
      siteDocumentReadinessSummary(List.filled(2049, 'x').join()),
      'unavailable',
    );
  });

  test('過大な件数や小数を採用しない', () {
    final raw = jsonEncode({'pages': 100001, 'canvases': 1.5});

    expect(siteDocumentReadinessSummary(raw), contains('pages=0 canvases=0'));
  });
}
