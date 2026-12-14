import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_pdf_web_download.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    'offline_comic_reader/site_pdf_download/test-view',
  );

  late Directory directory;
  late List<String> calls;
  late Future<Object?> Function(MethodCall call) handler;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('webview-pdf-test-');
    calls = [];

    handler = (call) async {
      switch (call.method) {
        case 'arm':
        case 'cancel':
          return null;
        default:
          return {
            'state': 'failed',
            'code': 'interrupted',
            'received': 0,
            'total': -1,
          };
      }
    };

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call.method);
          return handler(call);
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);

    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('未知の状態を拒否する', () {
    expect(
      () => SitePdfWebDownloadSnapshot.parse({'state': 'unknown'}),
      throwsA(isA<SitePdfWebDownloadException>()),
    );
  });

  test('未知のエラー内容や余計な項目は保持しない', () {
    final snapshot = SitePdfWebDownloadSnapshot.parse({
      'state': 'failed',
      'code': 'private-server-message',
      'url': 'https://example.com/private',
      'path': '/private/path',
      'received': -10,
      'total': 'unknown',
    });

    expect(snapshot.code, 'state');
    expect(snapshot.path, isNull);
    expect(snapshot.received, 0);
    expect(snapshot.total, -1);
  });

  test('完了したPDFを専用フォルダーへ移して開ける状態にする', () async {
    final source = File(
      '${directory.path}${Platform.pathSeparator}ocr0001.tmp',
    );

    await source.writeAsString('%PDF-1.7\nexample\n%%EOF');

    handler = (call) async {
      if (call.method == 'snapshot') {
        return {
          'state': 'completed',
          'code': '',
          'received': await source.length(),
          'total': await source.length(),
          'path': source.path,
        };
      }

      return null;
    };

    final file = await SitePdfWebDownloadSession(
      viewId: 'test-view',
    ).receive(directory: directory);

    expect(await file.exists(), isTrue);
    expect(await file.readAsString(), startsWith('%PDF-'));
    expect(file.path, contains('completed'));
    expect(await source.exists(), isFalse);
    expect(calls, ['arm', 'snapshot', 'cancel']);
  });

  test('同じ内容のPDFは既存ファイルを再利用する', () async {
    Future<File> receive(String name) async {
      final source = File(
        '${directory.path}${Platform.pathSeparator}$name.tmp',
      );

      await source.writeAsString('%PDF-1.7\nsame\n%%EOF');

      handler = (call) async {
        if (call.method == 'snapshot') {
          return {
            'state': 'completed',
            'code': '',
            'received': await source.length(),
            'total': await source.length(),
            'path': source.path,
          };
        }

        return null;
      };

      return SitePdfWebDownloadSession(
        viewId: 'test-view',
      ).receive(directory: directory);
    }

    final first = await receive('ocr0001');
    final modified = (await first.stat()).modified;
    final second = await receive('ocr0002');

    expect(second.path, first.path);
    expect((await second.stat()).modified, modified);
  });

  test('HTMLを独自リーダーへ渡さない', () async {
    final source = File(
      '${directory.path}${Platform.pathSeparator}ocr0001.tmp',
    );

    await source.writeAsString('<html>Authentication required</html>');

    handler = (call) async {
      if (call.method == 'snapshot') {
        return {
          'state': 'completed',
          'code': '',
          'received': await source.length(),
          'total': await source.length(),
          'path': source.path,
        };
      }

      return null;
    };

    await expectLater(
      SitePdfWebDownloadSession(
        viewId: 'test-view',
      ).receive(directory: directory),
      throwsA(isA<SitePdfWebDownloadException>()),
    );

    expect(
      await Directory(
        '${directory.path}${Platform.pathSeparator}completed',
      ).exists(),
      isFalse,
    );
    expect(calls.last, 'cancel');
  });

  test('専用ディレクトリー外のファイルを拒否する', () async {
    final outside = await Directory.systemTemp.createTemp(
      'webview-pdf-outside-',
    );

    try {
      final source = File(
        '${outside.path}${Platform.pathSeparator}ocr0001.tmp',
      );

      await source.writeAsString('%PDF-1.7\nexample\n%%EOF');

      handler = (call) async {
        if (call.method == 'snapshot') {
          return {
            'state': 'completed',
            'code': '',
            'received': await source.length(),
            'total': await source.length(),
            'path': source.path,
          };
        }

        return null;
      };

      await expectLater(
        SitePdfWebDownloadSession(
          viewId: 'test-view',
        ).receive(directory: directory),
        throwsA(isA<SitePdfWebDownloadException>()),
      );

      expect(await source.exists(), isTrue);
    } finally {
      await outside.delete(recursive: true);
    }
  });

  test('サイズ超過を拒否する', () async {
    handler = (call) async {
      if (call.method == 'snapshot') {
        return {
          'state': 'downloading',
          'code': '',
          'received': sitePdfWebDownloadMaxBytes + 1,
          'total': -1,
        };
      }

      return null;
    };

    await expectLater(
      SitePdfWebDownloadSession(
        viewId: 'test-view',
      ).receive(directory: directory),
      throwsA(isA<SitePdfWebDownloadException>()),
    );

    expect(calls.last, 'cancel');
  });

  test('開始前のキャンセルでは待機を開始しない', () async {
    final session = SitePdfWebDownloadSession(viewId: 'test-view');

    await session.cancel();

    await expectLater(
      session.receive(directory: directory),
      throwsA(isA<SitePdfWebDownloadException>()),
    );

    expect(calls, ['cancel']);
  });

  test('ネイティブの中断を固定文言で返す', () async {
    await expectLater(
      SitePdfWebDownloadSession(
        viewId: 'test-view',
      ).receive(directory: directory),
      throwsA(
        isA<SitePdfWebDownloadException>().having(
          (error) => error.message,
          'message',
          contains('中断'),
        ),
      ),
    );

    expect(calls.last, 'cancel');
  });
}
