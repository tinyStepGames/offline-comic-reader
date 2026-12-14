import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/list_extraction_rule.dart';
import 'package:offline_comic_reader/services/site_pdf_mode_support.dart';
import 'package:offline_comic_reader/services/site_reading_settings.dart';
import 'package:offline_comic_reader/services/site_rule_bundle.dart';
import 'package:offline_comic_reader/services/site_rule_store.dart';

SavedSiteRule samplePdfSite(SiteDocumentMode mode) {
  final fields = defaultListFields();
  fields['title'] = const ListFieldRule(selector: '.title');
  fields['url'] = const ListFieldRule(
    selector: 'a',
    mode: ListValueMode.attribute,
    attribute: 'href',
  );

  return SavedSiteRule(
    id: 'AAAAAAAAAAAAAAAAAAAAAA',
    name: 'PDF test',
    updatedAt: DateTime.utc(2026),
    rules: {
      'works': ListExtractionRule(
        pageUrl: 'https://pdftoshokan.com/',
        groupSelector: 'article',
        fields: fields,
      ),
    },
    readingSettings: SiteReadingSettings(documentMode: mode),
  );
}

bool allowed(
  SiteDocumentMode mode, {
  bool windows = false,
  bool ios = false,
  bool android = false,
  String? url = 'https://pdftoshokan.com/manga/100',
}) => canUseSitePdfReader(
  settings: SiteReadingSettings(documentMode: mode),
  workUrl: url,
  isWindows: windows,
  isIOS: ios,
  isAndroid: android,
);

void main() {
  test('legacy mode preserves Windows-only automatic entry', () {
    expect(allowed(SiteDocumentMode.automatic, windows: true), isTrue);
    expect(allowed(SiteDocumentMode.automatic, ios: true), isFalse);
    expect(allowed(SiteDocumentMode.automatic, android: true), isFalse);
  });

  test('explicit PDF mode enables entry on each supported OS', () {
    expect(allowed(SiteDocumentMode.sitePdf, windows: true), isTrue);
    expect(allowed(SiteDocumentMode.sitePdf, ios: true), isTrue);
    expect(allowed(SiteDocumentMode.sitePdf, android: true), isTrue);
    expect(allowed(SiteDocumentMode.sitePdf), isFalse);
  });

  test('normal mode disables special PDF routing', () {
    expect(allowed(SiteDocumentMode.images, windows: true), isFalse);
    expect(allowed(SiteDocumentMode.images, ios: true), isFalse);
    expect(allowed(SiteDocumentMode.images, android: true), isFalse);
  });

  test('PDF mode does not broaden the supported work URL', () {
    for (final url in <String?>[
      null,
      '',
      'https://example.com/manga/100',
      'http://pdftoshokan.com/manga/100',
      'https://pdftoshokan.com/',
      'https://pdftoshokan.com/manga/100?token=private',
    ]) {
      expect(allowed(SiteDocumentMode.sitePdf, ios: true, url: url), isFalse);
    }
  });

  test('legacy settings keep the original JSON representation', () {
    const settings = SiteReadingSettings();

    expect(settings.toJson(), {'version': 1, 'mode': 'chapters'});

    expect(
      SiteReadingSettings.fromJson(settings.toJson()).documentMode,
      SiteDocumentMode.automatic,
    );
  });

  test('explicit modes round trip using settings version 4', () {
    for (final mode in [SiteDocumentMode.images, SiteDocumentMode.sitePdf]) {
      final original = SiteReadingSettings(documentMode: mode);
      final restored = SiteReadingSettings.fromJson(original.toJson());

      expect(original.toJson()['version'], 4);
      expect(restored.documentMode, mode);
      expect(restored.withVideo(null).documentMode, mode);
    }
  });

  test('unknown modes and old-version mode labels are rejected', () {
    expect(
      () => SiteReadingSettings.fromJson({
        'version': 4,
        'mode': 'chapters',
        'documentMode': 'unknown',
      }),
      throwsFormatException,
    );

    expect(
      () => SiteReadingSettings.fromJson({
        'version': 3,
        'mode': 'chapters',
        'documentMode': 'sitePdf',
      }),
      throwsFormatException,
    );
  });

  test('special PDF mode requires chapter routing', () {
    expect(
      () => const SiteReadingSettings(
        mode: SiteReadingMode.direct,
        documentMode: SiteDocumentMode.sitePdf,
      ).validate(),
      throwsFormatException,
    );
  });

  test('special PDF mode rejects other site origins', () {
    expect(
      () => const SiteReadingSettings(documentMode: SiteDocumentMode.sitePdf)
          .validateFor([
            ListExtractionRule(
              pageUrl: 'https://example.com/',
              groupSelector: 'article',
              fields: defaultListFields(),
            ),
          ]),
      throwsFormatException,
    );
  });

  test('site JSON and version 8 JSON/QR preserve the mode', () {
    for (final mode in [SiteDocumentMode.images, SiteDocumentMode.sitePdf]) {
      final site = samplePdfSite(mode);
      final restored = SavedSiteRule.fromJson(site.toJson());

      expect(restored.readingSettings!.documentMode, mode);

      final bundle = SiteRuleBundle.fromSite(site);
      expect(bundle.toJson()['version'], 8);

      for (final input in [bundle.encodeJson(), bundle.encodeQr()]) {
        expect(
          SiteRuleBundle.parse(input).site.readingSettings!.documentMode,
          mode,
        );
      }

      expect(
        () => SiteRuleBundle.parse(
          jsonEncode({...bundle.toJson(), 'version': 7}),
        ),
        throwsFormatException,
      );
    }
  });
}
