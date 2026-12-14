import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/browse_auth_recovery.dart';
import 'package:offline_comic_reader/services/html_probe.dart';

BrowseAuthRecoveryRequest requestFor(String url) {
  return BrowseAuthRecoveryRequest(
    input: url,
    allowedOrigin: 'https://example.com',
    groupSelector: 'article',
  );
}

HtmlProbePage pageFor(String url) {
  const source =
      '<html><body><article><a href="/work/1">作品</a></article></body></html>';

  return HtmlProbePage(
    uri: Uri.parse(url),
    source: source,
    bytes: utf8.encode(source).length,
  );
}

void main() {
  test('トップページのスラッシュ無しから有りへの変化を許容する', () {
    final request = requestFor('https://example.com');

    expect(
      () => request.validatePage(pageFor('https://example.com/')),
      returnsNormally,
    );
  });

  test('トップページのスラッシュ有りから無しへの変化を許容する', () {
    final request = requestFor('https://example.com/');

    expect(
      () => request.validatePage(pageFor('https://example.com')),
      returnsNormally,
    );
  });

  test('トップページのフラグメント差を許容する', () {
    final request = requestFor('https://example.com');

    expect(
      () => request.validatePage(pageFor('https://example.com/#top')),
      returnsNormally,
    );
  });

  test('通常パスの末尾スラッシュ差の互換を維持する', () {
    final request = requestFor('https://example.com/list');

    expect(
      () => request.validatePage(pageFor('https://example.com/list/')),
      returnsNormally,
    );
  });

  test('同じクエリのトップページのスラッシュ差を許容する', () {
    final request = requestFor('https://example.com?page=2');

    expect(
      () => request.validatePage(pageFor('https://example.com/?page=2')),
      returnsNormally,
    );
  });

  test('異なるページ番号のクエリは許容しない', () {
    final request = requestFor('https://example.com/?page=1');

    expect(
      () => request.validatePage(pageFor('https://example.com/?page=2')),
      throwsFormatException,
    );
  });

  test('認証用らしきクエリでも勝手に削除して許可しない', () {
    final request = requestFor('https://example.com/');

    expect(
      () => request.validatePage(
        pageFor('https://example.com/?__cf_chl_rt_tk=private-value'),
      ),
      throwsFormatException,
    );
  });

  test('別のパスは許可しない', () {
    final request = requestFor('https://example.com/');

    expect(
      () => request.validatePage(pageFor('https://example.com/page/2')),
      throwsFormatException,
    );
  });

  test('別の取得元は許可しない', () {
    final request = requestFor('https://example.com/');

    expect(
      () => request.validatePage(pageFor('https://other.example/')),
      throwsFormatException,
    );
  });

  test('URL不一致の診断にパラメーター値を含めない', () {
    final request = requestFor('https://example.com/?token=request-secret');

    try {
      request.validatePage(
        pageFor(
          'https://example.com/page/2?token=response-secret#fragment-secret',
        ),
      );

      fail('異なるURLを許可してはいけません');
    } on FormatException catch (error) {
      final message = error.message;

      expect(message, contains('要求した接続先：https://example.com/'));
      expect(message, contains('取得した接続先：https://example.com/page/2'));
      expect(message, contains('ページのパスの一致：いいえ'));
      expect(message, contains('URLパラメーターの一致：いいえ'));
      expect(message, isNot(contains('request-secret')));
      expect(message, isNot(contains('response-secret')));
      expect(message, isNot(contains('fragment-secret')));
    }
  });

  test('取得要求側もトップページのスラッシュ差を許容する', () async {
    final request = requestFor('https://example.com');
    final page = pageFor('https://example.com/');

    final fetcher = capturedBrowseRecoveryFetcher(request, page);

    final result = await fetcher(
      'https://example.com/',
      cancelToken: CancelToken(),
      allowedOrigin: 'https://example.com',
      groupSelector: 'article',
    );

    expect(identical(result, page), isTrue);
  });

  test('確認したHTMLを2回使用しない', () async {
    final request = requestFor('https://example.com');
    final fetcher = capturedBrowseRecoveryFetcher(
      request,
      pageFor('https://example.com/'),
    );

    await fetcher(
      'https://example.com/',
      cancelToken: CancelToken(),
      allowedOrigin: 'https://example.com',
      groupSelector: 'article',
    );

    await expectLater(
      fetcher(
        'https://example.com/',
        cancelToken: CancelToken(),
        allowedOrigin: 'https://example.com',
        groupSelector: 'article',
      ),
      throwsStateError,
    );
  });

  test('キャンセル後には確認HTMLを返さない', () async {
    final request = requestFor('https://example.com');
    final fetcher = capturedBrowseRecoveryFetcher(
      request,
      pageFor('https://example.com/'),
    );

    final cancel = CancelToken()..cancel();

    await expectLater(
      fetcher(
        'https://example.com/',
        cancelToken: cancel,
        allowedOrigin: 'https://example.com',
        groupSelector: 'article',
      ),
      throwsStateError,
    );
  });
}
