import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'services/html_probe.dart';
import 'services/raw_search_request.dart';
import 'manual_browse_navigation_menu.dart';
import 'services/browse_webview_state.dart';
// ios-browse-session-v1
import 'services/browse_web_session.dart';
// browse-session-persistence-v1
import 'services/inspector_navigation_policy.dart';
import 'services/rendered_rule_capture.dart';
import 'services/computed_background_capture.dart';
import 'services/rendered_image_readiness.dart';

class RenderedRulePage extends StatefulWidget {
  const RenderedRulePage({
    super.key,
    required this.url,
    required this.allowedOrigin,
    required this.groupSelector,
    required this.cancelToken,
    this.backgroundMode = false,
    this.manualCapture = false,
    this.silentMode = false,
    this.imageAttribute,
    this.previewTitle = '',
    this.previewThumbnail,
  });

  final String url;
  final String allowedOrigin;
  final String groupSelector;
  final CancelToken cancelToken;
  final bool backgroundMode;

  // browse-auth-recovery-v1
  /// 認証用に利用者が開くモード。自動取得はしない。
  final bool manualCapture;
  final bool silentMode;

  /// 本文画像の取得時だけ指定。一覧取得の判定とは分離する。
  final String? imageAttribute;
  final String previewTitle;
  final Uri? previewThumbnail;

  @override
  State<RenderedRulePage> createState() => _RenderedRulePageState();
}

