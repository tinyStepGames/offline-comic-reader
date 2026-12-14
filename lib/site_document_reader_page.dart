import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'local_pdf_reader_page.dart';
import 'saved_site_pdf_picker.dart';
import 'services/browse_web_session.dart';
import 'services/saved_site_pdf_store.dart';
import 'services/saved_site_pdf_volume_links.dart';
import 'services/site_document_diagnostics.dart';
import 'services/site_document_policy.dart';
import 'services/site_document_readiness.dart';
import 'services/site_document_windows.dart';
import 'services/site_pdf_entry_policy.dart';
import 'services/site_pdf_page_support.dart';
import 'services/site_pdf_web_download.dart';
import 'services/site_pdf_file_import.dart';
import 'services/site_pdf_ios_download_policy.dart';

// site-pdf-ios-wkdownload-v1

// site-pdf-mobile-entry-v1

// site-pdf-code-cleanup-v2
// site-document-diagnostics-v1
// site-document-volume-windows-v2
// site-document-readiness-v3
// site-pdf-webview-download-v1
// saved-site-pdf-reopen-v1
// saved-site-pdf-volume-direct-v1
// site-pdf-manual-stable-v1

class SiteDocumentReaderPage extends StatefulWidget {
  const SiteDocumentReaderPage({
    super.key,
    required this.workUrl,
    required this.title,
    this.selectedVolumeTitle,
  });

  final String workUrl;
  final String title;
  final String? selectedVolumeTitle;

  @override
  State<SiteDocumentReaderPage> createState() => _SiteDocumentReaderPageState();
}

class _SiteDocumentReaderPageState extends State<SiteDocumentReaderPage> {
  final _diagnostics = SiteDocumentDiagnostics();
  final _windows = SiteDocumentWindows();
  final Map<int, InAppWebViewController> _readerControllers = {};
  final Set<int> _manualReceiveAttempted = <int>{};
  final Map<int, String> _windowLabels = {};
  final Map<int?, int> _sampleVersions = {};

  WebViewEnvironment? _environment;
  InAppWebViewController? _workController;

  SitePdfWebDownloadSession? _nativeSession;
  Uri? _nativeTarget;
  File? _nativeFile;

  int _nextWindowLabel = 1;
  int _progress = 0;

  bool _prepared = false;
  bool _nativeImporting = false;
  bool _savedPickerBusy = false;
  bool _volumeSelectionAttempted = false;

  String? _preparationError;
  String? _loadMessage;
  String _volumeNotice = '';
  String _nativeStatus = '';

  bool _isActive(int? windowId) => _windows.activeId == windowId;

  String _screen(int? windowId) {
    if (windowId == null) return 'work';

    return _windowLabels.putIfAbsent(
      windowId,
      () => 'reader-${_nextWindowLabel++}',
    );
  }

  Future<SavedSitePdfStore> _savedStore() async {
    final support = await getApplicationSupportDirectory();

    return SavedSitePdfStore(
      Directory(p.join(support.path, 'native-webview-pdf-v1')),
    );
  }

