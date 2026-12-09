import 'dart:async';

import 'package:dio/dio.dart';

import 'video_download_engine.dart';

/// URLやレスポンス本文を、そのまま画面・ログへ出さない。
String videoPreviewFailure(Object error) {
  int? status;

  if (error is DioException) {
    status = error.response?.statusCode;

    if (status == null &&
        (error.type == DioExceptionType.connectionTimeout ||
            error.type == DioExceptionType.receiveTimeout ||
            error.type == DioExceptionType.sendTimeout)) {
      return '通信がタイムアウトしました。';
    }
  }

  status ??= int.tryParse(
    RegExp(
          r'\bHTTP\s+([1-5][0-9]{2})\b',
        ).firstMatch(error.toString())?.group(1) ??
        '',
  );

  if (status != null) {
    if (status == 401 || status == 403) {
      return 'HTTP $status：配信元がこの要求を拒否しました。'
          '拒否の具体的な条件までは、この結果だけでは特定できません。';
    }

    if (status == 404 || status == 410) {
      return 'HTTP $status：このURLでは対象を取得できませんでした。'
          'URLの有効期限や公開状態は別途確認が必要です。';
    }

    return 'HTTP $status：配信元から正常な応答を取得できませんでした。';
  }

  if (error is TimeoutException) {
    return '確認処理がタイムアウトしました。';
  }

  if (error is FormatException) {
    return '応答の形式、またはURLを確認できませんでした。'
        'HTMLのエラーページや未対応の形式の可能性があります。';
  }

  if (error is DioException) {
    return '通信に失敗しました。'
        'HTTPステータスを確認できないため、'
        '接続・TLS・名前解決などのどこで失敗したかは未確定です。';
  }

  return '動画を開けませんでした。'
      'このエラーからはHTTPステータスを確認できません。'
      '「通信・形式を確認」で候補URLの応答を調べてください。';
}

String videoPreviewInspectionSummary(VideoInspection inspection) {
  if (inspection.isMp4) {
    return 'MP4と判定できる先頭データを取得できました。'
        '\n動画全体・コーデック・シーク・音声の再生は未確認です。';
  }

  if (inspection.isMaster) {
    return 'HLSの画質一覧（マスタープレイリスト）を取得できました。'
        '\n画質別プレイリスト・映像断片・鍵の取得や、'
        'アプリ内再生の成功は確認していません。';
  }

  return 'HLS形式のプレイリストを取得できました。'
      '\n映像断片・鍵の取得や、アプリ内再生の成功は確認していません。';
}
