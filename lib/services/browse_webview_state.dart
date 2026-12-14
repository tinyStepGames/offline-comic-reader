import 'dart:async';

import 'package:dio/dio.dart';

import 'browse_auth_recovery.dart';

// ios-browse-session-v1
// mobile-browse-entry-v1

/// 要求されたWindows・iOS・Androidの通常閲覧に永続保存を使う。
/// ダウンロード専用など、要求されていない用途には適用しない。
bool usePersistentBrowseWebView({
  required bool requested,
  required bool isWindows,
  required bool isIOS,
  bool isAndroid = false,
}) => requested && (isWindows || isIOS || isAndroid);

/// 初期内部文書かを判定する。外部接続先の許可には使用しない。
bool isTransientBrowseDocument(String? input) {
  if (input == null || input.trim().isEmpty) return true;
  final uri = Uri.tryParse(input.trim());
  if (uri == null) return false;
  final value = uri.removeFragment().toString();
  return value == 'about:blank' || value == 'about:srcdoc';
}

/// モバイル通常閲覧に手動確認を案内する。
/// 関数名は既存のiOS呼び出しとの互換性のため維持する。
bool canOfferIosBrowseRecovery({
  required Object error,
  required String input,
  required String allowedOrigin,
  required String groupSelector,
  required bool isIOS,
  bool isAndroid = false,
  required bool requested,
  required bool cancelled,
}) {
  if ((!isIOS && !isAndroid) || !requested || cancelled) return false;
  if (error is DioException && error.type == DioExceptionType.cancel) {
    return false;
  }
  if (error is! FormatException &&
      error is! StateError &&
      error is! TimeoutException &&
      error is! DioException) {
    return false;
  }
  try {
    BrowseAuthRecoveryRequest(
      input: input,
      allowedOrigin: allowedOrigin,
      groupSelector: groupSelector,
    );
    return true;
  } on FormatException {
    return false;
  }
}
