import 'package:flutter/material.dart';

import 'services/site_player_focus.dart';

class SitePlayerFocusSelectorDialog extends StatefulWidget {
  const SitePlayerFocusSelectorDialog({
    super.key,
    required this.initialSelector,
  });

  final String initialSelector;

  @override
  State<SitePlayerFocusSelectorDialog> createState() =>
      _SitePlayerFocusSelectorDialogState();
}

class _SitePlayerFocusSelectorDialogState
    extends State<SitePlayerFocusSelectorDialog> {
  late final TextEditingController _selector;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selector = TextEditingController(text: widget.initialSelector);
  }

  @override
  void dispose() {
    _selector.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final selector = checkedSitePlayerFocusSelector(_selector.text);
      Navigator.pop(context, selector);
    } on FormatException catch (error) {
      setState(() => _error = error.message.toString());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('プレーヤー領域を指定'),
    content: SingleChildScrollView(
      child: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '元ページにある本編のiframeまたはvideo要素を指定します。\n'
              '対象が1件の場合だけ表示を切り替えます。',
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('site-player-focus-selector'),
              controller: _selector,
              maxLength: 512,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'CSSセレクター',
                hintText: 'iframe',
                helperText: '例：iframe[data-litespeed-src]',
                helperMaxLines: 2,
                errorText: _error,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'ページやiframeを開き直さず、表示だけ変更します。\n'
              '他の通信やJavaScriptを止める機能ではありません。\n'
              'この指定は今回は保存せず、この画面内だけで使用します。',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('キャンセル'),
      ),
      FilledButton(
        key: const ValueKey('site-player-focus-submit'),
        onPressed: _submit,
        child: const Text('この要素だけ表示'),
      ),
    ],
  );
}
