import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:offline_comic_reader/inspector_operation_bar.dart';
import 'package:offline_comic_reader/services/inspector_navigation_policy.dart';

void main() {
  final policy = InspectorNavigationPolicy('https://example.com/works/');

  bool allows(
    String? value, {
    bool mainFrame = false,
    bool selecting = false,
  }) => policy.allows(value, mainFrame: mainFrame, selecting: selecting);

  test('same-origin main navigation works only in normal operation mode', () {
    expect(allows('https://example.com/chapter/1', mainFrame: true), true);
    expect(
      allows('https://example.com/chapter/1', mainFrame: true, selecting: true),
      false,
    );
  });

  test('external main navigation remains blocked', () {
    for (final value in [
      'https://challenges.cloudflare.com/test',
      'https://other.example/test',
      'https://sub.example.com/test',
      'https://example.com:8443/test',
      'about:blank',
    ]) {
      expect(allows(value, mainFrame: true), false, reason: value);
    }
  });

  test('required challenge frames work even during element selection', () {
    for (final selecting in [false, true]) {
      for (final value in [
        'https://challenges.cloudflare.com/test',
        'https://example.com/frame',
        'about:blank',
        'about:srcdoc',
      ]) {
        expect(allows(value, selecting: selecting), true, reason: value);
      }
    }
  });

  test('unsafe and unrelated frame navigation remains blocked', () {
    for (final value in <String?>[
      null,
      'http://challenges.cloudflare.com/test',
      'https://challenges.cloudflare.com:8443/test',
      'https://challenges.cloudflare.com.evil.example/test',
      'https://evil.example/?next=challenges.cloudflare.com',
      'https://user:password@challenges.cloudflare.com/test',
      'https://other.example/frame',
      'file:///tmp/test',
      'javascript:alert(1)',
      'data:text/html,test',
      'blob:https://example.com/id',
    ]) {
      expect(allows(value), false, reason: value);
    }
  });

  test('diagnostic strips credentials, paths, queries and fragments', () {
    final diagnostic = InspectorNavigationDiagnostics();

    diagnostic.record(
      url:
          'https://secret-user:secret-pass@example.com/private-path'
          '?token=secret-token#secret-fragment',
      mainFrame: false,
      allowed: false,
    );

    final report = diagnostic.report(
      selecting: false,
      ready: false,
      mainLoadError: false,
    );

    expect(report, contains('https://example.com:443'));
    for (final secret in [
      'secret-user',
      'secret-pass',
      'private-path',
      'secret-token',
      'secret-fragment',
    ]) {
      expect(report, isNot(contains(secret)));
    }
  });

  test('diagnostic keeps only twenty recent navigation entries', () {
    final diagnostic = InspectorNavigationDiagnostics();

    for (var i = 0; i < 30; i++) {
      diagnostic.record(
        url: 'https://host$i.example/path',
        mainFrame: false,
        allowed: false,
      );
    }

    final report = diagnostic.report(
      selecting: false,
      ready: false,
      mainLoadError: false,
    );

    expect(report, contains('block=30'));
    expect(report, isNot(contains('https://host0.example:443')));
    expect(report, contains('https://host29.example:443'));
  });

  testWidgets('normal operation mode exposes an explicit selection button', (
    tester,
  ) async {
    var pressed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InspectorOperationBar(
            selecting: false,
            busy: false,
            onToggle: () => pressed = true,
          ),
        ),
      ),
    );

    expect(find.text('選択開始'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('inspector-mode-toggle')));

    expect(pressed, true);
  });

  testWidgets('busy mode disables the selection button', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InspectorOperationBar(
            selecting: false,
            busy: true,
            onToggle: () {},
          ),
        ),
      ),
    );

    final button = tester.widget<TextButton>(
      find.byKey(const ValueKey('inspector-mode-toggle')),
    );

    expect(button.onPressed, isNull);
  });

  testWidgets('operation bar fits a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(60),
              child: InspectorOperationBar(
                selecting: true,
                busy: false,
                onToggle: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('通常操作'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
