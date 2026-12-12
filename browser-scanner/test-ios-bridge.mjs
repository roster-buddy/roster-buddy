import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {readFile} from 'node:fs/promises';
import {once} from 'node:events';
import {fileURLToPath} from 'node:url';
import path from 'node:path';

import {PDFDocument, StandardFonts} from 'pdf-lib';
import {chromium, webkit} from 'playwright';

const root = fileURLToPath(new URL('../ios/Runner/RosterScanner/', import.meta.url));
const pdf = await PDFDocument.create();
const font = await pdf.embedFont(StandardFonts.Courier);
for (let index = 0; index < 2; index++) {
  const page = pdf.addPage();
  page.drawText(`STP WO20${8 + index} SX
DAY CODE SX
VALID FROM 09/11/2026 TO 13/11/2026
BOOK ON 08:11
BOOK OFF 17:10`, {x: 36, y: 760, font, lineHeight: 14});
}
const bytes = await pdf.save();
const token = '0123456789abcdef0123456789abcdef';
const prefix = '/scanner/';
const server = createServer(async (request, response) => {
  const url = new URL(request.url, 'http://127.0.0.1');
  try {
    assert.equal(request.method, 'GET');
    assert.ok(url.pathname.startsWith(prefix));
    const route = url.pathname.slice(prefix.length);
    if (route === 'input/' + token) {
      response.setHeader('Content-Type', 'application/octet-stream');
      return response.end(bytes);
    }
    const file = path.resolve(root, route);
    assert.ok(file.startsWith(root));
    if (route === 'index.html') {
      response.setHeader('Content-Security-Policy',
        "default-src 'none'; script-src 'self' 'unsafe-eval' blob:; " +
        "connect-src 'self' blob:; worker-src 'self' blob:; " +
        "img-src 'self' data: blob:; font-src 'self' data:; " +
        "base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
    }
    const contentType = {
      '.mjs': 'text/javascript', '.js': 'text/javascript',
      '.html':'text/html', '.wasm':'application/wasm',
    }[path.extname(file)] ?? 'application/octet-stream';
    response.setHeader('Content-Type', contentType);
    response.setHeader('X-Content-Type-Options', 'nosniff');
    response.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
    response.end(await readFile(file));
  } catch (_) {
    response.writeHead(404).end();
  }
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = 'http://127.0.0.1:' + server.address().port;
let browser;
try {
  const executablePath = process.env.IOS_BRIDGE_TEST_CHROMIUM;
  browser = await (executablePath ? chromium : webkit).launch(
    executablePath ? {executablePath, args: ['--no-sandbox']} : {},
  );
  const page = await browser.newPage();
  const external = [];
  page.on('request', request => {
    if (request.url().startsWith('http') && !request.url().startsWith(origin + '/')) {
      external.push(request.url());
    }
  });
  await page.goto(origin + prefix + 'index.html');
  const pages = await page.evaluate(async id => JSON.parse(await window.rosterNativeRun({
    id, method: 'searchable',
  })), token);
  assert.equal(pages.length, 2);
  assert.match(pages[0].fullText, /WO208 SX/);
  assert.match(pages[1].fullText, /WO209 SX/);
  assert.match(pages[1].fullText, /From 09\/11\/2026 To 13\/11\/2026/);
  assert.match(pages[1].fullText, /On 08:11\nOff 17:10/);
  const encodedPng = await page.evaluate(id => window.rosterNativeRun({
    id, method: 'renderPage', page: 2,
  }), token);
  assert.equal(Buffer.from(encodedPng, 'base64').subarray(0, 8).toString('hex'),
    '89504e470d0a1a0a');
  assert.deepEqual(external, []);
  await assert.rejects(page.evaluate(() => window.rosterNativeRun({
    id: 'bad', method: 'searchable',
  })), /Invalid input identifier/);
  console.log('PASS: packaged iOS scanner bridge reads a multipage job card and renders it without external requests');
} finally {
  await browser?.close();
  server.close();
}
