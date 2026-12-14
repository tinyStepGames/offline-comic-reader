import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/browse_web_session.dart';

void main() {
  test('同じ取得元のパス・クエリ違いは同じ保存名になる', () {
    expect(
      browseSessionStorageName('https://example.com/'),
      browseSessionStorageName('https://example.com/page/2?sort=new'),
    );
  });

  test('サブドメインとポートが違う場合は別の保存名になる', () {
    final original = browseSessionStorageName('https://example.com/');

    expect(
      browseSessionStorageName('https://sub.example.com/'),
      isNot(original),
    );

    expect(
      browseSessionStorageName('https://example.com:444/'),
      isNot(original),
    );
  });

  test('保存名にURL・パス・クエリを直接含めない', () {
    final name = browseSessionStorageName(
      'https://example.com/private?token=secret',
    );

    expect(name, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(name, isNot(contains('example')));
    expect(name, isNot(contains('secret')));
  });

  test('HTTPと認証情報入りURLを使用しない', () {
    expect(
      () => browseSessionStorageName('http://example.com/'),
      throwsFormatException,
    );

    expect(
      () => browseSessionStorageName('https://user:password@example.com/'),
      throwsFormatException,
    );
  });

  test('同じ取得元の同時要求は作成処理を共有する', () async {
    final completed = Completer<Object>();
    var calls = 0;

    final pool = BrowseSessionPool<Object>((origin) {
      calls++;
      expect(origin, 'https://example.com');
      return completed.future;
    });

    final first = pool.get('https://example.com/');
    final second = pool.get('https://example.com/page/2');

    final value = Object();
    completed.complete(value);

    expect(identical(await first, value), isTrue);
    expect(identical(await second, value), isTrue);
    expect(calls, 1);
  });

  test('取得元が違えば環境を分ける', () async {
    var calls = 0;

    final pool = BrowseSessionPool<Object>((origin) async {
      calls++;
      return Object();
    });

    final first = await pool.get('https://example.com/');
    final second = await pool.get('https://other.example/');

    expect(identical(first, second), isFalse);
    expect(calls, 2);
  });

  test('作成失敗後は次の要求で再作成できる', () async {
    var calls = 0;
    final value = Object();

    final pool = BrowseSessionPool<Object>((origin) async {
      calls++;

      if (calls == 1) {
        throw StateError('作成失敗');
      }

      return value;
    });

    await expectLater(pool.get('https://example.com/'), throwsStateError);

    expect(identical(await pool.get('https://example.com/'), value), isTrue);

    expect(calls, 2);
  });

  test('初回と次ページの一覧取得接続を維持する', () {
    final source = File('lib/rule_browse_page.dart').readAsStringSync();

    expect(
      RegExp(
        r'renderedFetcher: recoveredFetcher \?\? _fetchRendered',
      ).allMatches(source).length,
      2,
    );

    expect(
      source,
      contains(
        'persistBrowseSession: retainBrowseSession && Platform.isWindows',
      ),
    );
  });

  test('ダウンロードは非永続取得へ分離する', () {
    final browse = File('lib/rule_browse_page.dart').readAsStringSync();
    final headless = File(
      'lib/services/headless_download_page.dart',
    ).readAsStringSync();

    expect(browse, contains('renderedFetcher: _fetchDownloadRendered'));

    expect(browse, contains('retainBrowseSession: false'));

    expect(headless, contains('bool persistBrowseSession = false'));

    expect(headless, contains('persistBrowseSession && Platform.isWindows'));

    expect(headless, contains('_DownloadWebViewEnvironment.get()'));
  });

  test('手動認証だけが通常閲覧と同じ環境を使う', () {
    final source = File('lib/rendered_rule_page.dart').readAsStringSync();

    expect(source, contains('if (widget.manualCapture)'));
    expect(source, contains('BrowseWebSession.environmentFor('));
    expect(
      source,
      contains('incognito: !(Platform.isWindows && widget.manualCapture)'),
    );

    // 既存の目視確認用保存領域も残す。
    expect(source, contains('rule-inspector-webview'));
  });

  test('認証Cookie削除の操作と確認を用意する', () {
    final source = File('lib/rule_browse_page.dart').readAsStringSync();

    expect(source, contains('このサイトの認証Cookieを削除'));
    expect(source, contains('showDialog<bool>'));
    expect(source, contains('BrowseWebSession.clearCookies(origin)'));
    expect(source, contains('approved != true'));
  });

  test('Cookie値の取得や出力を行わない', () {
    final source = File(
      'lib/services/browse_web_session.dart',
    ).readAsStringSync();

    expect(source, isNot(contains('getCookies(')));
    expect(source, isNot(contains('getCookie(')));
    expect(source, isNot(contains('debugPrint(')));
    expect(source, isNot(contains('print(')));
    expect(source, contains('deleteAllCookies()'));
  });
}
