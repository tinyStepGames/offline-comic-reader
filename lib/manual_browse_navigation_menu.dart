import 'package:flutter/material.dart';

/// Windows・iOS・Androidで共通の手動操作メニュー。
class ManualBrowseNavigationMenu extends StatelessWidget {
  const ManualBrowseNavigationMenu({
    super.key,
    required this.enabled,
    required this.onSelected,
  });

  final bool enabled;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<bool>(
    tooltip: 'サイト内の移動',
    icon: const Icon(Icons.more_vert),
    enabled: enabled,
    onSelected: onSelected,
    itemBuilder: (_) => const [
      PopupMenuItem<bool>(value: true, child: Text('サイトトップから操作')),
      PopupMenuItem<bool>(value: false, child: Text('元の取得先URLを開く')),
    ],
  );
}
