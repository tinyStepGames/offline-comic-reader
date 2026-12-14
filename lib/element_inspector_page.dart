import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'services/inspector_navigation_policy.dart';
import 'inspector_operation_bar.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'services/html_probe.dart';
import 'services/pdftoshokan_link_capture.dart';
import 'services/selector_check.dart';
import 'inspector_dom_tree.dart';
import 'inspector_tabs.dart';
import 'inspector_copyable_text.dart';
import 'inspector_selector_editor.dart';
import 'services/computed_background_capture.dart';

class VisualPick {
  const VisualPick({
    required this.page,
    required this.selector,
    required this.mode,
    required this.attribute,
  });

  final HtmlProbePage page;
  final String selector;
  final HtmlValueMode mode;
  final String attribute;
}

/// 外部ページにネイティブ操作のハンドラーを公開しない。
/// アプリから選択結果だけを読み取る。
final _pickerScript =
    r'''
(() => {
  if (window.__ocrPicker) return;
  let enabled = false;
  let selected = null;
  let sequence = 0;
  let snapshot = null;
  let marked = [];
  let overlayHost = null;
  let overlayRoot = null;
  let overlayFrame = 0;
  let overlayObserver = null;
  let scopeSelector = '';
  let fieldKey = '';

  const scopeGroups = () => scopeSelector
    ? [...document.querySelectorAll(scopeSelector)]
    : [];

  const scopedNodes = selector => {
    if (!scopeSelector) return [...document.querySelectorAll(selector)];
    const result = [];
    for (const group of scopeGroups()) {
      if (!selector) result.push(group);
      else result.push(...group.querySelectorAll(selector));
    }
    return [...new Set(result)];
  };

  const scopeOf = el => {
    if (!scopeSelector) return null;
    for (let node = el; node; node = node.parentElement) {
      if (node.matches(scopeSelector)) return node;
    }
    return null;
  };

  const overlayStyle = (el, values) => {
    for (const [key, value] of Object.entries(values)) {
      el.style.setProperty(key, value, 'important');
    }
  };

  const ensureOverlay = () => {
    if (overlayHost && overlayHost.isConnected) return;

    overlayHost = document.createElement('ocr-picker-overlay');
    overlayHost.setAttribute('data-ocr-picker-overlay', '');
    overlayHost.setAttribute('aria-hidden', 'true');

    overlayStyle(overlayHost, {
      'all': 'initial',
      'display': 'block',
      'position': 'fixed',
      'top': '0',
      'left': '0',
      'width': '100vw',
      'height': '100vh',
      'margin': '0',
      'padding': '0',
      'border': '0',
      'background': 'transparent',
      'pointer-events': 'none',
      'z-index': '2147483647',
      'overflow': 'hidden',
      'contain': 'strict'
    });

    overlayRoot = overlayHost.attachShadow({mode: 'closed'});
    document.documentElement.appendChild(overlayHost);
  };

  const paintOverlay = () => {
    overlayFrame = 0;

    const targets = marked.filter(el => el && el.isConnected);
    if (!targets.length) {
      if (overlayHost) overlayHost.remove();
      overlayHost = null;
      overlayRoot = null;
      return;
    }

    ensureOverlay();

    const fragment = document.createDocumentFragment();
    const viewportWidth = window.innerWidth;
    const viewportHeight = window.innerHeight;
    let painted = 0;

    // 選択要素を最後に描き、ほかの一致箇所より見やすくする。
    const ordered = [
      ...targets.filter(el => el !== selected),
      ...targets.filter(el => el === selected)
    ];

    for (const el of ordered) {
      const active = el === selected;

      for (const rect of [...el.getClientRects()].slice(0, 10)) {
        if (painted >= 400) break;

        const left = Math.max(0, rect.left);
        const top = Math.max(0, rect.top);
        const right = Math.min(viewportWidth, rect.right);
        const bottom = Math.min(viewportHeight, rect.bottom);

        if (right <= left || bottom <= top) continue;

        const box = document.createElement('div');

        overlayStyle(box, {
          'position': 'absolute',
          'box-sizing': 'border-box',
          'left': left + 'px',
          'top': top + 'px',
          'width': (right - left) + 'px',
          'height': (bottom - top) + 'px',
          'margin': '0',
          'padding': '0',
          'pointer-events': 'none',
          'background': active
            ? 'rgba(0, 160, 255, 0.22)'
            : 'rgba(0, 190, 255, 0.06)',
          'border': active
            ? '2px solid rgba(0, 175, 255, 0.98)'
            : '1px solid rgba(0, 190, 255, 0.7)',
          'box-shadow': active
            ? '0 0 0 1px rgba(0, 0, 0, 0.6)'
            : 'none',
          'border-radius': '2px'
        });

        fragment.appendChild(box);
        painted++;
      }

      if (painted >= 400) break;
    }

    overlayRoot.replaceChildren(fragment);
  };

  const scheduleOverlay = () => {
    if (!marked.length || overlayFrame) return;
    overlayFrame = requestAnimationFrame(paintOverlay);
  };

  window.addEventListener('scroll', scheduleOverlay, true);
  window.addEventListener('resize', scheduleOverlay);
  document.addEventListener('load', scheduleOverlay, true);

  const restore = () => {
    if (overlayFrame) {
      cancelAnimationFrame(overlayFrame);
      overlayFrame = 0;
    }

    if (overlayObserver) {
      overlayObserver.disconnect();
      overlayObserver = null;
    }

    if (overlayHost) overlayHost.remove();

    overlayHost = null;
    overlayRoot = null;
    marked = [];
  };
  const safeName = value => /^[A-Za-z_][A-Za-z0-9_-]*$/.test(value);

  const quote = value =>
    '"' + value.replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"';

  const simple = el => {
    const tag = el.tagName.toLowerCase();
    const classes = [...el.classList]
      .filter(v => v.length < 50 && safeName(v) && !/\d{5}/.test(v))
      .slice(0, 2);
    return tag + classes.map(v => '.' + v).join('');
  };

  const strong = el => {
    const tag = el.tagName.toLowerCase();

    if (el.id && el.id.length < 120 && !/[\r\n\f]/.test(el.id)) {
      return safeName(el.id)
        ? '#' + el.id
        : tag + '[id=' + quote(el.id) + ']';
    }

    for (const key of [
      'data-testid', 'data-test', 'itemprop', 'name', 'role', 'lang'
    ]) {
      const value = el.getAttribute(key);
      if (value && value.length < 100 && !/[\r\n\f]/.test(value)) {
        return tag + '[' + key + '=' + quote(value) + ']';
      }
    }

    return simple(el);
  };

  const exactSegment = el => {
    const base = strong(el);
    const parent = el.parentElement;
    if (!parent) return base;

    const siblings = [...parent.children];
    const matching = siblings.filter(node => node.matches(base));

    if (matching.length <= 1) return base;

    const index = siblings.indexOf(el);

    // 空白テキストノードに左右されない、要素同士の隣接関係を使う。
    return siblings.slice(0, index + 1)
      .map((node, i) =>
        strong(node) + (i === 0 ? ':first-child' : '')
      )
      .join(' + ');
  };

  const path = (el, root = null) => {
    const parts = [];
    let depth = 0;

    for (
      let node = el;
      node && node !== root && node.nodeType === 1 && depth < 30;
      node = node.parentElement, depth++
    ) {
      parts.unshift(exactSegment(node));
      if (!root && node.id) break;
    }

    return parts.join(' > ');
  };
  const highlight = selector => {
    restore();

    let nodes;
    try {
      nodes = scopedNodes(selector);
    } catch (_) {
      return;
    }

    marked = [...new Set(nodes)].slice(0, 100);

    // 選択した本人は、候補が多数一致しても必ず表示対象に含める。
    if (selected &&
        nodes.includes(selected) &&
        selected.isConnected &&
        (!scopeSelector || scopeOf(selected)) &&
        !marked.includes(selected)) {
      marked = [...marked.slice(0, 99), selected];
    }

    if (!marked.length) return;

    paintOverlay();

    if (typeof ResizeObserver !== 'undefined') {
      overlayObserver = new ResizeObserver(scheduleOverlay);
      for (const el of marked) {
        overlayObserver.observe(el);
      }
    }
  };
  const treeIds = new WeakMap();
  const treeNodes = new Map();
  let nextTreeId = 1;

  const treeId = el => {
    if (!el) return 0;
    if (!treeIds.has(el)) {
      if (nextTreeId > 20000) {
        throw new Error('要素の管理上限です。必要ならページを開き直してください。');
      }
      const id = nextTreeId++;
      treeIds.set(el, id);
      treeNodes.set(id, el);
    }
    return treeIds.get(el);
  };

  const treeSnapshot = options => {
    const expanded = new Set(
      (options.expanded || [])
        .filter(v => Number.isInteger(v) && v > 0)
        .slice(0, 2000)
    );
    const limits = options.limits || {};
    const selectedPath = new Set();

    if (selected && selected.isConnected) {
      for (let el = selected; el; el = el.parentElement) {
        selectedPath.add(el);
        if (options.reveal && el !== selected) {
          expanded.add(treeId(el));
        }
      }
    }

    const rows = [];
    let limited = false;
    const maxRows = 1200;

    const visit = (el, depth) => {
      if (rows.length >= maxRows || depth > 80) {
        limited = true;
        return;
      }

      const id = treeId(el);
      const attrs = {};
      for (const attr of [...el.attributes].slice(0, 8)) {
        attrs[attr.name.slice(0, 80)] = attr.value.slice(0, 160);
      }

      const isExpanded = expanded.has(id);
      const children = [...el.children].filter(
        node => node !== overlayHost
      );
      const childCount = children.length;
      const ownText = /^(script|style)$/i.test(el.tagName)
        ? ''
        : [...el.childNodes]
            .filter(node => node.nodeType === Node.TEXT_NODE)
            .slice(0, 3)
            .map(node => node.textContent || '')
            .join(' ')
            .replace(/\s+/g, ' ')
            .trim()
            .slice(0, 100);

      rows.push({
        id,
        depth,
        tag: el.tagName.toLowerCase(),
        attrs,
        text: ownText,
        childCount,
        expanded: isExpanded,
        selectable: !scopeSelector || !!scopeOf(el),
        more: false,
        remaining: 0,
        canLoadMore: false
      });

      if (!isExpanded || !childCount) return;

      const requested = Number(limits[String(id)] || 60);
      const limit = Math.max(
        60,
        Math.min(600, Number.isFinite(requested) ? requested : 60)
      );
      const count = Math.min(childCount, limit);
      let pinned = null;

      for (let i = 0; i < childCount; i++) {
        const child = children[i];
        if (i < count) {
          visit(child, depth + 1);
        } else if (selectedPath.has(child)) {
          pinned = child;
          break;
        } else if (i >= count && !selectedPath.has(el)) {
          break;
        }

        if (rows.length >= maxRows) {
          limited = true;
          break;
        }
      }

      if (childCount > count && rows.length < maxRows) {
        rows.push({
          id,
          depth: depth + 1,
          tag: '',
          attrs: {},
          text: '',
          childCount: 0,
          expanded: false,
          selectable: false,
          more: true,
          remaining: childCount - count,
          canLoadMore: limit < 600
        });
      }

      if (pinned && rows.length < maxRows) {
        visit(pinned, depth + 1);
      }
    };

    if (document.documentElement) {
      visit(document.documentElement, 0);
    }

    return {
      rows,
      selectedId: selected && selected.isConnected ? treeId(selected) : 0,
      expanded: [...expanded],
      limited
    };
  };

  const selectTree = id => {
    const el = treeNodes.get(id);
    if (!el || !el.isConnected) return false;
    if (scopeSelector && !scopeOf(el)) return false;
    describe(el);
    el.scrollIntoView({block: 'center', inline: 'nearest'});
    return true;
  };
  const describe = el => {
    const root = scopeSelector ? scopeOf(el) : null;
    if (scopeSelector && !root) return;

    restore();
    selected = el;
    const candidates = [];
    let proposals;

    if (scopeSelector && el === root) {
      proposals = [''];
    } else {
      // 狭い候補と広い候補を両方残す。
      proposals = [
        strong(el),
        simple(el),
        el.tagName.toLowerCase()
      ];

      if (el.parentElement && el.parentElement !== root) {
        proposals.push(
          strong(el.parentElement) + ' > ' + strong(el),
          strong(el.parentElement) + ' > ' + el.tagName.toLowerCase()
        );
      }

      let ancestor = el.parentElement;
      for (let depth = 0;
           ancestor && ancestor !== root && depth < 5;
           ancestor = ancestor.parentElement, depth++) {
        if (ancestor.id) {
          proposals.push(
            strong(ancestor) + ' ' + strong(el),
            strong(ancestor) + ' ' + el.tagName.toLowerCase()
          );
          break;
        }
      }

      proposals.push(path(el, root));
    }

    // background-child-candidates-v1
    // 背景画像を持つ直接の子がある場合は、その子を選べる候補も追加する。
    // 既存の先頭候補や選択要素自体は、自動では変更しない。
    const backgroundChildren = [...el.children].filter(
      child => !!ocrComputedBackgroundUrl(child)
    );

    if ((!fieldKey || fieldKey === 'thumbnail') &&
        backgroundChildren.length &&
        el !== root) {
      const tag = el.tagName.toLowerCase();

      proposals.push(tag + ' > *');

      if (el.parentElement && el.parentElement !== root) {
        const parent = el.parentElement;

        proposals.push(strong(parent) + ' > ' + tag + ' > *');

        const parentClasses = [...parent.classList]
          .filter(value =>
            value.length < 50 &&
            safeName(value) &&
            !/\d{5}/.test(value)
          )
          .slice(0, 2);

        if (parentClasses.length) {
          proposals.push(
            parentClasses.map(value => '.' + value).join('') +
            ' > ' + tag + ' > *'
          );
        }
      }
    }

    // 同じ候補で表示枠を消費しないよう、上限を適用する前に重複を除く。
    proposals = [...new Set(proposals)]
      .filter(selector => selector.length <= 8192)
      .slice(0, 10);
    for (const selector of [...new Set(proposals)]) {
      try {
        candidates.push({
          selector,
          count: scopedNodes(selector).length
        });
      } catch (_) {}
    }

    const attrs = {};
    for (const key of [
      'id', 'class', 'href', 'src', 'data-src', 'alt', 'title', 'style'
    ]) {
      if (el.hasAttribute(key)) attrs[key] = el.getAttribute(key).slice(0, 2000);
    }

    const backgroundUrl = ocrComputedBackgroundUrl(el);
    if (backgroundUrl) {
      attrs['data-ocr-background-url'] = backgroundUrl.slice(0, 2000);
    }

    snapshot = {
      sequence: ++sequence,
      backgroundChildCount: backgroundChildren.length,
      tag: el.tagName.toLowerCase(),
      text: (el.textContent || '').trim().slice(0, 1000),
      html: el.outerHTML.slice(0, 6000),
      attrs,
      candidates
    };

    if (candidates.length) highlight(candidates[0].selector);
  };

  document.addEventListener('click', event => {
    if (!enabled) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (event.target instanceof Element) describe(event.target);
  }, true);

  __OCR_BACKGROUND_HELPER__

  window.__ocrPicker = {
    inspectSelector(selector) {
      return JSON.stringify({count: scopedNodes(selector).length});
    },
    tree: treeSnapshot,
    selectTree,
    configureScope(selector, key) {
      restore();
      scopeSelector = selector || '';
      fieldKey = key || '';
      selected = null;
      snapshot = null;

      if (scopeSelector) {
        const groups = scopeGroups();
        if (!groups.length) {
          throw new Error('まとまりが見つかりません。URLとセレクターを確認してください');
        }
        highlight('');
        groups[0].scrollIntoView({block: 'center'});
      }
    },
    enable(value) {
      enabled = !!value;
      if (!enabled) restore();
    },
    read() { return snapshot; },
    highlight,
    parent() {
      if (selected && selected.parentElement) describe(selected.parentElement);
    },
    child() {
      if (selected && selected.firstElementChild) describe(selected.firstElementChild);
    },
    capture(selector) {
      restore();
      const source = ocrCaptureBackgroundHtml(
        scopeSelector || selector || 'html'
      );
      if (source.length > 2000000) throw new Error('DOMが大きすぎます');
      return JSON.stringify({url: location.href, source});
    }
  };
})();
'''
        .replaceFirst(
          '__OCR_BACKGROUND_HELPER__',
          computedBackgroundCaptureScript,
        );

