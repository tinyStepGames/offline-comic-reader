import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 従来のサイトプレーヤー設定を維持する。
/// PC向け表示の比較設定はiOSの場合にだけ適用する。
InAppWebViewSettings buildSitePlayerWebViewSettings({
  required bool isIOS,
  bool desktopMode = false,
}) {
  final settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    useShouldOverrideUrlLoading: true,
    mediaPlaybackRequiresUserGesture: true,
    allowsInlineMediaPlayback: true,
    javaScriptCanOpenWindowsAutomatically: false,
    supportMultipleWindows: true,
    allowFileAccessFromFileURLs: false,
    allowUniversalAccessFromFileURLs: false,
    useOnDownloadStart: true,
    incognito: true,
  );

  if (isIOS && desktopMode) {
    settings.preferredContentMode = UserPreferredContentMode.DESKTOP;
  }

  return settings;
}
