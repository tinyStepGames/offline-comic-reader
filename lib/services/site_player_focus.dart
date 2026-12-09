import 'dart:convert';

String checkedSitePlayerFocusSelector(String input) {
  final selector = input.trim();

  if (selector.isEmpty ||
      selector.length > 512 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(selector)) {
    throw const FormatException('CSSセレクターを改行なしの1〜512文字で入力してください。');
  }

  return selector;
}

class SitePlayerFocusResult {
  const SitePlayerFocusResult({
    required this.ok,
    required this.focused,
    required this.reason,
    this.count,
  });

  final bool ok;
  final bool focused;
  final String reason;
  final int? count;

  factory SitePlayerFocusResult.decode(Object? raw) {
    Object? value = raw;

    for (var i = 0; i < 2 && value is String; i++) {
      if (value.length > 4096) {
        throw const FormatException('表示切り替えの応答が大きすぎます');
      }
      value = jsonDecode(value);
    }

    if (value is! Map ||
        value['ok'] is! bool ||
        value['focused'] is! bool ||
        value['reason'] is! String) {
      throw const FormatException('表示切り替えの応答が不正です');
    }

    final count = value['count'];
    if (count != null && (count is! int || count < 0 || count > 1000000)) {
      throw const FormatException('要素数の応答が不正です');
    }

    return SitePlayerFocusResult(
      ok: value['ok'] as bool,
      focused: value['focused'] as bool,
      reason: value['reason'] as String,
      count: count as int?,
    );
  }

  String get message => switch (reason) {
    'focused' => 'プレーヤーのみ表示に切り替えました。',
    'restored' => 'ページ全体の表示に戻しました。',
    'count' =>
      '対象が${count ?? 0}件でした。'
          '本編のiframeまたはvideoが1件になるように指定してください。',
    'selector' => 'CSSセレクターの書き方を確認してください。',
    'type' => 'iframeまたはvideo要素そのものを指定してください。',
    'invisible' =>
      '対象がまだ表示されていません。'
          'ページ全体でプレーヤーを表示してからお試しください。',
    'fullscreen' => 'サイト側の全画面表示を終了してから切り替えてください。',
    'layout' =>
      'このページでは領域を画面いっぱいに配置できませんでした。'
          'ページ全体の表示に戻しています。',
    'unavailable' => 'ページの表示を切り替えられませんでした。',
    _ => '表示状態を確認しました。',
  };
}

String buildSitePlayerFocusScript(String input) {
  final selector = checkedSitePlayerFocusSelector(input);

  // セレクターはコードとして連結せず、JSON文字列として埋め込む。
  return _sitePlayerFocusTemplate.replaceFirst(
    '__OCR_SELECTOR_JSON__',
    jsonEncode(selector),
  );
}