  @override
  void initState() {
    super.initState();
    _diagnostics.add(
      'implementation volume-windows-v2 readiness-v3 cleanup-v2',
    );
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    try {
      if (!Platform.isWindows && !Platform.isIOS && !Platform.isAndroid) {
        throw UnsupportedError('このOSのサイトPDF閲覧には未対応です。');
      }

      if (!isSiteDocumentWorkUrl(widget.workUrl)) {
        throw const FormatException('対応する作品ページではありません。');
      }

      final savedStore = await _savedStore();
      final selectedVolume = widget.selectedVolumeTitle?.trim() ?? '';

      if (selectedVolume.isNotEmpty) {
        try {
          final linkedFile = await SavedSitePdfVolumeLinks(
            savedStore,
          ).find(workUrl: widget.workUrl, volumeTitle: selectedVolume);

          if (!mounted) return;

          if (linkedFile != null) {
            setState(() {
              _nativeFile = linkedFile;
              _prepared = true;
            });

            _diagnostics.add('saved-pdf volume-direct-opened');
            return;
          }
        } catch (_) {
          _diagnostics.add('saved-pdf volume-link-unavailable');
        }
      }

      List<SavedSitePdfEntry> savedEntries = [];

      try {
        savedEntries = await savedStore.listForWork(widget.workUrl);
      } catch (_) {
        _diagnostics.add('saved-pdf list-unavailable');
      }

      if (!mounted) return;

      // 巻指定時は、別巻かもしれない保存済みPDFを自動提案しない。
      // 作品全体から開いた場合の保存一覧は維持する。
      if (shouldShowSavedSitePdfPickerOnEntry(
        hasSavedPdfs: savedEntries.isNotEmpty,
        selectedVolumeTitle: widget.selectedVolumeTitle,
      )) {
        final choice = await showSavedSitePdfPicker(
          context: context,
          store: savedStore,
          workUrl: widget.workUrl,
          workTitle: widget.title,
          entries: savedEntries,
          selectedVolumeTitle: widget.selectedVolumeTitle,
        );

        if (!mounted) return;

        if (choice == null) {
          Navigator.of(context).pop();
          return;
        }

        final savedFile = choice.file;

        if (savedFile != null) {
          setState(() {
            _nativeFile = savedFile;
            _prepared = true;
          });

          _diagnostics.add('saved-pdf opened-without-webview');
          return;
        }
      }

      final environment = Platform.isWindows
          ? await BrowseWebSession.environmentFor(siteDocumentOrigin)
          : null;

      if (!mounted) return;

      setState(() {
        _environment = environment;
        _prepared = true;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _preparationError = Platform.isWindows
            ? '閲覧画面を準備できませんでした。'
                  'Microsoft Edge WebView2 Runtimeと作品URLを確認してください。'
            : '閲覧画面を準備できませんでした。'
                  '作品URLと端末の空き容量を確認してください。';
      });
    }
  }

  Future<void> _prefillSelectedVolume(InAppWebViewController controller) async {
    final title = widget.selectedVolumeTitle?.trim() ?? '';

    if (title.isEmpty || _volumeSelectionAttempted || !mounted) return;

    _volumeSelectionAttempted = true;

    try {
      final current = await controller.getUrl();
      final expected = Uri.parse(widget.workUrl);

      if (!mounted ||
          current == null ||
          current.origin != expected.origin ||
          current.path != expected.path) {
        return;
      }

      final result = await controller.evaluateJavascript(
        source: sitePdfVolumeSelectionScript(title),
      );

      if (!mounted) return;

      setState(() {
        _volumeNotice = result == 'selected'
            ? '「$title」を選択しました。'
                  'サイトの「Click here to read」を押してください。'
            : '選んだ巻は「$title」です。'
                  'サイト側で巻を確認し、「Click here to read」を押してください。';
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _volumeNotice =
            '選んだ巻は「$title」です。'
            'サイト側で巻を選び、読むボタンを押してください。';
      });
    }
  }

