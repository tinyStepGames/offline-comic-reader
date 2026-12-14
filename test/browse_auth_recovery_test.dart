import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/browse_auth_recovery_button.dart';
import 'package:offline_comic_reader/rendered_rule_page.dart';
import 'package:offline_comic_reader/services/browse_auth_recovery.dart';
import 'package:offline_comic_reader/services/html_probe.dart';

BrowseAuthRecoveryRequest requestFor({
  String input = 'https://example.com/list',
  String groupSelector = 'article',
}) => BrowseAuthRecoveryRequest(
  input: input,
  allowedOrigin: 'https://example.com',
  groupSelector: groupSelector,
);

HtmlProbePage pageFor({
  String url = 'https://example.com/list',
  String source = '<article><a href="/work/1">作品</a></article>',
}) => HtmlProbePage(
  uri: Uri.parse(url),
  source: source,
  bytes: utf8.encode(source).length,
);

void main() {
  test('既存のメインページ401・403だけを判別する', () {
    expect(
      isBrowseAccessDenied(StateError('本文ページの取得に失敗しました：HTTP 403')),
      isTrue,
    );

    expect(
      isBrowseAccessDenied(StateError('本文ページの取得に失敗しました：HTTP 401')),
      isTrue,
    );

    expect(
      isBrowseAccessDenied(StateError('本文ページの取得に失敗しました：HTTP 500')),
      isFalse,
    );

    expect(isBrowseAccessDenied(const FormatException('セレクターが不正です')), isFalse);

    expect(isBrowseAccessDenied(StateError('画像HTTP 403')), isFalse);
  });

  test('取得元が違う要求を作成しない', () {
    expect(
      () => requestFor(input: 'https://other.example/list'),
      throwsFormatException,
    );
  });

  test('空のまとまりを使用しない', () {
    expect(() => requestFor(groupSelector: ''), throwsFormatException);
  });

  test('別取得元・別ページ・別クエリのHTMLを使用しない', () {
    final request = requestFor();

    for (final url in [
      'https://other.example/list',
      'https://example.com/work/1',
      'https://example.com/list?page=2',
    ]) {
      expect(
        () => request.validatePage(pageFor(url: url)),
        throwsFormatException,
        reason: url,
      );
    }
  });

  test('末尾スラッシュとフラグメントの差は許容する', () {
    final request = requestFor();

    expect(
      () => request.validatePage(pageFor(url: 'https://example.com/list/#top')),
      returnsNormally,
    );
  });

  test('認証ページのままでまとまりが無ければ使用しない', () {
    final request = requestFor();

    expect(
      () => request.validatePage(
        pageFor(source: '<html><body>確認中</body></html>'),
      ),
      throwsFormatException,
    );
  });

  test('HTMLサイズの不整合を拒否する', () {
    final request = requestFor();

    expect(
      () => request.validatePage(
        HtmlProbePage(
          uri: Uri.parse('https://example.com/list'),
          source: '<article>作品</article>',
          bytes: 0,
        ),
      ),
      throwsFormatException,
    );
  });

  test('確認したHTMLを追加通信せず一度だけ返す', () async {
    final request = requestFor();
    final page = pageFor();
    final fetch = capturedBrowseRecoveryFetcher(request, page);

    final result = await fetch(
      request.input,
      cancelToken: CancelToken(),
      allowedOrigin: request.allowedOrigin,
      groupSelector: request.groupSelector,
    );

    expect(identical(result, page), isTrue);

    await expectLater(
      fetch(
        request.input,
        cancelToken: CancelToken(),
        allowedOrigin: request.allowedOrigin,
        groupSelector: request.groupSelector,
      ),
      throwsStateError,
    );
  });

  test('キャンセル後は確認HTMLを返さない', () async {
    final request = requestFor();
    final fetch = capturedBrowseRecoveryFetcher(request, pageFor());
    final cancel = CancelToken()..cancel();

    await expectLater(
      fetch(
        request.input,
        cancelToken: cancel,
        allowedOrigin: request.allowedOrigin,
        groupSelector: request.groupSelector,
      ),
      throwsStateError,
    );
  });

  test('取得条件の変更後は確認HTMLを流用しない', () async {
    final request = requestFor();
    final fetch = capturedBrowseRecoveryFetcher(request, pageFor());

    await expectLater(
      fetch(
        'https://example.com/list?page=2',
        cancelToken: CancelToken(),
        allowedOrigin: request.allowedOrigin,
        groupSelector: request.groupSelector,
      ),
      throwsFormatException,
    );

    await expectLater(
      fetch(
        request.input,
        cancelToken: CancelToken(),
        allowedOrigin: request.allowedOrigin,
        groupSelector: 'div',
      ),
      throwsFormatException,
    );
  });

  test('既存の取得画面は既定で手動モードに変わらない', () {
    final original = RenderedRulePage(
      url: 'https://example.com/list',
      allowedOrigin: 'https://example.com',
      groupSelector: 'article',
      cancelToken: CancelToken(),
    );

    final recovery = RenderedRulePage(
      url: 'https://example.com/list',
      allowedOrigin: 'https://example.com',
      groupSelector: 'article',
      cancelToken: CancelToken(),
      manualCapture: true,
    );

    expect(original.manualCapture, isFalse);
    expect(recovery.manualCapture, isTrue);
  });

  test('初回・次ページの両方へ取得HTMLが接続されている', () {
    final browse = File('lib/rule_browse_page.dart').readAsStringSync();

    expect(
      RegExp(
        r'renderedFetcher: recoveredFetcher \?\? _fetchRendered',
      ).allMatches(browse).length,
      2,
    );

    expect(browse, contains('browse-auth-recovery-v1'));
    expect(browse, contains('manualCapture: true'));
    expect(browse, contains('capturedBrowseRecoveryFetcher(request, page)'));
  });

  test('子フレーム許可は新しい手動モード内に限定されている', () {
    final rendered = File('lib/rendered_rule_page.dart').readAsStringSync();

    expect(rendered, contains('if (widget.manualCapture)'));
    expect(rendered, contains('mainFrame: action.isForMainFrame'));
    expect(rendered, contains('_auto = !widget.manualCapture'));
    expect(rendered, contains('_allowed(uri)'));
  });

  testWidgets('ボタン操作時だけコールバックを呼ぶ', (tester) async {
    var calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrowseAuthRecoveryButton(busy: false, onPressed: () => calls++),
        ),
      ),
    );

    expect(calls, 0);

    await tester.tap(find.byKey(const ValueKey('browse-auth-recovery-open')));
    await tester.pump();

    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('確認中はボタンを重ねて実行できない', (tester) async {
    var calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrowseAuthRecoveryButton(busy: true, onPressed: () => calls++),
        ),
      ),
    );

    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('browse-auth-recovery-open')),
    );

    expect(button.onPressed, isNull);
    expect(calls, 0);
    expect(find.text('ページを確認中…'), findsOneWidget);
  });

  testWidgets('幅320でも案内がはみ出さない', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: BrowseAuthRecoveryButton(busy: false, onPressed: () {}),
          ),
        ),
      ),
    );

    await tester.pump();

    expect(
      find.byKey(const ValueKey('browse-auth-recovery-open')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
