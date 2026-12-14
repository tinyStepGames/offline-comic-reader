import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/saved_site_pdf_store.dart';
import 'package:offline_comic_reader/services/saved_site_pdf_volume_links.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late SavedSitePdfStore store;
  late SavedSitePdfVolumeLinks links;

  const workA = 'https://pdftoshokan.com/manga/100';
  const workB = 'https://pdftoshokan.com/manga/200';

  Future<File> createPdf(String text) async {
    final bytes = utf8.encode('%PDF-1.7\n$text\n%%EOF');
    final digest = sha256.convert(bytes).toString();

    final directory = Directory(p.join(root.path, 'completed'));
    await directory.create(recursive: true);

    final file = File(p.join(directory.path, '$digest.pdf'));
    await file.writeAsBytes(bytes, flush: true);

    return file;
  }

  Future<File> registeredPdf(String text) async {
    final file = await createPdf(text);

    await store.record(workUrl: workA, workTitle: '作品A', file: file);

    return file;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('saved-pdf-volume-test-');

    store = SavedSitePdfStore(root);
    links = SavedSitePdfVolumeLinks(store);
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('巻タイトルの前後空白と連続空白を正規化する', () {
    expect(
      savedSitePdfVolumeKey('  第1巻   前編  '),
      savedSitePdfVolumeKey('第1巻 前編'),
    );

    expect(savedSitePdfVolumeKey('1'), isNot(savedSitePdfVolumeKey('2')));
  });

  test('空の巻タイトルを拒否する', () {
    expect(
      () => savedSitePdfVolumeKey('  '),
      throwsA(isA<SavedSitePdfException>()),
    );
  });

  test('対応付けされていない巻は直接開かない', () async {
    await registeredPdf('unlinked');

    expect(await links.find(workUrl: workA, volumeTitle: '1'), isNull);
  });

  test('確認済みの巻対応を再起動相当でも復元できる', () async {
    final pdf = await registeredPdf('volume-one');

    await links.save(workUrl: workA, volumeTitle: '1', file: pdf);

    final fresh = SavedSitePdfVolumeLinks(SavedSitePdfStore(root));

    final found = await fresh.find(workUrl: workA, volumeTitle: '1');

    expect(found, isNotNull);
    expect(found!.path, await pdf.resolveSymbolicLinks());
  });

  test('別作品・別巻へ対応を流用しない', () async {
    final pdf = await registeredPdf('isolation');

    await links.save(workUrl: workA, volumeTitle: '1', file: pdf);

    expect(await links.find(workUrl: workA, volumeTitle: '2'), isNull);

    expect(await links.find(workUrl: workB, volumeTitle: '1'), isNull);
  });

  test('作品末尾スラッシュの違いで対応が失われない', () async {
    final pdf = await registeredPdf('slash');

    await links.save(workUrl: workA, volumeTitle: '1', file: pdf);

    expect(await links.find(workUrl: '$workA/', volumeTitle: '1'), isNotNull);
  });

  test('未登録PDFは巻へ勝手に割り当てない', () async {
    final pdf = await createPdf('unregistered');

    await expectLater(
      links.save(workUrl: workA, volumeTitle: '1', file: pdf),
      throwsA(isA<SavedSitePdfException>()),
    );
  });

  test('削除済みPDFの対応は開かずに未取得扱いへ戻す', () async {
    final pdf = await registeredPdf('deleted');

    await links.save(workUrl: workA, volumeTitle: '1', file: pdf);

    await pdf.delete();

    expect(await links.find(workUrl: workA, volumeTitle: '1'), isNull);
  });

  test('対応情報が壊れていてもPDF本体を削除しない', () async {
    final pdf = await registeredPdf('broken');

    await links.save(workUrl: workA, volumeTitle: '1', file: pdf);

    final directory = Directory(p.join(root.path, 'volume-links-v1'));

    final records = await directory
        .list()
        .where((entity) => entity is File)
        .cast<File>()
        .toList();

    await records.single.writeAsString('{broken');

    expect(await links.find(workUrl: workA, volumeTitle: '1'), isNull);

    expect(await pdf.exists(), isTrue);
  });

  test('不正なPDFパスを対応情報から組み立てない', () async {
    final pdf = await registeredPdf('invalid-digest');

    await links.save(workUrl: workA, volumeTitle: '1', file: pdf);

    final directory = Directory(p.join(root.path, 'volume-links-v1'));

    final records = await directory
        .list()
        .where((entity) => entity is File)
        .cast<File>()
        .toList();

    final value =
        jsonDecode(await records.single.readAsString()) as Map<String, dynamic>;

    value['digest'] = '../outside';

    await records.single.writeAsString(jsonEncode(value));

    expect(await links.find(workUrl: workA, volumeTitle: '1'), isNull);

    expect(await pdf.exists(), isTrue);
  });

  test('対応情報に生URLや巻タイトルを保存しない', () async {
    final pdf = await registeredPdf('private');

    await links.save(workUrl: workA, volumeTitle: '秘密の巻名', file: pdf);

    final directory = Directory(p.join(root.path, 'volume-links-v1'));

    final records = await directory
        .list()
        .where((entity) => entity is File)
        .cast<File>()
        .toList();

    final text = await records.single.readAsString();

    expect(text, isNot(contains(workA)));
    expect(text, isNot(contains('https://')));
    expect(text, isNot(contains('秘密の巻名')));
  });

  test('対応付けでPDF本体と更新時刻を変えない', () async {
    final pdf = await registeredPdf('unchanged');
    final before = await pdf.stat();
    final bytes = await pdf.readAsBytes();

    await links.save(workUrl: workA, volumeTitle: '1', file: pdf);

    await links.find(workUrl: workA, volumeTitle: '1');

    final after = await pdf.stat();

    expect(after.size, before.size);
    expect(after.modified, before.modified);
    expect(await pdf.readAsBytes(), bytes);
  });

  test('確認して対応付け直せる', () async {
    final first = await registeredPdf('first');
    final second = await registeredPdf('second');

    await links.save(workUrl: workA, volumeTitle: '1', file: first);

    await links.save(workUrl: workA, volumeTitle: '1', file: second);

    final found = await links.find(workUrl: workA, volumeTitle: '1');

    expect(found!.path, await second.resolveSymbolicLinks());
    expect(await first.exists(), isTrue);
    expect(await second.exists(), isTrue);
  });
}
