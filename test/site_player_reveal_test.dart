import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/site_player_focus.dart';
import 'package:offline_comic_reader/services/site_player_reveal.dart';

void main() {
  test('initial state leaves ordinary page display unchanged', () {
    final reveal = SitePlayerReveal();
    expect(reveal.phase, SitePlayerRevealPhase.fullPage);
    expect(reveal.concealed, isFalse);
  });

  test('waiting remains concealed until successful layout', () {
    final reveal = SitePlayerReveal();
    final generation = reveal.begin();

    expect(reveal.waiting, isTrue);
    expect(reveal.concealed, isTrue);
    expect(reveal.reveal(generation), isTrue);
    expect(reveal.phase, SitePlayerRevealPhase.ready);
    expect(reveal.concealed, isFalse);
  });

  test('failure stays concealed with an actionable message', () {
    final reveal = SitePlayerReveal();
    final generation = reveal.begin();

    expect(reveal.fail(generation, 'not ready'), isTrue);
    expect(reveal.phase, SitePlayerRevealPhase.failed);
    expect(reveal.concealed, isTrue);
    expect(reveal.waiting, isFalse);
    expect(reveal.message, 'not ready');
  });

  test('old document cannot reveal the next document', () {
    final reveal = SitePlayerReveal();
    final oldGeneration = reveal.begin();
    final currentGeneration = reveal.begin();

    expect(reveal.reveal(oldGeneration), isFalse);
    expect(reveal.fail(oldGeneration, 'old error'), isFalse);
    expect(reveal.isWaiting(currentGeneration), isTrue);
    expect(reveal.concealed, isTrue);
  });

  test('showing full page cancels late automatic results', () {
    final reveal = SitePlayerReveal();
    final generation = reveal.begin();

    reveal.showPage();

    expect(reveal.reveal(generation), isFalse);
    expect(reveal.fail(generation, 'late timeout'), isFalse);
    expect(reveal.phase, SitePlayerRevealPhase.fullPage);
    expect(reveal.concealed, isFalse);
  });

  test('retry creates a new generation after failure', () {
    final reveal = SitePlayerReveal();
    final oldGeneration = reveal.begin();
    reveal.fail(oldGeneration, 'timeout');
    final nextGeneration = reveal.begin();

    expect(nextGeneration, isNot(oldGeneration));
    expect(reveal.message, isNull);
    expect(reveal.reveal(oldGeneration), isFalse);
    expect(reveal.reveal(nextGeneration), isTrue);
  });

  test('disappeared player can be concealed again', () {
    final reveal = SitePlayerReveal();
    reveal.reveal(reveal.begin());
    reveal.block('player changed');

    expect(reveal.phase, SitePlayerRevealPhase.failed);
    expect(reveal.concealed, isTrue);
    expect(reveal.message, 'player changed');
  });

  test('temporary missing invisible or unsettled elements can be retried', () {
    for (final reason in ['count', 'invisible', 'layout', 'unavailable']) {
      expect(
        shouldRetrySitePlayerFocus(
          SitePlayerFocusResult(
            ok: false,
            focused: false,
            reason: reason,
            count: reason == 'count' ? 0 : null,
          ),
        ),
        isTrue,
      );
    }
  });

  test('multiple elements are retried without selecting a first element', () {
    expect(
      shouldRetrySitePlayerFocus(
        const SitePlayerFocusResult(
          ok: false,
          focused: false,
          reason: 'count',
          count: 3,
        ),
      ),
      isTrue,
    );
  });

  test('invalid selectors and wrong element types do not retry', () {
    for (final reason in ['selector', 'type', 'fullscreen']) {
      expect(
        shouldRetrySitePlayerFocus(
          SitePlayerFocusResult(ok: false, focused: false, reason: reason),
        ),
        isFalse,
      );
    }
  });

  test('readiness script inserts selector only as a JSON string', () {
    const selector = 'iframe[data-name="a"]';
    final script = buildSitePlayerFocusReadinessScript(selector);

    expect(script, contains(r'const selector = "iframe[data-name=\"a\"]";'));
    expect(script, contains('state.target !== target'));
    expect(script, contains('getBoundingClientRect'));
    expect(script, isNot(contains('__OCR_SELECTOR_JSON__')));
  });

  test('readiness script retains selector validation', () {
    expect(
      () => buildSitePlayerFocusReadinessScript(''),
      throwsFormatException,
    );
  });
}
