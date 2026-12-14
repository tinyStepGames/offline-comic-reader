import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_document_diagnostics.dart';

void main() {
  test('URLは固定分類だけに変換する', () {
    expect(
      siteDocumentDiagnosticTarget(
        'https://pdftoshokan.com/decode.php?token=PRIVATE_TOKEN',
      ),
      'site/decode',
    );
    expect(
      siteDocumentDiagnosticTarget('https://pdftoshokan.com/manga/12345'),
      'site/work',
    );
    expect(
      siteDocumentDiagnosticTarget(
        'https://pdftoshokan.com/pdf/view332/web/viewer.html?file=PRIVATE',
      ),
      'site/viewer',
    );
    expect(
      siteDocumentDiagnosticTarget(
        'https://n3.pdftoshokan.com/PRIVATE_TITLE/1.pdf',
      ),
      'pdf-host/pdf',
    );
    expect(
      siteDocumentDiagnosticTarget('https://challenges.cloudflare.com/PRIVATE'),
      'challenge',
    );
    expect(
      siteDocumentDiagnosticTarget('https://pdftoshokan.com/'),
      'site/root',
    );
  });

  test('対象外URLの詳細を返さない', () {
    expect(
      siteDocumentDiagnosticTarget(
        'https://private.example/PRIVATE?token=SECRET',
      ),
      'external',
    );
    expect(
      siteDocumentDiagnosticTarget(
        'https://user:pass@pdftoshokan.com/decode.php?token=SECRET',
      ),
      'other',
    );
    expect(
      siteDocumentDiagnosticTarget(
        'https://pdftoshokan.com:444/decode.php?token=SECRET',
      ),
      'other',
    );
    expect(
      siteDocumentDiagnosticTarget(
        'https://pdftoshokan.com.evil.example/decode.php?token=SECRET',
      ),
      'external',
    );
    expect(siteDocumentDiagnosticTarget(null), 'missing');
    expect(siteDocumentDiagnosticTarget(''), 'missing');
    expect(siteDocumentDiagnosticTarget('about:blank'), 'about');
    expect(siteDocumentDiagnosticTarget('file:///private'), 'other');
    expect(siteDocumentDiagnosticTarget('https://['), 'invalid');
  });

  test('分類後の記録には元URLの機密部分が含まれない', () {
    final diagnostics = SiteDocumentDiagnostics();

    final target = siteDocumentDiagnosticTarget(
      'https://pdftoshokan.com/decode.php?token=PRIVATE_TOKEN',
    );

    diagnostics.add('navigation target=$target');

    expect(diagnostics.report, contains('target=site/decode'));
    expect(diagnostics.report, isNot(contains('PRIVATE_TOKEN')));
    expect(diagnostics.report, isNot(contains('https://')));
    expect(diagnostics.report, isNot(contains('token=')));
  });

  test('記録は直近80件に制限する', () {
    final diagnostics = SiteDocumentDiagnostics();

    for (var i = 0; i < 85; i++) {
      diagnostics.add('event-$i');
    }

    final events = diagnostics.report
        .split('\n')
        .where((line) => line.contains('ms event-'))
        .toList();

    expect(events, hasLength(80));
    expect(events.first, endsWith('event-5'));
    expect(events.last, endsWith('event-84'));
  });
}
