import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/browse_auth_recovery.dart';
import 'package:offline_comic_reader/services/html_probe.dart';

BrowseAuthRecoveryRequest requestFor(String url) {
  return BrowseAuthRecoveryRequest(
    input: url,
    allowedOrigin: Uri.parse(url).origin,
    groupSelector: 'article',
  );
}

HtmlProbePage pageFor(String url) {
  const source =
      '<html><body><article><a href="/manga/11221">作品</a></article></body></html>';

  return HtmlProbePage(
    uri: Uri.parse(url),
    source: source,
    bytes: utf8.encode(source).length,
  );
}

void main() {
  test('対象サイトのpage/1からトップページへの変化を許容する', () {
    final request = requestFor('https://pdftoshokan.com/page/1');

    expect(
      () => request.validatePage(pageFor('https://pdftoshokan.com/')),
      returnsNormally,
    );
  });

  test('末尾スラッシュ付きpage/1も先頭ページとして扱う', () {
    final request = requestFor('https://pdftoshokan.com/page/1/');

    expect(
      () => request.validatePage(pageFor('https://pdftoshokan.com')),
      returnsNormally,
    );
  });

  test('トップページからpage/1への変化も許容する', () {
    final request = requestFor('https://pdftoshokan.com/');

    expect(
      () => request.validatePage(pageFor('https://pdftoshokan.com/page/1')),
      returnsNormally,
    );
  });

  test('2ページ目以降をトップページとして扱わない', () {
    for (final number in [2, 3, 10]) {
      final request = requestFor('https://pdftoshokan.com/page/$number');

      expect(
        () => request.validatePage(pageFor('https://pdftoshokan.com/')),
        throwsFormatException,
      );
    }
  });

  test('先頭ページの要求に2ページ目を使用しない', () {
    final request = requestFor('https://pdftoshokan.com/page/1');

    expect(
      () => request.validatePage(pageFor('https://pdftoshokan.com/page/2')),
      throwsFormatException,
    );
  });

  test('作品ページを先頭一覧の代わりに使用しない', () {
    final request = requestFor('https://pdftoshokan.com/page/1');

    expect(
      () =>
          request.validatePage(pageFor('https://pdftoshokan.com/manga/11221')),
      throwsFormatException,
    );
  });

  test('別サイトには先頭ページの別名対応を適用しない', () {
    final request = requestFor('https://example.com/page/1');

    expect(
      () => request.validatePage(pageFor('https://example.com/')),
      throwsFormatException,
    );
  });

  test('別取得元を許可しない', () {
    final request = requestFor('https://pdftoshokan.com/page/1');

    expect(
      () => request.validatePage(pageFor('https://other.example/')),
      throwsFormatException,
    );
  });

  test('URLパラメーターが異なる場合は許可しない', () {
    final request = requestFor('https://pdftoshokan.com/page/1?sort=new');

    expect(
      () => request.validatePage(pageFor('https://pdftoshokan.com/?sort=old')),
      throwsFormatException,
    );

    expect(
      () => request.validatePage(pageFor('https://pdftoshokan.com/')),
      throwsFormatException,
    );
  });

  test('クエリが同じ場合だけ先頭ページの別名対応を適用する', () {
    final request = requestFor('https://pdftoshokan.com/page/1?sort=new');

    expect(
      () => request.validatePage(pageFor('https://pdftoshokan.com/?sort=new')),
      returnsNormally,
    );
  });

  test('取得要求の再確認でも先頭ページの別名を許容する', () async {
    final request = requestFor('https://pdftoshokan.com/page/1');
    final page = pageFor('https://pdftoshokan.com/');

    final fetcher = capturedBrowseRecoveryFetcher(request, page);

    final result = await fetcher(
      'https://pdftoshokan.com/page/1',
      cancelToken: CancelToken(),
      allowedOrigin: 'https://pdftoshokan.com',
      groupSelector: 'article',
    );

    expect(identical(result, page), isTrue);
  });

  test('確認HTMLの別ページ要求への使い回しは拒否する', () async {
    final request = requestFor('https://pdftoshokan.com/page/1');

    final fetcher = capturedBrowseRecoveryFetcher(
      request,
      pageFor('https://pdftoshokan.com/'),
    );

    await expectLater(
      fetcher(
        'https://pdftoshokan.com/page/2',
        cancelToken: CancelToken(),
        allowedOrigin: 'https://pdftoshokan.com',
        groupSelector: 'article',
      ),
      throwsFormatException,
    );
  });

  test('認証画面のままで一覧が無い場合は使用しない', () {
    final request = requestFor('https://pdftoshokan.com/page/1');
    const source = '<html><body>確認中</body></html>';

    expect(
      () => request.validatePage(
        HtmlProbePage(
          uri: Uri.parse('https://pdftoshokan.com/'),
          source: source,
          bytes: utf8.encode(source).length,
        ),
      ),
      throwsFormatException,
    );
  });
}