const _sitePlayerFocusTemplate = r'''
(() => {
  const key = '__ocrSitePlayerFocusV1';
  const selector = __OCR_SELECTOR_JSON__;

  function focused() {
    const state = window[key];
    return !!(state && state.target && state.target.isConnected);
  }

  function reply(ok, reason, count) {
    return JSON.stringify({
      ok,
      focused: focused(),
      reason,
      ...(count === undefined ? {} : {count})
    });
  }

  if (!document.body || !document.documentElement) {
    return reply(false, 'unavailable');
  }

  if (document.fullscreenElement) {
    return reply(false, 'fullscreen');
  }

  let matches;
  try {
    matches = document.querySelectorAll(selector);
  } catch (_) {
    return reply(false, 'selector');
  }

  if (matches.length !== 1) {
    return reply(false, 'count', Math.min(matches.length, 1000000));
  }

  const target = matches[0];

  if (target.tagName !== 'IFRAME' && target.tagName !== 'VIDEO') {
    return reply(false, 'type');
  }

  const before = target.getBoundingClientRect();
  const computed = getComputedStyle(target);

  if (before.width < 1 || before.height < 1 ||
      computed.display === 'none' ||
      computed.visibility === 'hidden') {
    return reply(false, 'invisible');
  }

  const previous = window[key];
  if (previous && typeof previous.restore === 'function') {
    previous.restore();
  }

  const marker = 'data-ocr-player-focus-' +
    Date.now().toString(36) +
    Math.random().toString(36).slice(2);

  // ocr-focus-inline-layout-v2
  const marked = [];
  const savedInlineStyles = [];
  const savedInlineElements = new Set();
  const oldX = window.scrollX;
  const oldY = window.scrollY;
  const style = document.createElement('style');

  let observer = null;
  let restored = false;
  let resizeHandler = null;

  function setImportantStyles(element, properties) {
    if (!savedInlineElements.has(element)) {
      savedInlineElements.add(element);
      savedInlineStyles.push({
        element,
        previous: element.getAttribute('style')
      });
    }

    for (const [name, value] of Object.entries(properties)) {
      element.style.setProperty(name, value, 'important');
    }
  }

  function fitTargetToViewport() {
    if (restored || !target.isConnected) return;

    setImportantStyles(target, {
      'width': Math.max(1, window.innerWidth) + 'px',
      'height': Math.max(1, window.innerHeight) + 'px'
    });
  }

  function mark(element, value) {
    marked.push({
      element,
      previous: element.getAttribute(marker)
    });
    element.setAttribute(marker, value);
  }

  function restore() {
    if (restored) return;
    restored = true;

    if (observer) observer.disconnect();

    if (resizeHandler) {
      window.removeEventListener('resize', resizeHandler);
      resizeHandler = null;
    }

    if (style.parentNode) style.parentNode.removeChild(style);

    for (let i = savedInlineStyles.length - 1; i >= 0; i--) {
      const item = savedInlineStyles[i];

      if (item.previous === null) {
        item.element.removeAttribute('style');
      } else {
        item.element.setAttribute('style', item.previous);
      }
    }

    for (const item of marked) {
      if (item.previous === null) {
        item.element.removeAttribute(marker);
      } else {
        item.element.setAttribute(marker, item.previous);
      }
    }

    if (window[key] && window[key].restore === restore) {
      delete window[key];
    }

    window.scrollTo(oldX, oldY);
  }

  try {
    mark(target, 'target');

    for (let node = target.parentElement; node; node = node.parentElement) {
      mark(node, 'ancestor');
    }

    const targetRule = '[' + marker + '="target"]';
    const ancestorRule = '[' + marker + '="ancestor"]';

    style.textContent = `
      html, body {
        overflow: hidden !important;
        background-color: #000 !important;
      }

      body * {
        visibility: hidden !important;
        pointer-events: none !important;
      }

      ${ancestorRule} {
        transform: none !important;
        filter: none !important;
        perspective: none !important;
        contain: none !important;
        content-visibility: visible !important;
        overflow: visible !important;
        clip: auto !important;
        clip-path: none !important;
        opacity: 1 !important;
        isolation: auto !important;
        z-index: auto !important;
      }

      ${targetRule},
      ${targetRule} * {
        visibility: visible !important;
        pointer-events: auto !important;
      }

      ${targetRule} {
        display: block !important;
        position: fixed !important;
        top: 0 !important;
        left: 0 !important;
        right: auto !important;
        bottom: auto !important;
        width: 100vw !important;
        height: 100vh !important;
        min-width: 0 !important;
        min-height: 0 !important;
        max-width: none !important;
        max-height: none !important;
        margin: 0 !important;
        padding: 0 !important;
        border: 0 !important;
        box-sizing: border-box !important;
        transform: none !important;
        z-index: 2147483647 !important;
        background-color: #000 !important;
        object-fit: contain !important;
      }
    `;

    (document.head || document.documentElement).appendChild(style);

    // iframe自体の移動・再生成やsrc変更は行わない。
    // 親要素が固定配置の基準やクリッピング領域になる条件を解除する。
    for (let node = target.parentElement; node; node = node.parentElement) {
      setImportantStyles(node, {
        'transform': 'none',
        'translate': 'none',
        'rotate': 'none',
        'scale': 'none',
        'filter': 'none',
        'backdrop-filter': 'none',
        '-webkit-backdrop-filter': 'none',
        'perspective': 'none',
        'contain': 'none',
        'container-type': 'normal',
        'content-visibility': 'visible',
        'will-change': 'auto',
        'overflow-x': 'visible',
        'overflow-y': 'visible',
        'clip': 'auto',
        'clip-path': 'none',
        'mask-image': 'none',
        '-webkit-mask-image': 'none',
        'opacity': '1',
        'isolation': 'auto',
        'z-index': 'auto',
        'zoom': '1',
        'animation-name': 'none',
        'transition-property': 'none'
      });
    }

    for (const root of [document.documentElement, document.body]) {
      setImportantStyles(root, {
        'overflow-x': 'hidden',
        'overflow-y': 'hidden',
        'background-color': '#000'
      });
    }

    // サイト側の詳細度が高いCSSや既存のinline指定より優先させる。
    setImportantStyles(target, {
      'display': 'block',
      'visibility': 'visible',
      'pointer-events': 'auto',
      'position': 'fixed',
      'top': '0px',
      'left': '0px',
      'right': 'auto',
      'bottom': 'auto',
      'min-width': '0px',
      'min-height': '0px',
      'max-width': 'none',
      'max-height': 'none',
      'margin-top': '0px',
      'margin-right': '0px',
      'margin-bottom': '0px',
      'margin-left': '0px',
      'padding-top': '0px',
      'padding-right': '0px',
      'padding-bottom': '0px',
      'padding-left': '0px',
      'border-top-width': '0px',
      'border-right-width': '0px',
      'border-bottom-width': '0px',
      'border-left-width': '0px',
      'box-sizing': 'border-box',
      'transform': 'none',
      'translate': 'none',
      'rotate': 'none',
      'scale': 'none',
      'filter': 'none',
      'perspective': 'none',
      'clip': 'auto',
      'clip-path': 'none',
      'opacity': '1',
      'zoom': '1',
      'z-index': '2147483647',
      'background-color': '#000',
      'object-fit': 'contain',
      'animation-name': 'none',
      'transition-property': 'none'
    });

    fitTargetToViewport();

    resizeHandler = () => fitTargetToViewport();
    window.addEventListener('resize', resizeHandler);

    window[key] = {target, restore};

    // 参照を移動したり、iframeのsrcを書き換えたりしない。
    // 配置できなければ自分の変更だけを戻す。
    const rect = target.getBoundingClientRect();
    const after = getComputedStyle(target);

    if (!style.sheet ||
        after.position !== 'fixed' ||
        after.visibility !== 'visible' ||
        Math.abs(rect.left) > 3 ||
        Math.abs(rect.top) > 3 ||
        Math.abs(rect.width - window.innerWidth) > 4 ||
        Math.abs(rect.height - window.innerHeight) > 4) {
      restore();
      return reply(false, 'layout');
    }

    observer = new MutationObserver(() => {
      if (!target.isConnected) restore();
    });

    observer.observe(document.documentElement, {
      childList: true,
      subtree: true
    });

    return reply(true, 'focused');
  } catch (_) {
    restore();
    return reply(false, 'unavailable');
  }
})()
''';

