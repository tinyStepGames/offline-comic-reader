import 'package:flutter/material.dart';

/// 表示切り替えはツールバー直下ではなく、三点メニューにまとめる。
List<PopupMenuEntry<String>> sitePlayerViewMenuItems({
  required bool busy,
  required bool concealed,
}) => [
  PopupMenuItem<String>(
    key: const ValueKey('site-player-focus'),
    value: 'player-focus',
    enabled: !busy && !concealed,
    child: const Text('プレーヤーのみ表示'),
  ),
  PopupMenuItem<String>(
    key: const ValueKey('site-player-restore'),
    value: 'player-restore',
    enabled: !busy,
    child: const Text('ページ全体を表示'),
  ),
  const PopupMenuDivider(),
];
