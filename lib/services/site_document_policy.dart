/// 今回確認したサイト専用の閲覧判定。
/// WebView内部の全通信を制限するネットワーク境界ではない。
const siteDocumentOrigin = 'https://pdftoshokan.com';

Uri? _documentHttpsUri(String? input) {
  if (input == null || input.isEmpty || input.length > 16384) return null;

  try {
    final uri = Uri.parse(input);
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443) {
      return null;
    }
    return uri;
  } on FormatException {
    return null;
  }
}

bool isSiteDocumentWorkUrl(String? input) {
  final uri = _documentHttpsUri(input);
  return uri != null &&
      uri.origin == siteDocumentOrigin &&
      RegExp(r'^/manga/[0-9]+/?$').hasMatch(uri.path) &&
      !uri.hasQuery &&
      !uri.hasFragment;
}

bool _isDocumentPdf(Uri uri) =>
    uri.origin == 'https://n3.pdftoshokan.com' &&
    uri.path.toLowerCase().endsWith('.pdf');

/// 読書用ポップアップとして受け付けるURL。
/// トークン値は加工・復号・保存しない。
bool isSiteDocumentPopupUrl(String? input) {
  final uri = _documentHttpsUri(input);
  if (uri == null || uri.origin != siteDocumentOrigin || uri.hasFragment) {
    return false;
  }

  try {
    if (uri.path == '/decode.php') {
      final parameters = uri.queryParametersAll;
      final tokens = parameters['token'];
      return parameters.length == 1 &&
          tokens != null &&
          tokens.length == 1 &&
          RegExp(r'^[A-Za-z0-9_-]{1,4096}$').hasMatch(tokens.single);
    }

    if (RegExp(r'^/pdf/view[0-9]+/web/viewer[.]html$').hasMatch(uri.path)) {
      final files = uri.queryParametersAll['file'];
      if (files == null || files.length != 1) return false;
      final pdf = _documentHttpsUri(files.single);
      return pdf != null && _isDocumentPdf(pdf);
    }

    return false;
  } on FormatException {
    return false;
  }
}

bool allowsSiteDocumentNavigation(String? input, {required bool mainFrame}) {
  if (!mainFrame && (input == 'about:blank' || input == 'about:srcdoc')) {
    return true;
  }

  final uri = _documentHttpsUri(input);
  if (uri == null) return false;

  if (uri.origin == siteDocumentOrigin || _isDocumentPdf(uri)) {
    return true;
  }

  return !mainFrame && uri.origin == 'https://challenges.cloudflare.com';
}
