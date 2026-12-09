import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'services/html_probe.dart';
import 'services/video_download_engine.dart';
import 'services/video_playback_speed.dart';
import 'services/video_preview_diagnostic.dart';
import 'video_speed_button.dart';

/// 明示的な再生テスト。履歴・再生位置・動画ファイルは保存しない。
class VideoPlaybackPage extends StatefulWidget {
  const VideoPlaybackPage({super.key, required this.url});

  final Uri url;

  @override
  State<VideoPlaybackPage> createState() => _VideoPlaybackPageState();
}

class _VideoPlaybackPageState extends State<VideoPlaybackPage> {
  Player? _player;
  VideoController? _controller;
  StreamSubscription<String>? _errors;

  VideoDownloadHttp? _diagnosticHttp;
  CancelToken? _diagnosticToken;

  bool _loading = true;
  bool _diagnosing = false;
  double _rate = VideoPlaybackSpeed.rate;
  String? _error;
  String _diagnostic = '';

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  void _fail(Object error) {
    if (!mounted) return;

    setState(() {
      _loading = false;
      _error = videoPreviewFailure(error);
    });
  }

  Future<void> _changeRate(double value) async {
    VideoPlaybackSpeed.validate(value);
    final player = _player;

    if (_loading || _error != null || player == null) {
      throw StateError('現在は再生速度を変更できません');
    }

    await player.setRate(value).timeout(const Duration(seconds: 10));
    if (!mounted || _error != null) return;

    VideoPlaybackSpeed.remember(value);
    setState(() => _rate = value);
  }

  Future<void> _prepare() async {
    try {
      final url = htmlProbeUri(widget.url.toString());

      MediaKit.ensureInitialized();

      final player = Player();
      _player = player;
      _errors = player.stream.error.listen(_fail, onError: _fail);
      _controller = VideoController(player);

      await player
          .open(Media(url.toString()), play: false)
          .timeout(const Duration(seconds: 40));

      if (!mounted || _error != null) return;

      final rate = VideoPlaybackSpeed.rate;
      await player.setRate(rate).timeout(const Duration(seconds: 10));

      if (!mounted || _error != null) return;

      setState(() {
        _rate = rate;
        _loading = false;
      });
    } catch (error) {
      _fail(error);
    }
  }

  Future<bool> _confirm({
    required String title,
    required String message,
  }) async {
    if (!mounted) return false;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('確認する'),
          ),
        ],
      ),
    );

    return mounted && result == true;
  }

  Future<void> _diagnose() async {
    if (_diagnosing) return;

    // 確認ダイアログ中の連打も防ぐ。
    setState(() => _diagnosing = true);

    VideoDownloadHttp? http;
    CancelToken? token;

    try {
      final confirmed = await _confirm(
        title: '候補URLの通信・形式を確認',
        message:
            '接続先：${widget.url.origin}\n\n'
            '候補URLへ追加の通信を行います。'
            'MP4の先頭、または最大2MiBのプレイリストを確認します。\n\n'
            '動画ファイルの保存やHLSの映像断片の取得は行いません。'
            'Cookie・認証ヘッダー・Refererは追加しません。\n\n'
            'この操作は通信を伴いますが、設定や履歴は保存しません。',
      );

      if (!confirmed || !mounted) return;

      setState(() => _diagnostic = '応答を確認しています…');

      token = CancelToken();
      _diagnosticToken = token;
      final activeToken = token;

      http = VideoDownloadHttp(
        allowedOrigins: [widget.url.origin],
        approveOrigin: (origin) async {
          if (!mounted || activeToken.isCancelled) return false;

          final approved = await _confirm(
            title: '転送先への通信確認',
            message:
                '次の取得元への転送が指定されました。\n\n'
                '$origin\n\n'
                'この診断での通信を許可しますか？'
                'サイトの保存済み許可元は変更しません。',
          );

          return approved && !activeToken.isCancelled;
        },
      );
      _diagnosticHttp = http;

      final result = await http
          .inspect(widget.url, activeToken)
          .timeout(
            const Duration(seconds: 60),
            onTimeout: () {
              activeToken.cancel('診断の時間上限');
              throw TimeoutException('diagnostic timeout');
            },
          );

      if (!mounted || activeToken.isCancelled) return;

      setState(() {
        _diagnostic = videoPreviewInspectionSummary(result);
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _diagnostic = videoPreviewFailure(error);
        });
      }
    } finally {
      http?.close();

      if (identical(_diagnosticHttp, http)) {
        _diagnosticHttp = null;
      }
      if (identical(_diagnosticToken, token)) {
        _diagnosticToken = null;
      }

      if (mounted) setState(() => _diagnosing = false);
    }
  }

  Future<void> _release() async {
    try {
      await _errors?.cancel();
      await _player?.dispose();
    } catch (_) {
      // ネイティブプレーヤーの例外にURLが含まれる可能性があるため、
      // 例外本文をログへ出さない。
      debugPrint('[video-preview] player release failed');
    }
  }

  @override
  void dispose() {
    _diagnosticToken?.cancel('再生テストを終了');
    _diagnosticHttp?.close();
    unawaited(_release());
    super.dispose();
  }

  Widget _failureBody() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
      const SizedBox(height: 16),
      Text('候補の取得元：${widget.url.origin}'),
      const SizedBox(height: 8),
      const Text(
        'WebView内で再生できても、URLだけを渡す'
        'アプリ内プレーヤーで再生できるとは限りません。\n'
        'URLのクエリは、トークンを含む可能性があるため表示していません。',
      ),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        key: const ValueKey('video-preview-diagnose'),
        onPressed: _diagnosing ? null : _diagnose,
        icon: const Icon(Icons.troubleshoot),
        label: Text(_diagnosing ? '確認中…' : '通信・形式を確認'),
      ),
      const SizedBox(height: 12),
      SelectableText(
        _diagnostic,
        key: const ValueKey('video-preview-diagnostic-result'),
      ),
      const SizedBox(height: 16),
      const Text(
        'HTTP 401・403などが返る場合は、'
        'アクセス条件を回避せず、その結果を確認します。',
        style: TextStyle(color: Colors.white60),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('動画再生テスト'),
        actions: [
          VideoSpeedButton(
            rate: _rate,
            enabled: !_loading && _error == null && _player != null,
            onChanged: _changeRate,
          ),
        ],
      ),
      body: _error != null
          ? _failureBody()
          : Stack(
              fit: StackFit.expand,
              children: [
                if (controller != null)
                  AbsorbPointer(
                    absorbing: _loading,
                    child: Video(controller: controller),
                  ),
                if (_loading) const Center(child: CircularProgressIndicator()),
              ],
            ),
    );
  }
}
