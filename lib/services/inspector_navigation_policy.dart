import 'html_probe.dart';

/// 要素検査画面の遷移判定。
/// Webページ内部の全通信を遮断するネットワーク境界ではない。
class InspectorNavigationPolicy {
  InspectorNavigationPolicy(String input) : initial = htmlProbeUri(input);

  final Uri initial;

  bool allows(
    String? value, {
    required bool mainFrame,
    required bool selecting,
  }) {
    if (value == null || value.length > 16384) return false;

    if (!mainFrame && (value == 'about:blank' || value == 'about:srcdoc')) {
      return true;
    }

    try {
      final uri = htmlProbeUri(value);

      if (mainFrame) {
        return !selecting && uri.origin == initial.origin;
      }

      // 子フレームだけに適用する。
      // 画面全体をCloudflareや別サイトへ移動させる許可ではない。
      return uri.origin == initial.origin ||
          (uri.host.toLowerCase() == 'challenges.cloudflare.com' &&
              uri.port == 443);
    } catch (_) {
      return false;
    }
  }
}

/// URLのパス・クエリ・フラグメント・認証情報を保存しない診断。
class InspectorNavigationDiagnostics {
  int allowedMain = 0;
  int blockedMain = 0;
  int allowedFrame = 0;
  int blockedFrame = 0;

  final List<String> _recent = [];

  void record({
    required String? url,
    required bool mainFrame,
    required bool allowed,
  }) {
    if (mainFrame) {
      if (allowed) {
        allowedMain++;
      } else {
        blockedMain++;
      }
    } else if (allowed) {
      allowedFrame++;
    } else {
      blockedFrame++;
    }

    final kind = mainFrame ? 'main' : 'frame';
    final decision = allowed ? 'allow' : 'block';
    _recent.add('$kind $decision ${_safeLocation(url)}');

    if (_recent.length > 20) _recent.removeAt(0);
  }

  String _safeLocation(String? value) {
    if (value == null || value.length > 16384) return '(URLなし／長すぎるURL)';

    if (value == 'about:blank' || value == 'about:srcdoc') return value;

    try {
      final uri = Uri.parse(value);
      if (uri.scheme != 'https' || uri.host.isEmpty) return '(その他のURL)';

      // userInfo・path・query・fragmentは出力しない。
      return 'https://${uri.host}:${uri.port}';
    } catch (_) {
      return '(不正なURL)';
    }
  }

  String report({
    required bool selecting,
    required bool ready,
    required bool mainLoadError,
  }) => [
    '要素検査・認証診断 v1',
    'モード: ${selecting ? "要素選択" : "通常操作・認証"}',
    '要素選択の準備完了: $ready',
    'メインページ読み込みエラー記録: $mainLoadError',
    'メイン遷移 allow=$allowedMain block=$blockedMain',
    '子フレーム遷移 allow=$allowedFrame block=$blockedFrame',
    '',
    '直近の遷移判定（最大20件）:',
    ..._recent,
    '',
    'これは遷移イベントの記録です。全リソース通信の記録ではありません。',
    'Cookie・HTML本文・URLのパス／クエリは収集していません。',
    '認証成功やCloudflareによる許可を、この診断だけで判定しません。',
  ].join('\n');
}
