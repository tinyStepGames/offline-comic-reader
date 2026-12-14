import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_document_windows.dart';

void main() {
  test('作品ページから最初の読書ウィンドウを開ける', () {
    final windows = SiteDocumentWindows();

    expect(windows.activeId, isNull);
    expect(windows.canOpenFrom(null), isTrue);
    expect(windows.open(openerId: null, windowId: 10), isTrue);
    expect(windows.ids, [10]);
    expect(windows.activeId, 10);
  });

  test('現在の読書ウィンドウから次の巻を開ける', () {
    final windows = SiteDocumentWindows();

    windows.open(openerId: null, windowId: 10);

    expect(windows.open(openerId: 10, windowId: 11), isTrue);
    expect(windows.ids, [10, 11]);
    expect(windows.activeId, 11);

    expect(windows.open(openerId: 11, windowId: 12), isTrue);
    expect(windows.ids, [10, 11, 12]);
  });

  test('手前にない親ウィンドウからは追加作成しない', () {
    final windows = SiteDocumentWindows();

    windows.open(openerId: null, windowId: 10);
    windows.open(openerId: 10, windowId: 11);

    expect(windows.open(openerId: null, windowId: 12), isFalse);
    expect(windows.open(openerId: 10, windowId: 12), isFalse);
    expect(windows.open(openerId: 999, windowId: 12), isFalse);
    expect(windows.ids, [10, 11]);
  });

  test('同じwindowIdを重複作成しない', () {
    final windows = SiteDocumentWindows();

    windows.open(openerId: null, windowId: 10);

    expect(windows.open(openerId: 10, windowId: 10), isFalse);
    expect(windows.ids, [10]);
  });

  test('保持数の上限を超えない', () {
    final windows = SiteDocumentWindows(maxWindows: 2);

    windows.open(openerId: null, windowId: 10);
    windows.open(openerId: 10, windowId: 11);

    expect(windows.isFull, isTrue);
    expect(windows.canOpenFrom(11), isFalse);
    expect(windows.open(openerId: 11, windowId: 12), isFalse);
    expect(windows.ids, [10, 11]);
  });

  test('手前のウィンドウを閉じると移動元へ戻る', () {
    final windows = SiteDocumentWindows();

    windows.open(openerId: null, windowId: 10);
    windows.open(openerId: 10, windowId: 11);
    windows.close(11);

    expect(windows.ids, [10]);
    expect(windows.activeId, 10);
  });

  test('途中の親が閉じた場合は子も取り除く', () {
    final windows = SiteDocumentWindows();

    windows.open(openerId: null, windowId: 10);
    windows.open(openerId: 10, windowId: 11);
    windows.open(openerId: 11, windowId: 12);

    windows.close(11);

    expect(windows.ids, [10]);
    expect(windows.activeId, 10);

    windows.close(999);
    expect(windows.ids, [10]);
  });

  test('巻選択へ戻ると保持を解放し、再び開ける', () {
    final windows = SiteDocumentWindows();

    windows.open(openerId: null, windowId: 10);
    windows.open(openerId: 10, windowId: 11);

    windows.clear();

    expect(windows.ids, isEmpty);
    expect(windows.activeId, isNull);
    expect(windows.open(openerId: null, windowId: 12), isTrue);
  });

  test('外部から内部の順序を書き換えられない', () {
    final windows = SiteDocumentWindows();

    windows.open(openerId: null, windowId: 10);

    final snapshot = windows.ids;
    expect(() => snapshot.add(11), throwsUnsupportedError);

    windows.open(openerId: 10, windowId: 11);

    expect(snapshot, [10]);
    expect(windows.ids, [10, 11]);
  });
}
