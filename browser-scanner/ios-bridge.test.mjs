import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import {runInNewContext} from 'node:vm';

const root = new URL('../ios/Runner/RosterScanner/', import.meta.url);
const source = await readFile(new URL('bridge.mjs', root), 'utf8');
const id = '0123456789abcdef0123456789abcdef';
const bytes = new Uint8Array(Buffer.from('document'));

test('iOS packages the checked-in production scanner verbatim', async () => {
  assert.deepEqual(
    await readFile(new URL('roster_scanner.mjs', root)),
    await readFile(new URL('../web/roster_scanner.mjs', import.meta.url)),
  );
  assert.match(source, /^import '.\/roster_scanner\.mjs';/);
});

test('the iOS bridge preserves browser operations, parameters, progress and output', async () => {
  const accessed = [];
  const requests = [];
  const calls = [];
  const window = {
    webkit: {messageHandlers: {rosterOcrProgress: {postMessage: x => requests.push(x)}}},
    rosterScanDocument(data, file, pdf, progress, upsideDown, detail) {
      calls.push([Buffer.from(data).toString(), file, pdf, upsideDown, detail]);
      progress('Checking grids', 0.4);
      return JSON.stringify([{fullText: 'checked'}]);
    },
    rosterRecoverBaseRosterPages: text => text,
    rosterReadSearchableJobCardPdf: data => Buffer.from(data).toString(),
    rosterPrepareCloudImage: () => new Uint8Array([1, 2, 3]),
    rosterPrepareCloudStamp: () => new Uint8Array([4, 5]),
    rosterRenderJobCardPage(data, page) { assert.equal(page, 2); return data; },
  };
  runInNewContext(source.replace(/^import '.\/roster_scanner\.mjs';/, ''), {
    window, TextDecoder, btoa,
    fetch: path => {
      accessed.push(path);
      return {ok: path === 'input/' + id, arrayBuffer: async () => bytes.buffer};
    },
  });
  const scan = await window.rosterNativeRun({
    id, method: 'recognise', fileName: 'base.jpg', pdf: false,
    retryUpsideDown: true, detailedDailyReport: true,
  });
  assert.deepEqual(calls, [['document', 'base.jpg', false, true, true]]);
  assert.equal(requests[0].id, id);
  assert.equal(requests[0].message, 'Checking grids');
  assert.equal(requests[0].fraction, 0.4);
  assert.equal(JSON.parse(scan)[0].fullText, 'checked');
  assert.equal(await window.rosterNativeRun({id, method: 'recover'}), 'document');
  assert.equal(await window.rosterNativeRun({id, method: 'searchable'}), 'document');
  assert.equal(await window.rosterNativeRun({id, method: 'prepareImage'}), 'AQID');
  assert.equal(await window.rosterNativeRun({id, method: 'prepareStamp'}), 'BAU=');
  assert.equal(await window.rosterNativeRun({id, method: 'renderPage', page: 2}), 'ZG9jdW1lbnQ=');
  await assert.rejects(window.rosterNativeRun({id: '..', method: 'recognise'}), /Invalid input identifier/);
  await assert.rejects(window.rosterNativeRun({id: 'a'.repeat(32), method: 'recognise'}), /no longer available/);
  assert.equal(accessed.length, 7);
  assert.ok(accessed.slice(0, 6).every(path => path === 'input/' + id));
});
