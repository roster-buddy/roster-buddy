import './roster_scanner.mjs';

const encodeBytes = bytes => {
  // Avoid exceeding JavaScript's argument limit on a rendered PDF page.
  const chunks = [];
  for (let i = 0; i < bytes.length; i += 8192) {
    chunks.push(String.fromCharCode(...bytes.subarray(i, i + 8192)));
  }
  return btoa(chunks.join(''));
};

window.rosterNativeRun = async ({id, method, fileName, pdf, retryUpsideDown, detailedDailyReport, page}) => {
  if (!/^[0-9a-f]{32}$/.test(id)) throw new TypeError('Invalid input identifier.');
  const response = await fetch('input/' + id, {cache: 'no-store'});
  if (!response.ok) throw new Error('The selected document is no longer available.');
  const bytes = new Uint8Array(await response.arrayBuffer());
  switch (method) {
    case 'recognise':
      return window.rosterScanDocument(bytes, fileName, pdf, (message, fraction) => {
        window.webkit?.messageHandlers?.rosterOcrProgress?.postMessage({id, message, fraction});
      }, retryUpsideDown, detailedDailyReport);
    case 'recover':
      return window.rosterRecoverBaseRosterPages(new TextDecoder().decode(bytes));
    case 'searchable':
      return window.rosterReadSearchableJobCardPdf(bytes);
    case 'prepareImage':
      return encodeBytes(await window.rosterPrepareCloudImage(bytes, fileName));
    case 'prepareStamp':
      return encodeBytes(await window.rosterPrepareCloudStamp(bytes, fileName));
    case 'renderPage':
      return encodeBytes(await window.rosterRenderJobCardPage(bytes, page));
    default:
      throw new TypeError('Unrecognised document operation.');
  }
};
