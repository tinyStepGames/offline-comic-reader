import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOSサイトプレーヤーの間だけ、再生向け音声カテゴリを要求する。
/// WindowsなどではMethodChannelを呼び出さない。
class SitePlayerIosAudio {
  SitePlayerIosAudio({bool? ios, MethodChannel? channel})
    : _ios = ios ?? Platform.isIOS,
      _channel =
          channel ??
          const MethodChannel('offline_reader/site_player_ios_audio');

  static int _sequence = 0;

  final bool _ios;
  final MethodChannel _channel;
  final String _owner =
      '${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';

  Future<void> _tail = Future<void>.value();
  Future<void>? _closeFuture;
  bool _prepared = false;
  bool _closed = false;

  Future<void> _enqueue(Future<void> Function() operation) {
    final next = _tail.then((_) => operation());
    _tail = next;
    return next;
  }

  Future<void> prepare() => _enqueue(() async {
    if (!_ios || _closed || _prepared) return;

    try {
      _prepared =
          await _channel.invokeMethod<bool>('prepare', {'owner': _owner}) ==
          true;
    } catch (_) {
      // PiPの準備失敗だけで通常のサイト再生を停止しない。
      debugPrint('[site-player-ios-audio] prepare unavailable');
    }
  });

  Future<void> close() {
    _closed = true;

    return _closeFuture ??= _enqueue(() async {
      if (!_ios || !_prepared) return;

      try {
        await _channel.invokeMethod<bool>('release', {'owner': _owner});
        _prepared = false;
      } catch (_) {
        debugPrint('[site-player-ios-audio] restore failed');
      }
    });
  }
}
