import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

import 'html_probe.dart';
import 'search_first_page_url.dart';
import 'rule_browse_client.dart';

// browse-auth-recovery-url-v2

bool isBrowseAccessDenied(Object error) {
  if (error is HtmlProbeHttpException) {
    return error.statusCode == 401 || error.statusCode == 403;
  }

  if (error is DioException) {
    final status = error.response?.statusCode;

    return error.type == DioExceptionType.badResponse &&
        (status == 401 || status == 403);
  }

  if (error is StateError) {
    return RegExp(
      r'^本文ページの取得に失敗しました：HTTP (401|403)$',
    ).hasMatch(error.message.toString());
  }

  return false;
}

class BrowseAuthRecoveryRequest {
  BrowseAuthRecoveryRequest({
    required this.input,
    required this.allowedOrigin,
    required this.groupSelector,
  }) {
    final target = htmlProbeUri(input);

    if (target.origin != allowedOrigin) {
      throw const FormatException('取得元が一致しません');
    }

    if (groupSelector.trim().isEmpty ||
        groupSelector.length > 8192 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(groupSelector)) {
      throw const FormatException('一覧のまとまりを確認してください');
    }
  }

  final String input;
  final String allowedOrigin;
  final String groupSelector;

  void validatePage(HtmlProbePage page) {
    final target = htmlProbeUri(input);
    final actual = htmlProbeUri(page.uri.toString());

    if (actual.origin != allowedOrigin ||
        _targetKey(actual) != _targetKey(target)) {
      final sameOrigin = actual.origin == target.origin;
      final samePath = _normalizedPath(actual) == _normalizedPath(target);
      final sameQuery =
          actual.hasQuery == target.hasQuery && actual.query == target.query;

      throw FormatException(
        '目的の一覧とは異なるURLになったため、取り込みを停止しました。\n'
        '認証後に目的の一覧へ戻ってから取得してください。\n\n'
        '要求した接続先：${_displayLocation(target)}\n'
        '取得した接続先：${_displayLocation(actual)}\n'
        '接続先の一致：${sameOrigin ? "はい" : "いいえ"}\n'
        'ページのパスの一致：${samePath ? "はい" : "いいえ"}\n'
        'URLパラメーターの一致：${sameQuery ? "はい" : "いいえ"}\n'
        '要求側のパラメーター：${target.hasQuery ? "あり" : "なし"}\n'
        '取得側のパラメーター：${actual.hasQuery ? "あり" : "なし"}\n'
        'パラメーターの値とフラグメントは表示していません。',
      );
    }

    final bytes = utf8.encode(page.source).length;

    if (page.source.trim().isEmpty ||
        bytes > HtmlProbeClient.maxBytes ||
        page.bytes != bytes) {
      throw const FormatException('取得したHTMLのサイズを確認できません');
    }

    final document = html_parser.parse(page.source);

    if (document.querySelectorAll(groupSelector).isEmpty) {
      throw const FormatException(
        '一覧のまとまりが見つかりません。'
        '認証画面のままではないか確認してください。',
      );
    }
  }

  void validateRequest({
    required String input,
    required String allowedOrigin,
    required String groupSelector,
  }) {
    if (allowedOrigin != this.allowedOrigin ||
        groupSelector != this.groupSelector ||
        _targetKey(htmlProbeUri(input)) !=
            _targetKey(htmlProbeUri(this.input))) {
      throw const FormatException('取得条件が変わったため、確認したHTMLは使用しません。');
    }
  }
}

String _normalizedPath(Uri uri) {
  // pdftoshokan-search-first-page-v1
  // 同じ検索語の /page/1 の有無だけを同一視する。
  // origin・検索語・2ページ目以降・クエリの検証は維持する。
  uri = htmlProbeUri(canonicalSearchFirstPageUrl(uri.toString()));
  var path = uri.path;

  // https://example.com と https://example.com/ を同じにする。
  if (path.isEmpty) return '/';

  // 従来どおり、同じページの末尾スラッシュ差を許容する。
  if (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }

  // browse-auth-first-page-alias-v1
  // このサイトの先頭一覧だけに適用する。
  // 別サイト・2ページ目以降・クエリの違いは許容しない。
  if (uri.origin == 'https://pdftoshokan.com' && path == '/page/1') {
    return '/';
  }

  return path;
}

String _targetKey(Uri uri) {
  return uri.replace(path: _normalizedPath(uri)).removeFragment().toString();
}

String _displayLocation(Uri uri) {
  // クエリ・フラグメント・認証情報は表示しない。
  // パスの表示は画面上での違いの確認用。
  final path = uri.path.isEmpty ? '/' : uri.path;
  return '${uri.origin}$path';
}

RenderedRulePageFetcher capturedBrowseRecoveryFetcher(
  BrowseAuthRecoveryRequest request,
  HtmlProbePage page,
) {
  request.validatePage(page);
  var used = false;

  return (
    String input, {
    required CancelToken cancelToken,
    required String allowedOrigin,
    required String groupSelector,
  }) async {
    if (cancelToken.isCancelled) {
      throw StateError('取得を中止しました');
    }

    request.validateRequest(
      input: input,
      allowedOrigin: allowedOrigin,
      groupSelector: groupSelector,
    );

    if (used) {
      throw StateError('確認したHTMLは既に使用済みです');
    }

    request.validatePage(page);
    used = true;

    return page;
  };
}
