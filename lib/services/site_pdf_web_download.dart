import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'local_pdf_progress.dart';

// site-pdf-webview-download-v1

const sitePdfWebDownloadMaxBytes = 256 * 1024 * 1024;

class SitePdfWebDownloadException implements Exception {
  const SitePdfWebDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SitePdfWebDownloadSnapshot {
  const SitePdfWebDownloadSnapshot({
    required this.state,
    required this.received,
    required this.total,
    required this.code,
    this.path,
  });

  final String state;
  final int received;
  final int total;
  final String code;
  final String? path;

  factory SitePdfWebDownloadSnapshot.parse(Object? raw) {
    if (raw is! Map) {
      throw const SitePdfWebDownloadException('ダウンロード状態を取得できませんでした。');
    }

    const states = {
      'idle',
      'armed',
      'downloading',
      'completed',
      'failed',
      'cancelled',
    };

    final state = raw['state'];

    if (state is! String || !states.contains(state)) {
      throw const SitePdfWebDownloadException('ダウンロード状態を確認できませんでした。');
    }

    const codes = {
      '',
      'timeout',
      'too-large',
      'state',
      'interrupted',
      'source',
      'operation',
      'target',
      'mime',
      'file',
    };

    final rawCode = raw['code'];
    final code = rawCode is String && codes.contains(rawCode)
        ? rawCode
        : 'state';

    final received = raw['received'];
    final total = raw['total'];
    final path = raw['path'];

    return SitePdfWebDownloadSnapshot(
      state: state,
      received: received is int && received >= 0 ? received : 0,
      total: total is int && total >= -1 ? total : -1,
      code: code,
      path:
          state == 'completed' &&
              path is String &&
              path.isNotEmpty &&
              path.length <= 32768
          ? path
          : null,
    );
  }
}

String _failureMessage(String code) {
  switch (code) {
    case 'timeout':
      return '受け取りの待機時間または保存時間を超えました。'
          '自動再試行は行っていません。';
    case 'too-large':
      return 'PDFが受け取り上限の256MiBを超えたため中止しました。';
    case 'target':
      return '確認済みのPDFホストまたはサイト内Blob以外の'
          'ダウンロードだったため、受け取りを停止しました。';
    case 'mime':
      return 'PDF以外のダウンロードだったため、受け取りを停止しました。';
    case 'source':
      return 'サイトのPDF閲覧画面からのダウンロードであることを'
          '確認できませんでした。';
    case 'file':
      return 'アプリ専用フォルダーにPDFを保存できませんでした。';
    case 'interrupted':
      return 'WebViewのダウンロードが中断されました。'
          '通信状態やサイトの案内を確認してください。';
    default:
      return 'WebViewのダウンロードを完了できませんでした。'
          'サイト表示はそのまま利用できます。';
  }
}

class SitePdfWebDownloadSession {
  SitePdfWebDownloadSession({required String viewId})
    : _ios = false,
      _channel = MethodChannel(
        'offline_comic_reader/site_pdf_download/$viewId',
      );

  SitePdfWebDownloadSession.ios({required String viewId})
    : _ios = true,
      _channel = MethodChannel(
        'com.pichillilorenzo/flutter_inappwebview_$viewId',
      );

  final bool _ios;
  final MethodChannel _channel;

  String _method(String name) =>
      _ios ? 'ocrSitePdf${name[0].toUpperCase()}${name.substring(1)}' : name;
  bool _cancelled = false;
  bool _used = false;

  Future<void> cancel() async {
    _cancelled = true;

    try {
      await _channel.invokeMethod<void>(_method('cancel'));
    } catch (_) {
      // 画面破棄後など、ネイティブ側が既にない場合も終了扱い。
    }
  }

  void _checkCancelled() {
    if (_cancelled) {
      throw const SitePdfWebDownloadException('PDFの受け取りを中止しました。');
    }
  }

