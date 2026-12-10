import 'services/site_video_browser_error.dart';
import 'services/site_player_webview_settings.dart';
import 'services/site_player_dom_diagnostic.dart';
import 'services/site_player_focus.dart';
import 'services/site_player_reveal.dart';
import 'services/site_player_window.dart';
import 'site_player_chrome.dart';
import 'site_player_view_menu.dart';
import 'services/site_player_ios_audio.dart';
import 'site_player_presentation.dart';
import 'site_player_focus_selector_dialog.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'services/site_video_browser_policy.dart';

class SiteVideoBrowserButton extends StatelessWidget {
  const SiteVideoBrowserButton({
    super.key,
    required this.onPressed,
    this.compact = false,
  });

  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return IconButton(
        tooltip: 'サイトプレーヤーで開く',
        onPressed: onPressed,
        icon: const Icon(Icons.public),
      );
    }

    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.public),
      label: const Text('サイトプレーヤーで開く'),
    );
  }
}

class _SiteVideoWebViewEnvironment {
  static Future<WebViewEnvironment>? _future;

  static Future<WebViewEnvironment> get() => _future ??= _create();

  static Future<WebViewEnvironment> _create() async {
    try {
      final version = await WebViewEnvironment.getAvailableVersion();
      if (version == null) {
        throw StateError('Microsoft Edge WebView2 Runtimeが必要です');
      }

      final support = await getApplicationSupportDirectory();

      return await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: p.join(support.path, 'video-site-player-webview-v1'),
        ),
      );
    } catch (_) {
      _future = null;
      rethrow;
    }
  }
}

class SiteVideoBrowserPage extends StatefulWidget {
  const SiteVideoBrowserPage({
    super.key,
    required this.url,
    required this.title,
    this.playerSelector,
    this.verifySettings = false,
    this.environmentLoader,
  });

  final String url;
  final String title;

  /// nullの場合は従来どおりページ全体から開始する。
  final String? playerSelector;

  /// 設定画面からの確認時だけ、利用者の確認結果を返す。
  final bool verifySettings;

  /// 自動開始のテスト用。通常利用では指定しない。
  final Future<WebViewEnvironment?> Function()? environmentLoader;

  @override
  State<SiteVideoBrowserPage> createState() => _SiteVideoBrowserPageState();
}

class _SiteVideoBrowserPageState extends State<SiteVideoBrowserPage> {
  SiteVideoBrowserPolicy? _policy;
  InAppWebViewController? _controller;
  WebViewEnvironment? _environment;

  bool _preparing = false;
  bool _prepared = false;
  bool _fullscreen = false;
  bool _popupNoticeShown = false;
  bool _mainDocumentLoaded = false;

  final _playerWindow = SitePlayerWindow();
  // player-menu-pip-v1
  final _iosAudio = SitePlayerIosAudio();
  bool _autoWindowAttempted = false;
  bool _windowChanging = false;
  bool _chromePinned = false;
  bool _manualImmersive = false;
  bool _menuOpen = false;
  bool _closing = false;
  bool _allowClose = false;
  bool _windowWarningShown = false;

  // ios-player-stage1-v1
  // この画面での比較専用。保存サイト設定やWindowsには適用しない。
  bool _iosDesktopMode = false;
  bool _iosActionBusy = false;

  bool get _immersivePlayer =>
      !_chromePinned &&
      (_manualImmersive ||
          _fullscreen ||
          (_automaticPlayerPresentation &&
              _playerOnly &&
              !_playerReveal.concealed &&
              _error == null));
  final _blockedMainFrameUrls = <String>{};
  int _progress = 0;

  bool _playerOnly = false;
  bool _playerFocusBusy = false;
  bool _checkingPlayerFocus = false;
  int _playerFocusDocument = 0;
  String _playerFocusSelector = 'iframe';
  final _playerReveal = SitePlayerReveal();
  Timer? _playerRevealDeadline;
  int? _runningPlayerReveal;
  String? _lastPlayerRevealMessage;
  Timer? _playerFocusTimer;

  bool get _automaticPlayerPresentation =>
      widget.playerSelector != null && !widget.verifySettings;
  String? _error;

