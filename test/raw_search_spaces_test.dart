import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/page_url_template.dart';
import 'package:offline_comic_reader/services/raw_search_request.dart';
import 'package:offline_comic_reader/services/site_search_settings.dart';

void main() {
  test('raw mode keeps Japanese and encodes only the word separator', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
    );

    expect(template.url('魔法 学園'), 'https://example.com/search/魔法%20学園');
    expect(validateRawSiteSearchKeyword('魔法 学園'), '魔法 学園');
  });

  test('raw mode supports three or more words', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
    );

    expect(template.url('魔法 学園 恋愛'), 'https://example.com/search/魔法%20学園%20恋愛');
  });

  test('raw mode preserves each internal ASCII space', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
      normalizeSpaces: true,
    );

    expect(template.url('魔法  学園'), 'https://example.com/search/魔法%20%20学園');
  });

  test('raw query also encodes spaces without encoding Japanese', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/?q={keyword}&sort=new',
      spaceEncoding: 'raw',
    );

    final url = template.url('魔法 学園');

    expect(url, 'https://example.com/?q=魔法%20学園&sort=new');
    expect(Uri.parse(url).queryParameters['q'], '魔法 学園');
  });

  test('raw pagination preserves Japanese and encoded separator', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}/page/{page;1}',
      spaceEncoding: 'raw',
    );

    expect(
      template.url('魔法 学園', page: 2),
      'https://example.com/search/魔法%20学園/page/2',
    );

    expect(
      PageUrlTemplate(template.paginationUrl('魔法 学園')).url(3),
      'https://example.com/search/魔法%20学園/page/3',
    );
  });

  test('WebView request keeps Japanese and does not double encode %20', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
    );

    final url = template.url('魔法 学園');
    final request = browseRequestWebUri(url);

    expect(request.toString(), 'https://example.com/search/魔法%20学園');
    expect(request.toString(), isNot(contains('%2520')));
    expect(request.forceToStringRawValue, isTrue);
  });

  test('raw mode still rejects delimiters and pre-encoded input', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
    );

    for (final keyword in [
      '魔法%20学園',
      '魔法/学園',
      '魔法?学園',
      '魔法#学園',
      '魔法&学園',
      '魔法 学園/',
    ]) {
      expect(() => template.url(keyword), throwsFormatException);
    }
  });

  test('raw mode does not silently trim or convert full-width spaces', () {
    for (final keyword in [' 魔法', '魔法 ', '魔法　学園', '   ']) {
      expect(
        () => validateRawSiteSearchKeyword(keyword),
        throwsFormatException,
      );
    }
  });

  test('ordinary form encoding remains unchanged', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/?q={keyword}',
      spaceEncoding: 'plus',
    );

    final url = template.url('魔法 学園');

    expect(url, contains('+'));
    expect(Uri.parse(url).queryParameters['q'], '魔法 学園');
  });

  test('single word raw search remains unchanged', () {
    final template = SiteSearchUrlTemplate(
      'https://example.com/search/{keyword}',
      spaceEncoding: 'raw',
    );

    expect(template.url('無限'), 'https://example.com/search/無限');
  });
}
