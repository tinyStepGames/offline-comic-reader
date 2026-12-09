import 'dart:io';

import 'package:flutter/services.dart';

/// 同じセッション内の全画面操作を直列化し、終了時に元の状態へ戻す。
/// Windows以外ではウィンドウ操作を行わない。
class SitePlayerWindow {
  SitePlayerWindow({bool? windows, MethodChannel? channel})
    : _windows = windows ?? Platform.isWindows,
      _channel =
          channel ?? const MethodChannel('offline_reader/site_player_window');

  final bool _windows;
  final MethodChannel _channel;

  Future<void> _tail = Future<void>.value();
  bool? _originalFullscreen;
  bool _active = false;
  bool _closed = false;
  Future<void>? _closeFuture;

  bool get supported => _windows;
  bool get active => _active;

  Future<void> _enqueue(Future<void> Function() operation) {
    final next = _tail.then(
      (_) => operation(),
      onError: (Object _, StackTrace __) => operation(),
    );
    _tail = next;
    return next;
  }

  Future<void> _set(bool value) async {
    final result = await _channel.invokeMethod<bool>('setFullscreen', value);
    if (result != true) {
      throw StateError('Windowsの全画面状態を変更できませんでした');
    }
    _active = value;
  }

  Future<void> enter() => _enqueue(() async {
    if (!_windows || _closed) return;

    _originalFullscreen ??=
        await _channel.invokeMethod<bool>('isFullscreen') ?? false;

    // 状態確認中に画面が閉じられた場合は、全画面に入らない。
    if (_closed) return;
    await _set(true);
  });

  Future<void> exit() => _enqueue(() async {
    if (!_windows || _closed || _originalFullscreen == null) return;
    await _set(false);
  });

  Future<void> close() {
    _closed = true;

    return _closeFuture ??= _enqueue(() async {
      final original = _originalFullscreen;
      if (!_windows || original == null) return;
      await _set(original);
    });
  }
}