class ElementInspectorPage extends StatefulWidget {
  const ElementInspectorPage({
    super.key,
    required this.url,
    this.groupSelector = '',
    this.fieldKey = '',
  });

  final String url;
  final String groupSelector;
  final String fieldKey;

  @override
  State<ElementInspectorPage> createState() => _ElementInspectorPageState();
}

class _ElementInspectorPageState extends State<ElementInspectorPage> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _environment;
  Timer? _timer;
  Uri? _initial;
  bool _prepared = false;
  bool _ready = false;
  // inspector-auth-stage1-v1
  bool _selecting = false;
  bool _switching = false;
  bool _mainLoadError = false;
  // inspector-selection-background-v1
  bool _linkProbeArmed = false;
  String? _linkProbeStart;
  Timer? _linkProbeTimer;
  final _navigationDiagnostic = InspectorNavigationDiagnostics();
  bool _polling = false;
  bool _capturing = false;
  int _sequence = -1;
  int _treeDocument = 0;
  Map<String, dynamic>? _selected;
  String _selector = '';
  String _value = 'text';
  String _status = 'ページ表示を準備中';

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      _initial = htmlProbeUri(widget.url);

      if (Platform.isWindows) {
        final version = await WebViewEnvironment.getAvailableVersion();
        if (version == null) {
          throw StateError('Microsoft Edge WebView2 Runtimeが必要です');
        }

        final support = await getApplicationSupportDirectory();
        _environment = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder: p.join(support.path, 'rule-inspector-webview'),
          ),
        );
      }

      if (mounted) {
        setState(() {
          _prepared = true;
          _status = '読み込み中';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _status = '準備できませんでした：$error');
    }
  }

  Future<dynamic> _eval(String source) async =>
      _controller?.evaluateJavascript(source: source);

  Future<void> _poll({bool force = false}) async {
    if (!mounted ||
        !_ready ||
        (!_selecting && !force) ||
        _polling ||
        _capturing) {
      return;
    }

    _polling = true;
    try {
      final raw = await _eval(
        'JSON.stringify(window.__ocrPicker?.read() ?? null)',
      );

      if (raw is! String || raw.length > 64000 || raw == 'null') return;
      final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);

      if (data['sequence'] is! int ||
          data['sequence'] == _sequence ||
          data['candidates'] is! List ||
          data['attrs'] is! Map) {
        return;
      }

      final candidates = List<Map<String, dynamic>>.from(
        (data['candidates'] as List).map(
          (value) => Map<String, dynamic>.from(value as Map),
        ),
      );

      if (candidates.isEmpty ||
          candidates.length > 10 ||
          candidates.any(
            (value) =>
                value['selector'] is! String ||
                (value['selector'] as String).length > 8192 ||
                value['count'] is! int,
          )) {
        return;
      }

      final attrs = Map<String, dynamic>.from(data['attrs'] as Map);
      if (!mounted) return;

      setState(() {
        _sequence = data['sequence'] as int;
        _selected = data;
        _selector = candidates.first['selector'] as String;
        _value = attrs.containsKey('src')
            ? 'src'
            : attrs.containsKey('href')
            ? 'href'
            : attrs.containsKey('data-src')
            ? 'data-src'
            : 'text';
        if (widget.groupSelector.isNotEmpty) {
          if (widget.fieldKey == 'title' ||
              widget.fieldKey == 'date' ||
              widget.fieldKey == 'latestChapter') {
            _value = 'text';
          } else if (widget.fieldKey == 'url') {
            _value = 'href';
          } else if (widget.fieldKey == 'id') {
            _value = 'id';
          } else if (widget.fieldKey == 'thumbnail') {
            _value = attrs.containsKey('data-src')
                ? 'data-src'
                : attrs.containsKey('src')
                ? 'src'
                : attrs.containsKey('data-ocr-background-url')
                ? 'data-ocr-background-url'
                : attrs.containsKey('style')
                ? 'style'
                : 'src';
          }
        }
        _status = widget.groupSelector.isEmpty
            ? '選択：${data['tag']}／青枠は同じ条件に一致する要素'
            : '選択：${data['tag']}／まとまりの内側だけを対象にしています';
      });
    } catch (_) {
      // 読み込み途中やページ遷移中は、次回の選択で取り直す。
    } finally {
      _polling = false;
    }
  }

  Future<InspectorTreeSnapshot> _readTree(
    Set<int> expanded,
    Map<int, int> limits,
    bool reveal,
  ) async {
    if (!_ready || _capturing) {
      throw StateError('ページの準備が完了するまでお待ちください。');
    }

    final request = jsonEncode({
      'expanded': expanded.toList(),
      'limits': {
        for (final entry in limits.entries) entry.key.toString(): entry.value,
      },
      'reveal': reveal,
    });

    final raw = await _eval(
      'JSON.stringify(window.__ocrPicker.tree($request))',
    );

    if (raw is! String || raw.length > 2 * 1024 * 1024) {
      throw const FormatException('要素ツリーのデータ量が上限を超えました。');
    }

    return InspectorTreeSnapshot.fromJson(jsonDecode(raw));
  }

  Future<bool> _selectTree(int id) async {
    if (!_ready || _capturing) return false;

    await _eval('window.__ocrPicker.enable(true)');
    if (!mounted) return false;

    setState(() => _selecting = true);

    final result = await _eval('window.__ocrPicker.selectTree($id)');
    if (result != true) return false;

    await _poll(force: true);
    return true;
  }

  Future<void> _toggle() async {
    final controller = _controller;
    if (controller == null || _switching || _capturing) return;

    final document = _treeDocument;
    final next = !_selecting;

    bool current() =>
        mounted &&
        document == _treeDocument &&
        identical(controller, _controller);

    setState(() => _switching = true);

    try {
      if (next) {
        await controller.evaluateJavascript(source: _pickerScript);
        if (!current()) return;

        await controller.evaluateJavascript(
          source: 'window.__ocrPicker.enable(false)',
        );
        if (!current()) return;

        await controller.evaluateJavascript(
          source:
              'window.__ocrPicker.configureScope('
              '${jsonEncode(widget.groupSelector)},'
              '${jsonEncode(widget.fieldKey)})',
        );
        if (!current()) return;

        await controller.evaluateJavascript(
          source: 'window.__ocrPicker.enable(true)',
        );
      } else {
        await controller.evaluateJavascript(
          source: 'window.__ocrPicker?.enable(false)',
        );
      }

      if (!current()) return;

      setState(() {
        _selecting = next;
        _ready = next;
        _selected = null;
        _sequence = -1;
        _selector = '';
        _status = next
            ? '要素選択中です。調べたい部分をクリックしてください'
            : '通常操作・認証モードです。ページ上の操作ができます';
      });
    } catch (_) {
      if (current()) {
        setState(() {
          _selecting = false;
          _ready = false;
          _selected = null;
          _selector = '';
          _status =
              '選択機能を切り替えられませんでした。'
              '認証と目的のページの表示を確認してください。'
              '操作できない場合は再読み込みしてください。';
        });
      }
    } finally {
      if (current()) setState(() => _switching = false);
    }
  }

  Future<void> _reloadInspector() async {
    final controller = _controller;
    if (controller == null || _capturing || _switching) return;

    setState(() {
      _ready = false;
      _selecting = false;
      _selected = null;
      _selector = '';
      _status = '通常操作・認証モードで再読み込みします';
    });

    try {
      // ページ読み込みで既存の選択スクリプトも破棄される。
      await controller.reload();
    } catch (_) {
      if (mounted) {
        setState(() => _status = '再読み込みできませんでした');
      }
    }
  }

  void _showInspectorDiagnostic() {
    final report = _navigationDiagnostic.report(
      selecting: _selecting,
      ready: _ready,
      mainLoadError: _mainLoadError,
    );

    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('要素検査・認証診断'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(child: SelectableText(report)),
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(_copyInspectorDiagnostic(report)),
            child: const Text('診断をコピー'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Future<void> _copyInspectorDiagnostic(String report) async {
    try {
      await Clipboard.setData(ClipboardData(text: report));
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('診断をコピーしました')));
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('診断をコピーできませんでした')));
    }
  }

  Future<void> _editSelector() async {
    final controller = _controller;
    if (controller == null || !_ready || _capturing || _selected == null) {
      return;
    }

    final document = _treeDocument;
    final sequence = _sequence;

    bool current() =>
        mounted &&
        _ready &&
        document == _treeDocument &&
        sequence == _sequence &&
        identical(controller, _controller);

    final result = await showDialog<String>(
      context: context,
      builder: (_) => InspectorSelectorEditor(
        initialSelector: _selector,
        onCheck: (selector) async {
          if (!current()) throw StateError('選択が変更されました');

          final raw = await controller.evaluateJavascript(
            source:
                'window.__ocrPicker.inspectSelector(${jsonEncode(selector)})',
          );

          if (!current() || raw is! String) {
            throw StateError('ページまたは選択が変更されました');
          }

          final decoded = jsonDecode(raw);
          if (decoded is! Map ||
              decoded['count'] is! int ||
              (decoded['count'] as int) < 0) {
            throw const FormatException('一致件数を取得できませんでした');
          }

          return decoded['count'] as int;
        },
      ),
    );

    if (!current() || result == null) return;

    final checked = checkedInspectorSelector(result);
    final raw = await controller.evaluateJavascript(
      source: 'window.__ocrPicker.inspectSelector(${jsonEncode(checked)})',
    );

    if (!current() || raw is! String) return;

    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['count'] is! int) return;

    final count = decoded['count'] as int;
    if (count == 0) {
      setState(() => _status = '要素が更新され、一致0件になりました');
      return;
    }

    final previous = (_selected!['candidates'] as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .where((value) => value['selector'] != checked)
        .take(9)
        .toList();

    setState(() {
      _selected = {
        ..._selected!,
        'candidates': [
          {'selector': checked, 'count': count},
          ...previous,
        ],
      };
      _selector = checked;
      _status = '入力したセレクター：$count件一致。抽出確認で最終確認してください';
    });

    await controller.evaluateJavascript(
      source: 'window.__ocrPicker.highlight(${jsonEncode(checked)})',
    );
  }

  Future<void> _toggleLinkProbe() async {
    if (_linkProbeArmed) {
      _linkProbeTimer?.cancel();
      setState(() {
        _linkProbeArmed = false;
        _status = 'リンク先の確認を中止しました';
      });
      return;
    }

    final controller = _controller;
    if (controller == null || _capturing || _switching) return;

    // クリックを横取りする要素選択を、先に解除する。
    if (_selecting) await _toggle();

    if (!mounted || _selecting || !identical(controller, _controller)) {
      return;
    }

    final currentUrl = await controller.getUrl();
    if (!mounted || !identical(controller, _controller)) return;

    _linkProbeStart = currentUrl?.toString();
    _linkProbeTimer?.cancel();

    setState(() {
      _linkProbeArmed = true;
      _status =
          'リンク先確認中：目的の作品を1回クリックしてください。'
          '次の別ページへの同一サイト内遷移を候補として取得します。';
    });

    _linkProbeTimer = Timer(const Duration(seconds: 30), () {
      if (!mounted || !_linkProbeArmed) return;

      setState(() {
        _linkProbeArmed = false;
        _status =
            'リンク先確認を終了しました。'
            '遷移が取得できない方式の可能性もあります。';
      });
    });
  }

  bool _interceptLinkProbe(String? value) {
    if (!_linkProbeArmed || value == null || _initial == null) return false;

    try {
      final target = htmlProbeUri(value);
      final start = _linkProbeStart;

      if (target.origin != _initial!.origin) return false;
      if (start != null && target == htmlProbeUri(start)) return false;

      _linkProbeTimer?.cancel();

      setState(() {
        _linkProbeArmed = false;
        _status = '移動先候補を取得しました。ページ移動は停止しました。';
      });

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showObservedLink(target.toString()));
      });

      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _showObservedLink(String value) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('取得した移動先候補'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(value),
                const SizedBox(height: 12),
                const Text(
                  'クリック後に発生した次の同一サイト内遷移です。'
                  '自動転送の可能性もあるため、目的の作品か確認してください。\n\n'
                  'これは1件の確認結果です。'
                  '一覧全件のリンクルールとして自動保存はしません。\n'
                  'URLをコピーする場合は、クエリ等に非公開情報がないか確認してください。',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(_copyObservedLink(value)),
            child: const Text('URLをコピー'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Future<void> _copyObservedLink(String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('移動先候補をコピーしました')));
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('コピーできませんでした')));
    }
  }

  Future<void> _move(String direction) async {
    if (!_ready) return;
    try {
      await _eval('window.__ocrPicker?.$direction()');
      await _poll();
    } catch (error) {
      if (mounted) setState(() => _status = '選択を変更できませんでした：$error');
    }
  }

  Future<void> _use() async {
    if (!_ready || _capturing || _selected == null) return;
    if (widget.groupSelector.isEmpty && _selector.isEmpty) return;

    if (widget.groupSelector.isNotEmpty && _value == 'innerHtml') {
      setState(() => _status = '一覧の項目には文字列または属性を選んでください');
      return;
    }

    final selectedSelector = _selector;
    final selectedValue = _value;
    final candidates = (_selected!['candidates'] as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList();

    setState(() => _capturing = true);

    try {
      final raw = await _eval(
        'window.__ocrPicker.capture(${jsonEncode(selectedSelector)})',
      );

      if (raw is! String || raw.length > 2200000) {
        throw const FormatException('表示後DOMを取得できないか、大きすぎます');
      }

      final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final uri = htmlProbeUri(data['url'] as String);

      if (uri.origin != _initial!.origin) {
        throw const FormatException('最初のページと異なる接続先です');
      }

      final source = normalizePdftoshokanWorkLinks(
        data['source'] as String,
        pageUri: uri,
      ); // pdftoshokan-link-capture-v1
      final bytes = utf8.encode(source).length;

      if (bytes > HtmlProbeClient.maxBytes) {
        throw const FormatException('表示後DOMが上限の2MiBを超えています');
      }

      final mode = selectedValue == 'text'
          ? HtmlValueMode.text
          : selectedValue == 'innerHtml'
          ? HtmlValueMode.innerHtml
          : HtmlValueMode.attribute;

      final selectors = candidates
          .map((candidate) => candidate['selector'] as String)
          .toSet()
          .toList();

      if (!selectors.contains(selectedSelector)) {
        throw const FormatException('選択中のセレクターが候補にありません');
      }

      final results = await checkSelectorCandidates(
        source: source,
        selectors: selectors,
        scope: widget.groupSelector,
        valueMode: mode.name,
        attribute: mode == HtmlValueMode.attribute ? selectedValue : '',
      );

      final chosen = results.firstWhere(
        (result) => result['selector'] == selectedSelector,
      );

      final chosenError = chosen['error'] as String;
      final chosenCount = chosen['count'] as int;
      final canUse = chosenError.isEmpty && chosenCount > 0;

      if (!mounted) return;

      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('セレクターの抽出確認'),
          content: SizedBox(
            width: 600,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('現在の表示後HTMLを、実際のHTML抽出用パーサーで確認しました。'),
                  const SizedBox(height: 12),
                  const Text(
                    '選択中の候補',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  SelectableText(
                    selectedSelector.isEmpty
                        ? '要素自身（まとまりそのもの）'
                        : selectedSelector,
                  ),
                  const SizedBox(height: 8),
                  if (chosenError.isNotEmpty)
                    Text(
                      '使用できません：$chosenError',
                      style: const TextStyle(color: Colors.orangeAccent),
                    )
                  else if (chosenCount == 0)
                    const Text(
                      'HTML抽出側で一致0件のため使用できません。',
                      style: TextStyle(color: Colors.orangeAccent),
                    )
                  else ...[
                    Text('HTML抽出側：$chosenCount件に一致'),
                    if (chosenCount > 1)
                      const Text(
                        '複数一致しています。一覧用には必要な場合がありますが、'
                        '作品詳細では意図しない先頭要素を取得しないか確認してください。',
                        style: TextStyle(color: Colors.orangeAccent),
                      ),
                    const SizedBox(height: 8),
                    const Text('取得内容の例（先頭3件・各240文字まで）'),
                    for (final preview in chosen['previews'] as List) ...[
                      const SizedBox(height: 6),
                      SelectableText(
                        (preview as String).isEmpty
                            ? '（取得する値が空です。取得方法や属性を確認してください）'
                            : preview,
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),
                  const Divider(),
                  const Text(
                    'ほかの候補の確認結果',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  for (final result in results) ...[
                    const SizedBox(height: 10),
                    SelectableText(
                      (result['selector'] as String).isEmpty
                          ? '要素自身'
                          : result['selector'] as String,
                    ),
                    Text(
                      (result['error'] as String).isNotEmpty
                          ? '使用不可：${result['error']}'
                          : 'HTML抽出側：${result['count']}件に一致',
                      style: TextStyle(
                        color:
                            (result['error'] as String).isNotEmpty ||
                                result['count'] == 0
                            ? Colors.orangeAccent
                            : Colors.white70,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    '候補を変える場合は「戻って選び直す」を押してください。\n'
                    'これは現在の表示後HTMLでの確認です。通常HTMLや別作品でも'
                    '使えるかは、設定画面のテストで確認してください。\n'
                    'プレビューは正規表現・整形・相対URL解決などを適用する前の値です。',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('戻って選び直す'),
            ),
            FilledButton(
              onPressed: canUse
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: const Text('この設定を使う'),
            ),
          ],
        ),
      );

      if (approved != true || !mounted) return;

      // 確認ダイアログを閉じるフレームと画面を閉じる処理を分ける。
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;

      Navigator.pop(
        context,
        VisualPick(
          page: HtmlProbePage(uri: uri, source: source, bytes: bytes),
          selector: selectedSelector,
          mode: mode,
          attribute: mode == HtmlValueMode.attribute ? selectedValue : 'href',
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _status = '確認・反映できませんでした：$error');
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  @override
  void dispose() {
    _linkProbeTimer?.cancel();
    _timer?.cancel();
    // WebView本体はWidget側が破棄する。
    super.dispose();
  }

  Widget _details() {
    final selected = _selected;
    final attrs = selected == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(selected['attrs'] as Map);

    final candidates = selected == null
        ? <Map<String, dynamic>>[]
        : (selected['candidates'] as List)
              .map((value) => Map<String, dynamic>.from(value as Map))
              .toList();

    return ListView(
      key: PageStorageKey(
        'inspector-selection-details-$_treeDocument:$_sequence',
      ), // inspector-copyable-details-v2
      padding: const EdgeInsets.all(16),
      children: [
        if (_status.isNotEmpty) Text(_status),
        if (selected == null)
          const Text(
            '「ページ」タブで要素をクリックするか、'
            '「要素ツリー」タブから要素を選んでください。\n\n'
            'iframe・Shadow DOMの内部は今回の対象外です。',
          ),
        if (selected != null) ...[
          Text(
            '選択中：<${selected['tag']}>',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _ready && !_capturing ? () => _move('parent') : null,
                child: const Text('親要素へ'),
              ),
              OutlinedButton(
                onPressed: _ready && !_capturing ? () => _move('child') : null,
                child: const Text('先頭の子要素へ'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if ((selected['backgroundChildCount'] as int? ?? 0) > 0)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                '背景画像は、選択した要素の直接の子要素に見つかりました。'
                '表紙を取得する場合は「> *」で終わる候補と'
                '「背景画像URL（表示後HTML）」を確認してください。\n'
                '作品1件分のまとまりには、タイトルやリンクも含む親要素を使ってください。',
                style: TextStyle(fontSize: 12, color: Colors.orangeAccent),
              ),
            ),
          const Text('セレクター候補'),
          const Text(
            'articleなどの広い候補は、一覧のまとまり向けです。'
            '件数と青い表示範囲を確認してください。',
            style: TextStyle(fontSize: 12),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _ready && !_capturing && !_switching
                  ? _editSelector
                  : null,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('セレクターを入力・件数確認'),
            ),
          ),
          for (final candidate in candidates)
            ListTile(
              contentPadding: EdgeInsets.zero,
              selected: _selector == candidate['selector'],
              leading: Icon(
                _selector == candidate['selector']
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(
                (candidate['selector'] as String).isEmpty
                    ? 'まとまり自体'
                    : candidate['selector'] as String,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              subtitle: Text('表示DOMで${candidate['count']}件一致'),
              onTap: !_ready || _capturing
                  ? null
                  : () async {
                      final value = candidate['selector'] as String;
                      setState(() => _selector = value);
                      try {
                        await _eval(
                          'window.__ocrPicker.highlight(${jsonEncode(value)})',
                        );
                      } catch (error) {
                        if (mounted) {
                          setState(() => _status = '$error');
                        }
                      }
                    },
            ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey('$_sequence:$_value'),
            initialValue: _value,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '取得する内容',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'text', child: Text('テキスト')),
              DropdownMenuItem(value: 'innerHtml', child: Text('内部HTML')),
              DropdownMenuItem(value: 'href', child: Text('リンク：href')),
              DropdownMenuItem(value: 'src', child: Text('画像：src')),
              DropdownMenuItem(value: 'data-src', child: Text('画像：data-src')),
              DropdownMenuItem(
                value: 'data-ocr-background-url',
                child: Text('背景画像URL（表示後HTML）'),
              ),
              DropdownMenuItem(value: 'style', child: Text('style属性')),
              DropdownMenuItem(value: 'id', child: Text('id属性')),
            ],
            onChanged: _capturing
                ? null
                : (value) {
                    if (value != null) setState(() => _value = value);
                  },
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _ready && !_capturing ? _use : null,
            child: Text(_capturing ? '抽出を確認中…' : '抽出を確認して使う'),
          ),
          const SizedBox(height: 8),
          const Text(
            '表示DOMの一致件数と、実際のHTML抽出結果は異なる場合があります。'
            '反映前に従来の抽出確認を行います。',
          ),
          if (_value == 'data-ocr-background-url') ...[
            const SizedBox(height: 8),
            const Text(
              'ブラウザーが適用した背景画像を取得します。'
              '通常HTMLだけの取得では利用できません。'
              '疑似要素・複数背景の完全対応は対象外です。',
              style: TextStyle(fontSize: 12),
            ),
          ],
          if (widget.fieldKey == 'url' && !attrs.containsKey('href')) ...[
            const SizedBox(height: 8),
            const Text(
              'この要素には通常のhref属性がありません。'
              '上部のリンクアイコンで移動先を確認できます。'
              '確認したURLから全作品のリンクが自動生成されるわけではありません。',
            ),
          ],
          const Divider(height: 32),
          const Text('テキスト'),
          InspectorCopyableText(selected['text'] as String? ?? ''),
          const SizedBox(height: 16),
          const Text('主な属性'),
          for (final entry in attrs.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: InspectorCopyableText(
                '${entry.key} = ${entry.value}',
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ),
          if (widget.fieldKey == 'thumbnail' && _value == 'style')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('背景画像はstyle内のurl(...)を確認してください。'),
            ),
          const SizedBox(height: 16),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('選択要素のHTMLを見る'),
            subtitle: const Text('先頭6000文字まで'),
            children: [
              InspectorCopyableText(
                selected['html'] as String? ?? '',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('要素を調べる・選ぶ'),
      actions: [
        IconButton(
          tooltip: '通常操作モードで再読み込み',
          onPressed: _controller == null || _capturing || _switching
              ? null
              : () => unawaited(_reloadInspector()),
          icon: const Icon(Icons.refresh),
        ),
        IconButton(
          tooltip: _linkProbeArmed ? 'リンク先確認を中止' : 'クリック先を確認',
          onPressed: _controller == null || _capturing || _switching
              ? null
              : () => unawaited(_toggleLinkProbe()),
          icon: Icon(_linkProbeArmed ? Icons.link_off : Icons.link),
        ),
        IconButton(
          tooltip: '要素検査・認証診断',
          onPressed: _showInspectorDiagnostic,
          icon: const Icon(Icons.bug_report_outlined),
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(60),
        child: InspectorOperationBar(
          selecting: _selecting,
          busy: _switching || _capturing,
          onToggle: _controller == null ? null : () => unawaited(_toggle()),
        ),
      ),
    ),
    body: SafeArea(
      child: !_prepared
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_status),
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final browser = InAppWebView(
                  webViewEnvironment: _environment,
                  initialUrlRequest: URLRequest(
                    url: WebUri(_initial.toString()),
                  ),
                  initialSettings: InAppWebViewSettings(
                    javaScriptEnabled: true,
                    useShouldOverrideUrlLoading: true,
                    mediaPlaybackRequiresUserGesture: true,
                    javaScriptCanOpenWindowsAutomatically: false,
                    supportMultipleWindows: true,
                    allowFileAccessFromFileURLs: false,
                    allowUniversalAccessFromFileURLs: false,
                    // ios-browse-session-v1
                    // iOSだけ通常閲覧・手動認証と同じ永続保存を使う。
                    incognito: !(Platform.isIOS || Platform.isAndroid),
                  ),
                  onWebViewCreated: (controller) {
                    if (!mounted) return;
                    setState(() => _controller = controller);
                    _timer = Timer.periodic(
                      const Duration(milliseconds: 400),
                      (_) => _poll(),
                    );
                  },
                  shouldOverrideUrlLoading: (controller, action) async {
                    final value = action.request.url?.toString();
                    final mainFrame = action.isForMainFrame;

                    if (mainFrame && _interceptLinkProbe(value)) {
                      return NavigationActionPolicy.CANCEL;
                    }

                    final allowed =
                        InspectorNavigationPolicy(_initial.toString()).allows(
                          value,
                          mainFrame: mainFrame,
                          selecting: _ready && _selecting,
                        );

                    _navigationDiagnostic.record(
                      url: value,
                      mainFrame: mainFrame,
                      allowed: allowed,
                    );

                    return allowed
                        ? NavigationActionPolicy.ALLOW
                        : NavigationActionPolicy.CANCEL;
                  },

                  onCreateWindow: (controller, action) async {
                    _interceptLinkProbe(action.request.url?.toString());
                    // 確認中でも新しいウィンドウ自体は作らない。
                    return false;
                  },
                  onPermissionRequest: (controller, request) async =>
                      PermissionResponse(
                        resources: request.resources,
                        action: PermissionResponseAction.DENY,
                      ),
                  onLoadStart: (controller, url) {
                    if (!mounted) return;
                    setState(() {
                      _selecting = false;
                      _switching = false;
                      _mainLoadError = false;
                      _linkProbeArmed = false;
                      _linkProbeTimer?.cancel();
                      _ready = false;
                      _treeDocument++;
                      _selected = null;
                      _sequence = -1;
                      _selector = '';
                      _status = 'ページを読み込み中';
                    });
                  },
                  onLoadStop: (controller, url) async {
                    if (!mounted) return;

                    // 認証中のDOMへ選択スクリプトを自動注入しない。
                    // 読み込み完了イベントは認証成功の判定には使わない。
                    // 選択開始後に遅れて届いたイベントでも選択状態を戻さない。
                    if (!_selecting && !_switching) {
                      setState(() {
                        _status =
                            '通常操作・認証モードです。'
                            '目的のページが表示されたら「選択開始」を押してください';
                      });
                    }
                  },

                  onReceivedError: (controller, request, error) {
                    if (request.isForMainFrame == true && mounted) {
                      setState(() {
                        _mainLoadError = true;
                        _status = 'ページの読み込みエラーがありました。診断を確認してください';
                      });
                    }
                  },
                );

                return InspectorTabs(
                  browser: browser,
                  tree: _ready
                      ? InspectorDomTree(
                          key: ValueKey('tree-document-$_treeDocument'),
                          revision: _sequence,
                          onRead: _readTree,
                          onSelect: _selectTree,
                        )
                      : const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              '通常操作・認証モードです。目的のページが表示されたら、上部の「選択開始」を押してください。',
                            ),
                          ),
                        ),
                  details: _details(),
                );
              },
            ),
    ),
  );
}
