import 'package:flutter/material.dart';

import 'editor_unsaved_changes.dart';
import 'services/site_rule_store.dart';

class SiteMainTabTitleEditorPage extends StatefulWidget {
  const SiteMainTabTitleEditorPage({
    super.key,
    required this.initialTitle,
    required this.onSave,
  });

  final String initialTitle;
  final Future<void> Function(String title) onSave;

  @override
  State<SiteMainTabTitleEditorPage> createState() =>
      _SiteMainTabTitleEditorPageState();
}

class _SiteMainTabTitleEditorPageState extends State<SiteMainTabTitleEditorPage>
    with EditorUnsavedChanges<SiteMainTabTitleEditorPage> {
  late final TextEditingController _title;
  bool _busy = false;
  String _status = '';

  @override
  bool get editorBusy => _busy;

  @override
  List<TextEditingController> get editorInputs => [_title];

  @override
  String get editorSnapshot =>
      encodeEditorSnapshot({'title': _title.text.trim()});

  @override
  void initState() {
    super.initState();

    _title = TextEditingController(
      text: widget.initialTitle == SavedSiteRule.defaultMainTabTitle
          ? ''
          : widget.initialTitle,
    );
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;

    FocusScope.of(context).unfocus();

    try {
      final title = checkedMainTabTitle(_title.text);

      setState(() => _busy = true);

      await widget.onSave(title);

      if (!mounted) return;

      setState(() {
        _title.text = title == SavedSiteRule.defaultMainTabTitle ? '' : title;
        markEditorSaved();
        _status = '先頭タブの名前を保存しました。追加の保存操作は不要です。';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _status = '保存できませんでした：$error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => guardEditor(
    Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(leading: editorBackButton, title: const Text('先頭タブの名前')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              '通常の作品一覧を表示する、いちばん左のタブの名前です。\n'
              '名前を変更しても、サイト名・URL・抽出ルール・タブの順番は変わりません。',
            ),
            const SizedBox(height: 20),
            TextField(
              key: const ValueKey('main-tab-title-input'),
              controller: _title,
              enabled: !_busy,
              maxLength: 40,
              textInputAction: TextInputAction.done,
              onSubmitted: _busy ? null : (_) => _save(),
              decoration: const InputDecoration(
                labelText: '先頭タブの名前',
                hintText: '作品一覧',
                helperText: '例：新着、ホーム、最新。空欄で保存すると「作品一覧」に戻ります。',
                helperMaxLines: 3,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('main-tab-title-save'),
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('名前を保存'),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 3,
              child: _busy ? const LinearProgressIndicator() : null,
            ),
            const SizedBox(height: 12),
            SelectableText(
              _status,
              key: const ValueKey('main-tab-title-status'),
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            const Text(
              'この名前はサイト一式のJSON・QRにも含まれます。',
              style: TextStyle(color: Colors.white60),
            ),
          ],
        ),
      ),
    ),
  );
}
