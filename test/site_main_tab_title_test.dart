import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/site_browse_tab_plan.dart';
import 'package:offline_comic_reader/services/site_import_comparison.dart';
import 'package:offline_comic_reader/services/site_rule_bundle.dart';
import 'package:offline_comic_reader/services/site_rule_store.dart';
import 'package:offline_comic_reader/services/site_search_plan.dart';
import 'package:offline_comic_reader/site_browse_tabs_view.dart';
import 'package:offline_comic_reader/site_main_tab_title_editor_page.dart';

import 'site_bundle_complete_roundtrip_test.dart' as fixtures;

SavedSiteRule namedSite(String title) => SavedSiteRule.fromJson({
  ...fixtures.completeSite().toJson(),
  'mainTabTitle': title,
});

Map<String, dynamic> withoutTitleAndTime(SavedSiteRule site) =>
    Map<String, dynamic>.of(site.toJson())
      ..remove('mainTabTitle')
      ..remove('updatedAt');

SiteImportChange titleChange(SiteImportComparison comparison) =>
    comparison.changes.singleWhere((change) => change.key == 'mainTabTitle');

Future<void> openEditor(
  WidgetTester tester, {
  String initialTitle = SavedSiteRule.defaultMainTabTitle,
  required Future<void> Function(String) onSave,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () {
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => SiteMainTabTitleEditorPage(
                    initialTitle: initialTitle,
                    onSave: onSave,
                  ),
                ),
              );
            },
            child: const Text('open-editor'),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open-editor'));
  await tester.pumpAndSettle();
}

Future<void> pressSave(WidgetTester tester) async {
  final save = find.byKey(const ValueKey('main-tab-title-save'));
  await tester.ensureVisible(save);
  await tester.tap(save);
  await tester.pumpAndSettle();
}

