import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import 'services/local_pdf_progress.dart';

class LocalPdfOpenButton extends StatefulWidget {
  const LocalPdfOpenButton({super.key});

  @override
  State<LocalPdfOpenButton> createState() => _LocalPdfOpenButtonState();
}

class _LocalPdfOpenButtonState extends State<LocalPdfOpenButton> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;

    setState(() => _busy = true);

    try {
      const type = XTypeGroup(
        label: 'PDF',
        extensions: ['pdf'],
        mimeTypes: ['application/pdf'],
        uniformTypeIdentifiers: ['com.adobe.pdf'],
      );

      final selected = await openFile(acceptedTypeGroups: [type]);

      if (!mounted || selected == null) return;

      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              LocalPdfReaderPage(filePath: selected.path, title: selected.name),
        ),
      );
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('PDFファイルを開けませんでした。')));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'PDFを開く（アプリ内）',
    onPressed: _busy ? null : _open,
    icon: const Icon(Icons.picture_as_pdf_outlined),
  );
}

class LocalPdfReaderPage extends StatefulWidget {
  const LocalPdfReaderPage({
    super.key,
    required this.filePath,
    required this.title,
  });

  final String filePath;
  final String title;

  @override
  State<LocalPdfReaderPage> createState() => _LocalPdfReaderPageState();
}

class _LocalPdfReaderPageState extends State<LocalPdfReaderPage> {
  final _controller = PdfViewerController();

  LocalPdfProgressStore? _store;
  String? _progressKey;
  Timer? _saveTimer;

  bool _prepared = false;
  bool _saveWarning = false;
  String? _error;

  int _page = 1;
  int _initialPage = 1;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    try {
      final file = File(widget.filePath);
      final stat = await file.stat();

      if (stat.type != FileSystemEntityType.file || stat.size == 0) {
        throw const FormatException('PDFファイルがありません。');
      }

      final handle = await file.open();

      try {
        final header = await handle.read(1024);

        if (!hasLocalPdfHeader(header)) {
          throw const FormatException('PDF形式のファイルではありません。');
        }
      } finally {
        await handle.close();
      }

      final key = localPdfProgressKey(
        path: p.normalize(file.absolute.path),
        size: stat.size,
        modifiedMicros: stat.modified.microsecondsSinceEpoch,
      );

      var restoredPage = 1;

      try {
        final support = await getApplicationSupportDirectory();

        final store = LocalPdfProgressStore(
          Directory(p.join(support.path, 'native-local-pdf-progress-v1')),
        );

        restoredPage = await store.read(key);

        _store = store;
        _progressKey = key;
      } catch (_) {
        _saveWarning = true;
      }

      if (!mounted) return;

      setState(() {
        _page = restoredPage;
        _initialPage = restoredPage;
        _prepared = true;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _error =
            'PDFを開けませんでした。\n'
            'ファイルが移動・削除されていないか、'
            'PDF形式であるか確認してください。';
      });
    }
  }

  void _pageChanged(int? page) {
    if (page == null || page < 1) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _total < 1 || page > _total) return;

      setState(() => _page = page);

      _saveTimer?.cancel();

      _saveTimer = Timer(
        const Duration(milliseconds: 400),
        () => unawaited(_saveProgress()),
      );
    });
  }

  Future<void> _saveProgress() async {
    final store = _store;
    final key = _progressKey;
    final page = _page;

    if (store == null || key == null || _total < 1) return;

    try {
      await store.write(key, page);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saveWarning = true);
    }
  }

  Future<void> _goTo(int page) async {
    if (_total < 1 || page < 1 || page > _total) return;

    try {
      await _controller.goToPage(pageNumber: page);
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('ページを移動できませんでした。')));
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_saveProgress());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    body: _error != null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
          )
        : !_prepared
        ? const Center(child: CircularProgressIndicator())
        : PdfViewer.file(
            widget.filePath,
            controller: _controller,
            initialPageNumber: _initialPage,
            params: PdfViewerParams(
              backgroundColor: Colors.black,
              onViewerReady: (document, controller) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;

                  final total = document.pages.length;

                  setState(() {
                    _total = total;
                    _page = total > 0
                        ? _initialPage.clamp(1, total).toInt()
                        : 1;
                  });
                });
              },
              onPageChanged: _pageChanged,
              linkHandlerParams: PdfLinkHandlerParams(
                enableAutoLinkDetection: false,
                onLinkTap: (link) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('この段階ではPDF内のリンクは開きません。')),
                  );
                },
              ),
              errorBannerBuilder: (context, error, stackTrace, documentRef) =>
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'PDFの読み込みに失敗しました。\n'
                        '破損していないPDFか確認してください。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
            ),
          ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_saveWarning)
              const Padding(
                padding: EdgeInsets.all(4),
                child: Text(
                  '読書位置を保存・復元できない場合があります。',
                  style: TextStyle(color: Colors.orangeAccent, fontSize: 12),
                ),
              ),
            Row(
              children: [
                IconButton(
                  tooltip: '前のページ',
                  onPressed: _total > 0 && _page > 1
                      ? () => unawaited(_goTo(_page - 1))
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    _total > 0 ? '$_page / $_total' : 'PDFを準備中',
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: '次のページ',
                  onPressed: _total > 0 && _page < _total
                      ? () => unawaited(_goTo(_page + 1))
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
