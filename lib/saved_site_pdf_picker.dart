import 'dart:io';

import 'package:flutter/material.dart';

import 'services/saved_site_pdf_store.dart';
import 'services/saved_site_pdf_volume_links.dart';
// saved-site-pdf-volume-direct-v1

// saved-site-pdf-reopen-v1

class SavedSitePdfChoice {
  const SavedSitePdfChoice.site() : file = null;

  const SavedSitePdfChoice.saved(this.file);

  final File? file;
}

Future<SavedSitePdfChoice?> showSavedSitePdfPicker({
  required BuildContext context,
  required SavedSitePdfStore store,
  required String workUrl,
  required String workTitle,
  required List<SavedSitePdfEntry> entries,
  String? selectedVolumeTitle,
}) => showDialog<SavedSitePdfChoice>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SavedSitePdfDialog(
    store: store,
    workUrl: workUrl,
    workTitle: workTitle,
    entries: entries,
    selectedVolumeTitle: selectedVolumeTitle,
  ),
);

class _SavedSitePdfDialog extends StatefulWidget {
  const _SavedSitePdfDialog({
    required this.store,
    required this.workUrl,
    required this.workTitle,
    required this.entries,
    this.selectedVolumeTitle,
  });

  final SavedSitePdfStore store;
  final String workUrl;
  final String workTitle;
  final List<SavedSitePdfEntry> entries;
  final String? selectedVolumeTitle;

  @override
  State<_SavedSitePdfDialog> createState() => _SavedSitePdfDialogState();
}

class _SavedSitePdfDialogState extends State<_SavedSitePdfDialog> {
  bool _opening = false;
  String _error = '';

  Future<String?> _confirmRegistration(SavedSitePdfEntry entry) async {
    final controller = TextEditingController();

    try {
      return await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('この作品のPDFとして登録'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '対象作品：${widget.workTitle}\n\n'
                  '未登録のPDFは、どの作品・巻かを'
                  'アプリ側で確定できません。'
                  'この作品のPDFであることを確認して選んでください。',
                ),
                const SizedBox(height: 12),
                Text(entry.details),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  maxLength: 120,
                  decoration: const InputDecoration(
                    labelText: '巻名・メモ（任意）',
                    hintText: '例：1巻',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('登録して開く'),
            ),
          ],
        ),
      );
    } finally {
      // ダイアログ終了アニメーション中の参照を避ける。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        controller.dispose();
      });
    }
  }

  Future<bool?> _confirmVolumeLink(SavedSitePdfEntry entry, String volume) =>
      showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('次回からこの巻を直接開く'),
          content: Text(
            '作品：${widget.workTitle}\n'
            '選んだ巻：$volume\n'
            'PDF：${entry.label}\n\n'
            'このPDFは、選んだ巻と一致していますか？\n\n'
            '対応付けると、次回からアプリの巻一覧で'
            '「$volume」を押すだけで、'
            'サイトに接続せずこのPDFを開きます。\n\n'
            '内容が不明な場合は「今回だけ開く」を選んでください。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('戻る'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('今回だけ開く'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('この巻として登録'),
            ),
          ],
        ),
      );

  Future<void> _open(SavedSitePdfEntry entry) async {
    if (_opening) return;

    setState(() {
      _opening = true;
      _error = '';
    });

    try {
      final file = await widget.store.validateFile(entry.file);

      if (!mounted) return;

      if (!entry.registered) {
        final label = await _confirmRegistration(entry);

        if (!mounted || label == null) return;

        await widget.store.record(
          workUrl: widget.workUrl,
          workTitle: widget.workTitle,
          file: file,
          label: label,
        );
      }

      if (!mounted) return;

      final volume = widget.selectedVolumeTitle?.trim() ?? '';

      if (volume.isNotEmpty) {
        final link = await _confirmVolumeLink(entry, volume);

        if (!mounted || link == null) return;

        if (link) {
          await SavedSitePdfVolumeLinks(
            widget.store,
          ).save(workUrl: widget.workUrl, volumeTitle: volume, file: file);
        }
      }

      if (!mounted) return;

      Navigator.of(context).pop(SavedSitePdfChoice.saved(file));
    } on SavedSitePdfException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _error =
            '保存済みPDFを開くか、登録する処理に失敗しました。'
            'PDF本体は削除していません。';
      });
    } finally {
      if (mounted) {
        setState(() => _opening = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasUnregistered = widget.entries.any((entry) => !entry.registered);

    return PopScope(
      canPop: !_opening,
      child: AlertDialog(
        title: const Text('保存済みPDF'),
        content: SizedBox(
          width: 560,
          height: MediaQuery.sizeOf(context).height * 0.55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.workTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              const Text('保存済みのPDFは再ダウンロードせずに読めます。'),
              if (hasUnregistered) ...[
                const SizedBox(height: 8),
                const Text(
                  '未登録のPDFには別作品が含まれる可能性があります。'
                  '作品を確認して登録してください。',
                  style: TextStyle(color: Colors.orangeAccent, fontSize: 12),
                ),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _error,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ],
              const SizedBox(height: 8),
              Expanded(
                child: ListView.separated(
                  itemCount: widget.entries.length,
                  separatorBuilder: (_, index) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final entry = widget.entries[index];

                    return ListTile(
                      enabled: !_opening,
                      leading: Icon(
                        entry.registered
                            ? Icons.picture_as_pdf_outlined
                            : Icons.help_outline,
                      ),
                      title: Text(entry.label),
                      subtitle: Text(
                        '${entry.registered ? "この作品に登録済み" : "未登録"}'
                        '\n${entry.details}',
                      ),
                      isThreeLine: true,
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(entry),
                    );
                  },
                ),
              ),
              if (_opening) const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _opening ? null : () => Navigator.of(context).pop(),
            child: const Text('戻る'),
          ),
          TextButton(
            onPressed: _opening
                ? null
                : () => Navigator.of(
                    context,
                  ).pop(const SavedSitePdfChoice.site()),
            child: const Text('サイトから別のPDFを取得'),
          ),
        ],
      ),
    );
  }
}
