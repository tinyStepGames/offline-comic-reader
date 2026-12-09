import 'site_player_focus.dart';

enum SitePlayerRevealPhase { fullPage, waiting, ready, failed }

/// 古いページや、キャンセル済み処理の結果で表示しないための状態管理。
class SitePlayerReveal {
  int _generation = 0;
  SitePlayerRevealPhase _phase = SitePlayerRevealPhase.fullPage;
  String? _message;

  int get generation => _generation;
  SitePlayerRevealPhase get phase => _phase;
  String? get message => _message;

  bool get concealed =>
      _phase == SitePlayerRevealPhase.waiting ||
      _phase == SitePlayerRevealPhase.failed;

  bool get waiting => _phase == SitePlayerRevealPhase.waiting;

  int begin() {
    _generation++;
    _phase = SitePlayerRevealPhase.waiting;
    _message = null;
    return _generation;
  }

  bool isWaiting(int generation) => generation == _generation && waiting;

  bool reveal(int generation) {
    if (!isWaiting(generation)) return false;
    _phase = SitePlayerRevealPhase.ready;
    _message = null;
    return true;
  }

  bool fail(int generation, String message) {
    if (!isWaiting(generation)) return false;
    _phase = SitePlayerRevealPhase.failed;
    _message = message;
    return true;
  }

  void block(String message) {
    _generation++;
    _phase = SitePlayerRevealPhase.failed;
    _message = message;
  }

  void showPage() {
    _generation++;
    _phase = SitePlayerRevealPhase.fullPage;
    _message = null;
  }
}

/// 要素が遅れて現れる場合や、配置がまだ落ち着かない場合は再確認する。
/// 複数件でも勝手に先頭を選ばず、待機期限まで1件になるのを待つ。
bool shouldRetrySitePlayerFocus(SitePlayerFocusResult result) => const {
  'count',
  'invisible',
  'unavailable',
  'layout',
}.contains(result.reason);
