import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/local_pdf_progress.dart';

void main() {
  late Directory directory;
  late LocalPdfProgressStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('local-pdf-test-');

    store = LocalPdfProgressStore(directory);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  String keyFor({int size = 100, int modified = 10}) => localPdfProgressKey(
    path: 'example.pdf',
    size: size,
    modifiedMicros: modified,
  );

  test('PDFヘッダーを判定する', () {
    expect(hasLocalPdfHeader(utf8.encode('%PDF-1.7')), isTrue);
    expect(hasLocalPdfHeader(utf8.encode('\n%PDF-1.4')), isTrue);
    expect(hasLocalPdfHeader(utf8.encode('<html>Error</html>')), isFalse);
    expect(hasLocalPdfHeader([]), isFalse);
  });

  test('未保存なら先頭ページ', () async {
    expect(await store.read(keyFor()), 1);
  });

  test('ページ位置を保存して復元する', () async {
    final key = keyFor();

    await store.write(key, 24);

    expect(await store.read(key), 24);
  });

  test('更新されたファイルは別のキーになる', () {
    expect(keyFor(), isNot(keyFor(size: 101)));
    expect(keyFor(), isNot(keyFor(modified: 11)));
    expect(keyFor(), matches(RegExp(r'^[a-f0-9]{64}$')));
  });

  test('保存の順序を維持する', () async {
    final key = keyFor();

    await Future.wait([
      store.write(key, 2),
      store.write(key, 3),
      store.write(key, 4),
    ]);

    expect(await store.read(key), 4);
  });

  test('不正なキーを拒否する', () {
    expect(() => store.write('../outside', 2), throwsArgumentError);
  });

  test('不正なページ番号を拒否する', () {
    expect(() => store.write(keyFor(), 0), throwsArgumentError);
  });

  test('壊れた保存データでは先頭ページを返す', () async {
    final key = keyFor();

    await File(
      '${directory.path}${Platform.pathSeparator}$key.json',
    ).writeAsString('{broken');

    expect(await store.read(key), 1);
  });
}
