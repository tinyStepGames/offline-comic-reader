import 'dart:convert';

/// 読み取り専用の観測。
/// URL・PDF本文・Cookie・localStorageの値は取得しない。
/// ページ内テキストは固定エラー文言の有無だけに変換して返す。
const siteDocumentReadinessScript = r'''
(() => {
  const result = {
    focus: document.hasFocus(),
    visibility: document.visibilityState,
    ready: document.readyState,
    pdfApp: false,
    pdfDocument: false,
    pages: 0,
    canvases: 0,
    loadError: false
  };

  try {
    const app = globalThis.PDFViewerApplication;
    result.pdfApp = !!app;
    result.pdfDocument = !!(app && app.pdfDocument);

    const pages = app && app.pdfDocument
      ? app.pdfDocument.numPages
      : 0;

    if (Number.isInteger(pages) && pages >= 0 && pages <= 100000) {
      result.pages = pages;
    }
  } catch (_) {}

  try {
    result.canvases = Math.min(
      document.querySelectorAll('#viewer canvas').length,
      100000
    );
  } catch (_) {}

  try {
    const text = document.body
      ? document.body.innerText.slice(0, 20000)
      : '';

    result.loadError = /\bLoad error\b/i.test(text);
  } catch (_) {}

  return JSON.stringify(result);
})()
''';

/// ページからの応答を固定項目だけに整形する。
/// 未知のキー・文字列値は診断へ転記しない。
String siteDocumentReadinessSummary(Object? raw) {
  if (raw is! String || raw.length > 2048) return 'unavailable';

  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return 'unavailable';

    final focus = decoded['focus'] == true;
    final visibility = decoded['visibility'] == 'visible'
        ? 'visible'
        : 'not-visible';

    final rawReady = decoded['ready'];
    final ready =
        <String>{'loading', 'interactive', 'complete'}.contains(rawReady)
        ? rawReady
        : 'unknown';

    int count(String key) {
      final value = decoded[key];
      return value is int && value >= 0 && value <= 100000 ? value : 0;
    }

    final pdfApp = decoded['pdfApp'] == true;
    final pdfDocument = decoded['pdfDocument'] == true;
    final loadError = decoded['loadError'] == true;
    final pages = count('pages');
    final canvases = count('canvases');

    return 'focus=$focus visibility=$visibility ready=$ready '
        'pdfApp=$pdfApp pdfDocument=$pdfDocument '
        'pages=$pages canvases=$canvases loadError=$loadError';
  } on FormatException {
    return 'unavailable';
  }
}
