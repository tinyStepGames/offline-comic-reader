import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import 'services/local_pdf_progress.dart';

// pdf-reader-immersive-performance-v1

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

class _LocalPdfReaderPageState extends State<LocalPdfReaderPage>
    with WidgetsBindingObserver {
  final _controller = PdfViewerController();
  final _controlsVisible = ValueNotifier<bool>(false);
  final _statusRevision = ValueNotifier<int>(0);

  LocalPdfProgressStore? _store;
  String? _progressKey;

  Timer? _saveTimer;
  Timer? _controlsTimer;
  Timer? _measurementDelay;
  Timer? _measurementTimer;

  Widget? _viewer;
  String? _error;

  bool _prepared = false;
  bool _saveWarning = false;
  bool _measuring = false;

  int _page = 1;
  int _initialPage = 1;
  int _total = 0;

  int _frames = 0;
  int _buildMicros = 0;
  int _rasterMicros = 0;
  int _maxBuildMicros = 0;
  int _maxRasterMicros = 0;
  int _over60 = 0;
  int _over120 = 0;

  String? _lastMeasurement;
  final _measurementWatch = Stopwatch();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_prepare());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _saveTimer?.cancel();
      unawaited(_saveProgress());

      if (_measuring) {
        _finishMeasurement();
      }

      _measurementDelay?.cancel();
    }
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

      _page = restoredPage;
      _initialPage = restoredPage;

      // 同じWidgetを保持し、操作UIやページ番号の更新で
      // PdfViewer.file / PdfViewerParamsを作り直さない。
      _viewer = _createViewer();

      setState(() => _prepared = true);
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

  Widget _createViewer() => PdfViewer.file(
    widget.filePath,
    controller: _controller,
    initialPageNumber: _initialPage,
    params: PdfViewerParams(
      backgroundColor: Colors.black,
      pageDropShadow: null,
      // pdf-reader-scroll-feel-v1
      // Windowsのホイール移動量のみ調整する。
      scrollByMouseWheel: Platform.isWindows ? 0.6 : 0.2,
      // モバイルでは通常のスクロールに近い慣性を使用する。
      scrollPhysics: (Platform.isIOS || Platform.isAndroid)
          ? const ClampingScrollPhysics()
          : null,
      onViewerReady: (document, controller) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;

          _total = document.pages.length;
          _page = _total > 0 ? _initialPage.clamp(1, _total).toInt() : 1;
          _notifyStatus();
        });
      },
      onPageChanged: _pageChanged,
      onGeneralTap: (context, controller, details) {
        if (details.type != PdfViewerGeneralTapType.tap) return false;

        _toggleControls();
        return true;
      },
      linkHandlerParams: PdfLinkHandlerParams(
        enableAutoLinkDetection: false,
        onLinkTap: (link) {
          if (!mounted) return;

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
  );

  void _notifyStatus() {
    if (mounted) {
      _statusRevision.value++;
    }
  }

  void _pageChanged(int? page) {
    if (page == null || page < 1) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _total < 1 || page > _total || page == _page) {
        return;
      }

      _page = page;

      // ページ番号の部分だけ更新する。
      _notifyStatus();

      _saveTimer?.cancel();
      _saveTimer = Timer(
        const Duration(milliseconds: 600),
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
      if (!mounted || _saveWarning) return;

      _saveWarning = true;
      _notifyStatus();
    }
  }

  void _toggleControls() {
    _controlsTimer?.cancel();
    _controlsVisible.value = !_controlsVisible.value;

    if (_controlsVisible.value) {
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        _controlsVisible.value = false;
      }
    });
  }

  Future<void> _goTo(int page) async {
    if (_total < 1 || page < 1 || page > _total) return;

    _scheduleHide();

    try {
      await _controller.goToPage(pageNumber: page);
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('ページを移動できませんでした。')));
    }
  }

  void _startMeasurement() {
    _measurementDelay?.cancel();
    _measurementTimer?.cancel();

    if (_measuring) {
      _finishMeasurement();
    }

    _controlsTimer?.cancel();
    _controlsVisible.value = false;

    // メニューを閉じるアニメーションをなるべく計測対象から外す。
    _measurementDelay = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;

      _frames = 0;
      _buildMicros = 0;
      _rasterMicros = 0;
      _maxBuildMicros = 0;
      _maxRasterMicros = 0;
      _over60 = 0;
      _over120 = 0;
      _lastMeasurement = null;

      _measurementWatch
        ..reset()
        ..start();

      _measuring = true;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);

      _measurementTimer = Timer(const Duration(seconds: 15), () {
        if (!mounted) return;

        _finishMeasurement();

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('計測完了。三点メニューから「計測結果をコピー」を選べます。')),
        );
      });
    });
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_measuring) return;

    for (final timing in timings) {
      final build = timing.buildDuration.inMicroseconds;
      final raster = timing.rasterDuration.inMicroseconds;

      _frames++;
      _buildMicros += build;
      _rasterMicros += raster;

      if (build > _maxBuildMicros) _maxBuildMicros = build;
      if (raster > _maxRasterMicros) _maxRasterMicros = raster;

      if (build > 16667 || raster > 16667) _over60++;
      if (build > 8333 || raster > 8333) _over120++;
    }
  }

  void _finishMeasurement() {
    _measurementTimer?.cancel();

    if (!_measuring) return;

    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _measuring = false;
    _measurementWatch.stop();

    final mode = kReleaseMode
        ? 'release'
        : kProfileMode
        ? 'profile'
        : 'debug';

    String average(int micros) =>
        _frames == 0 ? '-' : (micros / _frames / 1000).toStringAsFixed(2);

    _lastMeasurement = [
      'PDFスクロール診断 v1',
      'OS: ${Platform.operatingSystem}',
      'ビルドモード: $mode',
      '観測時間: ${_measurementWatch.elapsedMilliseconds} ms',
      '観測フレーム数: $_frames',
      'UI平均: ${average(_buildMicros)} ms',
      'Raster平均: ${average(_rasterMicros)} ms',
      'UI最大: ${(_maxBuildMicros / 1000).toStringAsFixed(2)} ms',
      'Raster最大: ${(_maxRasterMicros / 1000).toStringAsFixed(2)} ms',
      'UIまたはRasterが16.67msを超えたフレーム: $_over60',
      'UIまたはRasterが8.33msを超えたフレーム: $_over120',
      '',
      '16.67msは60Hz、8.33msは120Hzの参考値です。',
      '実際の画面リフレッシュレートは取得していません。',
      '描画されたフレームの集計であり、FPSや欠落フレーム数ではありません。',
      'PDFデコード時間・メモリ使用量・入力遅延の直接計測ではありません。',
      '端末全体の描画負荷や、メニュー操作なども含まれる場合があります。',
      'debugの結果だけで本番性能を判断しないでください。',
      'ファイル名・パス・URL・Cookie・PDF本文は含みません。',
    ].join('\n');
  }

  Future<void> _copyMeasurement() async {
    _measurementDelay?.cancel();

    if (_measuring) {
      _finishMeasurement();
    }

    final report = _lastMeasurement;

    if (report == null) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('先に「スクロールを15秒計測」を実行してください。')),
      );
      return;
    }

    try {
      await Clipboard.setData(ClipboardData(text: report));

      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('PDFスクロール診断をコピーしました。')));
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('診断をコピーできませんでした。')));
    }
  }

  Widget _topBar(BuildContext context) => Material(
    color: Colors.black87,
    child: SafeArea(
      bottom: false,
      child: SizedBox(
        height: kToolbarHeight,
        child: Row(
          children: [
            BackButton(
              color: Colors.white,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'PDF閲覧メニュー',
              icon: const Icon(Icons.more_vert, color: Colors.white),
              onOpened: () => _controlsTimer?.cancel(),
              onCanceled: _scheduleHide,
              onSelected: (value) {
                if (value == 'measure') {
                  _startMeasurement();
                } else if (value == 'copy') {
                  unawaited(_copyMeasurement());
                  _scheduleHide();
                } else {
                  _controlsTimer?.cancel();
                  _controlsVisible.value = false;
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'hide', child: Text('上下のUIを隠す')),
                const PopupMenuItem(
                  value: 'measure',
                  child: Text('スクロールを15秒計測'),
                ),
                PopupMenuItem(
                  value: 'copy',
                  child: Text(_measuring ? '計測を終了して結果をコピー' : '計測結果をコピー'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _bottomBar() => Material(
    color: Colors.black87,
    child: SafeArea(
      top: false,
      child: ValueListenableBuilder<int>(
        valueListenable: _statusRevision,
        builder: (context, revision, child) => Padding(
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
                    color: Colors.white,
                    onPressed: _total > 0 && _page > 1
                        ? () => unawaited(_goTo(_page - 1))
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(
                      _total > 0 ? '$_page / $_total' : 'PDFを準備中',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                  IconButton(
                    tooltip: '次のページ',
                    color: Colors.white,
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
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _saveTimer?.cancel();
    _controlsTimer?.cancel();
    _measurementDelay?.cancel();
    _measurementTimer?.cancel();

    if (_measuring) {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
      _measuring = false;
    }

    _measurementWatch.stop();
    unawaited(_saveProgress());

    _controlsVisible.dispose();
    _statusRevision.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null || !_prepared) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(child: _viewer!),
          ValueListenableBuilder<bool>(
            valueListenable: _controlsVisible,
            builder: (context, visible, child) {
              if (!visible) return const SizedBox.shrink();

              return Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _topBar(context),
                  ),
                  Positioned(bottom: 0, left: 0, right: 0, child: _bottomBar()),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
