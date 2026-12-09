import 'dart:convert';

import 'js_video_probe.dart';

/// 各フレームから集めた結果も、既存のURL検証を必ず通す。
/// 応答件数は、動画URLの取得成功数ではない。
class JsEmbeddedProbeResult {
  const JsEmbeddedProbeResult({
    required this.snapshot,
    required this.frameReports,
  });

  final JsVideoSnapshot snapshot;
  final int frameReports;

  factory JsEmbeddedProbeResult.decode(Object? raw) {
    Object? value = raw;

    for (var index = 0; index < 2 && value is String; index++) {
      if (value.length > 512 * 1024) {
        throw const FormatException('埋め込み取得情報が大きすぎます');
      }
      value = jsonDecode(value);
    }

    if (value is! Map) {
      throw const FormatException('埋め込み取得情報の形式が不正です');
    }

    final count = value['frameReports'];
    if (count is! int || count < 0 || count > 24) {
      throw const FormatException('埋め込み応答数が不正です');
    }

    return JsEmbeddedProbeResult(
      snapshot: JsVideoSnapshot.decode(value),
      frameReports: count,
    );
  }
}

/// 各ドキュメントで自分の動画情報だけを読む。
/// 別オリジンのDOMを親から直接読むことはしない。
/// 子→親のpostMessageで診断結果だけを中継する。
///
/// Cookie・ストレージ・認証情報の取得、通信フック、
/// 自動再生、ファイル保存、Dart側のJSハンドラーは使用しない。
/// Webページ由来の候補は信頼済み情報として扱わない。
final String jsEmbeddedFrameScript =
    r'''
(() => {
  if (window.__ocrEmbeddedProbeV1) return;

  function publicPage(value) {
    try {
      if (typeof value !== 'string' || value.length > 16384) return null;
      const u = new URL(value);
      const h = u.hostname.toLowerCase();
      if (u.protocol !== 'https:' || u.username || u.password ||
          (u.port && u.port !== '443') ||
          !h.includes('.') || h === 'localhost' ||
          h.endsWith('.localhost') || h.endsWith('.local') ||
          h.endsWith('.internal') || /^[0-9.]+$/.test(h) ||
          h.includes(':')) return null;
      u.hash = '';
      return u;
    } catch (_) {
      return null;
    }
  }

  if (!publicPage(location.href)) return;

  const marker = 'ocr-embedded-probe-v1';
  const diagnostic = {
    messages: 0,
    childPackets: 0,
    accepted: 0
  };
  window.__ocrEmbeddedDiagnosticV1 = diagnostic;
  const children = new Map();
  let pending = null;
  let lastRefresh = 0;
  let receivedInWindow = 0;
  let receiveWindow = Date.now();

  const readLocal = () =>
''' +
    jsVideoProbeScript +
    r''';

  function localReport() {
    try {
      return JSON.parse(readLocal());
    } catch (_) {
      return {
        page: location.href,
        media: [],
        frames: [],
        hasBlob: false
      };
    }
  }

  function cleanReport(input) {
    if (!input || typeof input !== 'object') return null;
    const page = publicPage(input.page);
    if (!page || !Array.isArray(input.media) ||
        !Array.isArray(input.frames)) return null;

    function links(values) {
      const result = [];
      for (const item of values.slice(0, 24)) {
        if (!item || typeof item.source !== 'string') continue;
        const url = publicPage(item.url);
        if (!url) continue;
        result.push({
          url: url.href,
          source: item.source.slice(0, 80)
        });
      }
      return result;
    }

    return {
      page: page.href,
      media: links(input.media),
      frames: links(input.frames),
      hasBlob: input.hasBlob === true
    };
  }

  function reports() {
    const result = [];
    const seen = new Set();

    function add(report) {
      if (!report || result.length >= 24 || seen.has(report.page)) return;
      seen.add(report.page);
      result.push(report);
    }

    add(cleanReport(localReport()));

    const now = Date.now();
    for (const [source, bucket] of children) {
      if (now - bucket.time > 15000) {
        children.delete(source);
        continue;
      }
      for (const report of bucket.reports) add(report);
    }
    return result;
  }

  function publish() {
    if (window === window.top) return;
    const packet = JSON.stringify({
      marker,
      kind: 'reports',
      reports: reports()
    });
    if (packet.length > 480 * 1024) return;

    // 親だけへ診断情報を渡す。動画・認証情報は送らない。
    let target = '*';
    try {
      const referrer = publicPage(document.referrer);
      if (referrer) target = referrer.origin;
    } catch (_) {}
    window.parent.postMessage(packet, target);
  }

  function schedulePublish() {
    if (pending !== null || window === window.top) return;
    pending = setTimeout(() => {
      pending = null;
      publish();
    }, 150);
  }

  function refresh() {
    const now = Date.now();
    if (now - lastRefresh < 500) return;
    lastRefresh = now;

    const request = JSON.stringify({marker, kind: 'refresh'});
    for (const frame of [...document.querySelectorAll('iframe')].slice(0, 24)) {
      try {
        if (frame.contentWindow) {
          frame.contentWindow.postMessage(request, '*');
        }
      } catch (_) {}
    }
    schedulePublish();
  }

  window.addEventListener('message', event => {
    const now = Date.now();
    if (now - receiveWindow > 1000) {
      receiveWindow = now;
      receivedInWindow = 0;
    }
    if (++receivedInWindow > 100) return;
    if (typeof event.data !== 'string' ||
        event.data.length > 480 * 1024) return;

    let packet;
    try {
      packet = JSON.parse(event.data);
    } catch (_) {
      return;
    }
    if (!packet || packet.marker !== marker) return;
    diagnostic.messages++;

    if (packet.kind === 'refresh') {
      if (window !== window.top && event.source === window.parent) refresh();
      return;
    }

    if (packet.kind !== 'reports' ||
        !Array.isArray(packet.reports) ||
        packet.reports.length > 24) return;

    // 直接埋め込まれた子フレームからの応答だけを受け取る。
    let directChild = false;
    for (const frame of [...document.querySelectorAll('iframe')].slice(0, 24)) {
      if (frame.contentWindow === event.source) {
        directChild = true;
        break;
      }
    }
    if (!directChild) return;
    diagnostic.childPackets++;

    const cleaned = packet.reports.map(cleanReport).filter(Boolean);
    if (!cleaned.length) return;

    // 中継元自身のページとブラウザー通知のoriginを照合する。
    const first = publicPage(cleaned[0].page);
    if (!first || first.origin !== event.origin) return;

    if (!children.has(event.source) && children.size >= 24) return;
    diagnostic.accepted++;
    children.set(event.source, {time: now, reports: cleaned});
    schedulePublish();
  });

  function snapshot() {
    const all = reports();
    const base = cleanReport(localReport()) || {
      page: location.href, media: [], frames: [], hasBlob: false
    };
    const media = [];
    const frames = [];
    const mediaSeen = new Set();
    const frameSeen = new Set();
    let hasBlob = false;

    function append(target, seen, item, report) {
      if (target.length >= 24 || seen.has(item.url)) return;
      seen.add(item.url);
      let source = item.source;
      if (report.page !== base.page) {
        try {
          source = new URL(report.page).hostname + ' / ' + source;
        } catch (_) {}
      }
      target.push({url: item.url, source: source.slice(0, 80)});
    }

    for (const report of all) {
      hasBlob = hasBlob || report.hasBlob;
      for (const item of report.media) append(media, mediaSeen, item, report);
      for (const item of report.frames) append(frames, frameSeen, item, report);
    }

    return {
      page: location.href,
      media,
      frames,
      hasBlob,
      frameReports: all.filter(report => report.page !== base.page).length
    };
  }

  window.__ocrEmbeddedProbeV1 = {refresh, snapshot};
  window.addEventListener('pageshow', refresh);
  document.addEventListener('DOMContentLoaded', refresh, {once: true});

  // 初期読み込み時にも確認。以後はアプリ側の定期確認から要求する。
  setTimeout(refresh, 300);
  setTimeout(refresh, 1500);
})();
''';

/// 親フレームで結果を読む。直前の要求への応答は非同期なので、
/// 最初の確認で0件でも次の定期確認・手動更新で反映される。
final String jsEmbeddedSnapshotScript =
    r'''
(() => {
  const probe = window.__ocrEmbeddedProbeV1;
  if (probe) {
    probe.refresh();
    return JSON.stringify(probe.snapshot());
  }
  const result = JSON.parse(
''' +
    jsVideoProbeScript +
    r'''
  );
  result.frameReports = 0;
  return JSON.stringify(result);
})()
''';
