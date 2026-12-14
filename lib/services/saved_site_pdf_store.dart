import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'local_pdf_progress.dart';
import 'site_document_policy.dart';

// saved-site-pdf-reopen-v1

class SavedSitePdfException implements Exception {
  const SavedSitePdfException(this.message);

  final String message;

  @override
  String toString() => message;
}

String savedSitePdfWorkKey(String input) {
  if (!isSiteDocumentWorkUrl(input)) {
    throw const SavedSitePdfException('対応する作品URLではありません。');
  }

  final uri = Uri.parse(input);
  final path = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;

  final normalized = '${uri.origin}$path';

  return sha256.convert(utf8.encode(normalized)).toString();
}

String _dateLabel(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');

  final local = date.toLocal();

  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

String _cleanLabel(String value, {required String fallback}) {
  final cleaned = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();

  if (cleaned.isEmpty) return fallback;

  return cleaned.length > 120 ? cleaned.substring(0, 120) : cleaned;
}

class SavedSitePdfEntry {
  const SavedSitePdfEntry({
    required this.file,
    required this.digest,
    required this.label,
    required this.bytes,
    required this.date,
    required this.registered,
  });

  final File file;
  final String digest;
  final String label;
  final int bytes;
  final DateTime date;
  final bool registered;

  String get shortId => digest.substring(0, 8);

  String get details =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB'
      ' ・ ${_dateLabel(date)} ・ $shortId';
}

class _SavedRecord {
  const _SavedRecord({
    required this.workKey,
    required this.digest,
    required this.label,
    required this.date,
  });

  final String workKey;
  final String digest;
  final String label;
  final DateTime date;
}

/// PDF本体を変更せず、作品との対応だけを別JSONへ記録する。
///
/// 保存先:
/// - `completed/<content-sha256>.pdf`
/// - `saved-index-v1/<work-sha256>_<content-sha256>.json`
///
/// 生の作品URL、認証Cookie、サイトのトークンは記録しない。
class SavedSitePdfStore {
  SavedSitePdfStore(this.root);

  final Directory root;

  Directory get _completed => Directory(p.join(root.path, 'completed'));
  Directory get _index => Directory(p.join(root.path, 'saved-index-v1'));

  static final _digestPattern = RegExp(r'^[a-f0-9]{64}$');
  static final _pdfPattern = RegExp(r'^([a-f0-9]{64})[.]pdf$');
  static final _recordPattern = RegExp(
    r'^([a-f0-9]{64})_([a-f0-9]{64})[.]json$',
  );

  Future<File> validateFile(File file) async {
    if (!await _completed.exists()) {
      throw const SavedSitePdfException('保存済みPDFのフォルダーがありません。');
    }

    final directType = await FileSystemEntity.type(
      file.path,
      followLinks: false,
    );

    if (directType != FileSystemEntityType.file) {
      throw const SavedSitePdfException('PDFが見つかりません。移動・削除されていないか確認してください。');
    }

    final rootPath = p.normalize(await _completed.resolveSymbolicLinks());

    final actualPath = p.normalize(await file.resolveSymbolicLinks());

    if (!p.equals(p.dirname(actualPath), rootPath) ||
        !_pdfPattern.hasMatch(p.basename(actualPath))) {
      throw const SavedSitePdfException('アプリが保存したPDFではありません。');
    }

    final actual = File(actualPath);
    final stat = await actual.stat();

    if (stat.size < 8 || stat.size > 256 * 1024 * 1024) {
      throw const SavedSitePdfException('保存済みPDFのサイズを確認できませんでした。');
    }

    final handle = await actual.open();

    try {
      if (!hasLocalPdfHeader(await handle.read(1024))) {
        throw const SavedSitePdfException('保存済みファイルをPDFとして確認できませんでした。');
      }
    } finally {
      await handle.close();
    }

    return actual;
  }

  Future<List<_SavedRecord>> _records() async {
    if (!await _index.exists()) return [];

    final result = <_SavedRecord>[];

    await for (final entity in _index.list(followLinks: false)) {
      if (entity is! File) continue;

      final nameMatch = _recordPattern.firstMatch(p.basename(entity.path));

      if (nameMatch == null) continue;

      try {
        final stat = await entity.stat();

        if (stat.size > 16384) continue;

        final decoded = jsonDecode(await entity.readAsString());

        if (decoded is! Map<String, dynamic> || decoded['version'] != 1) {
          continue;
        }

        final workKey = decoded['workKey'];
        final digest = decoded['digest'];
        final label = decoded['label'];
        final savedAt = decoded['savedAt'];

        if (workKey is! String ||
            digest is! String ||
            !_digestPattern.hasMatch(workKey) ||
            !_digestPattern.hasMatch(digest) ||
            workKey != nameMatch.group(1) ||
            digest != nameMatch.group(2) ||
            label is! String ||
            savedAt is! int ||
            savedAt <= 0 ||
            savedAt > 8640000000000000) {
          continue;
        }

        result.add(
          _SavedRecord(
            workKey: workKey,
            digest: digest,
            label: _cleanLabel(label, fallback: '保存済みPDF'),
            date: DateTime.fromMillisecondsSinceEpoch(savedAt),
          ),
        );
      } on FormatException {
        // 壊れた登録情報をPDF本体と混同しない。
      } on FileSystemException {
        // 読めない個別レコードで一覧全体を停止しない。
      }
    }

    return result;
  }

  Future<List<SavedSitePdfEntry>> listForWork(String workUrl) async {
    final workKey = savedSitePdfWorkKey(workUrl);

    if (!await _completed.exists()) return [];

    final records = await _records();
    final registeredAnywhere = records.map((item) => item.digest).toSet();

    final own = <String, _SavedRecord>{
      for (final item in records)
        if (item.workKey == workKey) item.digest: item,
    };

    final result = <SavedSitePdfEntry>[];

    await for (final entity in _completed.list(followLinks: false)) {
      if (entity is! File) continue;

      final match = _pdfPattern.firstMatch(p.basename(entity.path));
      if (match == null) continue;

      final digest = match.group(1)!;
      final record = own[digest];

      // 他作品に登録済みのものを、この作品の候補には混ぜない。
      if (record == null && registeredAnywhere.contains(digest)) {
        continue;
      }

      try {
        final stat = await entity.stat();

        if (stat.size < 8 || stat.size > 256 * 1024 * 1024) {
          continue;
        }

        result.add(
          SavedSitePdfEntry(
            file: entity,
            digest: digest,
            label: record?.label ?? '未登録のPDF（${digest.substring(0, 8)}）',
            bytes: stat.size,
            date: record?.date ?? stat.modified,
            registered: record != null,
          ),
        );
      } on FileSystemException {
        // 一覧作成中に削除されたファイルなどは採用しない。
      }
    }

    result.sort((a, b) {
      if (a.registered != b.registered) {
        return a.registered ? -1 : 1;
      }

      return b.date.compareTo(a.date);
    });

    return List.unmodifiable(result);
  }

  Future<void> record({
    required String workUrl,
    required String workTitle,
    required File file,
    String? label,
  }) async {
    final workKey = savedSitePdfWorkKey(workUrl);
    final actual = await validateFile(file);
    final digest = p.basenameWithoutExtension(actual.path);

    final existingRecords = await _records();
    _SavedRecord? previous;

    for (final item in existingRecords) {
      if (item.workKey == workKey && item.digest == digest) {
        previous = item;
        break;
      }
    }

    final now = DateTime.now();
    final defaultLabel = previous?.label ?? '保存したPDF ${_dateLabel(now)}';

    final displayLabel = label == null
        ? defaultLabel
        : _cleanLabel(label, fallback: defaultLabel);

    await _index.create(recursive: true);

    final destination = File(p.join(_index.path, '${workKey}_$digest.json'));

    final temporary = File(
      '${destination.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );

    try {
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'workKey': workKey,
          'digest': digest,
          'workTitle': _cleanLabel(workTitle, fallback: '作品'),
          'label': displayLabel,
          'savedAt': (previous?.date ?? now).millisecondsSinceEpoch,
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
