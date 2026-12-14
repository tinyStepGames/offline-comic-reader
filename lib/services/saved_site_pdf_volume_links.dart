import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'saved_site_pdf_store.dart';

// saved-site-pdf-volume-direct-v1

String savedSitePdfVolumeKey(String title) {
  final normalized = title.replaceAll(RegExp(r'\s+'), ' ').trim();

  if (normalized.isEmpty || normalized.length > 500) {
    throw const SavedSitePdfException('巻のタイトルが空、または長すぎます。');
  }

  return sha256.convert(utf8.encode(normalized)).toString();
}

/// 利用者が確認した作品・巻・保存PDFの対応のみを記録する。
///
/// PDF本体と読書位置には書き込まない。
/// サイトのトークン付きURLはキーに使用しない。
class SavedSitePdfVolumeLinks {
  SavedSitePdfVolumeLinks(this.store);

  final SavedSitePdfStore store;

  Directory get _directory =>
      Directory(p.join(store.root.path, 'volume-links-v1'));

  File _record(String workKey, String volumeKey) =>
      File(p.join(_directory.path, '${workKey}_$volumeKey.json'));

  Future<File?> find({
    required String workUrl,
    required String volumeTitle,
  }) async {
    final workKey = savedSitePdfWorkKey(workUrl);
    final volumeKey = savedSitePdfVolumeKey(volumeTitle);
    final record = _record(workKey, volumeKey);

    if (!await record.exists()) return null;

    try {
      final stat = await record.stat();

      if (stat.size > 8192) return null;

      final decoded = jsonDecode(await record.readAsString());

      if (decoded is! Map<String, dynamic> ||
          decoded['version'] != 1 ||
          decoded['workKey'] != workKey ||
          decoded['volumeKey'] != volumeKey ||
          decoded['confirmed'] != true) {
        return null;
      }

      final digest = decoded['digest'];

      if (digest is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
        return null;
      }

      final candidate = File(
        p.join(store.root.path, 'completed', '$digest.pdf'),
      );

      return await store.validateFile(candidate);
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    } on SavedSitePdfException {
      return null;
    }
  }

  Future<void> save({
    required String workUrl,
    required String volumeTitle,
    required File file,
  }) async {
    final workKey = savedSitePdfWorkKey(workUrl);
    final volumeKey = savedSitePdfVolumeKey(volumeTitle);
    final actual = await store.validateFile(file);
    final digest = p.basenameWithoutExtension(actual.path);

    final entries = await store.listForWork(workUrl);
    final belongsToWork = entries.any(
      (entry) => entry.registered && entry.digest == digest,
    );

    if (!belongsToWork) {
      throw const SavedSitePdfException('先に、この作品のPDFとして登録してください。');
    }

    await _directory.create(recursive: true);

    final destination = _record(workKey, volumeKey);
    final temporary = File(
      '${destination.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );

    try {
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'workKey': workKey,
          'volumeKey': volumeKey,
          'digest': digest,
          'confirmed': true,
        }),
        flush: true,
      );

      await temporary.rename(destination.path);
    } finally {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
  }
}
