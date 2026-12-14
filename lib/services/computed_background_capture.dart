/// 表示後HTML専用の合成属性。
/// 元ページのDOMには書き込まず、取得用のコピーにだけ付加する。
const computedBackgroundAttribute = 'data-ocr-background-url';

const computedBackgroundCaptureScript = r'''
function ocrComputedBackgroundUrl(element) {
  try {
    const background = getComputedStyle(element).backgroundImage;
    const match = /url\(\s*(?:"([^"]*)"|'([^']*)'|([^)\s]+))\s*\)/i.exec(
      background || ''
    );

    const raw = match && (match[1] || match[2] || match[3]);
    if (!raw) return '';

    const url = new URL(raw, document.baseURI);
    if (!['https:', 'http:'].includes(url.protocol)) return '';
    if (url.username || url.password) return '';

    return url.href;
  } catch (_) {
    return '';
  }
}

function ocrCaptureBackgroundHtml(scope) {
  const root = document.documentElement;
  if (!root) throw new Error('ページのHTMLがありません');

  const originals = [root, ...root.querySelectorAll('*')];

  if (originals.length > 50000) {
    throw new Error('背景画像の取得対象ページが大きすぎます');
  }

  const groups = [...document.querySelectorAll(scope || 'html')];
  if (!groups.length) throw new Error('取得対象のまとまりがありません');

  const targets = new Set();

  for (const group of groups) {
    targets.add(group);

    for (const element of group.querySelectorAll('*')) {
      targets.add(element);
      if (targets.size > 10000) {
        throw new Error(
          '背景画像の確認対象が1万要素を超えています。まとまりを絞ってください'
        );
      }
    }

    if (targets.size > 10000) {
      throw new Error('背景画像の確認対象が多すぎます');
    }
  }

  const clone = root.cloneNode(true);
  const copies = [clone, ...clone.querySelectorAll('*')];

  if (copies.length !== originals.length) {
    throw new Error('ページ更新中です。表示が落ち着いてから再試行してください');
  }

  for (let index = 0; index < originals.length; index++) {
    const original = originals[index];
    const copy = copies[index];

    // 元ページ由来の同名属性を、取得済み情報と誤認しない。
    copy.removeAttribute('data-ocr-background-url');

    if (!targets.has(original)) continue;

    const url = ocrComputedBackgroundUrl(original);
    if (url) copy.setAttribute('data-ocr-background-url', url);
  }

  return clone.outerHTML;
}
''';
