import 'dart:convert';

import 'site_document_policy.dart';

// site-pdf-code-cleanup-v2

/// サイトで開かれたPDF閲覧ページかを判定する。
///
/// ページの書き換え・通信・ボタン操作は行わない。
bool isSitePdfViewerPage(String? input) {
  if (input == null || input.isEmpty || input.length > 16384) {
    return false;
  }

  try {
    final uri = Uri.parse(input);

    return uri.scheme == 'https' &&
        uri.userInfo.isEmpty &&
        uri.port == 443 &&
        uri.origin == siteDocumentOrigin &&
        RegExp(r'^/pdf/view[0-9]+/web/viewer[.]html$').hasMatch(uri.path);
  } on FormatException {
    return false;
  }
}

/// 既存の受け取りボタンの有効判定に使う。
///
/// URLを解析するだけで、PDFへの直接通信は実行しない。
Uri? sitePdfDownloadTarget(String? input) {
  if (input == null || input.isEmpty || input.length > 16384) {
    return null;
  }

  try {
    final uri = Uri.parse(input).removeFragment();

    bool secure(Uri value) =>
        value.scheme == 'https' &&
        value.host.isNotEmpty &&
        value.port == 443 &&
        value.userInfo.isEmpty;

    bool pdf(Uri value) =>
        secure(value) &&
        value.host == 'n3.pdftoshokan.com' &&
        value.path.toLowerCase().endsWith('.pdf');

    if (!secure(uri)) return null;
    if (pdf(uri)) return uri;

    if (!isSitePdfViewerPage(uri.toString())) return null;

    final files = uri.queryParametersAll['file'];

    if (files == null || files.length != 1 || files.single.isEmpty) {
      return null;
    }

    final target = Uri.parse(files.single).removeFragment();

    return pdf(target) ? target : null;
  } on FormatException {
    return null;
  }
}

/// 表示名が一意に一致した場合、巻の選択状態だけを変更する。
///
/// クリック・changeイベント・通信は実行しない。
String sitePdfVolumeSelectionScript(String title) {
  const template = r'''
(() => {
  const wanted = __NATIVE_VOLUME_TITLE__;
  const normalize = value => String(value || '').replace(/\s+/g, ' ').trim();
  const selector = document.querySelector('select#selector');

  if (!selector) return 'missing';

  const matches = Array.from(selector.options)
    .filter(option => normalize(option.textContent) === normalize(wanted));

  if (matches.length !== 1) {
    return matches.length === 0 ? 'not-found' : 'ambiguous';
  }

  selector.selectedIndex = matches[0].index;
  return 'selected';
})()
''';

  return template.replaceFirst('__NATIVE_VOLUME_TITLE__', jsonEncode(title));
}
