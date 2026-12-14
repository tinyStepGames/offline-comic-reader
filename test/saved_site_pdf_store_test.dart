import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:offline_comic_reader/services/saved_site_pdf_store.dart';

void main() {
  late Directory root;
  late Directory completed;
  late SavedSitePdfStore store;

  const workA = 'https://pdftoshokan.com/manga/100';
  const workB = 'https://pdftoshokan.com/manga/200';

  Future<File> createPdf(String text) async {
    final bytes = utf8.encode('%PDF-1.7\n$text\n%%EOF');
    final digest = sha256.convert(bytes).toString();

    final file = File(p.join(completed.path, '$digest.pdf'));

    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('saved-site-pdf-test-');

    completed = Directory(p.join(root.path, 'completed'));
    await completed.create();

    store = SavedSitePdfStore(root);
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('作品URLの末尾スラッシュは同じ作品として扱う', () {
    expect(savedSitePdfWorkKey(workA), savedSitePdfWorkKey('$workA/'));

    expect(savedSitePdfWorkKey(workA), isNot(savedSitePdfWorkKey(workB)));
  });

  test('対象外URLを拒否する', () {
    for (final input in [
      'https://example.com/manga/100',
      'http://pdftoshokan.com/manga/100',
      'https://pdftoshokan.com/decode.php?token=example',
      '$workA?token=example',
    ]) {
      expect(
        () => savedSitePdfWorkKey(input),
        throwsA(isA<SavedSitePdfException>()),
      );
    }
  });

  test('既存のPDFを未登録として発見できる', () async {
    final pdf = await createPdf('existing');

    final entries = await store.listForWork(workA);

    expect(entries, hasLength(1));
    expect(entries.single.registered, isFalse);
    expect(entries.single.file.path, pdf.path);
  });

  test('登録後、新しいStoreでも作品との対応を復元できる', () async {
    final pdf = await createPdf('registered');
    final originalStat = await pdf.stat();

    await store.record(
      workUrl: workA,
      workTitle: '作品A',
      file: pdf,
      label: '1巻',
    );

    final freshStore = SavedSitePdfStore(root);
    final entries = await freshStore.listForWork(workA);

    expect(entries, hasLength(1));
    expect(entries.single.registered, isTrue);
    expect(entries.single.label, '1巻');
    expect((await pdf.stat()).modified, originalStat.modified);
    expect((await pdf.stat()).size, originalStat.size);
  });

  test('他作品の登録済みPDFを混ぜない', () async {
    final pdf = await createPdf('work-a');

    await store.record(workUrl: workA, workTitle: '作品A', file: pdf);

    expect(await store.listForWork(workB), isEmpty);
    expect(await store.listForWork(workA), hasLength(1));
  });

  test('登録済みを未登録より先に表示する', () async {
    final registered = await createPdf('registered');
    await createPdf('unregistered');

    await store.record(workUrl: workA, workTitle: '作品A', file: registered);

    final entries = await store.listForWork(workA);

    expect(entries, hasLength(2));
    expect(entries.first.registered, isTrue);
    expect(entries.last.registered, isFalse);
  });

  test('削除済みPDFを登録一覧から返さない', () async {
    final pdf = await createPdf('deleted');

    await store.record(workUrl: workA, workTitle: '作品A', file: pdf);

    await pdf.delete();

    expect(await store.listForWork(workA), isEmpty);
  });

  test('HTMLをPDFとして開かない', () async {
    final name = '${'a' * 64}.pdf';
    final file = File(p.join(completed.path, name));

    await file.writeAsString('<html>not a PDF</html>');

    await expectLater(
      store.validateFile(file),
      throwsA(isA<SavedSitePdfException>()),
    );
  });

  test('専用フォルダー外のPDFを登録しない', () async {
    final outside = File(p.join(root.path, '${'b' * 64}.pdf'));

    await outside.writeAsString('%PDF-1.7\noutside\n%%EOF');

    await expectLater(
      store.record(workUrl: workA, workTitle: '作品A', file: outside),
      throwsA(isA<SavedSitePdfException>()),
    );

    expect(await outside.exists(), isTrue);
  });

  test('登録情報が壊れてもPDFを未登録として発見できる', () async {
    final pdf = await createPdf('broken-index');
    final digest = p.basenameWithoutExtension(pdf.path);

    final index = Directory(p.join(root.path, 'saved-index-v1'));
    await index.create();

    await File(
      p.join(index.path, '${savedSitePdfWorkKey(workA)}_$digest.json'),
    ).writeAsString('{broken json');

    final entries = await store.listForWork(workA);

    expect(entries, hasLength(1));
    expect(entries.single.registered, isFalse);
    expect(await pdf.exists(), isTrue);
  });

  test('登録JSONに生の作品URLを保存しない', () async {
    final pdf = await createPdf('private-url');

    await store.record(workUrl: workA, workTitle: '作品A', file: pdf);

    final index = Directory(p.join(root.path, 'saved-index-v1'));
    final files = await index
        .list()
        .where((entity) => entity is File)
        .cast<File>()
        .toList();

    expect(files, hasLength(1));

    final text = await files.single.readAsString();

    expect(text, isNot(contains(workA)));
    expect(text, isNot(contains('https://')));
    expect(jsonDecode(text), isA<Map<String, dynamic>>());
  });

  test('再登録してもPDF本体を変更しない', () async {
    final pdf = await createPdf('re-register');

    await store.record(
      workUrl: workA,
      workTitle: '作品A',
      file: pdf,
      label: '1巻',
    );

    final stat = await pdf.stat();

    await store.record(
      workUrl: workA,
      workTitle: '作品A',
      file: pdf,
      label: '第1巻',
    );

    final entries = await store.listForWork(workA);

    expect(entries.single.label, '第1巻');
    expect((await pdf.stat()).modified, stat.modified);
    expect((await pdf.stat()).size, stat.size);
  });
}
