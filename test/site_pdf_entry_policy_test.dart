import 'package:flutter_test/flutter_test.dart';
import 'package:offline_comic_reader/services/site_pdf_entry_policy.dart';
import 'package:offline_comic_reader/site_document_reader_page.dart';

void main() {
  group('巻指定時の保存済みPDF自動提案', () {
    test('2巻を選んでも他の保存済みPDFを自動提案しない', () {
      expect(
        shouldShowSavedSitePdfPickerOnEntry(
          hasSavedPdfs: true,
          selectedVolumeTitle: '2',
        ),
        isFalse,
      );
    });

    test('巻名の形式に依存せず、自動提案をしない', () {
      for (final title in ['1巻', '第2巻', '上巻', '特別編']) {
        expect(
          shouldShowSavedSitePdfPickerOnEntry(
            hasSavedPdfs: true,
            selectedVolumeTitle: title,
          ),
          isFalse,
          reason: title,
        );
      }
    });

    test('作品全体から開いた場合は保存一覧を維持する', () {
      for (final title in <String?>[null, '', '   ']) {
        expect(
          shouldShowSavedSitePdfPickerOnEntry(
            hasSavedPdfs: true,
            selectedVolumeTitle: title,
          ),
          isTrue,
        );
      }
    });

    test('保存済みPDFがなければ選択画面を出さない', () {
      expect(
        shouldShowSavedSitePdfPickerOnEntry(
          hasSavedPdfs: false,
          selectedVolumeTitle: null,
        ),
        isFalse,
      );
    });
  });

  test('閲覧ページに作品と巻を渡せる', () {
    const page = SiteDocumentReaderPage(
      workUrl: 'https://pdftoshokan.com/manga/100',
      title: 'テスト作品',
      selectedVolumeTitle: '2',
    );

    expect(page.workUrl, 'https://pdftoshokan.com/manga/100');
    expect(page.title, 'テスト作品');
    expect(page.selectedVolumeTitle, '2');
  });
}