  Future<File> receive({
    required Directory directory,
    void Function(SitePdfWebDownloadSnapshot snapshot)? onSnapshot,
  }) async {
    if (_used) {
      throw const SitePdfWebDownloadException('この受け取りセッションは使用済みです。');
    }

    _used = true;
    _checkCancelled();

    try {
      await directory.create(recursive: true);
      final canonicalDirectory = await directory.resolveSymbolicLinks();

      _checkCancelled();

      await _channel.invokeMethod<void>(_method('arm'), {
        'directory': canonicalDirectory,
      });

      final clock = Stopwatch()..start();

      while (clock.elapsed < const Duration(minutes: 12)) {
        _checkCancelled();

        final raw = await _channel.invokeMethod<Object?>(_method('snapshot'));
        final snapshot = SitePdfWebDownloadSnapshot.parse(raw);

        _checkCancelled();
        onSnapshot?.call(snapshot);
        _checkCancelled();

        if (snapshot.received > sitePdfWebDownloadMaxBytes ||
            snapshot.total > sitePdfWebDownloadMaxBytes) {
          throw const SitePdfWebDownloadException('PDFが受け取り上限の256MiBを超えています。');
        }

        switch (snapshot.state) {
          case 'completed':
            final path = snapshot.path;

            if (path == null) {
              throw const SitePdfWebDownloadException(
                '保存完了したPDFの場所を確認できませんでした。',
              );
            }

            return await _accept(File(path), Directory(canonicalDirectory));
          case 'failed':
            throw SitePdfWebDownloadException(_failureMessage(snapshot.code));
          case 'cancelled':
            throw const SitePdfWebDownloadException('PDFの受け取りを中止しました。');
          case 'idle':
            throw const SitePdfWebDownloadException('ダウンロードの待機が開始されていません。');
          default:
            break;
        }

        await Future<void>.delayed(const Duration(milliseconds: 400));
      }

      throw const SitePdfWebDownloadException('PDFの受け取り時間を超えました。自動再試行はしません。');
    } on MissingPluginException {
      throw const SitePdfWebDownloadException(
        'この端末のダウンロード受信処理が見つかりません。'
        'アプリを完全終了し、ビルドし直してください。',
      );
    } on PlatformException catch (error) {
      if (error.code == 'source') {
        throw const SitePdfWebDownloadException('サイトのPDF閲覧画面が開いてから開始してください。');
      }

      if (error.code == 'busy') {
        throw const SitePdfWebDownloadException('別の受け取り処理が実行中です。');
      }

      throw const SitePdfWebDownloadException(
        'WebViewのダウンロード受信を開始できませんでした。'
        '対応OS・WebView・保存先を確認してください。',
      );
    } finally {
      await cancel();
    }
  }

  Future<File> _accept(File file, Directory directory) async {
    _checkCancelled();

    final root = p.normalize(await directory.resolveSymbolicLinks());
    final actual = p.normalize(await file.resolveSymbolicLinks());

    // ネイティブが予約した、専用ディレクトリー直下の一時ファイルだけ。
    if (!p.equals(p.dirname(actual), root) ||
        p.extension(actual).toLowerCase() != '.tmp' ||
        !p.basename(actual).toLowerCase().startsWith('ocr')) {
      throw const SitePdfWebDownloadException('アプリのダウンロード用ファイルではありません。');
    }

    final source = File(actual);
    final stat = await source.stat();

    if (stat.type != FileSystemEntityType.file ||
        stat.size < 8 ||
        stat.size > sitePdfWebDownloadMaxBytes) {
      throw const SitePdfWebDownloadException('保存したPDFのサイズを確認できませんでした。');
    }

    final handle = await source.open();

    try {
      if (!hasLocalPdfHeader(await handle.read(1024))) {
        throw const SitePdfWebDownloadException(
          '保存したファイルをPDFとして確認できませんでした。'
          'HTMLやエラーページはリーダーへ渡しません。',
        );
      }
    } finally {
      await handle.close();
    }

    _checkCancelled();

    // 内容から安定した保存名を作り、同じPDFの位置保存を再利用する。
    final digest = await sha256.bind(source.openRead()).first;

    _checkCancelled();

    final completed = Directory(p.join(root, 'completed'));
    await completed.create(recursive: true);

    final destination = File(p.join(completed.path, '$digest.pdf'));

    if (await destination.exists()) {
      final existingDigest = await sha256.bind(destination.openRead()).first;

      _checkCancelled();

      if (existingDigest == digest) {
        await source.delete();
        return destination;
      }

      await destination.delete();
    }

    _checkCancelled();

    return source.rename(destination.path);
  }
}
