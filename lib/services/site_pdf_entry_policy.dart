// site-pdf-manual-stable-v1

/// 巻を指定した場合は、別巻かもしれないPDFを自動提案しない。
///
/// 作品全体から開いた場合の保存一覧と、明示的な登録メニューは維持する。
bool shouldShowSavedSitePdfPickerOnEntry({
  required bool hasSavedPdfs,
  required String? selectedVolumeTitle,
}) =>
    hasSavedPdfs &&
    (selectedVolumeTitle == null || selectedVolumeTitle.trim().isEmpty);
