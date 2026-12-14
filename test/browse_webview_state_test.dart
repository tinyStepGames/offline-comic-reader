import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/browse_webview_state.dart';

String compactSource(String path) =>
    File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), '');

void main() {
  group('通常閲覧の保存設定', () {
    test('全条件の組み合わせで保存の有無を検証する', () {
      for (final requested in [false, true]) {
        for (final isWindows in [false, true]) {
          for (final isIOS in [false, true]) {
            expect(
              usePersistentBrowseWebView(
                requested: requested,
                isWindows: isWindows,
                isIOS: isIOS,
              ),
              requested && (isWindows || isIOS),
              reason:
                  'requested=$requested '
                  'Windows=$isWindows iOS=$isIOS',
            );
          }
        }
      }
    });

    test('Windows通常閲覧を維持する', () {
      expect(
        usePersistentBrowseWebView(
          requested: true,
          isWindows: true,
          isIOS: false,
        ),
        isTrue,
      );
    });

    test('Windowsのダウンロード専用は永続化しない', () {
      expect(
        usePersistentBrowseWebView(
          requested: false,
          isWindows: true,
          isIOS: false,
        ),
        isFalse,
      );
    });

    test('iOSのダウンロード専用も永続化しない', () {
      expect(
        usePersistentBrowseWebView(
          requested: false,
          isWindows: false,
          isIOS: true,
        ),
        isFalse,
      );
    });
  });

  group('初期内部文書の判定', () {
    test('空の状態とabout内部文書を待機対象にする', () {
      for (final value in <String?>[
        null,
        '',
        ' ',
        'about:blank',
        'about:srcdoc',
        'about:blank#initial',
        ' about:blank ',
      ]) {
        expect(isTransientBrowseDocument(value), isTrue, reason: value);
      }
    });

    test('実際のHTTPSページは初期文書扱いにしない', () {
      for (final value in [
        'https://example.com/',
        'https://pdftoshokan.com/page/2',
        'https://example.com/about:blank',
      ]) {
        expect(isTransientBrowseDocument(value), isFalse, reason: value);
      }
    });

    test('ほかのスキームや不正な形式を待機対象にしない', () {
      for (final value in [
        'http://example.com/',
        'file:///example.html',
        'javascript:void(0)',
        'data:text/html,example',
        'about:config',
        'about:blank?redirect=example',
        'https://[invalid',
      ]) {
        expect(isTransientBrowseDocument(value), isFalse, reason: value);
      }
    });
  });

  group('iOS手動確認の案内', () {
    bool offer(
      Object error, {
      String input = 'https://example.com/page/2',
      String origin = 'https://example.com',
      String selector = 'article',
      bool isIOS = true,
      bool requested = true,
      bool cancelled = false,
    }) => canOfferIosBrowseRecovery(
      error: error,
      input: input,
      allowedOrigin: origin,
      groupSelector: selector,
      isIOS: isIOS,
      requested: requested,
      cancelled: cancelled,
    );

    test('形式エラーから元URLの手動確認へ進める', () {
      expect(offer(const FormatException('初期文書の取得失敗')), isTrue);
    });

    test('待機上限と読み込み失敗から手動確認へ進める', () {
      expect(offer(StateError('読み込み失敗')), isTrue);
      expect(offer(TimeoutException('timeout')), isTrue);
    });

    test('通信失敗から手動確認へ進める', () {
      final error = DioException(
        requestOptions: RequestOptions(path: '/'),
        type: DioExceptionType.connectionError,
      );
      expect(offer(error), isTrue);
    });

    test('キャンセルされた取得には案内しない', () {
      expect(offer(StateError('中断'), cancelled: true), isFalse);

      final error = DioException(
        requestOptions: RequestOptions(path: '/'),
        type: DioExceptionType.cancel,
      );
      expect(offer(error), isFalse);
    });

    test('Windowsと通常閲覧以外へ新しい判定を適用しない', () {
      expect(offer(StateError('失敗'), isIOS: false), isFalse);
      expect(offer(StateError('失敗'), requested: false), isFalse);
    });

    test('不正な入力URLでは手動確認へ進めない', () {
      for (final input in [
        '',
        'about:blank',
        'http://example.com/',
        'https://user:password@example.com/',
      ]) {
        expect(offer(StateError('失敗'), input: input), isFalse, reason: input);
      }
    });

    test('取得元不一致と不正なセレクター条件は拒否する', () {
      expect(
        offer(StateError('失敗'), origin: 'https://other.example.com'),
        isFalse,
      );
      expect(offer(StateError('失敗'), selector: ''), isFalse);
      expect(offer(StateError('失敗'), selector: 'article\n'), isFalse);
    });

    test('プログラム上の引数エラーなどは対象外', () {
      expect(offer(ArgumentError('invalid')), isFalse);
      expect(offer(UnsupportedError('unsupported')), isFalse);
    });
  });

  group('実際のソースへの接続', () {
    test('初回と次ページは同じ一覧取得関数を使う', () {
      final source = File('lib/rule_browse_page.dart').readAsStringSync();

      expect(
        RegExp(
          r'renderedFetcher: recoveredFetcher \?\? _fetchRendered',
        ).allMatches(source).length,
        2,
      );

      expect(
        compactSource('lib/rule_browse_page.dart'),
        contains(
          'persistBrowseSession:usePersistentBrowseWebView('
          'requested:retainBrowseSession,'
          'isWindows:Platform.isWindows,'
          'isIOS:Platform.isIOS,'
          'isAndroid:Platform.isAndroid,'
          ')',
        ),
      );
    });

    test('非表示取得へ保存要求とOS判定を正しく渡す', () {
      final source = compactSource('lib/services/headless_download_page.dart');

      expect(
        source,
        contains(
          'finaluseBrowseSession=usePersistentBrowseWebView('
          'requested:persistBrowseSession,'
          'isWindows:Platform.isWindows,'
          'isIOS:Platform.isIOS,'
          'isAndroid:Platform.isAndroid,'
          ');',
        ),
      );

      expect(source, contains('incognito:!useBrowseSession,'));
      expect(source, contains('if(Platform.isWindows)'));
      expect(source, contains('_DownloadWebViewEnvironment.get()'));
    });

    test('ダウンロード専用の非永続指定を維持する', () {
      final browse = compactSource('lib/rule_browse_page.dart');
      final headless = compactSource(
        'lib/services/headless_download_page.dart',
      );

      expect(browse, contains('renderedFetcher:_fetchDownloadRendered'));
      expect(browse, contains('retainBrowseSession:false'));
      expect(headless, contains('boolpersistBrowseSession=false'));
    });

    test('手動認証だけに永続保存を要求する', () {
      final source = compactSource('lib/rendered_rule_page.dart');

      expect(
        source,
        contains(
          'incognito:!usePersistentBrowseWebView('
          'requested:widget.manualCapture,'
          'isWindows:Platform.isWindows,'
          'isIOS:Platform.isIOS,'
          'isAndroid:Platform.isAndroid,'
          '),',
        ),
      );

      expect(source, contains('if(widget.manualCapture)'));
      expect(source, contains('BrowseWebSession.environmentFor('));
      expect(source, contains('rule-inspector-webview'));
    });

    test('要素検査はiOSだけシークレットを解除する', () {
      final source = compactSource('lib/element_inspector_page.dart');

      expect(
        source,
        contains('incognito:!(Platform.isIOS||Platform.isAndroid),'),
      );
    });

    test('初期文書待機と元URL検証の両方を残す', () {
      final headless = compactSource(
        'lib/services/headless_download_page.dart',
      );

      expect(headless, contains('finaltarget=htmlProbeUri(input);'));
      expect(headless, contains('isTransientBrowseDocument('));
      expect(
        headless,
        contains("finalpageUri=htmlProbeUri(data['url']asString);"),
      );
    });
  });
}
