import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/services/site_player_dom_diagnostic.dart';
import 'package:offline_comic_reader/services/site_player_webview_settings.dart';

Map<String, Object> sample() => {
  'selectorMatches': 0,
  'iframeCount': 1,
  'videoCount': 0,
  'openShadowRoots': 0,
  'shadowSelectorMatches': 0,
  'shadowIframeCount': 0,
  'shadowVideoCount': 0,
  'visitedNodes': 50,
  'viewportWidth': 390,
  'truncated': false,
  'mainFrame': true,
  'selectorValid': true,
  'readyState': 'complete',
  'userAgent': 'Test WebKit',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('non-iOS settings remain identical to the original settings', () {
    final original = InAppWebViewSettings(
      javaScriptEnabled: true,
      useShouldOverrideUrlLoading: true,
      mediaPlaybackRequiresUserGesture: true,
      allowsInlineMediaPlayback: true,
      javaScriptCanOpenWindowsAutomatically: false,
      supportMultipleWindows: true,
      allowFileAccessFromFileURLs: false,
      allowUniversalAccessFromFileURLs: false,
      useOnDownloadStart: true,
      incognito: true,
    );

    for (final desktopMode in [false, true]) {
      final actual = buildSitePlayerWebViewSettings(
        isIOS: false,
        desktopMode: desktopMode,
      );

      expect(actual.toMap(), equals(original.toMap()));
    }
  });

  test('iOS desktop changes only preferredContentMode', () {
    final standard = buildSitePlayerWebViewSettings(isIOS: true);
    final desktop = buildSitePlayerWebViewSettings(
      isIOS: true,
      desktopMode: true,
    );

    expect(standard.preferredContentMode, UserPreferredContentMode.RECOMMENDED);
    expect(desktop.preferredContentMode, UserPreferredContentMode.DESKTOP);

    final standardMap = Map<String, dynamic>.from(standard.toMap());
    final desktopMap = Map<String, dynamic>.from(desktop.toMap());

    standardMap.remove('preferredContentMode');
    desktopMap.remove('preferredContentMode');

    expect(desktopMap, equals(standardMap));
  });

  test('diagnostic separates selector matches from iframe count', () {
    final report = SitePlayerDomDiagnostic.decode(jsonEncode(sample()));

    expect(report.values['selectorMatches'], 0);
    expect(report.values['iframeCount'], 1);
  });

  test('diagnostic accepts a double encoded response', () {
    final report = SitePlayerDomDiagnostic.decode(
      jsonEncode(jsonEncode(sample())),
    );

    expect(report.values['mainFrame'], true);
  });

  test('diagnostic rejects invalid count types and negative counts', () {
    expect(
      () => SitePlayerDomDiagnostic.decode({...sample(), 'iframeCount': '1'}),
      throwsFormatException,
    );

    expect(
      () => SitePlayerDomDiagnostic.decode({...sample(), 'iframeCount': -1}),
      throwsFormatException,
    );
  });

  test('diagnostic rejects oversized responses', () {
    final oversized = List.filled(32769, 'x').join();

    expect(
      () => SitePlayerDomDiagnostic.decode(oversized),
      throwsFormatException,
    );
  });

  test('unknown fields are not retained or displayed', () {
    final report = SitePlayerDomDiagnostic.decode({
      ...sample(),
      'cookie': 'private-cookie',
      'html': '<html>private-page</html>',
      'url': 'https://example.com/?token=private-token',
    });

    final text = report.format(
      selector: 'iframe[data-player]',
      desktopMode: false,
    );

    expect(report.values.containsKey('cookie'), false);
    expect(text, isNot(contains('private-cookie')));
    expect(text, isNot(contains('private-page')));
    expect(text, isNot(contains('private-token')));
    expect(text, contains('標準表示'));
  });

  test('selector is encoded as a JSON string', () {
    const selector = 'iframe[data-name="player"]';
    final script = buildSitePlayerDomDiagnosticScript(selector);

    expect(script, contains('const selector = ${jsonEncode(selector)};'));

    expect(
      () => buildSitePlayerDomDiagnosticScript('iframe\nvideo'),
      throwsFormatException,
    );
  });
}
