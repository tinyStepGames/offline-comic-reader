import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/browse_webview_state.dart';

String _compact(String path) =>
    File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), '');

void main() {
  test('persistence requires explicit opt in on every platform', () {
    for (final requested in [false, true]) {
      for (final windows in [false, true]) {
        for (final ios in [false, true]) {
          for (final android in [false, true]) {
            expect(
              usePersistentBrowseWebView(
                requested: requested,
                isWindows: windows,
                isIOS: ios,
                isAndroid: android,
              ),
              requested && (windows || ios || android),
            );
          }
        }
      }
    }
  });

  bool offer(
    Object error, {
    bool requested = true,
    bool cancelled = false,
    String input = 'https://example.com/page/2',
  }) => canOfferIosBrowseRecovery(
    error: error,
    input: input,
    allowedOrigin: 'https://example.com',
    groupSelector: 'article',
    isIOS: false,
    isAndroid: true,
    requested: requested,
    cancelled: cancelled,
  );

  test('Android valid requests can offer manual recovery', () {
    expect(offer(StateError('failed')), isTrue);
  });

  test('cancelled and download-only requests do not offer recovery', () {
    expect(offer(StateError('failed'), cancelled: true), isFalse);
    expect(offer(StateError('failed'), requested: false), isFalse);
    expect(
      offer(
        DioException(
          requestOptions: RequestOptions(path: 'https://example.com/'),
          type: DioExceptionType.cancel,
        ),
      ),
      isFalse,
    );
  });

  test('different origins remain rejected', () {
    expect(
      offer(StateError('failed'), input: 'https://other.example/'),
      isFalse,
    );
  });

  test('normal browse paths pass Android platform information', () {
    for (final path in [
      'lib/rule_browse_page.dart',
      'lib/rendered_rule_page.dart',
      'lib/services/headless_download_page.dart',
    ]) {
      expect(
        _compact(path).contains('isAndroid:Platform.isAndroid,'),
        isTrue,
        reason: path,
      );
    }
  });

  test('manual authentication uses the existing fetch pipeline', () {
    final source = _compact('lib/rule_browse_page.dart');
    expect(source.contains("value:'open-auth'"), isTrue);
    expect(source.contains('_openBrowseAuthentication()'), isTrue);

    // Formatting may add or remove the trailing comma.
    // Still require the exact load call and callback name.
    expect(
      RegExp(
        r'_load\(recoveredFetcher:_fetchManuallyAuthenticatedBrowsePage,?\)',
      ).hasMatch(source),
      isTrue,
      reason: 'Manual authentication must be passed to the existing load flow.',
    );
    expect(
      RegExp(
        r'capturedBrowseRecoveryFetcher\(request,page,?\)',
      ).hasMatch(source),
      isTrue,
      reason: 'Captured HTML must use the existing recovery validation.',
    );
    expect(source.contains('BrowseWebSession.clearCookies(origin)'), isTrue);
  });

  test('inspector persistence supports iOS and Android', () {
    expect(
      _compact(
        'lib/element_inspector_page.dart',
      ).contains('incognito:!(Platform.isIOS||Platform.isAndroid),'),
      isTrue,
    );
  });

  test('Android main manifest explicitly declares internet', () {
    expect(
      File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync().contains('android.permission.INTERNET'),
      isTrue,
    );
  });
}
