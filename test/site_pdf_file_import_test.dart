import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/saved_site_pdf_store.dart';
import 'package:offline_comic_reader/services/site_pdf_file_import.dart';

void main() {
  late Directory sandbox;
  late SavedSitePdfStore store;

  final pdf = utf8.encode('%PDF-1.7\nexample\n%%EOF\n');

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('site-pdf-import-test-');
    store = SavedSitePdfStore(Directory('${sandbox.path}/saved'));
  });

  tearDown(() async {
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  });

  test('valid PDF is copied into the existing completed layout', () async {
    final file = await importSitePdfStream(
      store: store,
      source: Stream<List<int>>.value(pdf),
      expectedBytes: pdf.length,
    );

    expect(await file.readAsBytes(), pdf);
    expect(
      file.uri.pathSegments.last,
      matches(RegExp(r'^[a-f0-9]{64}[.]pdf$')),
    );
    expect((await store.validateFile(file)).path, file.path);
  });

  test('same PDF reuses the existing saved file', () async {
    Future<File> import() => importSitePdfStream(
      store: store,
      source: Stream<List<int>>.value(pdf),
      expectedBytes: pdf.length,
    );

    final first = await import();
    final second = await import();

    expect(second.path, first.path);
    expect(await first.readAsBytes(), pdf);
  });

  test('reading a source file does not alter or remove it', () async {
    final original = File('${sandbox.path}/original.pdf');
    await original.writeAsBytes(pdf);

    final saved = await importSitePdfStream(
      store: store,
      source: original.openRead(),
      expectedBytes: await original.length(),
    );

    expect(saved.path, isNot(original.path));
    expect(await original.exists(), isTrue);
    expect(await original.readAsBytes(), pdf);
  });

  test('HTML is rejected instead of being treated as PDF', () async {
    final html = utf8.encode('<html>access denied</html>');

    await expectLater(
      importSitePdfStream(
        store: store,
        source: Stream<List<int>>.value(html),
        expectedBytes: html.length,
      ),
      throwsA(isA<SavedSitePdfException>()),
    );
  });

  test('incomplete file is rejected', () async {
    await expectLater(
      importSitePdfStream(
        store: store,
        source: Stream<List<int>>.value(pdf),
        expectedBytes: pdf.length + 1,
      ),
      throwsA(isA<SavedSitePdfException>()),
    );
  });

  test('unexpected extra bytes are rejected', () async {
    await expectLater(
      importSitePdfStream(
        store: store,
        source: Stream<List<int>>.value([...pdf, 0]),
        expectedBytes: pdf.length,
      ),
      throwsA(isA<SavedSitePdfException>()),
    );
  });

  test('oversized metadata is rejected before consuming the stream', () async {
    await expectLater(
      importSitePdfStream(
        store: store,
        source: const Stream<List<int>>.empty(),
        expectedBytes: sitePdfFileImportMaxBytes + 1,
      ),
      throwsA(isA<SavedSitePdfException>()),
    );
  });

  test('failed import leaves no per-import temporary directory', () async {
    final invalid = List<int>.filled(20, 65);

    await expectLater(
      importSitePdfStream(
        store: store,
        source: Stream<List<int>>.value(invalid),
        expectedBytes: invalid.length,
      ),
      throwsA(isA<SavedSitePdfException>()),
    );

    final staging = Directory('${store.root.path}/imports-v1');
    expect(await staging.list().toList(), isEmpty);
  });
}
