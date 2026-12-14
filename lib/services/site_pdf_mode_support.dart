import 'site_document_policy.dart';
import 'site_reading_settings.dart';

// site-pdf-document-mode-v1

bool canUseSitePdfReader({
  required SiteReadingSettings? settings,
  required String? workUrl,
  required bool isWindows,
  required bool isIOS,
  required bool isAndroid,
}) {
  if (!isWindows && !isIOS && !isAndroid) return false;
  if (settings?.video != null) return false;
  if (!isSiteDocumentWorkUrl(workUrl)) return false;

  final mode = settings?.documentMode ?? SiteDocumentMode.automatic;

  return switch (mode) {
    SiteDocumentMode.automatic => isWindows,
    SiteDocumentMode.images => false,
    SiteDocumentMode.sitePdf => true,
  };
}
