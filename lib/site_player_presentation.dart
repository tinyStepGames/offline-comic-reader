import 'package:flutter/material.dart';

class SitePlayerPresentation extends StatelessWidget {
  const SitePlayerPresentation({
    super.key,
    required this.concealed,
    required this.waiting,
    required this.message,
    required this.onRetry,
    required this.onShowPage,
    required this.child,
    this.keepChildPainted = false,
  });

  final bool concealed;
  final bool waiting;
  final String? message;
  final VoidCallback onRetry;
  final VoidCallback onShowPage;
  final Widget child;

  // ios-player-keep-painted-v1
  // iOSの準備中もPlatformViewの描画を止めない。
  // 見た目は手前の黒いカバーで隠し、入力はIgnorePointerで止める。
  // デフォルトfalseにより他プラットフォームの従来動作を維持する。
  final bool keepChildPainted;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // WebViewの状態と寸法は維持する。
      IgnorePointer(
        ignoring: concealed,
        child: ExcludeSemantics(
          excluding: concealed,
          child: Opacity(
            opacity: concealed && !keepChildPainted ? 0 : 1,
            child: child,
          ),
        ),
      ),
      if (concealed)
        Positioned.fill(
          child: ColoredBox(
            key: const ValueKey('site-player-loading-cover'),
            color: Colors.black,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // loading-ui-minimal-v1
                      if (waiting) ...[
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'プレーヤーを準備しています…',
                          textAlign: TextAlign.center,
                        ),
                      ] else ...[
                        Text(
                          message ?? 'プレーヤーを表示できませんでした。',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'サーバー選択などの操作が必要な場合は、'
                          'ページ全体を表示してください。',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Colors.white60),
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            FilledButton.icon(
                              key: const ValueKey('site-player-reveal-retry'),
                              onPressed: onRetry,
                              icon: const Icon(Icons.refresh),
                              label: const Text('再試行'),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey(
                                'site-player-reveal-show-page',
                              ),
                              onPressed: onShowPage,
                              icon: const Icon(Icons.web),
                              label: const Text('ページ全体を表示'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
