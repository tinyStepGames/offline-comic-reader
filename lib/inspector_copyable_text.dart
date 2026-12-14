import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 頻繁に内容が変わる選択情報用。
/// 文字選択用の編集状態を持たず、全文はボタンでコピーする。
class InspectorCopyableText extends StatelessWidget {
  const InspectorCopyableText(this.data, {super.key, this.style});

  final String data;
  final TextStyle? style;

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(ClipboardData(text: data));

      if (!context.mounted) return;

      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('コピーしました'),
          duration: Duration(seconds: 1),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;

      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('コピーできませんでした')));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(data.isEmpty ? '（空）' : data, style: style),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: data.isEmpty ? null : () => _copy(context),
          icon: const Icon(Icons.copy_outlined, size: 16),
          label: const Text('コピー'),
        ),
      ),
    ],
  );
}
