import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

String localPdfProgressKey({
  required String path,
  required int size,
  required int modifiedMicros,
}) => sha256
    .convert(utf8.encode(jsonEncode([path, size, modifiedMicros])))
    .toString();

bool hasLocalPdfHeader(List<int> bytes) {
  const signature = <int>[37, 80, 68, 70, 45];

  for (var start = 0; start <= bytes.length - signature.length; start++) {
    var matches = true;

    for (var offset = 0; offset < signature.length; offset++) {
      if (bytes[start + offset] != signature[offset]) {
        matches = false;
        break;
      }
    }

    if (matches) return true;
  }

  return false;
}

/// 既存の漫画履歴とは別の、ローカルPDF用読書位置。
class LocalPdfProgressStore {
  LocalPdfProgressStore(this.directory);

  final Directory directory;
  Future<void> _pending = Future<void>.value();

  File _file(String key) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(key)) {
      throw ArgumentError('PDF保存キーが不正です。');
    }

    return File('${directory.path}${Platform.pathSeparator}$key.json');
  }

  Future<int> read(String key) async {
    final file = _file(key);

    if (!await file.exists()) return 1;

    try {
      final data = jsonDecode(await file.readAsString());

      if (data is! Map<String, dynamic>) return 1;

      final page = data['page'];

      return page is int && page >= 1 && page <= 1000000 ? page : 1;
    } on FormatException {
      return 1;
    }
  }

  Future<void> write(String key, int page) {
    final file = _file(key);

    if (page < 1 || page > 1000000) {
      throw ArgumentError('PDFページ番号が不正です。');
    }

    final operation = _pending.then((_) async {
      await directory.create(recursive: true);

      await file.writeAsString(
        jsonEncode({'version': 1, 'page': page}),
        flush: true,
      );
    });

    // 失敗した保存で、後続の保存まで停止させない。
    _pending = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return operation;
  }
}
