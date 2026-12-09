import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/site_player_focus.dart';
import 'package:offline_comic_reader/site_player_focus_selector_dialog.dart';

Future<void> openSelector(
  WidgetTester tester, {
  String initial = 'iframe',
  required void Function(String?) onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () async {
              final result = await showDialog<String>(
                context: context,
                builder: (_) =>
                    SitePlayerFocusSelectorDialog(initialSelector: initial),
              );
              onResult(result);
            },
            child: const Text('指定画面を開く'),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('指定画面を開く'));
  await tester.pumpAndSettle();
}

void main() {
  test('セレクターの境界空白だけを除去する', () {
    expect(
      checkedSitePlayerFocusSelector('  iframe[data-litespeed-src]  '),
      'iframe[data-litespeed-src]',
    );
    expect(
      checkedSitePlayerFocusSelector('iframe[title="main player"]'),
      'iframe[title="main player"]',
    );
  });

  test('空欄・内部改行・長すぎるセレクターを拒否する', () {
    for (final value in [
      '',
      '   ',
      'iframe\nvideo',
      List.filled(513, 'a').join(),
    ]) {
      expect(
        () => checkedSitePlayerFocusSelector(value),
        throwsFormatException,
      );
    }
  });

  test('セレクターをJSON文字列としてスクリプトに埋め込む', () {
    const selector = 'iframe[title="a\\\\b"]';
    final source = buildSitePlayerFocusScript(selector);

    expect(source, contains('const selector = ${jsonEncode(selector)};'));
    expect(source, isNot(contains('__OCR_SELECTOR_JSON__')));
  });

  test('対象1件かつiframeかvideoの場合だけ進める条件がある', () {
    final source = buildSitePlayerFocusScript('iframe');

    expect(source, contains('matches.length !== 1'));
    expect(source, contains("target.tagName !== 'IFRAME'"));
    expect(source, contains("target.tagName !== 'VIDEO'"));
  });

  test('表示スクリプトにネットワーク要求やiframe URL変更を追加しない', () {
    final source = buildSitePlayerFocusScript('iframe');

    expect(source, isNot(contains('fetch(')));
    expect(source, isNot(contains('XMLHttpRequest')));
    expect(source, isNot(contains('document.cookie')));
    expect(source, isNot(contains('target.src =')));
    expect(source, isNot(contains('appendChild(target)')));
    expect(source, contains('function restore()'));
  });

  test('結果はJSON文字列・二重JSON・Mapから読める', () {
    final value = <String, Object>{
      'ok': true,
      'focused': true,
      'reason': 'focused',
    };

    for (final raw in [
      value,
      jsonEncode(value),
      jsonEncode(jsonEncode(value)),
    ]) {
      final result = SitePlayerFocusResult.decode(raw);
      expect(result.ok, isTrue);
      expect(result.focused, isTrue);
      expect(result.message, contains('切り替えました'));
    }
  });

  test('複数一致は勝手に先頭を選んだ成功として扱わない', () {
    final result = SitePlayerFocusResult.decode({
      'ok': false,
      'focused': false,
      'reason': 'count',
      'count': 3,
    });

    expect(result.ok, isFalse);
    expect(result.focused, isFalse);
    expect(result.message, contains('3件'));
  });

  test('不明な理由文字列を画面へそのまま表示しない', () {
    final result = SitePlayerFocusResult.decode({
      'ok': false,
      'focused': false,
      'reason': 'secret-token',
    });

    expect(result.message, isNot(contains('secret-token')));
  });

  test('不正な結果形式を拒否する', () {
    for (final raw in [
      null,
      'not json',
      <String, Object>{'ok': true},
      {'ok': true, 'focused': 'true', 'reason': 'focused'},
      {'ok': false, 'focused': false, 'reason': 'count', 'count': -1},
    ]) {
      expect(() => SitePlayerFocusResult.decode(raw), throwsFormatException);
    }
  });

  testWidgets('明示的に指定したセレクターだけを返す', (tester) async {
    String? selected;

    await openSelector(tester, onResult: (value) => selected = value);

    await tester.enterText(
      find.byKey(const ValueKey('site-player-focus-selector')),
      '  iframe[data-litespeed-src]  ',
    );

    await tester.tap(find.byKey(const ValueKey('site-player-focus-submit')));
    await tester.pumpAndSettle();

    expect(selected, 'iframe[data-litespeed-src]');
    expect(tester.takeException(), isNull);
  });

  testWidgets('空欄ではダイアログを閉じない', (tester) async {
    var returned = false;

    await openSelector(tester, onResult: (_) => returned = true);

    await tester.enterText(
      find.byKey(const ValueKey('site-player-focus-selector')),
      '',
    );

    await tester.tap(find.byKey(const ValueKey('site-player-focus-submit')));
    await tester.pumpAndSettle();

    expect(returned, isFalse);
    expect(find.byType(SitePlayerFocusSelectorDialog), findsOneWidget);
    expect(find.textContaining('1〜512文字'), findsOneWidget);
  });

  testWidgets('キャンセルでは指定を返さない', (tester) async {
    var returned = false;
    String? selected = 'not-returned';

    await openSelector(
      tester,
      onResult: (value) {
        returned = true;
        selected = value;
      },
    );

    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();

    expect(returned, isTrue);
    expect(selected, isNull);
  });

  testWidgets('狭い画面でも指定ダイアログがはみ出さない', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openSelector(tester, onResult: (_) {});

    expect(find.byType(SitePlayerFocusSelectorDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
