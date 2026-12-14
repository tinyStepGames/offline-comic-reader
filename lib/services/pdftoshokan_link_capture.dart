import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import 'html_probe.dart';

// pdftoshokan-link-capture-v1
// pdftoshokan-link-capture-v2
//
// 対象サイトの表示後HTMLのコピーだけを加工する。
// 追加通信・クリック・元ページDOMの書き換えは行わない。
//
// 動的な属性については、既知のURL接頭辞と繰り返しXORの整合性を
// 確認する。異なる2作品以上で同じ属性名・キーが成立する場合だけ採用。
// サイトの将来の形式まで保証するものではない。
String normalizePdftoshokanWorkLinks(String source, {required Uri pageUri}) {
  if (pageUri.scheme != 'https' ||
      pageUri.host != 'pdftoshokan.com' ||
      pageUri.userInfo.isNotEmpty ||
      pageUri.origin != 'https://pdftoshokan.com') {
    return source;
  }

  if (utf8.encode(source).length > HtmlProbeClient.maxBytes) {
    throw const FormatException('表示後HTMLが上限の2MiBを超えています');
  }

  final document = html_parser.parse(source);
  final anchors = document.querySelectorAll('article .entry-title a');

  if (anchors.length > 2000) return source;

  final entries = <({int index, String signature, String url, bool legacy})>[];

  final support = <String, Set<String>>{};

  for (var index = 0; index < anchors.length; index++) {
    final anchor = anchors[index];

    // 空のhrefも含め、既存のhrefは変更しない。
    if (anchor.attributes.containsKey('href')) continue;
    if (anchor.attributes.length > 32) continue;

    for (final attribute in anchor.attributes.entries) {
      final name = attribute.key.toString();

      // 確認した独自属性に似た名前だけを候補とする。
      if (!RegExp(r'^[a-z][0-9]{1,8}$').hasMatch(name)) continue;

      final bytes = _hexBytes(attribute.value);
      if (bytes == null) continue;

      for (final candidate in _decodeCandidates(bytes)) {
        final signature = jsonEncode([name, candidate.key]);
        final legacy = name == 's1603' && candidate.key == 'x943194';

        entries.add((
          index: index,
          signature: signature,
          url: candidate.url,
          legacy: legacy,
        ));

        support.putIfAbsent(signature, () => <String>{}).add(candidate.url);
      }
    }
  }

  final accepted = <int, Set<String>>{};

  for (final entry in entries) {
    // 実確認済みの旧形式は互換維持。
    // 新しい形式は異なるURLが2件以上必要。
    if (!entry.legacy && (support[entry.signature]?.length ?? 0) < 2) {
      continue;
    }

    accepted.putIfAbsent(entry.index, () => <String>{}).add(entry.url);
  }

  var changed = false;

  for (final entry in accepted.entries) {
    // 複数の候補URLが成立した要素は推測で決めない。
    if (entry.value.length != 1) continue;

    anchors[entry.key].attributes['href'] = entry.value.single;
    changed = true;
  }

  if (!changed) return source;

  final result = document.outerHtml;

  if (utf8.encode(result).length > HtmlProbeClient.maxBytes) {
    throw const FormatException('リンク補完後のHTMLが上限の2MiBを超えています');
  }

  return result;
}

List<int>? _hexBytes(String encoded) {
  if (encoded.length < 2 ||
      encoded.length > 2048 ||
      encoded.length.isOdd ||
      !RegExp(r'^[0-9a-fA-F]+$').hasMatch(encoded)) {
    return null;
  }

  return [
    for (var offset = 0; offset < encoded.length; offset += 2)
      int.parse(encoded.substring(offset, offset + 2), radix: 16),
  ];
}

List<({String key, String url})> _decodeCandidates(List<int> bytes) {
  const prefix = 'https://pdftoshokan.com/manga/';

  if (bytes.length <= prefix.length) return const [];

  final results = <({String key, String url})>[];

  // 接頭辞の範囲で各キー位置を複数回確認できる短い周期に限定。
  for (var period = 1; period <= 12; period++) {
    if (prefix.length < period * 2) continue;

    final key = List<int>.filled(period, -1);
    var consistent = true;

    for (var index = 0; index < prefix.length; index++) {
      final value = bytes[index] ^ prefix.codeUnitAt(index);
      final slot = index % period;

      if (value < 33 || value > 126) {
        consistent = false;
        break;
      }

      if (key[slot] != -1 && key[slot] != value) {
        consistent = false;
        break;
      }

      key[slot] = value;
    }

    if (!consistent || key.contains(-1)) continue;

    final decoded = String.fromCharCodes([
      for (var index = 0; index < bytes.length; index++)
        bytes[index] ^ key[index % period],
    ]);

    if (!RegExp(
      r'^https://pdftoshokan[.]com/manga/[0-9]+$',
    ).hasMatch(decoded)) {
      continue;
    }

    results.add((key: String.fromCharCodes(key), url: decoded));
  }

  return results;
}
