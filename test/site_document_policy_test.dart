import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_document_policy.dart';

void main() {
  group('作品URL', () {
    test('対象サイトの作品ページだけを受け付ける', () {
      expect(
        isSiteDocumentWorkUrl('https://pdftoshokan.com/manga/44210'),
        isTrue,
      );
      expect(
        isSiteDocumentWorkUrl('https://pdftoshokan.com/manga/44210/'),
        isTrue,
      );

      for (final input in <String?>[
        null,
        '',
        'http://pdftoshokan.com/manga/44210',
        'https://example.com/manga/44210',
        'https://pdftoshokan.com.evil.example/manga/44210',
        'https://user:pass@pdftoshokan.com/manga/44210',
        'https://pdftoshokan.com:444/manga/44210',
        'https://pdftoshokan.com/manga/44210?token=secret',
        'https://pdftoshokan.com/manga/44210#reader',
        'https://pdftoshokan.com/decode.php?token=abc',
      ]) {
        expect(isSiteDocumentWorkUrl(input), isFalse);
      }
    });
  });

  group('読書用ポップアップ', () {
    test('同一サイトのdecode URLを受け付ける', () {
      expect(
        isSiteDocumentPopupUrl(
          'https://pdftoshokan.com/decode.php?token=Abc_123-xyz',
        ),
        isTrue,
      );
    });

    test('行き先不明・広告・重複トークンを拒否する', () {
      for (final input in <String?>[
        null,
        '',
        'about:blank',
        'javascript:alert(1)',
        'https://advert.example/link.php?token=abc',
        'https://pdftoshokan.com.evil.example/decode.php?token=abc',
        'http://pdftoshokan.com/decode.php?token=abc',
        'https://user:pass@pdftoshokan.com/decode.php?token=abc',
        'https://pdftoshokan.com:444/decode.php?token=abc',
        'https://pdftoshokan.com/decode.php',
        'https://pdftoshokan.com/decode.php?token=',
        'https://pdftoshokan.com/decode.php?token=abc&token=def',
        'https://pdftoshokan.com/decode.php?token=abc&other=1',
        'https://pdftoshokan.com/decode.php?token=abc#fragment',
        'https://pdftoshokan.com/decode.php?token=a%2Fb',
        'https://pdftoshokan.com/manga/44210',
      ]) {
        expect(isSiteDocumentPopupUrl(input), isFalse);
      }
    });

    test('確認済みPDFホストを指定したビューアーを受け付ける', () {
      final viewer = Uri.https(
        'pdftoshokan.com',
        '/pdf/view332/web/viewer.html',
        {'file': 'https://n3.pdftoshokan.com/books/example/1.pdf'},
      );
      expect(isSiteDocumentPopupUrl(viewer.toString()), isTrue);
    });

    test('任意の外部PDFを指定したビューアーは拒否する', () {
      final viewer = Uri.https(
        'pdftoshokan.com',
        '/pdf/view332/web/viewer.html',
        {'file': 'https://example.com/1.pdf'},
      );
      expect(isSiteDocumentPopupUrl(viewer.toString()), isFalse);
    });
  });

  group('画面遷移', () {
    test('サイトと確認済みPDFホストを許可する', () {
      expect(
        allowsSiteDocumentNavigation(
          'https://pdftoshokan.com/pdf/view332/web/viewer.html',
          mainFrame: true,
        ),
        isTrue,
      );
      expect(
        allowsSiteDocumentNavigation(
          'https://n3.pdftoshokan.com/books/1.pdf',
          mainFrame: true,
        ),
        isTrue,
      );
    });

    test('認証用ドメインは子フレームのみ許可する', () {
      const challenge = 'https://challenges.cloudflare.com/example';
      expect(allowsSiteDocumentNavigation(challenge, mainFrame: false), isTrue);
      expect(allowsSiteDocumentNavigation(challenge, mainFrame: true), isFalse);
    });

    test('外部ページ・危険なスキームは許可しない', () {
      for (final input in <String?>[
        null,
        'https://example.com/',
        'https://n3.pdftoshokan.com/index.html',
        'https://n3.pdftoshokan.com.evil.example/1.pdf',
        'file:///C:/private.txt',
        'javascript:alert(1)',
        'http://pdftoshokan.com/',
        'https://user:pass@pdftoshokan.com/',
      ]) {
        expect(allowsSiteDocumentNavigation(input, mainFrame: true), isFalse);
      }
    });

    test('aboutページは子フレームのみ許可する', () {
      expect(
        allowsSiteDocumentNavigation('about:blank', mainFrame: false),
        isTrue,
      );
      expect(
        allowsSiteDocumentNavigation('about:blank', mainFrame: true),
        isFalse,
      );
    });
  });
}
