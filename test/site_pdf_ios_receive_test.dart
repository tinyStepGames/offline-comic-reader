import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_pdf_ios_download_policy.dart';
import 'package:offline_comic_reader/services/site_pdf_web_download.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('iOS PDF blob policy', () {
    const id = '12345678-abcd-1234-abcd-123456789abc';

    test('accepts only the viewer origin and a UUID blob path', () {
      expect(
        isSitePdfViewerBlobUrl('blob:https://pdftoshokan.com/$id'),
        isTrue,
      );

      expect(
        isSitePdfViewerBlobUrl('blob:https://pdftoshokan.com:443/$id'),
        isTrue,
      );
    });

    test('rejects other origins, credentials, ports and extra data', () {
      for (final input in <String?>[
        null,
        '',
        'https://pdftoshokan.com/$id',
        'blob:http://pdftoshokan.com/$id',
        'blob:https://example.com/$id',
        'blob:https://pdftoshokan.com.example.com/$id',
        'blob:https://user@pdftoshokan.com/$id',
        'blob:https://pdftoshokan.com:444/$id',
        'blob:https://pdftoshokan.com/$id?x=1',
        'blob:https://pdftoshokan.com/$id#fragment',
        'blob:https://pdftoshokan.com/not-a-uuid',
        'blob:null/$id',
      ]) {
        expect(isSitePdfViewerBlobUrl(input), isFalse, reason: input);
      }
    });
  });

  group('iOS PDF receive channel', () {
    const channel = MethodChannel(
      'com.pichillilorenzo/flutter_inappwebview_ios-pdf-test',
    );

    late Directory directory;
    late List<String> calls;
    late Future<Object?> Function(MethodCall call) handler;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp(
        'ios-pdf-channel-test-',
      );
      calls = [];

      handler = (call) async {
        if (call.method == 'ocrSitePdfSnapshot') {
          return <String, Object>{
            'state': 'failed',
            'code': 'interrupted',
            'received': 0,
            'total': -1,
          };
        }

        return null;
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

    test('receives a native temporary file through the iOS channel', () async {
      final source = File(p.join(directory.path, 'ocr-ios-test.tmp'));
      await source.writeAsString('%PDF-1.7\nexample\n%%EOF');

      handler = (call) async {
        if (call.method == 'ocrSitePdfArm') {
          expect(
            (call.arguments as Map)['directory'],
            await directory.resolveSymbolicLinks(),
          );
        }

        if (call.method == 'ocrSitePdfSnapshot') {
          return <String, Object>{
            'state': 'completed',
            'code': '',
            'received': await source.length(),
            'total': await source.length(),
            'path': source.path,
          };
        }

        return null;
      };

      final file = await SitePdfWebDownloadSession.ios(
        viewId: 'ios-pdf-test',
      ).receive(directory: directory);

      expect(await file.exists(), isTrue);
      expect(p.basename(p.dirname(file.path)), 'completed');
      expect(await file.readAsString(), startsWith('%PDF-'));
      expect(await source.exists(), isFalse);
      expect(calls, [
        'ocrSitePdfArm',
        'ocrSitePdfSnapshot',
        'ocrSitePdfCancel',
      ]);
    });

    test('rejects HTML returned as a completed download', () async {
      final source = File(p.join(directory.path, 'ocr-ios-html.tmp'));
      await source.writeAsString('<html>Not a PDF</html>');

      handler = (call) async {
        if (call.method == 'ocrSitePdfSnapshot') {
          return <String, Object>{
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
        SitePdfWebDownloadSession.ios(
          viewId: 'ios-pdf-test',
        ).receive(directory: directory),
        throwsA(isA<SitePdfWebDownloadException>()),
      );

      expect(calls.last, 'ocrSitePdfCancel');
      expect(
        await Directory(p.join(directory.path, 'completed')).exists(),
        isFalse,
      );
    });

    test('cancels the iOS receiver after a native failure', () async {
      await expectLater(
        SitePdfWebDownloadSession.ios(
          viewId: 'ios-pdf-test',
        ).receive(directory: directory),
        throwsA(isA<SitePdfWebDownloadException>()),
      );

      expect(calls, [
        'ocrSitePdfArm',
        'ocrSitePdfSnapshot',
        'ocrSitePdfCancel',
      ]);
    });

    test('cancel before receive does not arm a native download', () async {
      final session = SitePdfWebDownloadSession.ios(viewId: 'ios-pdf-test');

      await session.cancel();

      await expectLater(
        session.receive(directory: directory),
        throwsA(isA<SitePdfWebDownloadException>()),
      );

      expect(calls, ['ocrSitePdfCancel']);
    });
  });
}
