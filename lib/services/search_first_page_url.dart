// pdftoshokan-search-first-page-v1

/// 対象サイトの検索1ページ目だけ、明示的なページ部分を省略する。
/// 日本語・エンコード済み文字・クエリは変換しない。
String canonicalSearchFirstPageUrl(String input) {
  final match = RegExp(
    r'^(https://pdftoshokan[.]com/search/[^/?#]+)/page/1/?(\?[^#]*)?$',
  ).firstMatch(input);

  if (match == null) return input;

  return '${match.group(1)}${match.group(2) ?? ''}';
}
