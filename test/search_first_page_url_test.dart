import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/browse_auth_recovery.dart';
import 'package:offline_comic_reader/services/html_probe.dart';
import 'package:offline_comic_reader/services/page_url_template.dart';
import 'package:offline_comic_reader/services/search_first_page_url.dart';
import 'package:offline_comic_reader/services/site_search_settings.dart';

HtmlProbePage samplePage(String url) {
  const source = '<html><body><article>Result</article></body></html>';

  return HtmlProbePage(
    uri: Uri.parse(url),
    source: source,
    bytes: utf8.encode(source).length,
  );
}

BrowseAuthRecoveryRequest requestFor(String url) => BrowseAuthRecoveryRequest(
  input: url,
  allowedOrigin: 'https://pdftoshokan.com',
  groupSelector: 'article',
);

void main() {
  test('search first page omits page/1', () {
    final template = PageUrlTemplate(
      'https://pdftoshokan.com/search/後宮/page/{page;1}',
    );

    expect(template.start, 1);
    expect(template.url(1), 'https://pdftoshokan.com/search/後宮');
    expect(template.url(2), 'https://pdftoshokan.com/search/後宮/page/2');
    expect(template.url(3), 'https://pdftoshokan.com/search/後宮/page/3');
  });

  test('multiple words and pagination preserve Japanese and %20', () {
    final template = SiteSearchUrlTemplate(
      'https://pdftoshokan.com/search/{keyword}/page/{page;1}',
      spaceEncoding: 'raw',
    );

    expect(template.url('魔法 学園'), 'https://pdftoshokan.com/search/魔法%20学園');
    expect(
      template.url('魔法 学園', page: 2),
      'https://pdftoshokan.com/search/魔法%20学園/page/2',
    );
    expect(
      PageUrlTemplate(template.paginationUrl('魔法 学園')).url(3),
      'https://pdftoshokan.com/search/魔法%20学園/page/3',
    );
  });

  test('encoded keyword remains encoded without double encoding', () {
    const keyword = '%E7%84%A1%E9%99%90';

    expect(
      canonicalSearchFirstPageUrl(
        'https://pdftoshokan.com/search/$keyword/page/1',
      ),
      'https://pdftoshokan.com/search/$keyword',
    );
  });

  test('query contents are preserved', () {
    expect(
      canonicalSearchFirstPageUrl(
        'https://pdftoshokan.com/search/後宮/page/1?sort=new&x=1',
      ),
      'https://pdftoshokan.com/search/後宮?sort=new&x=1',
    );
  });

  test('other sites and non-search paths are unchanged', () {
    for (final input in [
      'https://example.com/search/後宮/page/1',
      'https://pdftoshokan.com/category/後宮/page/1',
      'https://pdftoshokan.com/page/1',
      'https://pdftoshokan.com/search/後宮/page/2',
      'https://pdftoshokan.com/search/後宮/page/10',
    ]) {
      expect(canonicalSearchFirstPageUrl(input), input);
    }

    final template = PageUrlTemplate(
      'https://example.com/search/後宮/page/{page;1}',
    );
    expect(template.url(1), 'https://example.com/search/後宮/page/1');
  });

  test('capture accepts first-page alias in either direction', () {
    final withPage = requestFor('https://pdftoshokan.com/search/後宮/page/1');
    final withoutPage = requestFor('https://pdftoshokan.com/search/後宮');

    expect(
      () => withPage.validatePage(
        samplePage('https://pdftoshokan.com/search/後宮'),
      ),
      returnsNormally,
    );

    expect(
      () => withoutPage.validatePage(
        samplePage('https://pdftoshokan.com/search/後宮/page/1'),
      ),
      returnsNormally,
    );
  });

  test('capture still rejects another keyword or another page', () {
    final request = requestFor('https://pdftoshokan.com/search/後宮/page/1');

    for (final url in [
      'https://pdftoshokan.com/search/無限',
      'https://pdftoshokan.com/search/後宮/page/2',
      'https://pdftoshokan.com/search/後宮/page/10',
      'https://other.example/search/後宮',
    ]) {
      expect(
        () => request.validatePage(samplePage(url)),
        throwsFormatException,
      );
    }

    final pageTwo = requestFor('https://pdftoshokan.com/search/後宮/page/2');

    expect(
      () =>
          pageTwo.validatePage(samplePage('https://pdftoshokan.com/search/後宮')),
      throwsFormatException,
    );
  });

  test('capture still rejects different query values', () {
    final request = requestFor(
      'https://pdftoshokan.com/search/後宮/page/1?sort=new',
    );

    expect(
      () => request.validatePage(
        samplePage('https://pdftoshokan.com/search/後宮?sort=old'),
      ),
      throwsFormatException,
    );

    expect(
      () => request.validatePage(
        samplePage('https://pdftoshokan.com/search/後宮?sort=new'),
      ),
      returnsNormally,
    );
  });

  test('recovery request matching accepts only the first-page alias', () {
    final request = requestFor('https://pdftoshokan.com/search/後宮/page/1');

    expect(
      () => request.validateRequest(
        input: 'https://pdftoshokan.com/search/後宮',
        allowedOrigin: 'https://pdftoshokan.com',
        groupSelector: 'article',
      ),
      returnsNormally,
    );

    expect(
      () => request.validateRequest(
        input: 'https://pdftoshokan.com/search/後宮/page/2',
        allowedOrigin: 'https://pdftoshokan.com',
        groupSelector: 'article',
      ),
      throwsFormatException,
    );
  });
}