  @override
  void initState() {
    super.initState();

    try {
      _policy = SiteVideoBrowserPolicy(widget.url);
      final selector = widget.playerSelector;
      if (selector != null) {
        _playerFocusSelector = checkedSitePlayerFocusSelector(selector);
      }
    } catch (error) {
      _error = '掲載ページのURLを確認できませんでした：$error';
    }

    HardwareKeyboard.instance.addHandler(_handlePlayerKey);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _automaticPlayerPresentation &&
          _policy != null &&
          _error == null) {
        unawaited(_prepare());
      }
    });
  }

  bool _handlePlayerKey(KeyEvent event) {
    if (!mounted ||
        event is! KeyDownEvent ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      unawaited(_exitPlayerFullscreen());
      return true;
    }

    if (event.logicalKey == LogicalKeyboardKey.f11 && _prepared) {
      unawaited(_togglePlayerFullscreen());
      return true;
    }

    return false;
  }

  Future<void> _enterPlayerFullscreen() async {
    if (_windowChanging || _closing) return;

    setState(() => _windowChanging = true);

    try {
      await _playerWindow.enter();

      if (!mounted || _closing) return;

      setState(() {
        _chromePinned = false;
        _manualImmersive = true;
      });
    } catch (_) {
      if (mounted && !_windowWarningShown) {
        _windowWarningShown = true;
        _notice(
          'Windowsの全画面表示へ切り替えられませんでした。'
          'ウィンドウ内でのプレーヤー表示は継続します。',
        );
      }
    } finally {
      if (mounted) setState(() => _windowChanging = false);
    }
  }

  Future<void> _exitPlayerFullscreen() async {
    if (_windowChanging || _closing) return;

    // Escの後に自動で全画面へ入り直さない。
    _autoWindowAttempted = true;

    setState(() {
      _windowChanging = true;
      _chromePinned = true;
      _manualImmersive = false;
    });

    try {
      await _playerWindow.exit();
    } catch (_) {
      if (mounted) _notice('Windowsの全画面表示を解除できませんでした。');
    } finally {
      if (mounted) setState(() => _windowChanging = false);
    }
  }

  Future<void> _togglePlayerFullscreen() async {
    if (_windowChanging || _closing) return;

    if (_playerWindow.active || _immersivePlayer) {
      await _exitPlayerFullscreen();
    } else {
      await _enterPlayerFullscreen();
    }
  }

  Future<void> _closePlayer([bool? verified]) async {
    if (_closing) return;
    _closing = true;

    _playerRevealDeadline?.cancel();
    _playerFocusTimer?.cancel();
    _playerReveal.showPage();

    try {
      await _playerWindow.close();
    } catch (_) {
      if (mounted) {
        _notice('元のウィンドウ状態へ戻す処理に失敗しました。');
      }
    }

    if (!mounted) return;

    setState(() => _allowClose = true);
    await WidgetsBinding.instance.endOfFrame;

    if (mounted) Navigator.of(context).pop(verified);
  }

  Future<void> _restoreWindowAfterDispose() async {
    await _iosAudio.close();

    try {
      await _playerWindow.close();
    } catch (_) {
      debugPrint('[site-player-window] restore failed');
    }
  }

  Widget _playerToolbar() => Material(
    color: Colors.black87,
    child: SizedBox(
      height: kToolbarHeight,
      child: Row(
        children: [
          BackButton(onPressed: () => unawaited(_closePlayer())),
          Expanded(
            child: Text(
              'サイト再生：${widget.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_prepared)
            IconButton(
              key: const ValueKey('site-player-window-fullscreen'),
              tooltip: _playerWindow.active || _immersivePlayer
                  ? '全画面を解除'
                  : '全画面で表示',
              onPressed: _windowChanging
                  ? null
                  : () => unawaited(_togglePlayerFullscreen()),
              icon: Icon(
                _playerWindow.active || _immersivePlayer
                    ? Icons.fullscreen_exit
                    : Icons.fullscreen,
              ),
            ),
          PopupMenuButton<String>(
            tooltip: 'プレーヤーの操作',
            onOpened: () => setState(() => _menuOpen = true),
            onCanceled: () {
              if (mounted) setState(() => _menuOpen = false);
            },
            onSelected: (value) {
              setState(() => _menuOpen = false);
              switch (value) {
                case 'player-focus':
                  unawaited(_choosePlayerFocus());
                  break;
                case 'player-restore':
                  unawaited(_restorePlayerPage());
                  break;
                case 'pip-help':
                  _showPipHelp();
                  break;
                case 'back':
                  unawaited(_backInPage());
                  break;
                case 'home':
                  unawaited(_home());
                  break;
                case 'reload':
                  unawaited(_reload());
                  break;
                case 'copy':
                  unawaited(_copyUrl());
                  break;
                case 'help':
                  _showHelp();
                  break;
                case 'ios-display':
                  unawaited(_changeIosDisplayMode());
                  break;
                case 'ios-diagnostic':
                  unawaited(_showIosDomDiagnostic());
                  break;
              }
            },
            itemBuilder: (_) => [
              if (_prepared) ...[
                ...sitePlayerViewMenuItems(
                  busy: _playerFocusBusy || _iosActionBusy || _closing,
                  concealed: _playerReveal.concealed,
                ),
                if (Platform.isIOS)
                  const PopupMenuItem(
                    value: 'pip-help',
                    child: Text('小窓再生（PiP）の使い方'),
                  ),
                const PopupMenuItem(value: 'back', child: Text('ページ内で戻る')),
                const PopupMenuItem(value: 'home', child: Text('この話の掲載ページへ戻る')),
                const PopupMenuItem(value: 'reload', child: Text('再読み込み')),
              ],
              if (_policy != null)
                const PopupMenuItem(
                  value: 'copy',
                  child: Text('掲載ページのURLをコピー'),
                ),
              if (Platform.isIOS && _prepared) ...[
                PopupMenuItem(
                  value: 'ios-display',
                  enabled: !_iosActionBusy && !_playerFocusBusy && !_closing,
                  child: Text(_iosDesktopMode ? '標準表示で開き直す' : 'PC向け表示で開き直す'),
                ),
                PopupMenuItem(
                  value: 'ios-diagnostic',
                  enabled: !_iosActionBusy && !_playerFocusBusy && !_closing,
                  child: const Text('要素診断（iOS）'),
                ),
              ],
              const PopupMenuItem(value: 'help', child: Text('この再生方式について')),
            ],
          ),
        ],
      ),
    ),
  );

  void _notice(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _prepare() async {
    if (_preparing || _prepared || _policy == null) return;

    setState(() {
      _preparing = true;
      _error = null;
    });

    try {
      WebViewEnvironment? environment;

      final loader = widget.environmentLoader;
      if (loader != null) {
        environment = await loader();
      } else if (Platform.isWindows) {
        environment = await _SiteVideoWebViewEnvironment.get();
      }

      // 音声カテゴリの準備だけを行い、自動再生は追加しない。
      await _iosAudio.prepare();

      if (!mounted) return;

      setState(() {
        _environment = environment;
        _prepared = true;
      });

      _beginPlayerPresentation();
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'ブラウザーを準備できませんでした：$error');
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _backInPage() async {
    final controller = _controller;
    if (controller == null) return;

    try {
      if (await controller.canGoBack()) {
        if (!mounted) return;
        _beginPlayerPresentation();
        await controller.goBack();
      } else {
        _notice('これより前のページはありません。');
      }
    } catch (error) {
      _notice('ページを戻せませんでした：$error');
    }
  }

  Future<void> _reload() async {
    final controller = _controller;
    if (controller == null) return;

    try {
      if (mounted) setState(() => _error = null);
      _beginPlayerPresentation();
      await controller.reload();
    } catch (error) {
      _notice('再読み込みできませんでした：$error');
    }
  }

  Future<void> _home() async {
    final controller = _controller;
    final policy = _policy;
    if (controller == null || policy == null) return;

    try {
      if (mounted) setState(() => _error = null);
      _beginPlayerPresentation();

      await controller.loadUrl(
        urlRequest: URLRequest(url: WebUri(policy.initial.toString())),
      );
    } catch (error) {
      _notice('掲載ページを開き直せませんでした：$error');
    }
  }

  Future<void> _copyUrl() async {
    final policy = _policy;
    if (policy == null) return;

    try {
      await Clipboard.setData(ClipboardData(text: policy.initial.toString()));
      _notice('掲載ページのURLをコピーしました。必要ならEdge等で開いてください。');
    } catch (error) {
      _notice('URLをコピーできませんでした：$error');
    }
  }

  void _beginPlayerPresentation() {
    _playerRevealDeadline?.cancel();
    _playerFocusTimer?.cancel();

    if (!_automaticPlayerPresentation) {
      if (mounted) {
        setState(() {
          _playerReveal.showPage();
          _playerOnly = false;
        });
      }
      return;
    }

    late int generation;

    setState(() {
      generation = _playerReveal.begin();
      _playerOnly = false;
      _lastPlayerRevealMessage = null;
    });

    // ページのonLoadStopが届かない場合でも、永久に待たない。
    _playerRevealDeadline = Timer(const Duration(seconds: 24), () {
      if (!mounted || !_playerReveal.isWaiting(generation)) return;

      setState(() {
        _playerReveal.fail(
          generation,
          _error ?? _lastPlayerRevealMessage ?? '時間内にプレーヤーを確認できませんでした。',
        );
      });
    });
  }

  bool _currentPlayerReveal(
    int generation,
    int document,
    InAppWebViewController controller,
  ) =>
      mounted &&
      _playerReveal.isWaiting(generation) &&
      document == _playerFocusDocument &&
      identical(controller, _controller);

  void _startAutomaticPlayerFocus() {
    final controller = _controller;

    if (!_automaticPlayerPresentation ||
        !_playerReveal.waiting ||
        controller == null) {
      return;
    }

    final generation = _playerReveal.generation;
    if (_runningPlayerReveal == generation) return;

    _runningPlayerReveal = generation;

    unawaited(
      _waitForPlayerPresentation(generation, _playerFocusDocument, controller),
    );
  }

  Future<void> _waitForPlayerPresentation(
    int generation,
    int document,
    InAppWebViewController controller,
  ) async {
    // 最初のDOMができるまで短く待つ。ページ全体の読み込み完了は待たない。
    await Future<void>.delayed(const Duration(milliseconds: 250));

    while (_currentPlayerReveal(generation, document, controller)) {
      if (!mounted) return;

      if (ModalRoute.of(context)?.isCurrent != true) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        continue;
      }

      try {
        final raw = await controller
            .evaluateJavascript(
              source: buildSitePlayerFocusScript(_playerFocusSelector),
            )
            .timeout(const Duration(seconds: 2));

        if (!_currentPlayerReveal(generation, document, controller)) return;

        final result = SitePlayerFocusResult.decode(raw);

        if (result.ok && result.focused) {
          // CSS適用直後だけでなく、少し時間を置いて配置を再確認する。
          await Future<void>.delayed(const Duration(milliseconds: 150));

          if (!_currentPlayerReveal(generation, document, controller)) return;

          final readinessRaw = await controller
              .evaluateJavascript(
                source: buildSitePlayerFocusReadinessScript(
                  _playerFocusSelector,
                ),
              )
              .timeout(const Duration(seconds: 2));

          if (!_currentPlayerReveal(generation, document, controller)) return;

          final readiness = SitePlayerFocusResult.decode(readinessRaw);

          if (readiness.ok && readiness.focused) {
            if (!_autoWindowAttempted) {
              _autoWindowAttempted = true;
              await _enterPlayerFullscreen();

              if (!_currentPlayerReveal(generation, document, controller)) {
                return;
              }

              // ウィンドウの寸法変更後、配置をもう一度確認してから表示する。
              await Future<void>.delayed(const Duration(milliseconds: 200));
              continue;
            }

            _playerRevealDeadline?.cancel();

            setState(() {
              _playerOnly = true;
              _playerReveal.reveal(generation);
            });

            _startPlayerFocusMonitor();
            return;
          }

          _lastPlayerRevealMessage = readiness.message;

          if (!shouldRetrySitePlayerFocus(readiness)) {
            _failPlayerPresentation(generation, readiness.message);
            return;
          }
        } else {
          _lastPlayerRevealMessage = result.message;

          if (!shouldRetrySitePlayerFocus(result)) {
            _failPlayerPresentation(generation, result.message);
            return;
          }
        }
      } catch (_) {
        if (!_currentPlayerReveal(generation, document, controller)) return;

        // 読み込み途中の一時的なJavaScript実行失敗は通知せず再確認する。
        _lastPlayerRevealMessage = '時間内にプレーヤーの配置を確認できませんでした。';
      }

      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }

  void _failPlayerPresentation(int generation, String message) {
    if (!mounted || !_playerReveal.isWaiting(generation)) return;

    _playerRevealDeadline?.cancel();

    setState(() {
      _playerReveal.fail(generation, message);
      _playerOnly = false;
    });
  }

  void _retryPlayerPresentation() {
    if (!_automaticPlayerPresentation || _controller == null) return;

    _beginPlayerPresentation();
    _startAutomaticPlayerFocus();
  }

  void _showFullPlayerPage() {
    _playerRevealDeadline?.cancel();
    _playerFocusTimer?.cancel();

    setState(() {
      _playerReveal.showPage();
    });

    // 元ページを開き直さず、配置変更だけを復元する。
    unawaited(_restorePlayerPage());
  }

  Future<void> _choosePlayerFocus() async {
    if (_controller == null ||
        _playerFocusBusy ||
        !_prepared ||
        _playerReveal.concealed) {
      return;
    }

    final document = _playerFocusDocument;
    final selector = await showDialog<String>(
      context: context,
      builder: (_) =>
          SitePlayerFocusSelectorDialog(initialSelector: _playerFocusSelector),
    );

    if (!mounted || selector == null || document != _playerFocusDocument) {
      return;
    }

    await _applyPlayerFocus(selector);
  }

  Future<void> _applyPlayerFocus(String selector) async {
    final controller = _controller;
    if (controller == null || _playerFocusBusy || !_prepared) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;

    final document = _playerFocusDocument;
    setState(() => _playerFocusBusy = true);

    try {
      _playerFocusSelector = checkedSitePlayerFocusSelector(selector);

      final raw = await controller
          .evaluateJavascript(
            source: buildSitePlayerFocusScript(_playerFocusSelector),
          )
          .timeout(const Duration(seconds: 8));

      if (!mounted ||
          document != _playerFocusDocument ||
          !identical(controller, _controller)) {
        return;
      }

      final result = SitePlayerFocusResult.decode(raw);
      setState(() => _playerOnly = result.focused);
      _notice(result.message);

      if (result.focused) {
        _startPlayerFocusMonitor();
      } else {
        _playerFocusTimer?.cancel();
      }
    } catch (_) {
      _notice(
        '表示を切り替えられませんでした。'
        'ページ全体で再生を確認し、プレーヤーのみ表示をお試しください。',
      );
    } finally {
      if (mounted) setState(() => _playerFocusBusy = false);
    }
  }

  Future<void> _restorePlayerPage() async {
    _playerRevealDeadline?.cancel();

    if (mounted) {
      setState(() => _playerReveal.showPage());
    }

    final controller = _controller;
    if (controller == null || _playerFocusBusy) return;

    final document = _playerFocusDocument;
    setState(() => _playerFocusBusy = true);

    try {
      final raw = await controller
          .evaluateJavascript(source: sitePlayerFocusRestoreScript)
          .timeout(const Duration(seconds: 8));

      if (!mounted ||
          document != _playerFocusDocument ||
          !identical(controller, _controller)) {
        return;
      }

      final result = SitePlayerFocusResult.decode(raw);

      if (result.ok && !result.focused) {
        _playerFocusTimer?.cancel();
        setState(() => _playerOnly = false);
        _notice('ページ全体の表示に戻しました。');
      } else {
        _notice('表示を復元できませんでした。掲載ページを再読み込みしてください。');
      }
    } catch (_) {
      _notice('表示を復元できませんでした。掲載ページを再読み込みしてください。');
    } finally {
      if (mounted) setState(() => _playerFocusBusy = false);
    }
  }

  void _startPlayerFocusMonitor() {
    _playerFocusTimer?.cancel();
    _playerFocusTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_checkPlayerFocus()),
    );
  }

  Future<void> _checkPlayerFocus() async {
    // 背景移行中の寸法変化を、配置失敗として扱わない。
    // Windowsの監視条件は変えない。
    if (Platform.isIOS &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }

    final controller = _controller;

    if (!mounted ||
        !_playerOnly ||
        _playerFocusBusy ||
        _checkingPlayerFocus ||
        controller == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    _checkingPlayerFocus = true;
    final document = _playerFocusDocument;

    try {
      final raw = await controller
          .evaluateJavascript(source: sitePlayerFocusStatusScript)
          .timeout(const Duration(seconds: 5));

      if (!mounted ||
          document != _playerFocusDocument ||
          !identical(controller, _controller)) {
        return;
      }

      final result = SitePlayerFocusResult.decode(raw);

      if (!result.focused) {
        _playerFocusTimer?.cancel();

        setState(() {
          _playerOnly = false;

          if (_automaticPlayerPresentation &&
              _playerReveal.phase == SitePlayerRevealPhase.ready) {
            _playerReveal.block(
              'プレーヤーの要素が変更されました。'
              '再試行するか、ページ全体を表示してください。',
            );
          }
        });
      }
    } catch (_) {
      // 表示状態の確認失敗だけで、再読み込みや画面遷移は行わない。
    } finally {
      _checkingPlayerFocus = false;
    }
  }

  Widget _playerVerificationControls() => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: FilledButton.icon(
        key: const ValueKey('site-player-verification-complete'),
        onPressed: _playerOnly && !_playerFocusBusy
            ? () => unawaited(_closePlayer(true))
            : null,
        icon: const Icon(Icons.check),
        label: const Text('映像・音声を確認したので設定画面へ戻る'),
      ),
    ),
  );

  void _showPipHelp() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('小窓再生（PiP）'),
        content: const SingleChildScrollView(
          child: Text(
            '動画を再生し、サイト側プレーヤーに小窓再生ボタンがあれば'
            'そのボタンを押してください。\n'
            '全画面再生の操作部に表示される場合もあります。\n\n'
            '対応するプレーヤーでは、ホーム画面や別のアプリへ移った後も'
            'iOSの小窓で視聴できます。\n\n'
            'アプリを離れただけで自動的に小窓になるかどうかは、'
            '端末とサイト側の対応により異なります。\n'
            'ボタンがない場合や小窓にならない場合は、'
            'このプレーヤーでは利用できない可能性があります。\n\n'
            'アプリ内の戻るボタンは再生画面を閉じる操作です。'
            'アプリの強制終了後の再生は対象外です。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Future<void> _changeIosDisplayMode() async {
    if (!Platform.isIOS ||
        _iosActionBusy ||
        _playerFocusBusy ||
        _closing ||
        !_prepared) {
      return;
    }

    final controller = _controller;
    final policy = _policy;
    if (controller == null || policy == null) return;

    final nextDesktop = !_iosDesktopMode;
    final document = _playerFocusDocument;

    setState(() => _iosActionBusy = true);

    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(nextDesktop ? 'PC向け表示を試す' : '標準表示へ戻す'),
          content: const Text(
            'この話の掲載ページを開き直します。\n'
            'サーバー選択や再生操作はやり直しになります。\n\n'
            '変更はこの画面を閉じるまでです。'
            '保存済みサイト設定やCookieの設定は変更しません。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('開き直す'),
            ),
          ],
        ),
      );

      if (!mounted ||
          _closing ||
          accepted != true ||
          document != _playerFocusDocument ||
          !identical(controller, _controller)) {
        return;
      }

      // 古いdocumentに対するフォーカス待機を止める。
      _playerFocusDocument++;
      _playerRevealDeadline?.cancel();
      _playerFocusTimer?.cancel();
      _playerReveal.showPage();

      await controller
          .setSettings(
            settings: buildSitePlayerWebViewSettings(
              isIOS: true,
              desktopMode: nextDesktop,
            ),
          )
          .timeout(const Duration(seconds: 10));

      if (!mounted || _closing || !identical(controller, _controller)) {
        return;
      }

      setState(() {
        _iosDesktopMode = nextDesktop;
        _playerOnly = false;
        _error = null;
      });

      _beginPlayerPresentation();

      await controller
          .loadUrl(
            urlRequest: URLRequest(url: WebUri(policy.initial.toString())),
          )
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      _notice('表示モードを切り替えられませんでした。ページを開き直してください。');
    } finally {
      if (mounted) setState(() => _iosActionBusy = false);
    }
  }

  Future<void> _showIosDomDiagnostic() async {
    if (!Platform.isIOS ||
        _iosActionBusy ||
        _playerFocusBusy ||
        _closing ||
        !_prepared) {
      return;
    }

    final controller = _controller;
    if (controller == null) return;

    final document = _playerFocusDocument;
    setState(() => _iosActionBusy = true);

    try {
      final raw = await controller
          .evaluateJavascript(
            source: buildSitePlayerDomDiagnosticScript(_playerFocusSelector),
          )
          .timeout(const Duration(seconds: 8));

      if (!mounted || _closing || !identical(controller, _controller)) {
        return;
      }

      if (document != _playerFocusDocument) {
        _notice('診断中にページが変わりました。読み込み後にもう一度お試しください。');
        return;
      }

      final diagnostic = SitePlayerDomDiagnostic.decode(raw);
      final report = diagnostic.format(
        selector: _playerFocusSelector,
        desktopMode: _iosDesktopMode,
      );

      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('サイトプレーヤー要素診断'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(child: SelectableText(report)),
          ),
          actions: [
            TextButton(
              onPressed: () => unawaited(_copyIosDiagnostic(report)),
              child: const Text('診断をコピー'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('閉じる'),
            ),
          ],
        ),
      );
    } catch (_) {
      _notice('診断を取得できませんでした。ページの読み込み後に再試行してください。');
    } finally {
      if (mounted) setState(() => _iosActionBusy = false);
    }
  }

  Future<void> _copyIosDiagnostic(String report) async {
    try {
      await Clipboard.setData(ClipboardData(text: report));
      _notice('診断をコピーしました。');
    } catch (_) {
      _notice('診断をコピーできませんでした。');
    }
  }

  void _showHelp() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('サイトプレーヤー再生'),
        content: const SingleChildScrollView(
          child: Text(
            '掲載ページ上でMoonなどのサーバーを選び、再生を押してください。\n\n'
            'この画面ではサイト側の再生・倍速・全画面操作を使用します。\n'
            'アプリ側の動画保存・再生位置保存・再生履歴の自動記録は行いません。\n\n'
            '別ウィンドウやポップアップは作成しません。'
            '別サイトへの画面全体の移動も制限します。'
            '埋め込みプレーヤーなどの外部HTTPSコンテンツは読み込まれます。\n\n'
            'ポップアップが必須のサイトや、WebView非対応の動画は'
            '動作しない場合があります。'
            '必要ならURLをコピーして外部ブラウザーで開いてください。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Widget _consent() {
    final policy = _policy;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              if (policy != null) SelectableText(policy.initial.toString()),
              const SizedBox(height: 20),
              const Text(
                'この話の掲載ページをアプリ内ブラウザーで表示します。\n'
                'ページ上でMoonなどの再生サーバーを選択してください。\n\n'
                '掲載ページや埋め込み先のJavaScript・Cookie等を使用します。'
                '要素検査・画像取得とは別のWebView領域を使用します。\n\n'
                'ここではアプリ側のダウンロード・倍速・再生位置保存は行いません。'
                'サイト側の操作機能を使用します。',
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                SelectableText(
                  _error!,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: policy == null || _preparing ? null : _prepare,
                icon: const Icon(Icons.public),
                label: Text(_preparing ? '準備中…' : '掲載ページを表示する'),
              ),
              if (_preparing) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _browser() {
    final policy = _policy!;

    return SitePlayerPresentation(
      keepChildPainted: Platform.isIOS,
      concealed: _playerReveal.concealed,
      waiting: _playerReveal.waiting,
      message: _playerReveal.message,
      onRetry: _retryPlayerPresentation,
      onShowPage: _showFullPlayerPage,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InAppWebView(
            key: const ValueKey('site-video-browser-webview'),
            webViewEnvironment: _environment,
            initialUrlRequest: URLRequest(
              url: WebUri(policy.initial.toString()),
            ),
            initialSettings: buildSitePlayerWebViewSettings(
              isIOS: Platform.isIOS,
              desktopMode: _iosDesktopMode,
            ),
            onWebViewCreated: (controller) {
              _controller = controller;
              _startAutomaticPlayerFocus();
              // 外部ページ用の独自JavaScriptハンドラーは登録しない。
            },
            shouldOverrideUrlLoading: (controller, action) async {
              final value = action.request.url?.toString();
              if (value == null) return NavigationActionPolicy.CANCEL;

              if (action.isForMainFrame) {
                if (!policy.allowsMainFrame(value)) {
                  if (_blockedMainFrameUrls.length >= 32) {
                    _blockedMainFrameUrls.clear();
                  }
                  _blockedMainFrameUrls.add(value);
                  debugPrint('[site-video-browser] main navigation blocked');
                  return NavigationActionPolicy.CANCEL;
                }
              } else if (!policy.allowsSubframe(value)) {
                return NavigationActionPolicy.CANCEL;
              }

              return NavigationActionPolicy.ALLOW;
            },
            onCreateWindow: (controller, action) async {
              if (!_popupNoticeShown) {
                _popupNoticeShown = true;
                debugPrint('[site-video-browser] popup blocked');
              }
              return false;
            },
            onPermissionRequest: (controller, request) async =>
                PermissionResponse(
                  resources: request.resources,
                  action: PermissionResponseAction.DENY,
                ),
            onDownloadStartRequest: (controller, request) async {
              _notice('この画面からのファイル保存には対応していません。');
            },
            onLoadStart: (controller, url) {
              if (!mounted) return;

              _playerFocusDocument++;
              _playerFocusTimer?.cancel();

              setState(() {
                _playerOnly = false;
                _progress = 0;
                _mainDocumentLoaded = false;
                _error = null;
              });

              _beginPlayerPresentation();
              _startAutomaticPlayerFocus();
            },
            onLoadStop: (controller, url) async {
              if (!mounted || url == null) return;
              if (policy.allowsMainFrame(url.toString()) && _error == null) {
                _mainDocumentLoaded = true;

                if (_automaticPlayerPresentation) {
                  _startAutomaticPlayerFocus();
                } else {
                  final selector = widget.playerSelector;
                  if (selector != null && !_playerOnly && !_playerFocusBusy) {
                    await _applyPlayerFocus(selector);
                  }
                }
              }
            },
            onProgressChanged: (controller, progress) {
              if (mounted) setState(() => _progress = progress);
            },
            onReceivedError: (controller, request, error) {
              if (!mounted) return;

              final requestUrl = request.url.toString();
              final blocked = _blockedMainFrameUrls.remove(requestUrl);
              final show = showSiteVideoBrowserLoadError(
                mainFrame: request.isForMainFrame == true,
                connectionAborted:
                    error.type == WebResourceErrorType.CONNECTION_ABORTED,
                pageLoaded: _mainDocumentLoaded,
                explicitlyBlocked: blocked,
              );

              if (!show) {
                debugPrint(
                  '[site-video-browser] non-fatal load event: '
                  '${error.type} ${error.description}',
                );
                return;
              }

              setState(() {
                _error = 'ページを読み込めませんでした：${error.description}';
              });
            },
            onReceivedHttpError: (controller, request, response) {
              if (request.isForMainFrame == true && mounted) {
                setState(() {
                  _error =
                      '掲載ページの取得に失敗しました：'
                      'HTTP ${response.statusCode}';
                });
              }
            },
            onEnterFullscreen: (controller) {
              if (mounted) setState(() => _fullscreen = true);
            },
            onExitFullscreen: (controller) {
              if (mounted) setState(() => _fullscreen = false);
            },
          ),
          if (_progress < 100 && !_playerOnly)
            Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(value: _progress / 100),
            ),
          if (_error != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                color: Colors.black87,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                      IconButton(
                        tooltip: '案内を閉じる',
                        onPressed: () => setState(() => _error = null),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handlePlayerKey);
    unawaited(_restoreWindowAfterDispose());
    _playerRevealDeadline?.cancel();
    _playerReveal.showPage();
    _playerFocusDocument++;
    _playerFocusTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final autoStarting =
        _automaticPlayerPresentation && !_prepared && _error == null;

    final content = _prepared
        ? _browser()
        : autoStarting
        ? const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(height: 16),
                Text('プレーヤーを準備しています…'),
              ],
            ),
          )
        : _consent();

    return PopScope<Object?>(
      canPop: _allowClose,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_closePlayer());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SitePlayerChrome(
          immersive: _immersivePlayer,
          pinned:
              _menuOpen ||
              _playerFocusBusy ||
              _windowChanging ||
              _iosActionBusy,
          // player-controls-top-only-v1
          top: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _playerToolbar(),
              if (_prepared && widget.verifySettings)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.55,
                  ),
                  child: SingleChildScrollView(
                    child: Material(
                      color: Colors.black87,
                      child: _playerVerificationControls(),
                    ),
                  ),
                ),
            ],
          ),
          bottom: const SizedBox.shrink(),
          child: content,
        ),
      ),
    );
  }
}
