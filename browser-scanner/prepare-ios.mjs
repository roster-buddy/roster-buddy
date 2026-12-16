import { cp, mkdir, rm } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

await import('./prepare.mjs');

const generated = new URL('../ios/Runner/RosterScanner/', import.meta.url);
await rm(generated, {recursive: true, force: true});
await mkdir(generated, {recursive: true});
const source = new URL('../web/', import.meta.url);
for (const name of ['roster_scanner.mjs', 'scan_vendor']) {
  await cp(new URL(name, source), new URL(name, generated), {recursive: true});
}
for (const name of ['index.html', 'bridge.mjs']) {
  await cp(new URL('../ios/scanner/' + name, import.meta.url), new URL(name, generated));
}
console.log('Bundled the same Roster Buddy OCR and PDF assets for iOS:', fileURLToPath(generated));
