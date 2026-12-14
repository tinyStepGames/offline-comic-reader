import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_pdf_page_support.dart';

void main() {
  const viewer = 'https://pdftoshokan.com/pdf/view332/web/viewer.html';
  const pdf = 'https://n3.pdftoshokan.com/example/1.pdf';

  group('PDF閲覧ページの判定', () {
    test('対象のviewerページを許可する', () {
      expect(isSitePdfViewerPage(viewer), isTrue);
      expect(isSitePdfViewerPage('$viewer?file=example'), isTrue);
      expect(
        isSitePdfViewerPage(
          'https://pdftoshokan.com/pdf/view1/web/viewer.html',
        ),
        isTrue,
      );
    });

    test('対象外ページと不正な接続先を拒否する', () {
      for (final value in <String?>[
        null,
        '',
        'https://pdftoshokan.com/',
        'https://pdftoshokan.com/manga/100',
        'http://pdftoshokan.com/pdf/view332/web/viewer.html',
        'https://example.com/pdf/view332/web/viewer.html',
        'https://user@pdftoshokan.com/pdf/view332/web/viewer.html',
        'https://pdftoshokan.com:444/pdf/view332/web/viewer.html',
        'https://pdftoshokan.com/pdf/viewABC/web/viewer.html',
        'https://pdftoshokan.com/pdf/view332/web/viewer.html/extra',
      ]) {
        expect(isSitePdfViewerPage(value), isFalse, reason: value);
      }
    });

    test('長すぎる入力を拒否する', () {
      expect(
        isSitePdfViewerPage('$viewer?${List.filled(17000, 'a').join()}'),
        isFalse,
      );
    });
  });

  group('受け取り対象のURL判定', () {
    test('既存の直接PDF URLを判定できる', () {
      expect(sitePdfDownloadTarget(pdf), Uri.parse(pdf));
    });

    test('viewerのfile引数を判定できる', () {
      final url = '$viewer?file=${Uri.encodeComponent(pdf)}';
      expect(sitePdfDownloadTarget(url), Uri.parse(pdf));
    });

    test('フラグメントを除いた対象を返す', () {
      expect(sitePdfDownloadTarget('$pdf#page=2'), Uri.parse(pdf));
    });

    test('空のfile引数や重複したfile引数を拒否する', () {
      expect(sitePdfDownloadTarget(viewer), isNull);
      expect(sitePdfDownloadTarget('$viewer?file='), isNull);

      final encoded = Uri.encodeComponent(pdf);
      expect(
        sitePdfDownloadTarget('$viewer?file=$encoded&file=$encoded'),
        isNull,
      );
    });

    test('対象外ホストや不正なPDF URLを拒否する', () {
      for (final target in [
        'https://example.com/1.pdf',
        'http://n3.pdftoshokan.com/1.pdf',
        'https://user@n3.pdftoshokan.com/1.pdf',
        'https://n3.pdftoshokan.com:444/1.pdf',
        'https://n3.pdftoshokan.com/1.html',
        'javascript:alert(1)',
      ]) {
        expect(sitePdfDownloadTarget(target), isNull, reason: target);
        expect(
          sitePdfDownloadTarget('$viewer?file=${Uri.encodeComponent(target)}'),
          isNull,
          reason: target,
        );
      }
    });

    test('不正形式と長すぎる入力を拒否する', () {
      expect(sitePdfDownloadTarget(null), isNull);
      expect(sitePdfDownloadTarget(''), isNull);
      expect(sitePdfDownloadTarget('https://[invalid'), isNull);
      expect(sitePdfDownloadTarget(List.filled(17000, 'a').join()), isNull);
    });
  });

  group('巻の選択補助', () {
    test('巻名はJSON文字列として埋め込む', () {
      const title = '第"2"巻\n特別編';
      final script = sitePdfVolumeSelectionScript(title);

      expect(script, contains('const wanted = ${jsonEncode(title)};'));
      expect(script, isNot(contains('__NATIVE_VOLUME_TITLE__')));
    });

    test('選択状態だけを変更し、自動クリックを含まない', () {
      final script = sitePdfVolumeSelectionScript('2');

      expect(script, contains('selector.selectedIndex = matches[0].index'));
      expect(script, contains("return 'selected'"));
      expect(script, isNot(contains('.click(')));
      expect(script, isNot(contains('dispatchEvent')));
      expect(script, isNot(contains('window.open')));
      expect(script, isNot(contains('fetch(')));
      expect(script, isNot(contains('XMLHttpRequest')));
    });
  });
}
