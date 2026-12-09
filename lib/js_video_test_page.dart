import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'services/js_video_probe.dart';
import 'services/js_embedded_video_probe.dart';
import 'video_playback_page.dart';

class _JsVideoEnvironment {
  static Future<WebViewEnvironment>? _future;

  static Future<WebViewEnvironment> get() => _future ??= _create();

  static Future<WebViewEnvironment> _create() async {
    try {
      if (await WebViewEnvironment.getAvailableVersion() == null) {
        throw StateError('Microsoft Edge WebView2 Runtimeが必要です');
      }
      final support = await getApplicationSupportDirectory();
      return await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: p.join(support.path, 'js-video-test-webview-v1'),
        ),
      );
    } catch (_) {
      _future = null;
      rethrow;
    }
  }
}

class JsVideoTestPage extends StatefulWidget {
  const JsVideoTestPage({
    super.key,
    required this.url,
    required this.allowedOrigins,
  });

  final String url;
  final List<String> allowedOrigins;

  @override
  State<JsVideoTestPage> createState() => _JsVideoTestPageState();
}

class _JsVideoTestPageState extends State<JsVideoTestPage> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _environment;
  Uri? _initial;
  Uri? _current;
  JsVideoSnapshot? _snapshot;
  final _approvedMediaOrigins = <String>{};

  Timer? _timer;
  DateTime? _deadline;
  bool _preparing = false;
  bool _showWebView = false;
  bool _previewing = false;
  bool _reading = false;
  int _document = 0;
  String _status = 'JavaScript取得はまだ開始していません。';

  @override
  void initState() {
    super.initState();
    try {
      _initial = jsVideoUri(widget.url);
      _current = _initial;
      for (final value in widget.allowedOrigins) {
        _approvedMediaOrigins.add(jsVideoUri(value).origin);
      }
    } catch (error) {
      _status = 'URLを確認できませんでした：$error';
    }
  }

  void _message(String value) {
    if (mounted) setState(() => _status = value);
  }

  Future<bool> _confirm(String title, String body) async {
    if (!mounted) return false;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: SelectableText(body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('確認して続ける'),
          ),
        ],
      ),
    );

    return mounted && result == true;
  }

  Future<void> _start() async {
    if (_preparing || _previewing || _initial == null) return;
    setState(() => _preparing = true);

    try {
      if (Platform.isWindows) {
        _environment = await _JsVideoEnvironment.get();
      }
      if (!mounted) return;

      setState(() {
        _current = _initial;
        _snapshot = null;
        _showWebView = true;
        _status = '掲載ページを読み込みます。';
      });
    } catch (error) {
      _message('準備できませんでした：$error');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _restartEmbedded() async {
    if (_preparing || _previewing || _initial == null) return;
    _timer?.cancel();
    _document++;
    _controller = null;

    setState(() {
      _showWebView = false;
      _snapshot = null;
      _current = _initial;
      _status = '元の掲載ページから取得をやり直します。';
    });

    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await _start();
  }

  void _beginPolling() {
    _timer?.cancel();
    _deadline = DateTime.now().add(const Duration(seconds: 90));
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final deadline = _deadline;
      if (deadline == null || DateTime.now().isAfter(deadline)) {
        _timer?.cancel();
        _message('自動確認を終了しました。必要なら「候補を更新」を押してください。');
        return;
      }
      unawaited(_scan());
    });
  }

  Future<void> _scan() async {
    final controller = _controller;
    final current = _current;
    if (_reading ||
        _previewing ||
        !_showWebView ||
        controller == null ||
        current == null) {
      return;
    }

    _reading = true;
    final document = _document;

    try {
      final probeState = await controller
          .evaluateJavascript(
            source: r'''
(() => {
  const installed = !!window.__ocrEmbeddedProbeV1;
  const d = window.__ocrEmbeddedDiagnosticV1;
  return '親初期化:' + (installed ? 'あり' : 'なし') +
    ' / 親DOMのiframe:' + document.querySelectorAll('iframe').length +
    ' / 通知:' + (d ? d.messages : '-') +
    ' / 子通知:' + (d ? d.childPackets : '-') +
    ' / 受理:' + (d ? d.accepted : '-');
})()
''',
          )
          .timeout(const Duration(seconds: 8));

      final raw = await controller
          .evaluateJavascript(source: jsEmbeddedSnapshotScript)
          .timeout(const Duration(seconds: 8));

      if (!mounted || document != _document || !_showWebView) return;

      final embedded = JsEmbeddedProbeResult.decode(raw);
      final snapshot = embedded.snapshot;
      if (snapshot.page.origin != current.origin) {
        throw const FormatException('確認対象と異なるページからの結果です');
      }

      setState(() {
        _snapshot = snapshot;
        _status =
            '動画候補 ${snapshot.media.length}件・'
            'iframe候補 ${snapshot.frames.length}件・'
            '埋め込み応答 ${embedded.frameReports}件'
            '\n診断：$probeState'
            '${snapshot.hasBlob ? '。blobを検出しましたが直接再生には使用しません。' : ''}';
      });
    } catch (error) {
      if (mounted && document == _document && _showWebView) {
        _message('動画情報を確認できませんでした：$error');
      }
    } finally {
      _reading = false;
    }
  }

  Future<void> _openFrame(JsVideoLink link) async {
    if (_previewing) return;

    final confirmed = await _confirm(
      '埋め込みページを調べる',
      '次のページを単独で開いてJavaScript取得を試します。\n\n'
          '${link.url}\n\n'
          '本編プレーヤーか確認してください。'
          '広告・ログインページは開かないでください。\n'
          '元ページからの埋め込みが必須の場合、単独では動かないことがあります。',
    );

    if (!confirmed || !mounted || !_showWebView) return;

    final controller = _controller;
    if (controller == null) return;

    setState(() {
      _document++;
      _current = link.url;
      _snapshot = null;
      _status = '確認した埋め込みページを読み込みます。';
    });

    try {
      await controller.loadUrl(
        urlRequest: URLRequest(url: WebUri(link.url.toString())),
      );
      if (mounted && _showWebView) _beginPolling();
    } catch (error) {
      _message('埋め込みページを開けませんでした：$error');
    }
  }

  Future<void> _preview(JsVideoLink link) async {
    if (_previewing) return;

    final approved = _approvedMediaOrigins.contains(link.url.origin);
    final confirmed = await _confirm(
      'アプリ内プレーヤーで再生テスト',
      '取得元：${link.source}\n\n'
          '${link.url}\n\n'
          '${approved ? '' : 'この動画の取得元は設定済みの許可元にありません。\n'}'
          '本編の配信元か確認してください。'
          '続行すると、この候補だけを再生テストします。\n\n'
          'WebViewは閉じます。Cookie・認証情報は渡しません。'
          '候補や設定は保存しません。',
    );

    if (!confirmed || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;

    _timer?.cancel();
    _document++;
    _controller = null;

    setState(() {
      _showWebView = false;
      _previewing = true;
      _status = 'ブラウザーを閉じ、アプリ内プレーヤーで確認します。';
    });

    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;

      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlaybackPage(url: link.url),
        ),
      );

      if (mounted) {
        _message(
          '再生テストから戻りました。設定は保存していません。'
          '再取得する場合は「取得を開始／やり直す」を押してください。',
        );
      }
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Widget _browser() => InAppWebView(
    key: const ValueKey('js-video-test-webview'),
    initialUserScripts: UnmodifiableListView<UserScript>([
      UserScript(
        source: jsEmbeddedFrameScript,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
      ),
    ]),
    webViewEnvironment: _environment,
    initialUrlRequest: URLRequest(url: WebUri(_current.toString())),
    initialSettings: InAppWebViewSettings(
      javaScriptEnabled: true,
      useShouldOverrideUrlLoading: true,
      mediaPlaybackRequiresUserGesture: true,
      allowsInlineMediaPlayback: true,
      javaScriptCanOpenWindowsAutomatically: false,
      supportMultipleWindows: true,
      allowFileAccessFromFileURLs: false,
      allowUniversalAccessFromFileURLs: false,
      useOnDownloadStart: true,
      incognito: true,
    ),
    onWebViewCreated: (controller) {
      _controller = controller;
      _beginPolling();
    },
    shouldOverrideUrlLoading: (controller, action) async {
      final value = action.request.url?.toString();
      if (value == null) return NavigationActionPolicy.CANCEL;

      if (!action.isForMainFrame &&
          (value == 'about:blank' || value == 'about:srcdoc')) {
        return NavigationActionPolicy.ALLOW;
      }

      try {
        if (!action.isForMainFrame && value.startsWith('blob:https://')) {
          jsVideoUri(value.substring(5));
          return NavigationActionPolicy.ALLOW;
        }

        final uri = jsVideoUri(value);
        if (action.isForMainFrame && uri.origin != _current?.origin) {
          _message('別サイトへの画面移動を停止しました。iframe候補から確認してください。');
          return NavigationActionPolicy.CANCEL;
        }

        return NavigationActionPolicy.ALLOW;
      } on FormatException {
        return NavigationActionPolicy.CANCEL;
      }
    },
    onCreateWindow: (controller, action) async => false,
    onPermissionRequest: (controller, request) async => PermissionResponse(
      resources: request.resources,
      action: PermissionResponseAction.DENY,
    ),
    onDownloadStartRequest: (controller, request) async {
      _message('このテスト画面からのダウンロードは行いません。');
    },
    onLoadStart: (controller, url) {
      _document++;
      if (mounted) {
        setState(() {
          _snapshot = null;
          _status = 'ページを読み込み中です。';
        });
      }
    },
    onLoadStop: (controller, url) async {
      if (!mounted || !_showWebView) return;
      _beginPolling();
      await _scan();
    },
    onReceivedError: (controller, request, error) {
      if (request.isForMainFrame == true &&
          error.type != WebResourceErrorType.CONNECTION_ABORTED) {
        _message('ページの読み込みエラー：${error.description}');
      }
    },
    onReceivedHttpError: (controller, request, response) {
      if (request.isForMainFrame == true) {
        _message('掲載ページの取得に失敗しました：HTTP ${response.statusCode}');
      }
    },
  );

  @override
  void dispose() {
    _timer?.cancel();
    _document++;
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;

    return Scaffold(
      appBar: AppBar(title: const Text('JavaScript取得テスト')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  const Text(
                    'テスト専用です。通常の動画設定・履歴・動画ファイルは保存しません。\n'
                    'ページのJavaScriptと外部コンテンツを読み込みます。'
                    'ページ内の全通信を制限する機能ではありません。\n'
                    '動画候補は本編とは限りません。内容を確認して選択してください。',
                  ),
                  const SizedBox(height: 8),
                  if (_current != null) SelectableText(_current.toString()),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _preparing || _previewing
                            ? null
                            : (_showWebView ? _restartEmbedded : _start),
                        child: Text(_preparing ? '準備中…' : '取得を開始／やり直す'),
                      ),
                      OutlinedButton(
                        onPressed: _showWebView && !_previewing ? _scan : null,
                        child: const Text('候補を更新'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SelectableText(_status),
                  const SizedBox(height: 8),
                  const Text(
                    '下の元ページ内で本編を再生してください。'
                    'iframe候補を単独で開く必要はありません。\n'
                    '再生後、数秒待って「候補を更新」を押してください。'
                    '埋め込み応答は各フレームからの診断結果で、'
                    '動画URLを取得できた件数ではありません。\n'
                    '候補は未検証です。blobのみの場合や配信条件によっては、'
                    'アプリ内プレーヤーへ引き継げません。',
                  ),
                  if (snapshot != null) ...[
                    const Divider(),
                    const Text('動画候補 → アプリ内プレーヤー'),
                    for (final link in snapshot.media)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(link.url.host),
                        subtitle: Text(
                          '${link.source}\n${link.url}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.play_arrow),
                        onTap: _previewing ? null : () => _preview(link),
                      ),
                    const Divider(),
                    const Text('iframe候補 → 確認して単独で調べる'),
                    for (final link in snapshot.frames)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(link.url.host),
                        subtitle: Text(
                          link.url.toString(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.open_in_browser),
                        onTap: _previewing || !_showWebView
                            ? null
                            : () => _openFrame(link),
                      ),
                  ],
                ],
              ),
            ),
            if (_showWebView) SizedBox(height: 240, child: _browser()),
          ],
        ),
      ),
    );
  }
}
