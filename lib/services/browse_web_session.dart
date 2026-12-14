import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'html_probe.dart';

String browseSessionOrigin(String input) => htmlProbeUri(input).origin;

String browseSessionStorageName(String input) {
  return sha256.convert(utf8.encode(browseSessionOrigin(input))).toString();
}

/// 同じ取得元の環境を再利用する。
/// 作成に失敗したFutureは保持せず、次回の手動再試行を可能にする。
class BrowseSessionPool<T extends Object> {
  BrowseSessionPool(this.create);

  final Future<T> Function(String origin) create;
  final Map<String, Future<T>> _pending = {};

  Future<T> get(String input) async {
    final origin = browseSessionOrigin(input);
    final existing = _pending[origin];

    if (existing != null) return existing;

    final future = Future<T>.sync(() => create(origin));
    _pending[origin] = future;

    try {
      return await future;
    } catch (_) {
      if (identical(_pending[origin], future)) {
        _pending.remove(origin);
      }
      rethrow;
    }
  }
}

/// Windows通常閲覧専用。
/// 動画・ダウンロード・要素検査の既存保存領域とは分離する。
class BrowseWebSession {
  static final _pool = BrowseSessionPool<WebViewEnvironment>(_create);

  static Future<WebViewEnvironment> environmentFor(String origin) {
    if (!Platform.isWindows) {
      throw UnsupportedError('この閲覧セッションはWindows専用です');
    }

    return _pool.get(origin);
  }

  static Future<WebViewEnvironment> _create(String origin) async {
    final version = await WebViewEnvironment.getAvailableVersion();

    if (version == null) {
      throw StateError('Microsoft Edge WebView2 Runtimeが必要です');
    }

    final support = await getApplicationSupportDirectory();
    final directory = p.join(
      support.path,
      'rule-browse-sessions',
      browseSessionStorageName(origin),
    );

    await Directory(directory).create(recursive: true);

    return WebViewEnvironment.create(
      settings: WebViewEnvironmentSettings(userDataFolder: directory),
    );
  }

  static Future<void> clearCookies(String origin) async {
    final environment = await environmentFor(origin);

    await CookieManager.instance(
      webViewEnvironment: environment,
    ).deleteAllCookies();
  }
}
