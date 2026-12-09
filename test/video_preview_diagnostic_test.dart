import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/video_download_engine.dart';
import 'package:offline_comic_reader/services/video_preview_diagnostic.dart';

void main() {
  const secret = 'private-token-do-not-display';
  const url = 'https://cdn.example.com/master.m3u8?token=$secret';

  test('一般エラーに含まれるURLとトークンを表示しない', () {
    final text = videoPreviewFailure(StateError('Failed to open $url'));

    expect(text, isNot(contains(secret)));
    expect(text, isNot(contains('cdn.example.com')));
    expect(text, contains('HTTPステータスを確認できません'));
  });

  test('HTTP拒否を表示するが具体的な拒否条件は断定しない', () {
    final text = videoPreviewFailure(StateError('動画の取得に失敗しました：HTTP 403。$url'));

    expect(text, contains('HTTP 403'));
    expect(text, contains('特定できません'));
    expect(text, isNot(contains(secret)));
  });

  test('DioのHTTPステータスを表示してURLは表示しない', () {
    final options = RequestOptions(path: url);
    final error = DioException(
      requestOptions: options,
      response: Response<dynamic>(requestOptions: options, statusCode: 410),
      type: DioExceptionType.badResponse,
    );

    final text = videoPreviewFailure(error);

    expect(text, contains('HTTP 410'));
    expect(text, isNot(contains(secret)));
    expect(text, isNot(contains('削除されました')));
  });

  test('タイムアウトを区別する', () {
    expect(videoPreviewFailure(TimeoutException(url)), contains('タイムアウト'));
    expect(videoPreviewFailure(TimeoutException(url)), isNot(contains(secret)));
  });

  test('形式エラーの本文にあるURLを表示しない', () {
    final text = videoPreviewFailure(const FormatException(url));

    expect(text, contains('形式'));
    expect(text, isNot(contains(secret)));
  });

  test('HLS画質一覧の取得を映像再生の成功と扱わない', () {
    final text = videoPreviewInspectionSummary(
      VideoInspection(
        url: Uri.parse(url),
        isMp4: false,
        playlist: '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nlow.m3u8',
      ),
    );

    expect(text, contains('マスタープレイリスト'));
    expect(text, contains('確認していません'));
    expect(text, isNot(contains(secret)));
  });

  test('HLSプレイリストと映像断片を区別する', () {
    final text = videoPreviewInspectionSummary(
      VideoInspection(
        url: Uri.parse(url),
        isMp4: false,
        playlist: '#EXTM3U\n#EXTINF:5,\nsegment.ts',
      ),
    );

    expect(text, contains('HLS形式'));
    expect(text, contains('映像断片'));
    expect(text, contains('確認していません'));
  });

  test('MP4の先頭確認を動画全体の検証と扱わない', () {
    final text = videoPreviewInspectionSummary(
      VideoInspection(url: Uri.parse(url), isMp4: true),
    );

    expect(text, contains('先頭'));
    expect(text, contains('未確認'));
    expect(text, isNot(contains(secret)));
  });
}
