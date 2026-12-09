import 'dart:convert';
import 'dart:io';

Uri jsVideoUri(String value) {
  if (value.length > 16384) {
    throw const FormatException('URLが長すぎます');
  }

  final uri = Uri.parse(value.trim());
  final host = uri.host.toLowerCase();

  if (uri.scheme != 'https' ||
      host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && uri.port != 443) ||
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      !host.contains('.') ||
      InternetAddress.tryParse(host) != null) {
    throw const FormatException('公開サイトのHTTPS URLを指定してください');
  }

  return uri.removeFragment();
}

class JsVideoLink {
  const JsVideoLink(this.url, this.source);

  final Uri url;
  final String source;
}

class JsVideoSnapshot {
  const JsVideoSnapshot({
    required this.page,
    required this.media,
    required this.frames,
    required this.hasBlob,
  });

  final Uri page;
  final List<JsVideoLink> media;
  final List<JsVideoLink> frames;
  final bool hasBlob;

  factory JsVideoSnapshot.decode(Object? raw) {
    Object? decoded = raw;

    for (var index = 0; index < 2 && decoded is String; index++) {
      if (decoded.length > 512 * 1024) {
        throw const FormatException('取得情報が大きすぎます');
      }
      decoded = jsonDecode(decoded);
    }

    if (decoded is! Map || decoded['page'] is! String) {
      throw const FormatException('表示後の動画情報を取得できませんでした');
    }

    List<JsVideoLink> links(Object? value) {
      if (value is! List || value.length > 24) {
        throw const FormatException('候補情報の形式が不正です');
      }

      final result = <String, JsVideoLink>{};

      for (final entry in value) {
        if (entry is! Map ||
            entry['url'] is! String ||
            entry['source'] is! String) {
          continue;
        }

        final source = entry['source'] as String;
        if (source.length > 80) continue;

        try {
          final url = jsVideoUri(entry['url'] as String);
          result.putIfAbsent(url.toString(), () => JsVideoLink(url, source));
        } on FormatException {
          // blob・HTTP・ローカルURL等は候補にしない。
        }
      }

      return List.unmodifiable(result.values);
    }

    return JsVideoSnapshot(
      page: jsVideoUri(decoded['page'] as String),
      media: links(decoded['media']),
      frames: links(decoded['frames']),
      hasBlob: decoded['hasBlob'] == true,
    );
  }
}

/// アプリ側から必要な情報だけを読み取る。
/// JSブリッジ、Cookie取得、通信フック、動画の自動再生は使用しない。
/// 別オリジンのiframe内を親から読み取ろうとはしない。
const jsVideoProbeScript = r'''
(() => {
  const media = [];
  const frames = [];
  const mediaSeen = new Set();
  const frameSeen = new Set();
  let hasBlob = false;

  function add(list, seen, value, source) {
    if (typeof value !== 'string' || !value.trim()) return;
    if (value.startsWith('blob:')) {
      hasBlob = true;
      return;
    }
    if (list.length >= 24 || value.length > 8192) return;

    try {
      const url = new URL(value, document.baseURI);
      if (url.protocol !== 'https:' || url.username || url.password) return;
      url.hash = '';
      if (seen.has(url.href)) return;
      seen.add(url.href);
      list.push({url: url.href, source});
    } catch (_) {}
  }

  function addMedia(value, source) {
    add(media, mediaSeen, value, source);
  }

  for (const video of [...document.querySelectorAll('video')].slice(0, 24)) {
    addMedia(video.currentSrc, 'video.currentSrc');
    addMedia(video.getAttribute('src'), 'video.src');
    for (const source of [...video.querySelectorAll('source')].slice(0, 24)) {
      addMedia(source.getAttribute('src'), 'source.src');
    }
  }

  try {
    if (typeof window.jwplayer === 'function') {
      const player = window.jwplayer();
      const playlist = player && player.getPlaylist && player.getPlaylist();
      if (Array.isArray(playlist)) {
        for (const item of playlist.slice(0, 12)) {
          if (!item || typeof item !== 'object') continue;
          addMedia(item.file, 'JW Player file');
          if (Array.isArray(item.sources)) {
            for (const source of item.sources.slice(0, 24)) {
              if (source && typeof source === 'object') {
                addMedia(source.file || source.src, 'JW Player source');
              }
            }
          }
        }
      }
    }
  } catch (_) {}

  let visited = 0;
  function visit(value, depth) {
    if (++visited > 5000 || depth > 20 || !value) return;
    if (Array.isArray(value)) {
      for (const item of value.slice(0, 100)) visit(item, depth + 1);
      return;
    }
    if (typeof value !== 'object') return;

    const types = Array.isArray(value['@type'])
      ? value['@type'] : [value['@type']];
    if (types.some(type => type === 'VideoObject' ||
        type === 'https://schema.org/VideoObject' ||
        type === 'http://schema.org/VideoObject')) {
      const urls = Array.isArray(value.contentUrl)
        ? value.contentUrl : [value.contentUrl];
      for (const url of urls.slice(0, 24)) addMedia(url, 'VideoObject');
    }

    for (const child of Object.values(value).slice(0, 100)) {
      if (child && typeof child === 'object') visit(child, depth + 1);
    }
  }

  for (const script of [...document.querySelectorAll(
      'script[type="application/ld+json"]')].slice(0, 16)) {
    try {
      if (script.textContent.length <= 200000) {
        visit(JSON.parse(script.textContent), 0);
      }
    } catch (_) {}
  }

  try {
    for (const entry of performance.getEntriesByType('resource').slice(-500)) {
      if (/\.(?:m3u8|mp4)(?:$|[?&#])/i.test(entry.name)) {
        addMedia(entry.name, 'resource candidate');
      }
    }
  } catch (_) {}

  for (const frame of [...document.querySelectorAll('iframe')].slice(0, 24)) {
    for (const attribute of ['src', 'data-src', 'data-litespeed-src']) {
      add(frames, frameSeen, frame.getAttribute(attribute), 'iframe');
    }
  }

  return JSON.stringify({
    page: location.href,
    media,
    frames,
    hasBlob
  });
})()
''';
