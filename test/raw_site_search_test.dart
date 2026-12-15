import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/browse_auth_recovery.dart';
import 'package:offline_comic_reader/services/html_probe.dart';
import 'package:offline_comic_reader/services/list_extraction_rule.dart';
import 'package:offline_comic_reader/services/page_url_template.dart';
import 'package:offline_comic_reader/services/raw_search_request.dart';
import 'package:offline_comic_reader/services/rule_browse_client.dart';
import 'package:offline_comic_reader/services/site_rule_bundle.dart';
import 'package:offline_comic_reader/services/site_rule_store.dart';
import 'package:offline_comic_reader/services/site_search_plan.dart';
import 'package:offline_comic_reader/services/site_search_settings.dart';

SavedSiteRule makeSite({String encoding = 'raw'}) {
  final fields = defaultListFields();

  fields['title'] = const ListFieldRule(
    selector: 'a',
    mode: ListValueMode.text,
  );
  fields['url'] = const ListFieldRule(
    selector: 'a',
    mode: ListValueMode.attribute,
    attribute: 'href',
  );

  return SavedSiteRule(
    id: 'AAAAAAAAAAAAAAAAAAAAAA',
    name: 'Raw search test',
    updatedAt: DateTime.utc(2026, 1, 1),
    rules: {
      'works': ListExtractionRule(
        pageUrl: 'https://example.com/',
        groupSelector: 'article',
        fields: fields,
      ),
    },
    searchSettings: SiteSearchSettings(
      urlTemplate: 'https://example.com/search/{keyword}/page/{page;1}',
      spaceEncoding: encoding,
    ),
  );
}

void main() {
  test('raw template keeps Japanese exactly', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
    );

    expect(template.url('無限'), 'https://example.com/search/無限');
    expect(template.url('無限'), isNot(contains('%')));
  });

  test('raw mode does not trim or normalize spaces', () {
    for (final input in [' 無限', '無限 ', '無限　学園']) {
      expect(() => validateRawSiteSearchKeyword(input), throwsFormatException);
    }

    expect(validateRawSiteSearchKeyword('無限'), '無限');
  });

  test('raw mode rejects URL delimiters and encoded input', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
    );

    for (final input in [
      'a/b',
      'a?b',
      'a#b',
      'a&b',
      'a=b',
      'C++',
      'a\\b',
      '%E7%84%A1%E9%99%90',
      '.',
      '..',
    ]) {
      expect(() => template.url(input), throwsFormatException);
    }
  });

  test('ordinary encoding remains unchanged', () {
    final template = SiteSearchUrlTemplate('https://example.com/?q={keyword}');

    expect(Uri.parse(template.url('C++ 無限')).queryParameters['q'], 'C++ 無限');
    expect(
      Uri.parse(template.url('%20 literal')).queryParameters['q'],
      '%20 literal',
    );
  });

  test('raw pagination preserves Japanese', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}/page/{page;1}',
      spaceEncoding: 'raw',
    );

    expect(
      PageUrlTemplate(template.paginationUrl('無限')).url(2),
      'https://example.com/search/無限/page/2',
    );
  });

  test('raw search plan keeps original rule unchanged', () {
    final site = makeSite();
    final plan = makeSiteSearchPlan(site, '無限');

    expect(
      plan.rules['works']!.pageUrl,
      'https://example.com/search/無限/page/1',
    );
    expect(plan.rules['works']!.acquisition, 'renderedDom');
    expect(site.rules['works']!.pageUrl, 'https://example.com/');
    expect(
      plan.rules['works']!.groupSelector,
      site.rules['works']!.groupSelector,
    );
  });

  test('raw settings and bundle round trip', () {
    final site = makeSite();
    final settings = site.searchSettings!;

    expect(settings.toJson()['version'], 2);
    expect(SiteSearchSettings.fromJson(settings.toJson()).spaceEncoding, 'raw');

    final bundle = SiteRuleBundle.fromSite(site);
    expect(bundle.toJson()['version'], 9);

    for (final input in [bundle.encodeJson(), bundle.encodeQr()]) {
      final restored = SiteRuleBundle.parse(input).site;
      expect(restored.searchSettings!.spaceEncoding, 'raw');
    }

    final downgraded = bundle.toJson();
    downgraded['version'] = 8;

    expect(
      () => SiteRuleBundle.parse(jsonEncode(downgraded)),
      throwsFormatException,
    );

    expect(
      makeSite(encoding: 'percent').searchSettings!.toJson()['version'],
      1,
    );
  });

  test('WebUri keeps Japanese raw string', () {
    const input = 'https://example.com/search/無限';
    final request = browseRequestWebUri(input);

    expect(request.rawValue, input);
    expect(request.toString(), input);
    expect(request.forceToStringRawValue, isTrue);
  });

  test('WebUri keeps normal encoded URLs encoded', () {
    const input = 'https://example.com/search/%E7%84%A1%E9%99%90';

    expect(browseRequestWebUri(input).toString(), input);
  });

  test('WebUri does not weaken HTTPS validation', () {
    for (final input in [
      'http://example.com/search/無限',
      'https://user:pass@example.com/search/無限',
      'https://example.com/search/無限#fragment',
    ]) {
      expect(() => browseRequestWebUri(input), throwsFormatException);
    }
  });

  test('authentication request keeps raw input', () {
    const input = 'https://example.com/search/無限';

    final request = BrowseAuthRecoveryRequest(
      input: input,
      allowedOrigin: 'https://example.com',
      groupSelector: 'article',
    );

    expect(request.input, input);
    expect(browseRequestWebUri(request.input).toString(), input);
  });

  test('browse fetcher receives raw Japanese on both pages', () async {
    final inputs = <String>[];
    final client = RuleBrowseClient();
    final plan = makeSiteSearchPlan(makeSite(), '無限');

    try {
      for (final number in [1, 2]) {
        final result = await client.load(
          site: plan,
          kind: 'works',
          pageNumber: number,
          cancelToken: CancelToken(),
          renderedFetcher:
              (
                input, {
                required cancelToken,
                required allowedOrigin,
                required groupSelector,
              }) async {
                inputs.add(input);

                const source =
                    '<article><a href="/work/1">Result</a></article>';

                return HtmlProbePage(
                  uri: Uri.parse(input),
                  source: source,
                  bytes: utf8.encode(source).length,
                );
              },
        );

        expect(result.items.single.title, 'Result');
      }

      expect(inputs, [
        'https://example.com/search/無限/page/1',
        'https://example.com/search/無限/page/2',
      ]);
    } finally {
      client.close();
    }
  });
}