const sitePlayerFocusRestoreScript = r'''
(() => {
  const key = '__ocrSitePlayerFocusV1';
  const state = window[key];

  if (state && typeof state.restore === 'function') {
    state.restore();
  }

  return JSON.stringify({
    ok: !window[key],
    focused: !!window[key],
    reason: 'restored'
  });
})()
''';

const sitePlayerFocusStatusScript = r'''
(() => {
  const key = '__ocrSitePlayerFocusV1';
  let state = window[key];

  if (state && (!state.target || !state.target.isConnected)) {
    if (typeof state.restore === 'function') state.restore();
    state = window[key];
  }

  return JSON.stringify({
    ok: true,
    focused: !!(state && state.target && state.target.isConnected),
    reason: 'status'
  });
})()
''';

/// 選択対象と現在のフォーカス対象が一致し、配置できているかを再確認する。
/// 動画のバッファ完了・音声・実際の再生成功を判定するものではない。
String buildSitePlayerFocusReadinessScript(String input) {
  final selector = checkedSitePlayerFocusSelector(input);

  return _sitePlayerFocusReadinessTemplate.replaceFirst(
    '__OCR_SELECTOR_JSON__',
    jsonEncode(selector),
  );
}

const _sitePlayerFocusReadinessTemplate = r'''
(() => {
  const selector = __OCR_SELECTOR_JSON__;

  function reply(ok, focused, reason, count) {
    return JSON.stringify({
      ok,
      focused,
      reason,
      ...(count === undefined ? {} : {count})
    });
  }

  let matches;

  try {
    matches = document.querySelectorAll(selector);
  } catch (_) {
    return reply(false, false, 'selector');
  }

  if (matches.length !== 1) {
    return reply(false, false, 'count',
      Math.min(matches.length, 1000000));
  }

  const state = window.__ocrSitePlayerFocusV1;
  const target = matches[0];

  if (!state || state.target !== target || !target.isConnected) {
    return reply(false, false, 'unavailable');
  }

  const rect = target.getBoundingClientRect();
  const computed = getComputedStyle(target);

  if (computed.display === 'none' ||
      computed.visibility !== 'visible' ||
      computed.position !== 'fixed' ||
      Math.abs(rect.left) > 3 ||
      Math.abs(rect.top) > 3 ||
      Math.abs(rect.width - window.innerWidth) > 4 ||
      Math.abs(rect.height - window.innerHeight) > 4) {
    return reply(false, false, 'layout');
  }

  return reply(true, true, 'focused');
})()
''';
