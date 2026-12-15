import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'html_probe.dart';

// raw-site-search-web-request-v1

WebUri browseRequestWebUri(String input) {
  final checked = htmlProbeUri(input);
  final hasUnicode = input.runes.any((rune) => rune > 0x7f);

  if (!hasUnicode) {
    return WebUri(checked.toString());
  }

  if (input != input.trim() ||
      checked.hasFragment ||
      input.contains('#') ||
      input.contains('\\') ||
      RegExp(r'[\s\x00-\x1f\x7f-\x9f]').hasMatch(input)) {
    throw const FormatException('無加工URLに空白・制御文字・未対応の区切りがあります');
  }

  return WebUri(input, forceToStringRawValue: true);
}
