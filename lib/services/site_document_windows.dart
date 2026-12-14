/// 1つのFlutter Route内に保持する、読書用子ウィンドウの順序。
///
/// 親ウィンドウは破棄せず保持する。
/// 新規作成を受け付けるのは、現在手前に表示中のウィンドウからだけ。
class SiteDocumentWindows {
  SiteDocumentWindows({this.maxWindows = 6}) : assert(maxWindows > 0);

  final int maxWindows;
  final List<int> _ids = [];

  List<int> get ids => List<int>.unmodifiable(_ids);

  int? get activeId => _ids.isEmpty ? null : _ids.last;

  bool contains(int id) => _ids.contains(id);

  bool get isFull => _ids.length >= maxWindows;

  bool canOpenFrom(int? openerId) => openerId == activeId && !isFull;

  bool open({required int? openerId, required int windowId}) {
    if (!canOpenFrom(openerId) || _ids.contains(windowId)) {
      return false;
    }

    _ids.add(windowId);
    return true;
  }

  /// 閉じたウィンドウと、その先の子ウィンドウを取り除く。
  void close(int windowId) {
    final index = _ids.indexOf(windowId);
    if (index < 0) return;

    _ids.removeRange(index, _ids.length);
  }

  void clear() => _ids.clear();
}
