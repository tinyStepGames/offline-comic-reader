import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/list_extraction_rule.dart';
import 'package:offline_comic_reader/services/site_reading_settings.dart';
import 'package:offline_comic_reader/services/site_rule_store.dart';
import 'package:offline_comic_reader/site_reading_editor_page.dart';

SavedSiteRule editorSite({SiteReadingSettings? settings}) => SavedSiteRule(
  id: 'AAAAAAAAAAAAAAAAAAAAAA',
  name: 'PDF settings test',
  updatedAt: DateTime.utc(2026),
  rules: {
    'works': ListExtractionRule(
      pageUrl: 'https://pdftoshokan.com/',
      groupSelector: 'article',
      fields: defaultListFields(),
    ),
  },
  readingSettings: settings,
);

class PdfModeMemoryStore extends SiteRuleStore {
  PdfModeMemoryStore() : super(Directory('unused-pdf-mode-editor/comics'));

  SiteReadingSettings? saved;
  int writes = 0;

  @override
  Future<SavedSiteRule> saveReadingSettings({
    required String id,
    required SiteReadingSettings? settings,
    required DateTime expectedUpdatedAt,
  }) async {
    settings?.validateFor(editorSite().rules.values);
    saved = settings;
    writes++;
    return editorSite(settings: settings);
  }
}

void main() {
  testWidgets('PDF selector is visible and persists the selected mode', (
    tester,
  ) async {
    final store = PdfModeMemoryStore();

    await tester.pumpWidget(
      MaterialApp(
        home: SiteReadingEditorPage(repository: store, site: editorSite()),
      ),
    );
    await tester.pumpAndSettle();

    final selector = find.byKey(const ValueKey('site-document-mode'));
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();

    await tester.tap(find.text('サイトPDF方式（特殊対応）').last);
    await tester.pumpAndSettle();

    final save = find.byKey(const ValueKey('reading-settings-save'));

    await tester.scrollUntilVisible(
      save,
      250,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 30,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(store.writes, 1);
    expect(store.saved!.documentMode, SiteDocumentMode.sitePdf);
    expect(store.saved!.mode, SiteReadingMode.chapters);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow editor displays the selector without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: SiteReadingEditorPage(
          repository: PdfModeMemoryStore(),
          site: editorSite(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('site-document-mode')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
