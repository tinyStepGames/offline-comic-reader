import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'local_pdf_progress.dart';
import 'saved_site_pdf_store.dart';

// site-pdf-device-import-v1
// site-pdf-device-import-canonical-path-v2

const sitePdfFileImportMaxBytes = 256 * 1024 * 1024;

Future<File> importSitePdfStream({
  required SavedSitePdfStore store,
  required Stream<List<int>> source,
  required int expectedBytes,
}) async {
  if (expectedBytes < 8 || expectedBytes > sitePdfFileImportMaxBytes) {
    throw const SavedSitePdfException('PDFのサイズは8バイト以上、256MiB以下にしてください。');
  }

  await store.root.create(recursive: true);

  final staging = Directory(p.join(store.root.path, 'imports-v1'));
  await staging.create(recursive: true);

  final temporaryDirectory = await staging.createTemp('pdf-');

  try {
    final temporary = File(p.join(temporaryDirectory.path, 'selected.tmp'));
    final sink = temporary.openWrite();
    var received = 0;

    try {
      await for (final chunk in source) {
        received += chunk.length;

        if (received > sitePdfFileImportMaxBytes || received > expectedBytes) {
          throw const SavedSitePdfException('PDFのサイズが上限または選択時のサイズを超えました。');
        }

        sink.add(chunk);
      }

      await sink.flush();
    } finally {
      await sink.close();
    }

    if (received != expectedBytes) {
      throw const SavedSitePdfException('PDFの読み取りが完了しませんでした。選び直してください。');
    }

    final handle = await temporary.open();

    try {
      if (!hasLocalPdfHeader(await handle.read(1024))) {
        throw const SavedSitePdfException('選択したファイルをPDFとして確認できませんでした。');
      }
    } finally {
      await handle.close();
    }

    final digest = await sha256.bind(temporary.openRead()).first;

    final completed = Directory(p.join(store.root.path, 'completed'));
    await completed.create(recursive: true);

    final destination = File(p.join(completed.path, '$digest.pdf'));

    if (await destination.exists()) {
      // validateFileが返す検証・正規化済みファイルを使う。
      // 未正規化のdestinationを返さない。
      final existing = await store.validateFile(destination);

      final existingDigest = await sha256.bind(existing.openRead()).first;

      if (existingDigest != digest) {
        throw const SavedSitePdfException('既存の保存PDFを確認できませんでした。上書きはしていません。');
      }

      return existing;
    }

    final saved = await temporary.rename(destination.path);

    // 初回も再利用時も同じ検証・正規化を通す。
    return store.validateFile(saved);
  } finally {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  }
}
