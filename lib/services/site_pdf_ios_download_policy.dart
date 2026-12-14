/// PDF閲覧サイトが生成したUUID形式のBlobだけを受け付ける。
///
/// 受信待機中かどうかと、現在のWebViewの確認は呼び出し側で行う。
bool isSitePdfViewerBlobUrl(String? input) {
  if (input == null || input.length > 1024 || !input.startsWith('blob:')) {
    return false;
  }

  try {
    final uri = Uri.parse(input.substring(5));

    return uri.scheme == 'https' &&
        uri.host == 'pdftoshokan.com' &&
        uri.port == 443 &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        RegExp(
          r'^/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(uri.path);
  } on FormatException {
    return false;
  }
}
