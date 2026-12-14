import 'package:flutter/material.dart';

String checkedInspectorSelector(String input) {
  final value = input.trim();

  if (value.isEmpty ||
      value.length > 2048 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw const FormatException('セレクターを1～2048文字で入力してください。制御文字は使えません。');
  }

  return value;
}

class InspectorSelectorEditor extends StatefulWidget {
  const InspectorSelectorEditor({
    super.key,
    required this.initialSelector,
    required this.onCheck,
  });

  final String initialSelector;
  final Future<int> Function(String selector) onCheck;

  @override
  State<InspectorSelectorEditor> createState() =>
      _InspectorSelectorEditorState();
}

class _InspectorSelectorEditorState extends State<InspectorSelectorEditor> {
  late final TextEditingController _input;
  bool _busy = false;
  int? _count;
  String? _checked;
  String? _error;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.initialSelector);
  }

  Future<void> _check() async {
    if (_busy) return;

    setState(() {
      _busy = true;
      _count = null;
      _checked = null;
      _error = null;
    });

    try {
      final selector = checkedInspectorSelector(_input.text);
      final count = await widget.onCheck(selector);

      if (!mounted) return;

      setState(() {
        _count = count;
        _checked = selector;
        if (count == 0) _error = '一致する要素がありません';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error =
              '入力またはページの状態を確認してください。'
              '使用できないCSSや、ページ遷移中の可能性があります。';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('セレクターを入力'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '例：article ／ #main article\n'
              '一覧のまとまりでは、複数件への一致が正しい場合があります。',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('inspector-custom-selector-input'),
              controller: _input,
              enabled: !_busy,
              autocorrect: false,
              maxLength: 2048,
              decoration: const InputDecoration(
                labelText: 'CSSセレクター',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {
                _count = null;
                _checked = null;
                _error = null;
              }),
            ),
            if (_count != null) Text('現在の表示DOMで$_count件一致'),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 8),
            const Text(
              '最終反映前に、HTML抽出用パーサーでも確認します。',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('キャンセル'),
      ),
      TextButton(
        key: const ValueKey('inspector-custom-selector-check'),
        onPressed: _busy ? null : _check,
        child: Text(_busy ? '確認中…' : '件数を確認'),
      ),
      FilledButton(
        key: const ValueKey('inspector-custom-selector-apply'),
        onPressed: !_busy && (_count ?? 0) > 0 && _checked != null
            ? () => Navigator.pop(context, _checked)
            : null,
        child: const Text('この候補を使う'),
      ),
    ],
  );
}
