import 'package:flutter/material.dart';

class BrowseAuthRecoveryButton extends StatelessWidget {
  const BrowseAuthRecoveryButton({
    super.key,
    required this.busy,
    required this.onPressed,
  });

  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'ページ上での確認・認証が必要な場合は、'
          'ページを開いて手動操作できます。'
          '認証の自動突破や無限再試行は行いません。',
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const ValueKey('browse-auth-recovery-open'),
            onPressed: busy ? null : onPressed,
            icon: const Icon(Icons.open_in_browser),
            label: Text(busy ? 'ページを確認中…' : 'ページを開いて確認・認証'),
          ),
        ),
      ],
    ),
  );
}