  Future<void> _openSavedPdfRegistration() async {
    if (!mounted || _savedPickerBusy || _nativeImporting) return;

    setState(() => _savedPickerBusy = true);

    try {
      final store = await _savedStore();
      final entries = await store.listForWork(widget.workUrl);

      if (!mounted) return;

      if (entries.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'この作品に登録済み、または未登録の保存済みPDFがありません。'
              '他の作品に登録済みのPDFは表示しません。',
            ),
          ),
        );
        return;
      }

      final choice = await showSavedSitePdfPicker(
        context: context,
        store: store,
        workUrl: widget.workUrl,
        workTitle: widget.title,
        entries: entries,
        selectedVolumeTitle: widget.selectedVolumeTitle,
      );

      if (!mounted || choice == null) return;

      final file = choice.file;

      if (file != null) {
        setState(() {
          _nativeFile = file;
          _prepared = true;
        });

        _diagnostics.add('saved-pdf registration-menu-opened');
      }
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '保存済みPDFの一覧を開けませんでした。'
            'PDF本体や登録情報は削除していません。',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _savedPickerBusy = false);
      }
    }
  }

  Future<void> _confirmDownloadedVolumeRegistration(File file) async {
    final volume = widget.selectedVolumeTitle?.trim() ?? '';

    if (!mounted || volume.isEmpty) return;

    try {
      final approved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('取得したPDFをこの巻として登録'),
          content: Text(
            '作品：${widget.title}\n'
            'アプリで選んだ巻：$volume\n\n'
            '取得したPDFは、この巻と一致していますか？\n\n'
            'サイト側で別の巻に変更した場合や、'
            '内容がまだ分からない場合は「今回だけ開く」を選んでください。'
            'あとから保存済みPDFの一覧で登録できます。',
          ),
          actions: [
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

      if (!mounted || approved != true) return;

      final store = await _savedStore();

      await SavedSitePdfVolumeLinks(
        store,
      ).save(workUrl: widget.workUrl, volumeTitle: volume, file: file);

      _diagnostics.add('saved-pdf downloaded-volume-confirmed');
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'PDFは保存済みですが、巻の対応を登録できませんでした。'
            'あとから保存済みPDFの一覧で登録できます。',
          ),
        ),
      );
    }
  }

  Future<void> _importNativePdf({bool automatic = false}) async {
    // WindowsとiOSは、それぞれのWebView受信実装を使う。
    if (!Platform.isWindows && !Platform.isIOS) return;

    if (!mounted ||
        _nativeImporting ||
        _savedPickerBusy ||
        _nativeFile != null) {
      return;
    }

    final windowId = _windows.activeId;
    final controller = windowId == null
        ? _workController
        : _readerControllers[windowId];

    if (controller == null) return;

    setState(() {
      _nativeImporting = true;
      _nativeStatus = '受け取りを準備中';
    });

    SitePdfWebDownloadSession? session;

    try {
      // automatic は受信待機の自動開始だけを意味する。
      // サイトの読む・Downloadボタンは操作しない。
      final approved = automatic
          ? true
          : await showDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('サイトのPDFダウンロードを受け取る'),
                content: const Text(
                  'このあとサイト側の「Download」を押し、'
                  'カウントダウンなどの案内に従ってください。\n\n'
                  'WebViewが通常どおりダウンロードしたPDFを'
                  'アプリ専用フォルダーへ保存し、'
                  '完了後に独自リーダーで開きます。\n\n'
                  '別通信での再取得・Cookieのコピー・'
                  'カウントダウンの省略は行いません。\n\n'
                  '256MiBを超えるファイルは受け取りを中止します。'
                  '取得・保存する権限のあるPDFで利用してください。',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('キャンセル'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('受け取りを開始'),
                  ),
                ],
              ),
            );

      if (!mounted || approved != true) return;

      if (_windows.activeId != windowId) {
        throw const SitePdfWebDownloadException(
          '閲覧画面が変わりました。読みたい巻で開始し直してください。',
        );
      }

      final viewId = controller.getViewId();

      if (viewId == null) {
        throw const SitePdfWebDownloadException(
          'WebViewを識別できませんでした。サイト表示はそのまま利用できます。',
        );
      }

      final support = await getApplicationSupportDirectory();

      if (!mounted) return;

      if (_windows.activeId != windowId) {
        throw const SitePdfWebDownloadException(
          '閲覧画面が変わりました。読みたい巻で開始し直してください。',
        );
      }

      final directory = Directory(
        p.join(support.path, 'native-webview-pdf-v1'),
      );

      final currentSession = Platform.isIOS
          ? SitePdfWebDownloadSession.ios(viewId: viewId.toString())
          : SitePdfWebDownloadSession(viewId: viewId.toString());
      session = currentSession;
      _nativeSession = currentSession;

      var lastState = '';

      final file = await currentSession.receive(
        directory: directory,
        onSnapshot: (snapshot) {
          if (!mounted) return;

          if (_windows.activeId != windowId) {
            unawaited(currentSession.cancel());
            return;
          }

          if (snapshot.state != lastState) {
            lastState = snapshot.state;
            _diagnostics.add('webview-download state=${snapshot.state}');
          }

          setState(() {
            if (snapshot.state == 'armed') {
              _nativeStatus =
                  '受け取り待機中です。サイトの「Download」を押し、'
                  'カウントダウンの案内に従ってください。';
            } else if (snapshot.state == 'downloading') {
              final received = (snapshot.received / (1024 * 1024))
                  .toStringAsFixed(1);

              final total = snapshot.total > 0
                  ? (snapshot.total / (1024 * 1024)).toStringAsFixed(1)
                  : null;

              _nativeStatus = total == null
                  ? 'PDFを保存中：$received MiB'
                  : 'PDFを保存中：$received / $total MiB';
            } else if (snapshot.state == 'completed') {
              _nativeStatus = '保存したPDFを確認中';
            }
          });
        },
      );

      if (!mounted) return;

      if (_windows.activeId != windowId) {
        throw const SitePdfWebDownloadException(
          '取得中に巻が変わりました。'
          'PDFは保存しましたが、自動表示は行っていません。',
        );
      }

      var registrationFailed = false;

      try {
        final store = await _savedStore();

        await store.record(
          workUrl: widget.workUrl,
          workTitle: widget.title,
          file: file,
        );
      } catch (_) {
        // PDF本体は保存済みなので、作品登録に失敗しても開けるようにする。
        registrationFailed = true;
        _diagnostics.add('saved-pdf registration-failed');
      }

      if (!mounted) return;

      if (!registrationFailed) {
        await _confirmDownloadedVolumeRegistration(file);
      }

      if (!mounted) return;

      setState(() {
        _nativeFile = file;
        _nativeStatus = '';
      });

      if (registrationFailed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'PDFは保存しましたが、作品への登録に失敗しました。'
              '次回は「未登録のPDF」から選べます。',
            ),
          ),
        );
      }

      _diagnostics.add('webview-download native-reader-opened');
    } on SitePdfWebDownloadException catch (error) {
      if (!mounted) return;

      setState(() => _nativeStatus = error.message);
      _diagnostics.add('webview-download not-opened');
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _nativeStatus =
            'ダウンロードを受け取れませんでした。'
            'サイト表示はそのまま利用できます。'
            '自動再試行は行っていません。';
      });

      _diagnostics.add('webview-download unavailable');
    } finally {
      try {
        await session?.cancel();
      } catch (_) {
        _diagnostics.add('webview-download cleanup-unavailable');
      }

      if (identical(_nativeSession, session)) {
        _nativeSession = null;
      }

      if (mounted) {
        setState(() {
          _nativeImporting = false;

          if (_nativeStatus == '受け取りを準備中') {
            _nativeStatus = '';
          }
        });
      }
    }
  }

  Future<void> _importDevicePdf() async {
    if (!mounted ||
        _nativeImporting ||
        _savedPickerBusy ||
        _nativeFile != null) {
      return;
    }

    setState(() {
      _nativeImporting = true;
      _nativeStatus = '端末のPDFを選択してください';
    });

    try {
      final selected = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'PDF',
            extensions: ['pdf'],
            mimeTypes: ['application/pdf'],
            uniformTypeIdentifiers: ['com.adobe.pdf'],
          ),
        ],
      );

      if (!mounted || selected == null) return;

      setState(() => _nativeStatus = 'PDFをアプリへコピー中');

      final store = await _savedStore();
      final length = await selected.length();

      if (!mounted) return;

      final file = await importSitePdfStream(
        store: store,
        source: selected.openRead(),
        expectedBytes: length,
      );

      if (!mounted) return;

      var registrationFailed = false;

      try {
        await store.record(
          workUrl: widget.workUrl,
          workTitle: widget.title,
          file: file,
        );
      } catch (_) {
        registrationFailed = true;
      }

      if (!mounted) return;

      if (!registrationFailed) {
        await _confirmDownloadedVolumeRegistration(file);
      }

      if (!mounted) return;

      setState(() {
        _nativeFile = file;
        _nativeStatus = '';
      });

      if (registrationFailed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'PDFは保存しましたが、作品への登録に失敗しました。'
              '次回は保存済みPDFの一覧から登録できます。',
            ),
          ),
        );
      }

      _diagnostics.add('device-pdf native-reader-opened');
    } on SavedSitePdfException catch (error) {
      if (!mounted) return;
      setState(() => _nativeStatus = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _nativeStatus =
            '端末のPDFを読み込めませんでした。'
            '元のファイルは変更・削除していません。';
      });
    } finally {
      if (mounted) {
        setState(() {
          _nativeImporting = false;
          if (_nativeStatus == '端末のPDFを選択してください' ||
              _nativeStatus == 'PDFをアプリへコピー中') {
            _nativeStatus = '';
          }
        });
      }
    }
  }

  Future<void> _copyDiagnostics() async {
    try {
      await Clipboard.setData(ClipboardData(text: _diagnostics.report));

      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('閲覧診断をコピーしました。')));
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('診断をコピーできませんでした。')));
    }
  }

  Future<void> _samplePageState(
    InAppWebViewController controller,
    int? windowId,
  ) async {
    final version = (_sampleVersions[windowId] ?? 0) + 1;
    _sampleVersions[windowId] = version;

    for (final delay in <Duration>[
      Duration.zero,
      const Duration(milliseconds: 1200),
      const Duration(milliseconds: 2800),
      const Duration(milliseconds: 6000),
    ]) {
      if (delay != Duration.zero) {
        await Future<void>.delayed(delay);
      }

      if (!mounted ||
          !_isActive(windowId) ||
          _sampleVersions[windowId] != version) {
        return;
      }

      try {
        final raw = await controller.evaluateJavascript(
          source: siteDocumentReadinessScript,
        );

        if (!mounted ||
            !_isActive(windowId) ||
            _sampleVersions[windowId] != version) {
          return;
        }

        _diagnostics.add(
          'pdf-state screen=${_screen(windowId)} '
          '${siteDocumentReadinessSummary(raw)}',
        );
      } catch (_) {
        if (!mounted || _sampleVersions[windowId] != version) {
          return;
        }

        _diagnostics.add('pdf-state screen=${_screen(windowId)} unavailable');
      }
    }
  }

  void _returnToWork() {
    if (!mounted || _nativeImporting || _windows.activeId == null) return;

    _sampleVersions.clear();
    _diagnostics.add('user return-to-work');

    setState(() {
      _windows.clear();
      _readerControllers.clear();
      _progress = 100;
      _loadMessage = null;
      _nativeTarget = null;
      _nativeStatus = '';
    });
  }

  void _scheduleCloseWindow(int windowId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_windows.contains(windowId)) return;

      setState(() {
        _windows.close(windowId);
        _readerControllers.removeWhere(
          (id, controller) => !_windows.contains(id),
        );
        _progress = 100;
        _loadMessage = null;
        _nativeTarget = null;
      });
    });

    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _reload() async {
    if (_nativeImporting || _savedPickerBusy) return;

    final activeId = _windows.activeId;
    final controller = activeId == null
        ? _workController
        : _readerControllers[activeId];

    if (controller == null) return;

    _diagnostics.add('user reload screen=${_screen(activeId)}');

    try {
      await controller.reload();
    } catch (_) {
      if (!mounted) return;

      setState(() => _loadMessage = '再読み込みできませんでした。');
    }
  }

  Widget _webView({int? windowId}) => InAppWebView(
    key: ValueKey<String>('site-document-${windowId ?? "work"}'),
    webViewEnvironment: _environment,
    windowId: windowId,
    initialUrlRequest: windowId == null
        ? URLRequest(url: WebUri(widget.workUrl))
        : null,
    initialSettings: InAppWebViewSettings(
      javaScriptEnabled: true,
      javaScriptCanOpenWindowsAutomatically: true,
      supportMultipleWindows: true,
      useShouldOverrideUrlLoading: true,
      incognito: false,
      sharedCookiesEnabled: Platform.isIOS,
    ),
    onWebViewCreated: (controller) {
      _diagnostics.add(
        'webview-created screen=${_screen(windowId)} '
        'depth=${_windows.ids.length}',
      );

      if (windowId == null) {
        _workController = controller;
      } else if (_windows.contains(windowId)) {
        _readerControllers[windowId] = controller;
      }
    },
    shouldOverrideUrlLoading: (controller, action) async {
      final allowed =
          allowsSiteDocumentNavigation(
            action.request.url?.toString(),
            mainFrame: action.isForMainFrame,
          ) ||
          (Platform.isIOS &&
              _isActive(windowId) &&
              _nativeImporting &&
              _nativeSession != null &&
              isSitePdfViewerBlobUrl(action.request.url?.toString()));

      _diagnostics.add(
        'navigation '
        'screen=${_screen(windowId)} '
        'main=${action.isForMainFrame} '
        'decision=${allowed ? "allow" : "deny"} '
        'target=${siteDocumentDiagnosticTarget(action.request.url?.toString())}',
      );

      if (!allowed && action.isForMainFrame && mounted && _isActive(windowId)) {
        setState(() {
          _loadMessage =
              '対応外のページへの移動を停止しました。'
              '必要なら巻選択に戻ってください。';
        });
      }

      return allowed
          ? NavigationActionPolicy.ALLOW
          : NavigationActionPolicy.CANCEL;
    },
    onCreateWindow: (controller, action) async {
      final supported = isSiteDocumentPopupUrl(action.request.url?.toString());

      final String reason;

      if (!mounted) {
        reason = 'disposed';
      } else if (!supported) {
        reason = 'unsupported-target';
      } else if (!_isActive(windowId)) {
        reason = 'inactive-opener';
      } else if (_windows.isFull) {
        reason = 'window-limit';
      } else if (_windows.contains(action.windowId)) {
        reason = 'duplicate-window';
      } else {
        reason = 'accepted';
      }

      _diagnostics.add(
        'popup '
        'screen=${_screen(windowId)} '
        'decision=$reason '
        'depth=${_windows.ids.length} '
        'target=${siteDocumentDiagnosticTarget(action.request.url?.toString())}',
      );

      if (reason != 'accepted') {
        if (mounted && reason == 'window-limit') {
          setState(() {
            _loadMessage =
                'この閲覧画面で保持できる巻数の上限に達しました。'
                '三点メニューの「巻選択に戻る」から開き直してください。';
          });
        }

        return false;
      }

      var opened = false;

      setState(() {
        opened = _windows.open(openerId: windowId, windowId: action.windowId);

        if (opened) {
          _progress = 0;
          _loadMessage = null;
          _nativeTarget = null;
        }
      });

      // 元のWebViewを保持し、サイトが作成した子ウィンドウを使う。
      // URLを加工して別通信で開き直すことはしない。
      return opened;
    },
    onCloseWindow: (controller) {
      _diagnostics.add('window-close screen=${_screen(windowId)}');

      if (windowId != null) {
        _scheduleCloseWindow(windowId);
      }
    },
    onLoadStart: (controller, url) {
      _sampleVersions[windowId] = (_sampleVersions[windowId] ?? 0) + 1;

      _diagnostics.add(
        'load-start '
        'screen=${_screen(windowId)} '
        'target=${siteDocumentDiagnosticTarget(url?.toString())}',
      );

      if (!mounted || !_isActive(windowId)) return;

      setState(() {
        _progress = 0;
        _loadMessage = null;
        _nativeTarget = null;
      });
    },
    onProgressChanged: (controller, progress) {
      if (!mounted || !_isActive(windowId)) return;

      setState(() => _progress = progress);
    },
    onLoadStop: (controller, url) {
      _diagnostics.add(
        'load-stop '
        'screen=${_screen(windowId)} '
        'target=${siteDocumentDiagnosticTarget(url?.toString())}',
      );

      if (!mounted || !_isActive(windowId)) return;

      setState(() {
        _progress = 100;
        _nativeTarget = sitePdfDownloadTarget(url?.toString());
      });

      // 正規の読書ページで受信待機だけを開始する。
      // 読む・Downloadの自動クリックは行わない。
      if ((Platform.isWindows || Platform.isIOS) &&
          windowId != null &&
          isSitePdfViewerPage(url?.toString()) &&
          !_nativeImporting &&
          !_savedPickerBusy &&
          _nativeFile == null &&
          _manualReceiveAttempted.add(windowId)) {
        _diagnostics.add('manual-pdf receive-start-requested');
        unawaited(_importNativePdf(automatic: true));
      }

      if (windowId == null) {
        unawaited(_prefillSelectedVolume(controller));
      }

      unawaited(_samplePageState(controller, windowId));
    },
    onReceivedError: (controller, request, error) {
      _diagnostics.add(
        'resource-error '
        'screen=${_screen(windowId)} '
        'main=${request.isForMainFrame == true} '
        'target=${siteDocumentDiagnosticTarget(request.url.toString())}',
      );

      if (!mounted || !_isActive(windowId) || request.isForMainFrame != true) {
        return;
      }

      setState(() {
        _progress = 100;
        _loadMessage =
            'ページを読み込めませんでした。'
            '巻選択に戻るか、必要に応じて再読み込みしてください。';
      });
    },
    onReceivedHttpError: (controller, request, response) {
      _diagnostics.add(
        'http-error '
        'screen=${_screen(windowId)} '
        'main=${request.isForMainFrame == true} '
        'status=${response.statusCode} '
        'target=${siteDocumentDiagnosticTarget(request.url.toString())}',
      );

      if (!mounted || !_isActive(windowId) || request.isForMainFrame != true) {
        return;
      }

      setState(() {
        _progress = 100;
        _loadMessage =
            'サイトからエラーが返されました。'
            '表示中の案内を確認してください。自動再試行はしません。';
      });
    },
  );

  @override
  void dispose() {
    final session = _nativeSession;

    if (session != null) {
      unawaited(session.cancel());
    }

    _sampleVersions.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nativeFile = _nativeFile;

    if (nativeFile != null) {
      return LocalPdfReaderPage(
        key: ValueKey<String>(nativeFile.path),
        filePath: nativeFile.path,
        title: widget.title,
      );
    }

    final readerIds = _windows.ids;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        leading: BackButton(onPressed: () => Navigator.of(context).pop()),
        title: Text(
          widget.title.isEmpty ? 'サイトで読む' : widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_prepared && !Platform.isWindows)
            IconButton(
              tooltip: '端末のPDFを選んで登録',
              onPressed: _nativeImporting || _savedPickerBusy
                  ? null
                  : () => unawaited(_importDevicePdf()),
              icon: const Icon(Icons.file_open_outlined),
            ),
          if ((Platform.isWindows || Platform.isIOS) &&
              _prepared &&
              readerIds.isNotEmpty)
            IconButton(
              tooltip: 'サイトのDownloadをアプリで受け取る',
              onPressed:
                  (_nativeTarget == null && !Platform.isIOS) ||
                      _nativeImporting ||
                      _savedPickerBusy
                  ? null
                  : () => unawaited(_importNativePdf()),
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
          if (_prepared)
            PopupMenuButton<String>(
              tooltip: '閲覧メニュー',
              enabled: !_nativeImporting && !_savedPickerBusy,
              onSelected: (value) {
                if (value == 'saved-pdf') {
                  unawaited(_openSavedPdfRegistration());
                } else if (value == 'work') {
                  _returnToWork();
                } else if (value == 'diagnostics') {
                  unawaited(_copyDiagnostics());
                } else if (value == 'reload') {
                  unawaited(_reload());
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'saved-pdf',
                  child: Text('保存済みPDFを選ぶ・登録'),
                ),
                if (readerIds.isNotEmpty)
                  const PopupMenuItem(value: 'work', child: Text('巻選択に戻る')),
                const PopupMenuItem(value: 'reload', child: Text('再読み込み')),
                const PopupMenuItem(
                  value: 'diagnostics',
                  child: Text('閲覧診断をコピー'),
                ),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: !_prepared
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: _preparationError == null
                      ? const CircularProgressIndicator()
                      : Text(_preparationError!, textAlign: TextAlign.center),
                ),
              )
            : Column(
                children: [
                  if (readerIds.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: Text(
                        _volumeNotice.isEmpty
                            ? '巻を選び、サイトの「Click here to read」を押してください。'
                            : _volumeNotice,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  if (_nativeStatus.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          if (_nativeImporting) ...[
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              _nativeStatus,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_nativeImporting && _nativeSession != null)
                    TextButton.icon(
                      onPressed: () {
                        final session = _nativeSession;

                        if (session != null) {
                          unawaited(session.cancel());
                        }
                      },
                      icon: const Icon(Icons.close),
                      label: const Text('受け取りを中止'),
                    ),
                  if (_loadMessage != null)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        _loadMessage!,
                        style: const TextStyle(
                          color: Colors.orangeAccent,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  SizedBox(
                    height: 2,
                    child: _progress < 100
                        ? LinearProgressIndicator(
                            value: _progress <= 0 ? null : _progress / 100,
                          )
                        : const SizedBox.expand(),
                  ),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fill(
                          key: const ValueKey('site-document-work-layer'),
                          child: _webView(),
                        ),
                        for (final windowId in readerIds)
                          Positioned.fill(
                            key: ValueKey<String>(
                              'site-document-layer-$windowId',
                            ),
                            child: ColoredBox(
                              color: Colors.black,
                              child: _webView(windowId: windowId),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