void main() {
  test('旧サイトは作品一覧が初期値で保存項目を増やさない', () {
    final original = fixtures.completeSite();
    final restored = SavedSiteRule.fromJson(original.toJson());

    expect(restored.mainTabTitle, '作品一覧');
    expect(restored.toJson().containsKey('mainTabTitle'), isFalse);

    final bundle = SiteRuleBundle.fromSite(restored);
    expect(bundle.toJson()['version'], 4);
    expect(bundle.toJson().containsKey('mainTabTitle'), isFalse);
  });

  test('先頭名は前後の空白を除去し空欄なら初期名へ戻す', () {
    expect(checkedMainTabTitle('  新着  '), '新着');
    expect(checkedMainTabTitle('   '), '作品一覧');
    expect(namedSite('  ホーム  ').mainTabTitle, 'ホーム');
    expect(namedSite('').mainTabTitle, '作品一覧');
  });

  test('長すぎる名前と改行を拒否する', () {
    expect(
      () => checkedMainTabTitle(List.filled(41, 'a').join()),
      throwsFormatException,
    );
    expect(() => checkedMainTabTitle('新\n着'), throwsFormatException);
    expect(checkedMainTabTitle(List.filled(40, 'a').join()).length, 40);
  });

  test('文字列以外の保存値を拒否する', () {
    for (final invalid in <Object?>[null, 1, true, <String>[]]) {
      expect(
        () => SavedSiteRule.fromJson({
          ...fixtures.completeSite().toJson(),
          'mainTabTitle': invalid,
        }),
        throwsFormatException,
      );
    }
  });

  test('カスタム名はバージョン6のJSONとQRで保持する', () {
    final original = namedSite('新着');
    final bundle = SiteRuleBundle.fromSite(original);

    expect(bundle.toJson()['version'], 6);
    expect(bundle.toJson()['mainTabTitle'], '新着');

    for (final encoded in [bundle.encodeJson(), bundle.encodeQr()]) {
      final restored = SiteRuleBundle.parse(encoded).site;

      expect(restored.mainTabTitle, '新着');
      expect(withoutTitleAndTime(restored), withoutTitleAndTime(original));
    }
  });

  test('旧バージョンに先頭名を混ぜたJSONは拒否する', () {
    for (final version in [1, 2, 3, 4, 5]) {
      final data = <String, dynamic>{
        'format': SiteRuleBundle.format,
        'version': version,
        'name': 'test',
        'rules': fixtures.completeSite().rules.map(
          (key, rule) => MapEntry(key, rule.toJson()),
        ),
        'mainTabTitle': '新着',
      };

      expect(
        () => SiteRuleBundle.parse(jsonEncode(data)),
        throwsFormatException,
      );
    }
  });

  test('先頭名を初期値に戻すと共有形式も従来のバージョンへ戻る', () {
    final reset = namedSite('作品一覧');
    final bundle = SiteRuleBundle.fromSite(reset);

    expect(bundle.toJson()['version'], 4);
    expect(bundle.toJson().containsKey('mainTabTitle'), isFalse);
  });

  test('タブ用と検索用の派生設定でも名前を保持する', () {
    final site = namedSite('ホーム');

    final tabPlan = makeSiteBrowseTabPlan(site, site.browseTabs.first);
    final searchPlan = makeSiteSearchPlan(site, '魔法 学園');

    expect(tabPlan.mainTabTitle, 'ホーム');
    expect(searchPlan.mainTabTitle, 'ホーム');
  });

  test('同じ名前は変更なしで異なる名前は変更ありになる', () {
    final original = namedSite('新着');

    final same = SiteImportComparison.compare(
      incoming: namedSite('新着'),
      target: original,
    );

    expect(titleChange(same).kind, SiteImportChangeKind.unchanged);
    expect(same.hasChanges, isFalse);

    final changed = SiteImportComparison.compare(
      incoming: namedSite('ホーム'),
      target: original,
    );

    expect(titleChange(changed).kind, SiteImportChangeKind.changed);
    expect(changed.hasChanges, isTrue);
    expect(changed.toText(), contains('先頭タブの名前：変更あり'));
  });

  test('旧JSONで初期名へ戻す場合は削除ではなく名前の変更になる', () {
    final comparison = SiteImportComparison.compare(
      incoming: fixtures.completeSite(),
      target: namedSite('ホーム'),
    );

    expect(titleChange(comparison).kind, SiteImportChangeKind.changed);
    expect(comparison.removedLabels, isNot(contains('先頭タブの名前')));
    expect(comparison.hasRemovals, isFalse);
  });

  test('保存と他設定の更新と複製と再読み込みでも名前を保持する', () async {
    final sandbox = await Directory.systemTemp.createTemp('main-tab-title-');

    try {
      final store = SiteRuleStore(Directory('${sandbox.path}/comics'));

      var site = await store.importSiteBundle(
        incoming: fixtures.completeSite(),
      );

      final before = withoutTitleAndTime(site);

      site = await store.saveBrowseTabs(
        id: site.id,
        tabs: site.browseTabs,
        mainTabTitle: '  新着  ',
        expectedUpdatedAt: site.updatedAt,
      );

      expect(site.mainTabTitle, '新着');
      expect(withoutTitleAndTime(site), before);

      site = await store.save(
        id: site.id,
        name: site.name,
        rule: site.rules['works']!,
      );
      expect(site.mainTabTitle, '新着');

      site = await store.saveImages(id: site.id, settings: site.images!);
      expect(site.mainTabTitle, '新着');

      site = await store.saveTagNavigation(
        id: site.id,
        settings: site.tagNavigation,
        expectedUpdatedAt: site.updatedAt,
      );
      expect(site.mainTabTitle, '新着');

      site = await store.saveSearchSettings(
        id: site.id,
        settings: site.searchSettings,
        expectedUpdatedAt: site.updatedAt,
      );
      expect(site.mainTabTitle, '新着');

      site = await store.saveReadingSettings(
        id: site.id,
        settings: site.readingSettings,
        expectedUpdatedAt: site.updatedAt,
      );
      expect(site.mainTabTitle, '新着');

      site = await store.saveBrowseTabs(
        id: site.id,
        tabs: site.browseTabs,
        expectedUpdatedAt: site.updatedAt,
      );
      expect(site.mainTabTitle, '新着');

      await store.rename(site.id, '名前変更後');

      final reloaded = (await store.load()).single;
      expect(reloaded.mainTabTitle, '新着');

      final copy = await store.duplicate(site.id);
      expect(copy.mainTabTitle, '新着');
      expect(copy.id, isNot(site.id));

      final reset = await store.saveBrowseTabs(
        id: reloaded.id,
        tabs: reloaded.browseTabs,
        mainTabTitle: '',
        expectedUpdatedAt: reloaded.updatedAt,
      );

      expect(reset.mainTabTitle, '作品一覧');
      expect(reset.toJson().containsKey('mainTabTitle'), isFalse);

      final all = await store.load();
      expect(all.singleWhere((item) => item.id == copy.id).mainTabTitle, '新着');
      expect(
        all.singleWhere((item) => item.id == reset.id).mainTabTitle,
        '作品一覧',
      );
    } finally {
      await sandbox.delete(recursive: true);
    }
  });

  test('古い更新日時で名前を保存できず保存済み設定も変えない', () async {
    final sandbox = await Directory.systemTemp.createTemp('main-tab-stale-');

    try {
      final store = SiteRuleStore(Directory('${sandbox.path}/comics'));
      final site = await store.importSiteBundle(incoming: namedSite('新着'));

      await expectLater(
        store.saveBrowseTabs(
          id: site.id,
          tabs: site.browseTabs,
          mainTabTitle: '上書き',
          expectedUpdatedAt: DateTime.utc(1999),
        ),
        throwsStateError,
      );

      expect((await store.load()).single.mainTabTitle, '新着');
    } finally {
      await sandbox.delete(recursive: true);
    }
  });

  testWidgets('先頭タブにカスタム名を表示して切り替えても維持する', (tester) async {
    final site = namedSite('ホーム');

    await tester.pumpWidget(
      MaterialApp(
        home: SiteBrowseTabsView(
          site: site,
          pageBuilder: (context, effectiveSite, header) => Scaffold(
            appBar: AppBar(bottom: header),
            body: Text(
              effectiveSite.rules['works']!.pageUrl,
              key: const ValueKey('effective-url'),
            ),
          ),
        ),
      ),
    );

    expect(find.widgetWithText(Tab, 'ホーム'), findsOneWidget);
    expect(find.widgetWithText(Tab, '作品一覧'), findsNothing);

    await tester.tap(find.widgetWithText(Tab, site.browseTabs.first.title));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, 'ホーム'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const ValueKey('effective-url'))).data,
      site.rules['works']!.pageUrl,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('名前の編集と保存ができる', (tester) async {
    String? saved;

    await openEditor(
      tester,
      onSave: (title) async {
        saved = title;
      },
    );

    final input = find.byKey(const ValueKey('main-tab-title-input'));

    expect(tester.widget<TextField>(input).controller!.text, '');

    await tester.enterText(input, '  新着  ');
    await pressSave(tester);

    expect(saved, '新着');
    expect(tester.widget<TextField>(input).controller!.text, '新着');
    expect(find.textContaining('先頭タブの名前を保存しました'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('変更が保存されていません'), findsNothing);
    expect(find.text('open-editor'), findsOneWidget);
  });

  testWidgets('空欄で保存すると作品一覧に戻る', (tester) async {
    String? saved;

    await openEditor(
      tester,
      initialTitle: 'ホーム',
      onSave: (title) async {
        saved = title;
      },
    );

    await tester.enterText(
      find.byKey(const ValueKey('main-tab-title-input')),
      '',
    );
    await pressSave(tester);

    expect(saved, '作品一覧');
    expect(tester.takeException(), isNull);
  });

  testWidgets('未保存で戻る場合だけ破棄確認を出す', (tester) async {
    var writes = 0;

    await openEditor(
      tester,
      onSave: (_) async {
        writes++;
      },
    );

    await tester.enterText(
      find.byKey(const ValueKey('main-tab-title-input')),
      '未保存の名前',
    );

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('変更が保存されていません'), findsOneWidget);

    await tester.tap(find.text('変更を破棄して戻る'));
    await tester.pumpAndSettle();

    expect(writes, 0);
    expect(find.text('open-editor'), findsOneWidget);
  });

  testWidgets('保存失敗時は入力を保持して未保存のままにする', (tester) async {
    await openEditor(
      tester,
      onSave: (_) async {
        throw StateError('保存テスト失敗');
      },
    );

    final input = find.byKey(const ValueKey('main-tab-title-input'));
    await tester.enterText(input, '新着');
    await pressSave(tester);

    expect(find.textContaining('保存できませんでした'), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, '新着');

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('変更が保存されていません'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('狭い画面でも編集画面がはみ出さない', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: SiteMainTabTitleEditorPage(
          initialTitle: 'ホーム',
          onSave: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('main-tab-title-input')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
