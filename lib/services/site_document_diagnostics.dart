/// URL本体ではなく、固定の分類名だけを返す。
/// クエリ値・作品名・PDFパス・トークンは返さない。
String siteDocumentDiagnosticTarget(String? input) {
  if (input == null || input.isEmpty) return 'missing';

  try {
    final uri = Uri.parse(input);

    if (uri.scheme == 'about') return 'about';
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) return 'other';
    if (uri.host.isEmpty || uri.port != 443) return 'other';

    if (uri.host == 'challenges.cloudflare.com') return 'challenge';

    if (uri.host == 'n3.pdftoshokan.com') {
      return uri.path.toLowerCase().endsWith('.pdf')
          ? 'pdf-host/pdf'
          : 'pdf-host/other';
    }

    if (uri.host != 'pdftoshokan.com') return 'external';

    if (uri.path == '/decode.php') return 'site/decode';

    if (RegExp(r'^/manga/[0-9]+/?$').hasMatch(uri.path)) {
      return 'site/work';
    }

    if (RegExp(r'^/pdf/view[0-9]+/web/viewer[.]html$').hasMatch(uri.path)) {
      return 'site/viewer';
    }

    if (uri.path.isEmpty || uri.path == '/') return 'site/root';

    return 'site/other';
  } on FormatException {
    return 'invalid';
  }
}

/// 診断はメモリー内に直近80件だけ保持する。
/// addにはアプリ側で組み立てた固定項目のみを渡す。
/// URL原文やサイト側のエラー本文は渡さない。
class SiteDocumentDiagnostics {
  SiteDocumentDiagnostics() {
    _clock.start();
  }

  final Stopwatch _clock = Stopwatch();
  final List<String> _events = [];

  void add(String event) {
    _events.add('${_clock.elapsedMilliseconds}ms $event');

    if (_events.length > 80) {
      _events.removeAt(0);
    }
  }

  String get report => [
    'サイトPDF閲覧診断 v1',
    'Windows / 読み取り専用診断',
    'URL・クエリ値・Cookie・HTML本文・保存データの内容は含みません。',
    'focus等は読み込み完了時点と約1.2秒後の観測値です。',
    'focus=falseだけで不具合原因とは断定できません。',
    '---',
    ..._events,
  ].join('\n');
}
