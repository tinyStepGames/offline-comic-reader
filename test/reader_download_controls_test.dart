import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/reader_page.dart';

const actionKey = ValueKey('reader-test-download-action');

Future<void> mountReader(
  WidgetTester tester, {
  required VoidCallback onDownload,
}) async {
  final directory = await tester.runAsync(
    () => Directory.systemTemp.createTemp('reader-download-controls-'),
  );
  final sandbox = directory!;

  addTearDown(() async {
    await tester.runAsync(() async {
      if (await sandbox.exists()) {
        await sandbox.delete(recursive: true);
      }
    });
  });

  final image = File('${sandbox.path}/page.png');

  await tester.runAsync(() async {
    await image.writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
        'AAAAC0lEQVR42mP8/x8AAwMCAO+aD1sAAAAASUVORK5CYII=',
      ),
    );
  });

  await tester.pumpWidget(
    MaterialApp(
      home: ReaderPage(
        files: [image],
        chapterStateAction: const Icon(
          Icons.star_border,
          key: ValueKey('reader-test-favorite'),
        ),
        downloadAction: IconButton(
          key: actionKey,
          tooltip: 'テスト用ダウンロード',
          onPressed: onDownload,
          icon: const Icon(Icons.download_outlined),
        ),
      ),
    ),
  );

  await tester.pumpAndSettle();
}

Future<void> tapCenter(WidgetTester tester) async {
  final rect = tester.getRect(find.byType(ReaderPage));
  await tester.tapAt(rect.center);
  await tester.pumpAndSettle(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('download is initially hidden and follows reader controls', (
    tester,
  ) async {
    var downloads = 0;

    await mountReader(tester, onDownload: () => downloads++);

    expect(find.byKey(actionKey), findsNothing);

    await tapCenter(tester);

    expect(find.byKey(actionKey), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-test-favorite')), findsOneWidget);

    await tester.tap(find.byKey(actionKey));
    await tester.pump();

    expect(downloads, 1);
    expect(find.byKey(actionKey), findsOneWidget);

    await tester.tap(find.byTooltip('操作部分を隠す'));
    await tester.pump();

    expect(find.byKey(actionKey), findsNothing);

    await tapCenter(tester);
    expect(find.byKey(actionKey), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final mode in ['縦読み', '横読み']) {
    testWidgets('download visibility works in $mode', (tester) async {
      await mountReader(tester, onDownload: () {});

      await tapCenter(tester);
      await tester.tap(find.text(mode));
      await tester.pumpAndSettle();

      expect(find.byKey(actionKey), findsOneWidget);

      await tester.tap(find.byTooltip('操作部分を隠す'));
      await tester.pumpAndSettle();

      expect(find.byKey(actionKey), findsNothing);

      await tapCenter(tester);
      expect(find.byKey(actionKey), findsOneWidget);

      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('favorite and download fit a narrow reader toolbar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await mountReader(tester, onDownload: () {});
    await tapCenter(tester);

    expect(find.byKey(actionKey), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('reader without a download action keeps existing behavior', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ReaderPage(files: [])));
    await tester.pumpAndSettle();

    expect(find.text('保存された画像がありません'), findsOneWidget);
    expect(find.byKey(actionKey), findsNothing);
    expect(find.text('縦読み'), findsOneWidget);
    expect(find.text('横読み'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
