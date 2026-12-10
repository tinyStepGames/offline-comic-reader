import 'dart:convert';

import 'site_player_focus.dart';

/// メインdocumentと、そのdocument内のopen Shadow DOMだけを診断する。
/// 子iframe内部、Cookie、HTML本文、要素のURLは収集しない。
String buildSitePlayerDomDiagnosticScript(String input) {
  final selector = checkedSitePlayerFocusSelector(input);

  return _template.replaceFirst('__SELECTOR__', jsonEncode(selector));
}

class SitePlayerDomDiagnostic {
  SitePlayerDomDiagnostic._(this.values);

  final Map<String, Object> values;

  factory SitePlayerDomDiagnostic.decode(Object? raw) {
    Object? value = raw;

    for (var i = 0; i < 2 && value is String; i++) {
      if (value.length > 32768) {
        throw const FormatException('診断応答が大きすぎます');
      }
      value = jsonDecode(value);
    }

    if (value is! Map) {
      throw const FormatException('診断応答が不正です');
    }

    final checked = <String, Object>{};

    for (final name in const [
      'selectorMatches',
      'iframeCount',
      'videoCount',
      'openShadowRoots',
      'shadowSelectorMatches',
      'shadowIframeCount',
      'shadowVideoCount',
      'visitedNodes',
      'viewportWidth',
    ]) {
      final item = value[name];
      if (item is! int || item < 0 || item > 1000000) {
        throw const FormatException('診断件数が不正です');
      }
      checked[name] = item;
    }

    for (final name in const ['truncated', 'mainFrame', 'selectorValid']) {
      final item = value[name];
      if (item is! bool) {
        throw const FormatException('診断状態が不正です');
      }
      checked[name] = item;
    }

    for (final name in const ['readyState', 'userAgent']) {
      final item = value[name];
      if (item is! String || item.length > 1024) {
        throw const FormatException('診断文字列が不正です');
      }
      checked[name] = item;
    }

    // 許可した項目以外は保持・表示しない。
    return SitePlayerDomDiagnostic._(Map<String, Object>.unmodifiable(checked));
  }

  String format({required String selector, required bool desktopMode}) {
    final json = const JsonEncoder.withIndent('  ').convert(values);

    return 'iOSサイトプレーヤー診断 v1\n'
        '表示モード: ${desktopMode ? 'PC向け表示' : '標準表示'}\n'
        '保存セレクター: $selector\n\n'
        '$json\n\n'
        'selectorMatches: メインdocument内の保存セレクター一致数\n'
        'iframeCount / videoCount: メインdocument内の要素数\n'
        'shadow*: open Shadow DOM内の件数\n'
        'truncated: 探索上限に達した場合true\n\n'
        '子iframe内部・closed Shadow DOMは診断対象外です。\n'
        'Cookie・HTML本文・動画URLは収集していません。\n'
        'この結果は再生成功を保証するものではありません。';
  }
}

const _template = r'''
(() => {
  const selector = __SELECTOR__;
  let selectorValid = true;

  function count(root, css) {
    try {
      return Math.min(root.querySelectorAll(css).length, 1000000);
    } catch (_) {
      selectorValid = false;
      return 0;
    }
  }

  const result = {
    selectorMatches: count(document, selector),
    iframeCount: count(document, 'iframe'),
    videoCount: count(document, 'video'),
    openShadowRoots: 0,
    shadowSelectorMatches: 0,
    shadowIframeCount: 0,
    shadowVideoCount: 0,
    visitedNodes: 0,
    viewportWidth: Math.max(0, Math.min(
      1000000, Math.round(window.innerWidth || 0)
    )),
    truncated: false,
    mainFrame: window === window.top,
    selectorValid: true,
    readyState: String(document.readyState).slice(0, 64),
    userAgent: String(navigator.userAgent).slice(0, 1024)
  };

  const roots = [document];

  for (let index = 0; index < roots.length; index++) {
    const root = roots[index];
    const walker = document.createTreeWalker(
      root, NodeFilter.SHOW_ELEMENT
    );

    let node;
    while ((node = walker.nextNode())) {
      if (result.visitedNodes >= 8000) {
        result.truncated = true;
        break;
      }

      result.visitedNodes++;

      if (node.shadowRoot) {
        if (roots.length >= 33) {
          result.truncated = true;
          continue;
        }

        const shadow = node.shadowRoot;
        roots.push(shadow);
        result.openShadowRoots++;
        result.shadowSelectorMatches += count(shadow, selector);
        result.shadowIframeCount += count(shadow, 'iframe');
        result.shadowVideoCount += count(shadow, 'video');
      }
    }

    if (result.visitedNodes >= 8000) break;
  }

  result.selectorValid = selectorValid;
  return JSON.stringify(result);
})()
''';