class _RenderedRulePageState extends State<RenderedRulePage> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _environment;
  Timer? _timer;
  Uri? _initial;
  bool _prepared = false;
  bool _showBrowser = false;
  bool _silentControls = false;
  bool _polling = false;
  bool _capturing = false;
  bool _manualNavigationBusy = false;
  bool _finished = false;
  bool _auto = true;
  int _generation = 0;
  int _count = 0;
  final _imageStability = RenderedImageStability();
  String? _signature;
  DateTime? _stableSince;
  DateTime _started = DateTime.now();
  String _status = 'ページ表示を準備中';

  @override
  void initState() {
    super.initState();
    _auto = !widget.manualCapture;
    _showBrowser = widget.manualCapture;
    _prepare();

    widget.cancelToken.whenCancel.then((_) {
      if (!mounted || _finished) return;

      // 先に終了扱いにし、取得完了側との二重終了を防ぐ。
      _finished = true;
      _timer?.cancel();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ModalRoute.of(context)?.isCurrent != true) return;
        Navigator.of(context).pop();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  Future<void> _prepare() async {
    try {
      _initial = htmlProbeUri(widget.url);
      if (_initial!.origin != widget.allowedOrigin) {
        throw const FormatException('取得元が一致しません');
      }

      if (Platform.isWindows) {
        final version = await WebViewEnvironment.getAvailableVersion();
        if (version == null) {
          throw StateError('Microsoft Edge WebView2 Runtimeが必要です');
        }

        if (widget.manualCapture) {
          _environment = await BrowseWebSession.environmentFor(
            widget.allowedOrigin,
          );
        } else {
          final support = await getApplicationSupportDirectory();
          _environment = await WebViewEnvironment.create(
            settings: WebViewEnvironmentSettings(
              userDataFolder: p.join(support.path, 'rule-inspector-webview'),
            ),
          );
        }
      }

      if (!mounted || _finished) return;
      setState(() {
        _prepared = true;
        _status = '読み込み中';
        _started = DateTime.now();
      });
    } catch (error) {
      if (mounted && !_finished) {
        setState(() => _status = '準備できませんでした：$error');
      }
    }
  }

  void _resetWaiting() {
    _signature = null;
    _stableSince = null;
    _imageStability.reset();
    _count = 0;
    _started = DateTime.now();
  }

  bool _allowed(Uri? uri) =>
      uri != null &&
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.origin == widget.allowedOrigin;

  // manual-browse-controls-all-platforms-v1
  Future<void> _navigateManualSearchEntry(bool openHome) async {
    final controller = _controller;

    if (!mounted ||
        !widget.manualCapture ||
        controller == null ||
        _finished ||
        _capturing ||
        _manualNavigationBusy ||
        widget.cancelToken.isCancelled) {
      return;
    }

    try {
      final request = manualSearchEntryRequest(
        input: widget.url,
        allowedOrigin: widget.allowedOrigin,
        openHome: openHome,
      );

      setState(() {
        _manualNavigationBusy = true;
        _auto = false;
        _generation++;
        _resetWaiting();
        _status = openHome
            ? 'サイトトップを開きます。サイト内で目的のページを開いてください。'
            : '元の取得先URLを開きます。';
      });

      await controller.stopLoading();

      if (!mounted || _finished || widget.cancelToken.isCancelled) {
        return;
      }

      // WebViewは作り直さず、同じ表示・保存環境で移動する。
      await controller.loadUrl(urlRequest: URLRequest(url: request));
    } catch (_) {
      if (mounted && !_finished) {
        setState(() {
          _status = 'ページを開けませんでした。自動再試行は行いません。';
        });
      }
    } finally {
      if (mounted && !_finished) {
        setState(() => _manualNavigationBusy = false);
      }
    }
  }

  Future<void> _poll() async {
    final controller = _controller;
    if (!mounted ||
        controller == null ||
        _finished ||
        _polling ||
        _manualNavigationBusy ||
        _capturing ||
        widget.cancelToken.isCancelled) {
      return;
    }

    _polling = true;
    final generation = _generation;

    try {
      final selector = jsonEncode(widget.groupSelector);
      final attribute = widget.imageAttribute;

      final source = attribute == null
          ? '''
(() => {
  const root = document.documentElement;
  return JSON.stringify({
    url: location.href,
    ready: document.readyState,
    count: document.querySelectorAll($selector).length,
    size: root ? root.outerHTML.length : 0
  });
})()
'''
          : renderedImageReadinessScript(
              selector: widget.groupSelector,
              attribute: attribute,
            );

      final raw = await controller.evaluateJavascript(source: source);

      if (!mounted ||
          _finished ||
          generation != _generation ||
          widget.cancelToken.isCancelled) {
        return;
      }
      if (raw is! String || raw.length > 16000) {
        throw const FormatException('取得待機の応答を確認できませんでした');
      }

      final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);

      if ((Platform.isIOS || Platform.isAndroid) &&
          isTransientBrowseDocument(data['url'] as String?)) {
        setState(() {
          _count = 0;
          _status = 'ページを読み込み中です。表示されるまでお待ちください。';
        });
        return;
      }

      final uri = htmlProbeUri(data['url'] as String);
      if (!_allowed(uri)) {
        throw const FormatException('設定した取得元とは異なるページです');
      }

      final now = DateTime.now();
      final count = data['count'] as int;
      _count = count;

      bool stable;
      String waitingMessage;

      if (attribute != null) {
        final sample = RenderedImageReadinessSample.decode(data);
        stable = _imageStability.observe(sample, now);
        waitingMessage =
            '画像を準備しています… '
            '${sample.validCount} / ${sample.count}件のURLを確認';
      } else {
        // 作品一覧など、従来の取得条件は変更しない。
        final signature = '${data['url']}|$count|${data['size']}';

        if (data['ready'] != 'complete' || count == 0) {
          _signature = null;
          _stableSince = null;
        } else if (_signature != signature) {
          _signature = signature;
          _stableSince = now;
        }

        stable =
            _stableSince != null &&
            now.difference(_stableSince!) >= const Duration(seconds: 2);

        waitingMessage = '$count件一致／一覧の安定を待っています';
      }

      if (_auto && stable) {
        await _capture();
        return;
      }

      if (_auto && now.difference(_started) > const Duration(seconds: 30)) {
        setState(() {
          _auto = false;
          _status = attribute == null
              ? '自動待機の上限に達しました。'
                    '必要なボタンを操作し、一覧を確認してから取得してください。'
                    ' 現在$count件一致'
              : '画像URLの準備が30秒以内に完了しませんでした。'
                    '「自動取得を再試行」を押すか、'
                    'ページを表示して状態を確認してください。'
                    ' 現在$count件一致';
        });
        return;
      }

      setState(() {
        // 停止理由・エラーを件数表示で上書きしない。
        if (_auto) {
          _status = waitingMessage;
        } else if ((Platform.isIOS || Platform.isAndroid) &&
            widget.manualCapture) {
          _status = count > 0
              ? '一覧の候補が$count件見つかりました。'
                    '目的のページか確認して「このページから取得」を押してください。'
              : '一覧がまだ見つかりません。'
                    '必要な認証を行い、目的の一覧が表示されるまでお待ちください。';
        }
      });
    } catch (error) {
      if (mounted && !_finished && generation == _generation) {
        setState(() {
          _auto = false;
          _status = '取得対象を確認できませんでした：$error';
        });
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null ||
        _capturing ||
        _manualNavigationBusy ||
        _finished ||
        widget.cancelToken.isCancelled) {
      return;
    }

    final generation = _generation;
    setState(() => _capturing = true);

    try {
      final selector = jsonEncode(widget.groupSelector);
      final raw = await controller.evaluateJavascript(
        source:
            '''
(() => {
  if (!document.querySelector($selector)) {
    throw new Error('一覧のまとまりが見つかりません');
  }
  $computedBackgroundCaptureScript
  const source = ocrCaptureBackgroundHtml($selector);
  if (source.length > 2097152) {
    throw new Error('表示後HTMLが大きすぎます');
  }
  return JSON.stringify({url: location.href, source});
})()
''',
      );

      if (!mounted ||
          _finished ||
          generation != _generation ||
          widget.cancelToken.isCancelled) {
        return;
      }
      if (raw is! String) {
        throw const FormatException('表示後HTMLを取得できませんでした');
      }

      final page = decodeRenderedRulePage(
        raw,
        allowedOrigin: widget.allowedOrigin,
      );

      _finished = true;
      _timer?.cancel();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ModalRoute.of(context)?.isCurrent != true) return;

        // 完了後、画面を閉じるまでにキャンセルされた場合は結果を返さない。
        Navigator.of(context).pop(widget.cancelToken.isCancelled ? null : page);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    } catch (error) {
      if (mounted && !_finished) {
        setState(() {
          _auto = false;
          _status = '取得できませんでした：$error';
        });
      }
    } finally {
      if (mounted && !_finished) {
        setState(() => _capturing = false);
      }
    }
  }

  @override
  void dispose() {
    _finished = true;
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.silentMode && !_showBrowser) {
      final failedPreparation = _status.startsWith('準備できませんでした');
      final waiting = (_auto || _capturing) && !failedPreparation;

      return Stack(
        fit: StackFit.expand,
        children: [
          // 隠している間もWebViewを動かしてHTMLを取得する。
          _buildBrowser(context),
          Positioned.fill(
            child: Scaffold(
              backgroundColor: Colors.black,
              body: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _silentControls = !_silentControls);
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Colors.black),
                    if (waiting)
                      const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 32,
                              height: 32,
                              child: CircularProgressIndicator(),
                            ),
                            SizedBox(height: 16),
                            Text(
                              '画像を準備しています…',
                              style: TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                    if (_silentControls || !waiting)
                      const SafeArea(
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: BackButton(color: Colors.white),
                        ),
                      ),
                    if (!waiting)
                      Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _status,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: () {
                                  setState(() => _showBrowser = true);
                                },
                                icon: const Icon(Icons.open_in_browser),
                                label: const Text('ページを表示して操作'),
                              ),
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    _auto = true;
                                    _resetWaiting();
                                  });
                                },
                                child: const Text('自動取得を再試行'),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildBrowser(context),
        if (widget.backgroundMode && !_showBrowser)
          Positioned.fill(
            child: Scaffold(
              backgroundColor: Colors.black,
              appBar: AppBar(
                title: Text(
                  widget.previewTitle.isEmpty
                      ? '一覧を読み込み中'
                      : widget.previewTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.previewThumbnail != null) ...[
                        Center(
                          child: SizedBox(
                            width: 220,
                            height: 320,
                            child: Image.network(
                              widget.previewThumbnail.toString(),
                              fit: BoxFit.contain,
                              cacheWidth: 660,
                              errorBuilder: (_, error, stack) => const Center(
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  size: 48,
                                  color: Colors.white38,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (widget.previewTitle.isNotEmpty) ...[
                        Text(
                          widget.previewTitle,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 20),
                      ],
                      if (_auto || _capturing) ...[
                        const LinearProgressIndicator(),
                        const SizedBox(height: 12),
                        const Text(
                          '一覧を読み込んでいます…',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ] else ...[
                        Text(
                          _status,
                          style: const TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'ページ上の操作が必要な場合は、下のボタンから表示できます。',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _capturing
                              ? null
                              : () => setState(() => _showBrowser = true),
                          icon: const Icon(Icons.open_in_browser),
                          label: const Text('ページを表示して操作'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBrowser(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      title: Text(widget.manualCapture ? 'ページを確認・認証' : 'ページを表示して一覧を取得'),
      actions: [
        if (widget.manualCapture)
          ManualBrowseNavigationMenu(
            enabled:
                _controller != null &&
                !_capturing &&
                !_manualNavigationBusy &&
                !_finished &&
                !widget.cancelToken.isCancelled,
            onSelected: (openHome) {
              unawaited(_navigateManualSearchEntry(openHome));
            },
          ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_status),
                const SizedBox(height: 6),
                Text(
                  widget.manualCapture
                      ? '必要な認証を行い、目的の一覧が表示されたことを確認してから'
                            '「このページから取得」を押してください。'
                            '通常閲覧と同じアプリ内の保存環境を使用します。'
                            '外部ブラウザーとは認証状態を共有しません。'
                            '右上のメニューからサイトトップへ移動できます。'
                            '認証の自動操作は行いません。'
                      : widget.imageAttribute == null
                      ? '自動取得は件数・HTMLサイズの安定で判断します。'
                            'ボタン操作が必要なら自動取得をOFFにしてください。'
                      : '自動取得は本文画像URLの件数・順序・内容の安定で判断します。'
                            'ボタン操作が必要なら自動取得をOFFにしてください。',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    widget.manualCapture ? 'この画面では自動取得しません' : '一覧が安定したら自動取得',
                  ),
                  value: _auto,
                  onChanged: _capturing || widget.manualCapture
                      ? null
                      : (value) => setState(() {
                          _auto = value;
                          _resetWaiting();
                        }),
                ),
                FilledButton.icon(
                  onPressed:
                      _controller == null ||
                          _capturing ||
                          _manualNavigationBusy ||
                          _count == 0
                      ? null
                      : _capture,
                  icon: const Icon(Icons.download_outlined),
                  label: Text(_capturing ? '取得中…' : 'このページから取得'),
                ),
              ],
            ),
          ),
          Expanded(
            child: !_prepared
                ? const Center(child: Text('準備完了後にページを表示します'))
                : InAppWebView(
                    webViewEnvironment: _environment,
                    initialUrlRequest: URLRequest(
                      url: browseRequestWebUri(widget.url),
                    ),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      useShouldOverrideUrlLoading: true,
                      mediaPlaybackRequiresUserGesture: true,
                      javaScriptCanOpenWindowsAutomatically: false,
                      supportMultipleWindows: true,
                      allowFileAccessFromFileURLs: false,
                      allowUniversalAccessFromFileURLs: false,
                      incognito: !usePersistentBrowseWebView(
                        requested: widget.manualCapture,
                        isWindows: Platform.isWindows,
                        isIOS: Platform.isIOS,
                        isAndroid: Platform.isAndroid,
                      ),
                    ),
                    onWebViewCreated: (controller) {
                      _controller = controller;
                      _timer = Timer.periodic(
                        const Duration(milliseconds: 500),
                        (_) => _poll(),
                      );
                    },
                    shouldOverrideUrlLoading: (controller, action) async {
                      final value = action.request.url?.toString();

                      if ((Platform.isIOS || Platform.isAndroid) &&
                          action.isForMainFrame &&
                          value != null &&
                          isTransientBrowseDocument(value)) {
                        return NavigationActionPolicy.ALLOW;
                      }

                      if (widget.manualCapture) {
                        final allowed = InspectorNavigationPolicy(widget.url)
                            .allows(
                              action.request.url?.toString(),
                              mainFrame: action.isForMainFrame,
                              selecting: false,
                            );

                        return allowed
                            ? NavigationActionPolicy.ALLOW
                            : NavigationActionPolicy.CANCEL;
                      }

                      final url = action.request.url;
                      final uri = url == null
                          ? null
                          : Uri.tryParse(url.toString());

                      return _allowed(uri)
                          ? NavigationActionPolicy.ALLOW
                          : NavigationActionPolicy.CANCEL;
                    },
                    onCreateWindow: (controller, action) async => false,
                    onPermissionRequest: (controller, request) async =>
                        PermissionResponse(
                          resources: request.resources,
                          action: PermissionResponseAction.DENY,
                        ),
                    onLoadStart: (controller, url) {
                      if (!mounted || _finished) return;
                      setState(() {
                        _generation++;
                        _resetWaiting();
                        _status = 'ページを読み込み中';
                      });
                    },
                    onReceivedError: (controller, request, error) {
                      if (widget.imageAttribute != null &&
                          error.type ==
                              WebResourceErrorType.CONNECTION_ABORTED &&
                          _count > 0) {
                        return;
                      }
                      if (request.isForMainFrame == true &&
                          mounted &&
                          !_finished) {
                        setState(() {
                          _auto = false;
                          _status = '読み込みエラー：${error.description}';
                        });
                      }
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}
