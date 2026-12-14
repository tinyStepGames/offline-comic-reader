import 'package:flutter/material.dart';

class InspectorOperationBar extends StatelessWidget {
  const InspectorOperationBar({
    super.key,
    required this.selecting,
    required this.busy,
    required this.onToggle,
  });

  final bool selecting;
  final bool busy;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            selecting
                ? '要素選択中\n認証やリンク操作をする場合は「通常操作」へ'
                : '通常操作・認証モード\n目的のページが表示されたら「選択開始」',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          key: const ValueKey('inspector-mode-toggle'),
          onPressed: busy ? null : onToggle,
          child: Text(
            busy
                ? '準備中…'
                : selecting
                ? '通常操作'
                : '選択開始',
          ),
        ),
      ],
    ),
  );
}
