// Loaded with the app; OCR libraries/model are fetched only when scanning starts.
// All recognition runs locally. Worker, WASM and language assets are same-origin.
const VENDOR = 'scan_vendor/t7-p6/';
let active = null;
let tesseractLoading;

async function loadPdf(bytes, base) {
  const pdfjs = await import(new URL('pdf.mjs', base).href);
  pdfjs.GlobalWorkerOptions.workerSrc = new URL('pdf.worker.mjs', base).href;
  return pdfjs.getDocument({data: new Uint8Array(bytes), isEvalSupported: false,
    cMapUrl: new URL('cmaps/', base).href, cMapPacked: true,
    standardFontDataUrl: new URL('standard_fonts/', base).href,
    wasmUrl: new URL('wasm/', base).href});
}

// Render only the card's page so even a large pack opens inside Roster Buddy.
export async function renderJobCardPage(bytes, pageNumber) {
  const task = await loadPdf(bytes, new URL(VENDOR, document.baseURI));
  const canvas = document.createElement('canvas');
  try {
    const pdf = await task.promise;
    const page = await pdf.getPage(pageNumber);
    const viewport = page.getViewport({scale: 2.5});
    canvas.width = Math.ceil(viewport.width);
    canvas.height = Math.ceil(viewport.height);
    await page.render({canvasContext: canvas.getContext('2d'), viewport, background: 'white'}).promise;
    const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
    if (!blob) throw new Error('The PDF page could not be rendered.');
    return new Uint8Array(await blob.arrayBuffer());
  } finally {
    canvas.width = 1;
    canvas.height = 1;
    await task.destroy();
  }
}
if (typeof window !== 'undefined') window.rosterRenderJobCardPage = renderJobCardPage;

// Use searchable PDF headers when all required labelled fields are present.
export function readJobCardHeader(text, summaryText = text) {
  // PDF text items may put the label and its value on different lines.
  // Restrict field lookup to the header, before the working instructions.
  const source = summaryText.replace(/\s+/g, ' ').trim();
  const heading = /\b(VSTP|STP|LTP)\s+WO(\d{1,4})\s+(SUN|SU|SO|SAO|SX|(?:TH|[MTWFS])+(?:O|X))\b/i;
  const title = heading.exec(source);
  if (!title) return null;
  const section = source.slice(title.index + title[0].length).split(/\bBTP\b/i)[0].slice(0, 1200);
  const on = /\b(?:BOOK )?ON\s+((?:[01]\d|2[0-3]):[0-5]\d)\b/i.exec(section);
  const off = /\b(?:BOOK )?OFF\s+((?:[01]\d|2[0-3]):[0-5]\d)\b/i.exec(section);
  const from = /\b(?:VALID(?:ITY)?\s+)?FROM\s+(\d{1,2}\/\d{1,2}\/\d{2,4})\b/i.exec(section);
  const to = /\bTO\s+(\d{1,2}\/\d{1,2}\/\d{2,4})\b/i.exec(section);
  if (!on || !off || !from || !to) return null;
  const hours = /\bHRS\s+(\d{1,2}:[0-5]\d)\b/i.exec(section);
  const minutes = s => Number(s.split(':')[0]) * 60 + Number(s.split(':')[1]);
  if (hours && minutes(hours[1]) !== (minutes(off[1]) - minutes(on[1]) + 1440) % 1440) return null;
  const [, plan, turn, day] = title;
  const canonicalDate = value => {
    let [d, m, y] = value.split('/').map(Number);
    if (y < 100) y += y >= 70 ? 1900 : 2000;
    const date = new Date(Date.UTC(y, m - 1, d));
    if (date.getUTCFullYear() !== y || date.getUTCMonth() !== m - 1 ||
        date.getUTCDate() !== d) return null;
    return [String(d).padStart(2, '0'), String(m).padStart(2, '0'), String(y)].join('/');
  };
  const startDate = canonicalDate(from[1]), endDate = canonicalDate(to[1]);
  if (!startDate || !endDate ||
      startDate.split('/').reverse().join('') > endDate.split('/').reverse().join('')) return null;
  // Canonical header first, followed by the complete original working text.
  return [title[0].replace(/\s+/g, ' '), 'Days ' + day,
    'From ' + startDate + ' To ' + endDate, 'On ' + on[1], 'Off ' + off[1],
    ...(hours ? ['Hrs ' + hours[1]] : []), text.trim()].join('\n');
}

// Use PDF positions as a fallback if text extraction interleaves columns.
function positionedJobCardSummary(items, viewport) {
  const rows = [];
  for (const item of items) {
    if (!item.str?.trim() || !item.transform) continue;
    const [x, y] = viewport.convertToViewportPoint(item.transform[4], item.transform[5]);
    if (y > viewport.height * .215 || (y > viewport.height * .065 && x > viewport.width * .21)) continue;
    let row = rows.find(row => Math.abs(row.y - y) < 3);
    if (!row) { row = {y, items: []}; rows.push(row); }
    row.items.push({x, text: item.str});
  }
  return rows.sort((a,b) => a.y-b.y).map(row =>
    row.items.sort((a,b) => a.x-b.x).map(item => item.text).join(' ')).join('\n');
}

async function renderCardRegion(page, bounds, makeCanvas) {
  const viewport = page.getViewport({scale: 5});
  const [left, top, right, bottom] = bounds;
  const canvas = makeCanvas(
    Math.ceil((right - left) * viewport.width) + 40,
    Math.ceil((bottom - top) * viewport.height) + 40,
  );
  const context = canvas.getContext('2d', {willReadFrequently: true});
  await page.render({canvasContext: context, viewport,
    transform: [1, 0, 0, 1, 20 - left * viewport.width, 20 - top * viewport.height],
    background: 'white'}).promise;
  return canvas;
}

function thresholdCardRegion(context, width, height, threshold) {
  const image = context.getImageData(0, 0, width, height);
  for (let i = 0; i < image.data.length; i += 4) {
    const grey = (image.data[i] + image.data[i + 1] * 2 + image.data[i + 2]) / 4;
    image.data[i] = image.data[i + 1] = image.data[i + 2] = grey < threshold ? 0 : 255;
  }
  context.putImageData(image, 0, 0);
}

function jobCardRowCentres(canvas) {
  const {width, height} = canvas;
  const {data} = canvas.getContext('2d').getImageData(0, 0, width, height);
  const bands = [];
  for (let y = 0; y < height; y++) {
    let ink = 0;
    for (let x = 20; x < Math.min(100, width); x++) {
      if (data[(y * width + x) * 4] < 150) ink++;
    }
    if (ink <= 2) continue;
    if (bands.length && y - bands.at(-1)[1] < 6) bands.at(-1)[1] = y;
    else bands.push([y, y]);
  }
  const centres = bands.filter(([top, bottom]) => bottom - top >= 19)
    .map(([top, bottom]) => (top + bottom) / 2);
  // This format prints the turn, On, Off, Hrs, Days, From and To on a
  // regular grid, with one empty line before On and another before Days.
  const offsets = [0, 2, 3, 4, 6, 7, 8];
  for (const [index, first] of centres.entries()) {
    const group = centres.slice(index, index + offsets.length);
    if (group.length !== offsets.length) break;
    const pitch = (group.at(-1) - first) / offsets.at(-1);
    if (pitch >= 50 && pitch <= 70 &&
        group.every((centre, row) => Math.abs(centre - first - offsets[row] * pitch) < 12)) {
      return [1, 2, 3, 5, 6].map(row => group[row]);
    }
  }
  return [];
}

function cardClock(value) {
  const match = /^(\d{1,2}):?(\d{2})$/.exec(value);
  if (!match || (!value.includes(':') && value.length !== 4) || +match[1] > 23 || +match[2] > 59) return null;
  return +match[1] * 60 + +match[2];
}

function cardDate(value) {
  const match = /^(\d{1,2})\/?(\d{2})\/(\d{2}|\d{4})$/.exec(value) ??
    /^(\d{2})\/(\d{2})(\d{2})$/.exec(value);
  if (!match) return null;
  const [, day, month, year] = match;
  const fullYear = year.length === 2 ? (Number(year) >= 70 ? 1900 : 2000) + Number(year) : Number(year);
  const date = new Date(Date.UTC(fullYear, +month - 1, +day));
  if (date.getUTCMonth() !== +month - 1 || date.getUTCDate() !== +day) return null;
  return `${day.padStart(2, '0')}/${month}/${fullYear}`;
}

function dateWithMostReads(values) {
  const counts = new Map();
  for (const raw of values) {
    const value = cardDate(raw);
    if (value) counts.set(value, (counts.get(value) ?? 0) + 1);
  }
  const ranked = [...counts].sort((a, b) => b[1] - a[1]);
  if (!ranked.length || (ranked[1] && ranked[0][1] <= ranked[1][1])) return null;
  return ranked[0][0];
}

function verifiedCardTimes([starts, finishes, durations]) {
  const valid = values => [...new Set(values.map(cardClock).filter(value => value !== null))];
  const hours = new Set(valid(durations));
  const matches = [];
  for (const start of valid(starts)) {
    for (const finish of valid(finishes)) {
      const minutes = (finish - start + 1440) % 1440;
      if (minutes && hours.has(minutes)) matches.push([start, finish, minutes]);
    }
  }
  if (matches.length !== 1) return null;
  return matches[0].map(minutes => `${String(Math.floor(minutes / 60)).padStart(2, '0')}:${String(minutes % 60).padStart(2, '0')}`);
}

export async function recogniseScannedJobCard(page, worker, check, makeCanvas = (width, height) =>
  Object.assign(document.createElement('canvas'), {width, height})) {
  const {width, height} = page.getViewport({scale: 1});
  if (Math.abs(width - 595) > 5 || Math.abs(height - 842) > 5) return null;
  const title = await renderCardRegion(page, [.47, .014, .94, .046], makeCanvas);
  let summary;
  try {
    thresholdCardRegion(title.getContext('2d'), title.width, title.height, 165);
    await worker.setParameters({tessedit_pageseg_mode: '7', tessedit_char_whitelist: ''});
    const {data} = await worker.recognize(title, {}, {text: true});
    check();
    summary = /\b(VSTP|STP|LTP) +W[O0Q]+ *([1-9]\d{0,3}) +((?:SUN|SO|SX|(?:TH|[MTWFS])+(?:O|X)))\b/i.exec(data.text);
  } finally { title.width = 1; title.height = 1; }
  if (!summary) return null;
  const source = await renderCardRegion(page, [.045, .055, .205, .192], makeCanvas);
  try {
    const rows = jobCardRowCentres(source);
    if (!rows.length) return null;
    const readings = rows.map(() => []);
    await worker.setParameters({tessedit_pageseg_mode: '7', tessedit_char_whitelist: '0123456789:/'});
    try {
      for (const [left, right, halfHeight, threshold, retryDates] of [
        [152, 411, 24, 0], [143, 405, 24, 165], [157, 412, 23, 190], [149, 418, 26, 135],
        [155, 420, 25, 150], [158, 425, 26, 205], [150, 412, 24, 115], [160, 405, 25, 175],
        [145, 425, 26, 0, true], [155, 423, 26, 0, true],
      ]) {
        const unresolved = retryDates ? readings.map(values => !dateWithMostReads(values)) : null;
        for (const [index, centre] of rows.entries()) {
          if (unresolved && (index < 3 || !unresolved[index])) continue;
          check();
          const width = (right - left) * 2;
          const height = halfHeight * 4;
          const field = makeCanvas(width + 40, height + 40);
          const context = field.getContext('2d', {willReadFrequently: true});
          try {
            context.fillStyle = 'white';
            context.fillRect(0, 0, field.width, field.height);
            context.drawImage(source, left, centre - halfHeight, right - left, halfHeight * 2, 20, 20, width, height);
            if (threshold) thresholdCardRegion(context, field.width, field.height, threshold);
            const {data} = await worker.recognize(field, {}, {text: true});
            readings[index].push(data.text.trim());
          } finally { field.width = 1; field.height = 1; }
        }
      }
    } finally { await worker.setParameters({tessedit_char_whitelist: ''}); }
    const times = verifiedCardTimes(readings);
    const from = dateWithMostReads(readings[3]);
    const to = dateWithMostReads(readings[4]);
    const [, plan, turn, dayCode] = summary;
    const heading = `${plan} WO${turn} ${dayCode}`;
    if (!times || !from || !to) return heading;
    const [on, off, hours] = times;
    return [heading, `Days ${dayCode}`, `From ${from} To ${to}`,
      `On ${on}`, `Off ${off}`, `Hrs ${hours}`].join('\n');
  } finally { source.width = 1; source.height = 1; }
}

export function canvasSize(width, height) {
  if (!(width > 0 && height > 0)) throw new Error('The image has no readable dimensions.');
  const scale = Math.min(1, 3000 / Math.max(width, height), Math.sqrt(4800000 / (width * height)));
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
}

export function countStructuredRosterRows(text) {
  return (text || '').split(/\r?\n/).filter(line => {
    if (!/\b\d{4}\b/.test(line)) return false;
    const clockColumns = (line.match(/\b(?:[01]?\d|2[0-3]):\d{2}\b/g) || []).length;
    const clockOrHoursColumns = (line.match(/\b(?:[01]?\d|2[0-3])[:.]\d{2}\b/g) || []).length;
    // Printed rostered hours (for example 8.59) must not be mistaken for a
    // missing book-off clock. Some OCR engines use dots for every column, so
    // three complete time/hour values is also accepted.
    return clockColumns >= 2 || clockOrHoursColumns >= 3;
  }).length;
}

export function countPayrollRosterRows(text) {
  return (text || '').split(/\r?\n/).filter(line =>
    /\b\d{4,8}\s+[A-Za-z]{2,5}\b/.test(line)
  ).length;
}

// A page-layout pass is quick and normally preserves the table columns well,
// but a small number of complete rows must not make a partly read page look
// successful. When the page contains a roster-sized set of payroll rows, run
// the slower enlarged band pass unless nearly all of those rows have both
// clocks. The two readings are then offered to the row parser independently.
export function needsDetailedRosterPass(text) {
  const rows = (text || '').split(/\r?\n/).filter(line =>
    /\b\d{4,8}\s+[A-Za-z]{2,5}\b/.test(line));
  if (rows.length < 5) return countStructuredRosterRows(text) < 3;

  // A 36-driver page with 35 good clocks still needs detailed OCR for
  // its one unreadable row. Do not treat hours (8.28) as a book-on time.
  // Leave and non-working codes legitimately have no pair of clocks.
  const noShift = /\b(?:ALD|ALW|AW|ND|NDNA|NONA|NO|ZS|SF|RD)\b/i;
  return rows.some(row => {
    if (noShift.test(row)) return false;
    const clocks = (row.match(/\b(?:[01]?\d|2[0-3]):[0-5]\d\b/g) || []).length;
    const clocksOrHours = (row.match(/\b(?:[01]?\d|2[0-3])[:.][0-5]\d\b/g) || []).length;
    return clocks < 2 && clocksOrHours < 3;
  });
}

// Prefer the reading that resembles a Base Roster table, not simply the one
// containing the most OCR characters. Upside-down tables can produce plenty
// of convincing-looking gibberish while losing weekday headings and clocks.
export function baseRosterOrientationScore(result) {
  const text = (result?.fullText || '').toUpperCase();
  const weekdays = ['SUNDAY', 'MONDAY', 'TUESDAY', 'WEDNESDAY',
    'THURSDAY', 'FRIDAY', 'SATURDAY'].filter(day => text.includes(day)).length;
  const clocks = (text.match(/\b(?:[01]?\d|2[0-3])[:.]?[0-5]\d\b/g) || []).length;
  const noDuty = (text.match(/\bNO\s*DUTY\b/g) || []).length;
  const identities = (text.match(/^\s*\d{4}\b/gm) || []).length;
  return weekdays * 10000 + clocks * 30 + noDuty * 100 +
    identities * 80 + (result?.lines?.length || 0);
}

// The Base Roster's first column is a fixed, sequential line number. Tiny
// print can turn 11 into "[1" or 29 into "20" even when all duty cells are
// clear. Recover only that printed sequence from its regular grid positions;
// duty text and roster identities are never inferred or altered.
export function repairBaseRosterLineNumbers(result) {
  const lines = result?.lines || [];
  const positioningLines = [...lines, ...(result?.orientationLines || [])];
  if (lines.length < 10) return result;
  const sundayHeading = positioningLines.find(line =>
    line.text.toUpperCase().replace(/[^A-Z]/g, '').includes('SUNDAY'));
  if (!sundayHeading) return result;
  const candidates = positioningLines.map(line => {
    const compact = line.text.trim();
    const digits = compact.replace(/[^0-9]/g, '');
    const value = digits.length >= 1 && digits.length <= 2 ? Number(digits) : 0;
    return {line, compact, value, exact: /^\d{1,2}$/.test(compact)};
  }).filter(candidate => candidate.value >= 1 && candidate.value <= 54 &&
    candidate.line.left < sundayHeading.left * 0.85 &&
    candidate.line.top > sundayHeading.bottom + 10);
  if (candidates.length < 4) return result;

  let best = null;
  for (let first = 0; first < candidates.length; first++) {
    for (let second = first + 1; second < candidates.length; second++) {
      const a = candidates[first];
      const b = candidates[second];
      if (a.value === b.value) continue;
      const pitch = (b.line.top - a.line.top) / (b.value - a.value);
      if (pitch < 42 || pitch > 72) continue;
      const intercept = a.line.top - pitch * a.value;
      const inliers = candidates.filter(candidate =>
        Math.abs(candidate.line.top - (intercept + pitch * candidate.value)) <= 7);
      const score = inliers.reduce((total, candidate) =>
        total + (candidate.exact ? 2 : 1), 0);
      if (!best || score > best.score) best = {score, inliers};
    }
  }
  if (!best || best.inliers.length < 4) return result;

  const meanValue = best.inliers.reduce((sum, item) => sum + item.value, 0) /
    best.inliers.length;
  const meanTop = best.inliers.reduce((sum, item) => sum + item.line.top, 0) /
    best.inliers.length;
  const denominator = best.inliers.reduce((sum, item) =>
    sum + (item.value - meanValue) ** 2, 0);
  if (!denominator) return result;
  const pitch = best.inliers.reduce((sum, item) =>
    sum + (item.value - meanValue) * (item.line.top - meanTop), 0) / denominator;
  if (pitch < 42 || pitch > 72) return result;
  const intercept = meanTop - pitch * meanValue;
  const firstTop = Math.min(...best.inliers.map(item => item.line.top)) - pitch * .35;
  const lastTop = Math.max(...positioningLines.map(line => line.top)) - pitch * .18;
  const repaired = [];
  for (let lineNumber = 1; lineNumber <= 54; lineNumber++) {
    const top = intercept + pitch * lineNumber;
    if (top < firstTop || top > lastTop) continue;
    repaired.push({
      text: String(lineNumber),
      left: Math.max(0, sundayHeading.left * .38),
      top,
      right: sundayHeading.left * .72,
      bottom: top + Math.max(10, pitch * .28),
    });
  }
  if (repaired.length < 5) return result;
  const original = lines.filter(line => !repaired.some(number =>
    line.left < sundayHeading.left * .85 &&
    Math.abs(line.top - number.top) <= 8));
  const {orientationLines, ...plainResult} = result;
  return {...plainResult, lines: [...original, ...repaired]};
}

// Find the actual printed rules, independently of the OCR word boxes.
// Photos may have uneven lighting and merged weekday labels. Local contrast
// measures rules against their nearby paper, not an absolute grey threshold.
export function findBaseRosterPhotoGrid(data, width, height) {
  const delta = Math.max(2, Math.round(width * .002));
  const gray = (x, y) => data[(y * width + x) * 4];
  const vertical = new Float32Array(width);
  const y0 = Math.max(delta, Math.floor(height * .08));
  const y1 = Math.min(height - delta, Math.floor(height * .94));
  for (let x = delta; x < width - delta; x++) {
    let sum = 0;
    for (let y = y0; y < y1; y++) {
      sum += Math.max(0, (gray(x - delta, y) + gray(x + delta, y)) / 2 - gray(x, y));
    }
    vertical[x] = sum / Math.max(1, y1 - y0);
  }
  const peaks = [];
  const remaining = vertical.slice();
  for (let i = 0; i < 80; i++) {
    let x = 0;
    for (let j = 1; j < width; j++) if (remaining[j] > remaining[x]) x = j;
    if (!remaining[x]) break;
    peaks.push(x);
    remaining.fill(0, Math.max(0, x - delta - 1), Math.min(width, x + delta + 2));
  }
  const peak = (projection, estimate, radius) => {
    const center = Math.round(estimate);
    let at = center, score = 0;
    for (let i = Math.max(0, center - radius); i <= Math.min(projection.length - 1, center + radius); i++) {
      if (projection[i] > score) { at = i; score = projection[i]; }
    }
    return {at, score};
  };
  let best;
  for (const x of peaks) {
    if (x <= width * .025 || x >= width * .18) continue;
    for (const right of peaks) {
      const dayWidth = (right - x) / 7;
      if (dayWidth < width * .10 || dayWidth > width * .145) continue;
      const values = Array.from({length: 8}, (_, i) =>
        peak(vertical, x + i * dayWidth, Math.floor(dayWidth * .035)).score);
      if (values.filter(v => v >= 8).length < 7) continue;
      const score = values.reduce((a, b) => a + b, 0) - Math.max(...values) * .5;
      if (!best || score > best.score) best = {left: x, dayWidth, score};
    }
  }
  if (!best) return null;
  const {left, dayWidth} = best;
  const days = Array.from({length: 7}, (_, day) => {
    const x = Math.round(left + day * dayWidth);
    const right = Math.min(width, Math.round(left + (day + 1) * dayWidth));
    const lo = Math.round(x + dayWidth * .05);
    const hi = Math.round(right - dayWidth * .05);
    const projection = new Float32Array(height);
    for (let y = delta; y < height - delta; y++) {
      let sum = 0;
      for (let i = lo; i < hi; i++) {
        sum += Math.max(0, (gray(i, y - delta) + gray(i, y + delta)) / 2 - gray(i, y));
      }
      projection[y] = sum / Math.max(1, hi - lo);
    }
    return {x, right, projection};
  });
  const mid = days[3].projection;
  const radius = Math.max(2, Math.round(dayWidth * .022));
  let fit;
  for (let start = Math.round(dayWidth * .27); start < dayWidth * .67; start++) {
    for (let pitch = dayWidth * .28; pitch < dayWidth * .32; pitch += .25) {
      let score = 0;
      for (let row = 0; row < 8; row++) {
        score += peak(mid, start + row * pitch, radius).score;
        score += peak(mid, start + (row + .43) * pitch, radius).score;
      }
      if (!fit || score > fit.score) fit = {start, pitch, score};
    }
  }
  if (!fit || fit.score < 16 * 15) return null;
  const rows = [];
  for (let row = 0; row < 54; row++) {
    const estimate = row === 0 ? fit.start : rows.at(-1)[3].top + fit.pitch;
    const cells = days.map(({x, right, projection}) => {
      const top = peak(projection, estimate, radius * 2);
      const bottom = peak(projection, top.at + fit.pitch * .43, radius);
      return {x, right, top: top.at, bottom: bottom.at, score: Math.min(top.score, bottom.score)};
    });
    if (cells.filter(c => c.score > 15).length < 4) break;
    rows.push(cells);
  }
  if (rows.length < 8) return null;
  return {rows, dayWidth, pitch: fit.pitch};
}

function baseRosterGrid(canvas, lines, photo = false) {
  const headings = ['SUNDAY', 'MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY'];
  const anchors = headings.map((day, index) => {
    const line = lines.find(({text}) => {
      const word = text.toUpperCase().replace(/[^A-Z]/g, '');
      return word === day || (index === 3 && word === 'WEDNSDAY');
    });
    return line && {index, x: line.left, y: (line.top + line.bottom) / 2};
  }).filter(Boolean);
  if (photo) {
    const {data} = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height);
    const grid = findBaseRosterPhotoGrid(data, canvas.width, canvas.height);
    if (grid) return refineBaseRosterFields(canvas, data, grid);
  }
  if (anchors.length < 5) return null;
  const first = anchors[0];
  const last = anchors.at(-1);
  const dayWidth = (last.x - first.x) / (last.index - first.index);
  if (dayWidth < canvas.width * .08 || dayWidth > canvas.width * .145) return null;
  const left = first.x - first.index * dayWidth;
  if (anchors.some(({index, x, y}) =>
    Math.abs(x - left - index * dayWidth) > dayWidth * .08 ||
    Math.abs(y - first.y) > dayWidth * .12)) return null;

  const {data} = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height);
  const days = headings.map((_, index) => {
    const x = Math.round(left + index * dayWidth);
    const right = Math.min(canvas.width, Math.round(x + dayWidth));
    const projection = new Float32Array(canvas.height);
    for (let y = Math.floor(first.y); y < canvas.height; y++) {
      let ink = 0;
      for (let sample = Math.max(0, x + 6); sample < right - 6; sample++) {
        const offset = (y * canvas.width + sample) * 4;
        if (data[offset] < 224) ink++;
      }
      projection[y] = ink / (right - x - 12);
    }
    return {x, right, projection};
  });
  function peak(projection, estimate, radius) {
    const center = Math.round(estimate);
    let y = center;
    let score = 0;
    for (let row = Math.max(0, center - radius);
      row <= Math.min(projection.length - 1, center + radius); row++) {
      if (projection[row] > score) {
        y = row;
        score = projection[row];
      }
    }
    return {y, score};
  }
  const mid = days[3].projection;
  let fit;
  const radius = Math.max(2, Math.round(dayWidth * .022));
  for (let start = Math.round(first.y + dayWidth * .15);
    start <= first.y + dayWidth * .39; start++) {
    for (let pitch = dayWidth * .28; pitch <= dayWidth * .32; pitch += .25) {
      let score = 0;
      for (let row = 0; row < 8; row++) {
        score += peak(mid, start + row * pitch, radius).score;
        score += peak(mid, start + (row + .43) * pitch, radius).score;
      }
      if (!fit || score > fit.score) fit = {start, pitch, score};
    }
  }
  if (!fit || fit.score < 10) return null;
  const rows = [];
  for (let row = 0; row < 54; row++) {
    const estimate = row === 0 ? fit.start : rows.at(-1)[3].top + dayWidth * .30;
    const cells = days.map(({x, right, projection}) => {
      const top = peak(projection, estimate, radius * 2);
      const bottom = peak(projection, top.y + fit.pitch * .43, radius);
      return {x, right, top: top.y, bottom: bottom.y, score: Math.min(top.score, bottom.score)};
    });
    if (cells.filter(cell => cell.score > .54).length < 4) break;
    rows.push(cells);
  }
  if (rows.length < 8) return null;
  return refineBaseRosterFields(canvas, data, {rows, dayWidth, pitch: dayWidth * .30});
}

function refineBaseRosterFields(canvas, data, {rows, dayWidth, pitch}) {
  const gray = (x, y) => data[(y * canvas.width + x) * 4];
  rows.forEach((cells, row) => {
    cells.forEach((cell, day) => {
      const {x, right} = cell;
      cell.fields = Array.from({length: 5}, (_, field) => {
        const estimate = x + (right - x) * field / 4;
        let boundary = Math.round(estimate);
        let best = 0;
        for (let column = boundary - 6, end = boundary + 9; column <= end; column++) {
          if (column < 4 || column >= canvas.width - 4) continue;
          let score = 0;
          for (const nearby of rows.slice(Math.max(0, row - 4), row + 5)) {
            const {top, bottom} = nearby[day];
            const dayBoundary = field === 0 || field === 4;
            for (let y = dayBoundary ? bottom + 3 : top + 2;
              y < (dayBoundary ? top + pitch - 3 : bottom - 2); y++) {
              score += (gray(column - 4, y) + gray(column + 4, y)) / 2 - gray(column, y);
            }
          }
          if (score > best) {
            best = score;
            boundary = column;
          }
        }
        return boundary;
      });
    });
  });
  return {rows, dayWidth, pitch};
}

async function readBaseRosterGrid(canvas, worker, check, grid, splitFields) {
  const {rows, dayWidth, pitch} = grid;
  const fieldWidth = Math.ceil(dayWidth * (splitFields ? .52 : 1.25));
  const columnCount = splitFields ? 30 : 9;
  const rowHeight = Math.round(pitch + 18);
  const results = [];
  await worker.setParameters({tessedit_pageseg_mode: splitFields ? '11' : '6',
    tessedit_char_whitelist: splitFields ? '0123456789:.; SPspNnOoDdUuTtYy' : ''});
  try {
    for (let start = 0; start < rows.length; start += 8) {
      check();
      const section = rows.slice(start, start + 8);
      const tile = document.createElement('canvas');
      tile.width = columnCount * fieldWidth;
      tile.height = section.length * rowHeight;
      const ctx = tile.getContext('2d');
      ctx.fillStyle = 'white';
      ctx.fillRect(0, 0, tile.width, tile.height);
      const cells = section.map(() => Array.from({length: columnCount}, () => []));
      try {
        section.forEach((row, index) => {
          const y = index * rowHeight + 7;
          row.forEach(({fields, top, bottom}, day) => {
            const height = bottom - top - 1;
            const count = splitFields ? 4 : 1;
            for (let field = 0; field < count; field++) {
              const left = fields[field] - 1;
              const part = fields[splitFields ? field + 1 : 4] - left + 2;
              if (part > 0 && height > 0) {
                const column = 2 + day * count + field;
                ctx.drawImage(canvas, left, top + 1, part, height,
                  column * fieldWidth + 4, y,
                  Math.min(fieldWidth - 8, part * 1.25), height * 1.35);
              }
            }
          });
          const {x, top, bottom} = row[0];
          const left = Math.max(0, Math.round(x - dayWidth * .48));
          const identityWidth = Math.round(x - left - dayWidth * .065);
          const dutyHeight = bottom - top - 1;
          ctx.drawImage(canvas, left, top, identityWidth, dutyHeight,
            3, y, Math.min(fieldWidth - 8, identityWidth * 1.15), dutyHeight * 1.35);
          ctx.drawImage(canvas, left, bottom + 1, identityWidth, pitch * .57,
            fieldWidth + 3, y, Math.min(fieldWidth - 8, identityWidth * 1.15), pitch * .72);
        });
        const image = ctx.getImageData(0, 0, tile.width, tile.height);
        for (let i = 0; i < image.data.length; i += 4) {
          const ink = Math.max(0, Math.min(255, (image.data[i] - 112) * 4.2));
          image.data[i] = image.data[i + 1] = image.data[i + 2] = ink;
        }
        ctx.putImageData(image, 0, 0);
        const {data} = await worker.recognize(tile, {}, {text: true, blocks: true});
        check();
        for (const block of data.blocks || []) {
          for (const paragraph of block.paragraphs || []) {
            for (const line of paragraph.lines || []) {
              for (const word of line.words || []) {
                for (const symbol of word.symbols || [word]) {
                  const {x0, y0, x1, y1} = symbol.bbox;
                  const x = (x0 + x1) / 2;
                  const y = (y0 + y1) / 2;
                  const index = Math.floor(y / rowHeight);
                  cells[index]?.[Math.floor(x / fieldWidth)]?.push({x, text: symbol.text});
                }
              }
            }
          }
        }
        results.push(...cells.map(row => row.map(words => words.sort((a, b) => a.x - b.x)
          .map(word => word.text).join(''))));
      } finally {
        tile.width = 1;
        tile.height = 1;
      }
    }
  } finally {
    await worker.setParameters({tessedit_pageseg_mode: '3', preserve_interword_spaces: '1', tessedit_char_whitelist: ''});
  }
  return results;
}

function clockMinutes(value) {
  return Number(value.slice(0, 2)) * 60 + Number(value.slice(2));
}

function clockCandidates(value) {
  const text = value.toUpperCase().replace(/[DO]/g, '0').replace(/[^0-9]/g, '');
  if (text.length < 3 || text.length > 6) return [];
  const candidates = new Set();
  if (text.length === 3) candidates.add('0' + text);
  for (let index = 0; index + 4 <= text.length; index++) {
    candidates.add(text.slice(index, index + 4));
  }
  return [...candidates].filter(clock => +clock.slice(0, 2) < 24 && +clock.slice(2) < 60);
}

// A misread digit can still produce a plausible time. Check book-on and
// book-off against the printed duration and flag ambiguous readings.
export function readBaseRosterDay(attempts, combined, {blank = false, sunday = false} = {}) {
  combined = Array.isArray(combined) ? combined : [combined];
  if (blank) return sunday ? 'No Duty' : '';
  const noDuty = /(?:NO|N[CEAO]?)[A-Z1]{0,2}(?:D[UO]?[TL]Y|OUTY|DUT)[A-Z]?$/;
  const letters = value => value.toUpperCase().replace(/[^A-Z1]/g, '');
  const rest = [...combined, ...attempts.map(fields => fields.join(''))]
    .some(value => noDuty.test(letters(value)) && value.replace(/[^0-9]/g, '').length < 3);
  if (rest) return 'No Duty';

  const counts = baseRosterFieldVotes(attempts, combined, sunday);
  return chooseBaseRosterDay(counts);
}

function baseRosterFieldVotes(attempts, combined, sunday) {
  const counts = Array.from({length: 4}, () => new Map());
  const add = (index, value) => counts[index].set(value, (counts[index].get(value) || 0) + 1);
  function addFields(fields) {
    fields.slice(0, 3).forEach((value, index) => {
      for (const clock of clockCandidates(value)) add(index, clock);
    });
    const turn = fields[3].toUpperCase().replace(/[^0-9A-Z]/g, '');
    if (/^[S5]P$/.test(turn)) add(3, 'Sp');
    else if ((sunday ? /^[1-9]\d{0,3}$/ : /^[1-9]\d{2}$/).test(turn)) add(3, turn);
  }
  attempts.forEach(addFields);
  for (const value of combined) {
    const compact = value.toUpperCase().replace(/[^0-9A-Z:.;]/g, '')
        .match(/^[A-Z]?([0-9OD]{1,2}[:.;]?[0-9OD]{2})([0-9OD]{1,2}[:.;]?[0-9OD]{2})([0-9OD]{1,2}[:.;]?[0-9OD]{2})([S5]P|\d{1,4})$/);
    if (compact) addFields(compact.slice(1));
  }

  return counts;
}

function chooseBaseRosterDay(counts) {
  const choices = [];
  for (const [on, onCount] of counts[0]) {
    for (const [off, offCount] of counts[1]) {
      for (const [hours, hoursCount] of counts[2]) {
        const duration = clockMinutes(hours);
        if (duration > 0 && duration <= 720 &&
            (clockMinutes(off) - clockMinutes(on) + 1440) % 1440 === duration) {
          choices.push({clocks: [on, off, hours], score: onCount + offCount + hoursCount});
        }
      }
    }
  }
  choices.sort((a, b) => b.score - a.score);
  const turns = [...counts[3]].sort((a, b) => b[1] - a[1]);
  if (!choices.length || choices[0].score === choices[1]?.score ||
      !turns.length || turns[0][1] === turns[1]?.[1] ||
      (turns[0][0] !== 'Sp' && turns[0][1] < 2)) return '?';
  return [...choices[0].clocks.map(clock => clock.slice(0, 2) + ':' + clock.slice(2)),
    turns[0][0]].join(' ');
}

// Corroborate a difficult numbered duty from independently accepted cells
// on the same page and in the same day class. Repeated duties are not a
// substitute for reading the uncertain cell: all three clock values must
// be observed locally, as must the exact turn number. Never guess a spare,
// a rest day, or a missing turn from similar shift times.
export function corroborateBaseRosterDay(attempts, readings, day, references) {
  const votes = baseRosterFieldVotes(attempts, readings, day === 0);
  const dayClass = d => d === 0 ? 0 : d === 6 ? 2 : 1;
  const matches = new Map();
  for (const ref of references) {
    if (dayClass(ref.day) !== dayClass(day)) continue;
    if (!/^\d{2}:\d{2} \d{2}:\d{2} \d{2}:\d{2} \d{3}$/.test(ref.reading)) continue;
    if (!matches.has(ref.reading)) matches.set(ref.reading, new Set());
    matches.get(ref.reading).add(ref.index);
  }
  const viable = [];
  for (const [on] of votes[0]) for (const [off] of votes[1]) for (const [duration] of votes[2]) {
    const minutes = clockMinutes(duration);
    if (minutes <= 0 || minutes > 720 ||
        (clockMinutes(off)-clockMinutes(on)+1440)%1440 !== minutes) continue;
    for (const [turn] of votes[3]) {
      const reading = [on,off,duration].map(c=>c.slice(0,2)+':'+c.slice(2)).concat(turn).join(' ');
      viable.push(reading);
    }
  }
  // Do not use a reference to choose between competing locally valid
  // combinations, even if the other combination is not in the roster.
  if (viable.length !== 1) return '?';
  const reading = viable[0];
  const turn = reading.split(' ').at(-1);
  if (!/^\d{3}$/.test(turn) || (matches.get(reading)?.size ?? 0) < 2) return '?';
  return reading;
}

// The depot's numbered base-roster duties have fixed timings within a
// given day class and document. Recover a failed cell only from a clearly
// read turn and an unambiguous reference in this same upload. Never use a
// previous timetable, a recovered cell, a spare or a rest day as a source.
export function recoverBaseRosterDayByTurn(attempts, readings, day, references) {
  const votes = baseRosterFieldVotes(attempts, readings, day === 0);
  const turns = [...votes[3]].sort((a,b) => b[1]-a[1]);
  const [turn, count] = turns[0] || [];
  if (!/^\d{3}$/.test(turn || '') || count < 2 ||
      count - (turns[1]?.[1] || 0) < 2) return '?';
  const dayClass = d => d === 0 ? 0 : d === 6 ? 2 : 1;
  const matches = new Map();
  for (const ref of references) {
    if (dayClass(ref.day) !== dayClass(day)) continue;
    const parsed = /^(\d{2}:\d{2}) (\d{2}:\d{2}) (\d{2}:\d{2}) (\d{3})$/.exec(ref.reading);
    if (!parsed || parsed[4] !== turn) continue;
    const [on, off, duration] = parsed.slice(1,4).map(v=>clockMinutes(v.replace(':','')));
    if (duration <= 0 || duration > 720 || (off-on+1440)%1440 !== duration) continue;
    if (!matches.has(ref.reading)) matches.set(ref.reading,new Set());
    matches.get(ref.reading).add(ref.index);
  }
  // If even one directly read instance of the turn differs, do not copy.
  if (matches.size !== 1) return '?';
  const [reading, rows] = [...matches][0];
  const referenceClocks = reading.split(' ').slice(0,3).map(v=>v.replace(':',''));
  // With only one reference, also require a locally observed matching time
  // or duration. With multiple matching rows, a verified turn can stand alone.
  if (rows.size < 2 && !referenceClocks.some((v,i)=>votes[i].has(v))) return '?';
  // A valid alternate complete local shift is evidence of a possible
  // amendment or misread turn. Do not override it merely because of a match.
  for (const [on] of votes[0]) for (const [off] of votes[1]) for (const [duration] of votes[2]) {
    const mins=clockMinutes(duration);
    if (mins>0 && mins<=720 && (clockMinutes(off)-clockMinutes(on)+1440)%1440===mins &&
        [on,off,duration].some((v,i)=>v!==referenceClocks[i])) return '?';
  }
  return reading;
}

// Last-resort fixed-turn recovery. Do not treat an invented combination of
// clock fragments from separate OCR passes as a real conflicting duty.
// An actual complete, duration-consistent competing reading still blocks.
export function recoverFixedTurnFromLocalEvidence(attempts, readings, raw, isolated, day, references) {
  const votes = baseRosterFieldVotes(attempts, [...readings, ...raw], day === 0);
  const turnVotes = new Map(votes[3]);
  const isolatedVotes = new Map();
  for (const item of isolated) {
    const turn = item.text.trim();
    if (!/^\d{3}$/.test(turn) || item.confidence < 80) continue;
    isolatedVotes.set(turn,(isolatedVotes.get(turn)||0)+1);
    turnVotes.set(turn,(turnVotes.get(turn)||0)+1);
  }
  const ranked = [...turnVotes].sort((a,b)=>b[1]-a[1]);
  const [turn,count] = ranked[0] || [];
  if (!/^\d{3}$/.test(turn || '') || count < 3 ||
      count-(ranked[1]?.[1]||0)<2) return '?';
  // Never use the roster to guess an unrecognised turn or to choose
  // between multiple plausible isolated turn labels.
  if (isolatedVotes.size>1 || (isolatedVotes.size===1 && !isolatedVotes.has(turn))) return '?';
  const dayClass=d=>d===0?0:d===6?2:1;
  const matching=references.filter(ref=>dayClass(ref.day)===dayClass(day) &&
    ref.reading.split(' ').at(-1)===turn);
  const distinct=new Set(matching.map(ref=>ref.reading));
  if(distinct.size!==1 || new Set(matching.map(ref=>ref.index)).size<2) return '?';
  const result=[...distinct][0];
  if(exactBaseRosterReading(result,day===0)!==result) return '?';
  // Require local clock evidence unless at least three high-confidence
  // isolated digit readings independently support the turn.
  const clocks=result.split(' ').slice(0,3).map(v=>v.replace(':',''));
  if(!clocks.some((v,i)=>votes[i].has(v)) && (isolatedVotes.get(turn)||0)<3) return '?';
  const exact=[...raw,...readings,...attempts.map(fields=>fields.join(' '))]
    .map(v=>exactBaseRosterReading(v,day===0)).filter(Boolean);
  if(exact.some(v=>v!==result)) return '?';
  return result;
}

// Cross-check all original pages together, without retaining any roster
// state between separate uploads. Only directly accepted cells are references.
export function recoverBaseRosterPages(pages) {
  const evidence = pages.map(page => {
    try { return JSON.parse(page.baseRosterRecovery || 'null'); }
    catch { return null; }
  });
  const references = evidence.flatMap(e=>e?.accepted || []);
  return pages.map((page,p) => {
    if (!evidence[p]) return page;
    const table=page.fullText.split('\n');
    for (const {index,day,attempts,readings,rawReadings = [],isolatedTurns = []} of evidence[p].unresolved) {
      const rowIndex=1+index*2;
      const cells=table[rowIndex]?.split(' | ');
      if (cells?.length!==8) continue;
      // Re-evaluate even page-local recoveries against the entire document,
      // so a conflicting reference on another page restores the warning.
      const direct = resolveRawBaseRosterDay(rawReadings,day);
      const rawRecovered = direct==='?' ? recoverRawBaseRosterTurn(attempts,readings,rawReadings,day,references) : direct;
      // A raw direct reading is accepted only if it does not conflict with
      // other directly observed timings for its exact numbered turn.
      const turn=rawRecovered.split(' ').at(-1);
      const dayClass=d=>d===0?0:d===6?2:1;
      const rawConflict=rawRecovered!=='?' && /^\d{3}$/.test(turn) && references.some(ref=>dayClass(ref.day)===dayClass(day) && ref.reading.split(' ').at(-1)===turn && ref.reading!==rawRecovered);
      let recovered = rawConflict ? '?' : rawRecovered!=='?' ? rawRecovered : recoverBaseRosterDayByTurn(attempts,readings,day,references);
      if (recovered === '?' && !rawConflict) {
        recovered = recoverFixedTurnFromLocalEvidence(attempts,readings,rawReadings,isolatedTurns,day,references);
      }
      if (recovered !== '?') {
        cells[day+1]=recovered;
      } else {
        // Preserve the original stricter recovery only when no other
        // directly accepted instance of its turn has conflicting times.
        const strict = corroborateBaseRosterDay(attempts,readings,day,references);
        const turn = strict.split(' ').at(-1);
        const dayClass = d=>d===0?0:d===6?2:1;
        const conflict = references.some(ref=>dayClass(ref.day)===dayClass(day) &&
          ref.reading.split(' ').at(-1)===turn && ref.reading!==strict);
        cells[day+1]=conflict?'?':strict;
      }
      table[rowIndex]=cells.join(' | ');
    }
    return {...page,fullText:table.join('\n')};
  });
}

// Use independent page OCR and the cropped readings together. Count distinct
// physical rows, not repeated readings of a single potentially misread label.
export function baseRosterFirstLine(fields, compact, grid, positioned = [], extra = []) {
  const votes = new Map();
  const add = (value, index) => {
    if (!/^\d{1,2}$/.test(value.trim())) return;
    const start = Number(value) - index;
    if (start < 1 || start + fields.length - 1 > 54) return;
    if (!votes.has(start)) votes.set(start, new Set());
    votes.get(start).add(index);
  };
  fields.forEach((row, index) => {
    for (const value of [row[0], compact[index][0], ...(extra[index] || [])]) add(value, index);
  });
  if (grid) {
    const {rows, dayWidth} = grid;
    for (const line of positioned) {
      // Only the printed number column and the upper (duty) row, never the
      // four-digit identity or a clock in the Sunday column.
      const match = /^\s*(\d{1,2})(?=\s|$)/.exec(line.text);
      if (!match || line.left >= rows[0][0].x - dayWidth * .08) continue;
      const centre = (line.top + line.bottom) / 2;
      const index = rows.findIndex(([cell]) =>
        centre >= cell.top - 2 && centre <= cell.bottom + 2);
      if (index >= 0) add(match[1], index);
    }
  }
  const ranked = [...votes].sort((a, b) => b[1].size - a[1].size);
  if (!ranked.length || ranked[0][1].size < 4 ||
      ranked[0][1].size < (ranked[1]?.[1].size || 0) * 2) return null;
  return ranked[0][0];
}

async function readBaseRosterLabels(canvas, worker, check, grid) {
  // Tiny numbers at the far left were lost when the whole 30-column OCR
  // tile was read. Give each printed number a large, isolated slot.
  const result = grid.rows.map(() => []);
  const tile = document.createElement('canvas');
  const slotHeight = 96;
  try {
    for (const psm of ['6', '11']) {
      await worker.setParameters({tessedit_pageseg_mode: psm, tessedit_char_whitelist: '0123456789'});
      for (let start = 0; start < grid.rows.length; start += 12) {
        check();
        const section = grid.rows.slice(start, start + 12);
        tile.width = 160;
        tile.height = section.length * slotHeight;
        const ctx = tile.getContext('2d');
        ctx.fillStyle = 'white';
        ctx.fillRect(0, 0, tile.width, tile.height);
        section.forEach(([cell], index) => {
          const x = Math.max(0, Math.round(cell.x - grid.dayWidth * .47));
          const width = Math.max(1, Math.round(cell.x - x - grid.dayWidth * .10));
          const height = Math.max(1, cell.bottom - cell.top - 3);
          const scale = Math.min(130 / width, 65 / height, 4);
          ctx.drawImage(canvas, x, cell.top + 2, width, height,
            12, index * slotHeight + 12, width * scale, height * scale);
        });
        const {data} = await worker.recognize(tile, {}, {text: true, blocks: true});
        check();
        const bySlot = new Map();
        for (const block of data.blocks || []) {
          for (const paragraph of block.paragraphs || []) {
            for (const line of paragraph.lines || []) {
              for (const word of line.words || []) {
                if (!word.bbox || !/^\d{1,2}$/.test(word.text.trim())) continue;
                const index = Math.floor((word.bbox.y0 + word.bbox.y1) / 2 / slotHeight);
                if (index < 0 || index >= section.length) continue;
                if (!bySlot.has(index)) bySlot.set(index, []);
                bySlot.get(index).push(word.text.trim());
              }
            }
          }
        }
        for (const [index, values] of bySlot) {
          if (values.length === 1) result[start + index].push(values[0]);
        }
      }
    }
    return result;
  } finally {
    tile.width = 1;
    tile.height = 1;
    await worker.setParameters({tessedit_pageseg_mode: '3', tessedit_char_whitelist: ''});
  }
}

function isBlankBaseRosterCell(canvas, {fields, top, bottom}) {
  const height = bottom - top - 6;
  if (height <= 0) return false;
  const context = canvas.getContext('2d');
  return fields.slice(0, 4).every((left, field) => {
    const x = left + 4;
    const width = fields[field + 1] - x - 4;
    if (width <= 0) return false;
    const {data} = context.getImageData(x, top + 3, width, height);
    let dark = 0;
    for (let column = 0; column < width; column++) {
      let ink = 0;
      for (let row = 0; row < height; row++) {
        if (data[(row * width + column) * 4] < 140) ink++;
      }
      // A vertical rule can cross the cell interior on a skewed scan.
      if (ink < height * .65) dark += ink;
    }
    return dark < width * height * .012;
  });
}

async function retryBaseRosterDay(canvas, worker, check, cell) {
  const attempts = [];
  const {fields, top, bottom} = cell;
  const height = bottom - top - 3;
  if (height <= 0) return {attempts, whole: []};
  const crop = document.createElement('canvas');
  try {
    for (const [offset, threshold] of [[0, 175], [2, 160], [-2, 191]]) {
      const result = [];
      for (let field = 0; field < 4; field++) {
        check();
        const x = fields[field] + offset;
        const width = fields[field + 1] - x - 1;
        if (width <= 0) {
          result.push('');
          continue;
        }
        crop.width = width * 2 + 26;
        crop.height = height * 2 + 26;
        const ctx = crop.getContext('2d');
        ctx.fillStyle = 'white';
        ctx.fillRect(0, 0, crop.width, crop.height);
        ctx.drawImage(canvas, x, top + 2, width, height, 13, 13, width * 2, height * 2);
        const image = ctx.getImageData(0, 0, crop.width, crop.height);
        for (let i = 0; i < image.data.length; i += 4) {
          const gray = Math.max(0, Math.min(255, (image.data[i] - threshold) * 4 + 127));
          image.data[i] = image.data[i + 1] = image.data[i + 2] = gray;
        }
        ctx.putImageData(image, 0, 0);
        const {data} = await worker.recognize(crop);
        result.push(data.text.trim());
      }
      attempts.push(result);
    }
    const whole = [];
    for (const [insetLeft, insetRight] of [[0, 0], [2, 0], [0, 8], [0, 14], [-5, 8], [-9, 14]]) {
      check();
      const left = cell.x + insetLeft;
      const width = cell.right - left - insetRight;
      crop.width = width * 3 + 30;
      crop.height = height * 3 + 30;
      const context = crop.getContext('2d');
      context.fillStyle = 'white';
      context.fillRect(0, 0, crop.width, crop.height);
      context.drawImage(canvas, left, top + 2, width, height, 15, 15, width * 3, height * 3);
      const {data} = await worker.recognize(crop);
      whole.push(data.text.trim());
    }
    return {attempts, whole};
  } finally {
    crop.width = 1;
    crop.height = 1;
  }
}

// A full-page OCR reading is an independent source, but use only tokens
// wholly inside the same printed duty cell. Never pull a neighbouring turn.
export function baseRosterPositionedCellReading(lines, cell) {
  const height = cell.bottom - cell.top;
  const width = cell.right - cell.x;
  const candidates = lines.filter(line => {
    const y = (line.top + line.bottom) / 2;
    return y > cell.top + height * .05 && y < cell.bottom - height * .05 &&
      line.left >= cell.x - width * .025 &&
      line.right <= cell.right + width * .025 &&
      line.right > cell.x && line.left < cell.right &&
      line.bottom - line.top <= height * 1.15;
  }).sort((a, b) => a.left - b.left);
  return candidates.map(line => line.text.trim()).join(' ');
}

// Remove thin vertical printed rules from a magnified crop. A rule is
// continuous through almost the whole duty row; digits are not. Retain
// all original readings as independent evidence, and never fill in digits.
export function suppressBaseRosterVerticalRules(data, width, height, pad = 20) {
  const top = pad + 2, bottom = height - pad - 2;
  if (bottom - top < 12) return;
  const candidates = [];
  for (let x = pad; x < width - pad; x++) {
    let dark = 0;
    for (let y = top; y < bottom; y++) {
      if (data[(y * width + x) * 4] < 155) dark++;
    }
    if (dark >= (bottom - top) * .91) candidates.push(x);
  }
  const groups = [];
  for (const x of candidates) {
    if (!groups.length || x > groups.at(-1).at(-1) + 1) groups.push([]);
    groups.at(-1).push(x);
  }
  for (const group of groups) {
    // Avoid removing broad dark text or shadows.
    if (group.length > Math.max(3, Math.round((bottom - top) * .13))) continue;
    for (const x of group) {
      for (let y = pad; y < height - pad; y++) {
        const i = (y * width + x) * 4;
        data[i] = data[i+1] = data[i+2] = 255;
      }
    }
  }
}

// Only unresolved cells need this final pass. The original small crops can
// clip the first or final digit when a camera has introduced slight skew.
async function rereadBaseRosterCell(canvas, worker, check, cell) {
  const readings = [];
  const crop = document.createElement('canvas');
  try {
    for (const [psm, scale, inset, contrast, removeRules] of [
      ['7', 4, 1, 0], ['7', 5, 0, 26], ['13', 4, 2, 0], ['6', 4, 1, 20],
      ['7', 5, 1, 0, true], ['13', 5, 1, 22, true],
    ]) {
      check();
      const left = Math.max(0, cell.x + inset);
      const top = Math.max(0, cell.top + 1);
      const width = Math.min(canvas.width - left, cell.right - left - inset);
      const height = Math.min(canvas.height - top, cell.bottom - top - 1);
      if (width <= 0 || height <= 0) continue;
      crop.width = Math.ceil(width * scale) + 40;
      crop.height = Math.ceil(height * scale) + 40;
      const ctx = crop.getContext('2d');
      ctx.fillStyle = 'white';
      ctx.fillRect(0, 0, crop.width, crop.height);
      ctx.drawImage(canvas, left, top, width, height, 20, 20, width * scale, height * scale);
      if (contrast || removeRules) {
        const raster = ctx.getImageData(0, 0, crop.width, crop.height);
        if (contrast) flattenShadows(raster, contrast);
        if (removeRules) suppressBaseRosterVerticalRules(raster.data, crop.width, crop.height);
        ctx.putImageData(raster, 0, 0);
      }
      await worker.setParameters({tessedit_pageseg_mode: psm,
        tessedit_char_whitelist: '0123456789:.;SPspNnOoDdUuTtYy'});
      const {data} = await worker.recognize(crop, {}, {text: true});
      check();
      readings.push(data.text.trim());
    }
    return readings;
  } finally {
    crop.width = 1;
    crop.height = 1;
    await worker.setParameters({tessedit_pageseg_mode: '7',
      tessedit_char_whitelist: '0123456789:.;SPspNnOoDdUuTtYy'});
  }
}

// Render the uncertain cell from the PDF at higher resolution so the retry
// can recover source detail lost in the page-sized canvas.
async function readBaseRosterPdfCell(page, viewport, cell, worker, check) {
  const scale = 2.4;
  const highResolution = viewport.clone({scale: viewport.scale * scale});
  const crop = document.createElement('canvas');
  const left = cell.x - 5;
  const top = cell.top + 2;
  crop.width = Math.ceil((cell.right - left - 7) * scale) + 28;
  crop.height = Math.ceil((cell.bottom - top - 1) * scale) + 28;
  try {
    await page.render({canvasContext: crop.getContext('2d'), viewport: highResolution,
      transform: [1, 0, 0, 1, 14 - left * scale, 14 - top * scale],
      background: 'white'}).promise;
    check();
    const context = crop.getContext('2d');
    // Keep the white border outside the source cell rather than rendering
    // adjoining rows and columns into the OCR area.
    context.fillStyle = 'white';
    context.fillRect(0, 0, crop.width, 14);
    context.fillRect(0, crop.height - 14, crop.width, 14);
    context.fillRect(0, 0, 14, crop.height);
    context.fillRect(crop.width - 14, 0, 14, crop.height);
    const {data} = await worker.recognize(crop);
    return data.text.trim();
  } finally {
    crop.width = 1;
    crop.height = 1;
  }
}

// Re-read original, unflattened photo crops. Keep complete observed shifts
// separate from field-vote combinations; the latter can create a plausible
// but incorrect time by joining unrelated OCR errors.
export function exactBaseRosterReading(value,sunday) {
  const cleaned=value.toUpperCase().replace(/[\s:.;]/g,'');
  const m=cleaned.match(/^(\d{4})(\d{4})(\d{4})(SP|\d{1,4})$/);
  if(!m)return null;
  const clocks=m.slice(1,4),turn=m[4];
  if(turn!=='SP'&&!(sunday?/^[1-9]\d{0,3}$/:/^[1-9]\d{2}$/).test(turn))return null;
  if(clocks.some(x=>+x.slice(0,2)>=24||+x.slice(2)>=60))return null;
  const [on,off,duration]=clocks.map(x=>+x.slice(0,2)*60+ +x.slice(2));
  if(duration<=0||duration>720||(off-on+1440)%1440!==duration)return null;
  return [...clocks.map(v=>v.slice(0,2)+':'+v.slice(2)),turn==='SP'?'Sp':turn].join(' ');
}

export function resolveRawBaseRosterDay(readings,day) {
  const counts=new Map();
  for(const value of readings){const r=exactBaseRosterReading(value,day===0);if(r)counts.set(r,(counts.get(r)||0)+1)}
  if(counts.size===1&&[...counts.values()][0]>=2)return [...counts.keys()][0];
  return '?';
}

export function recoverRawBaseRosterTurn(attempts,readings,raw,day,references) {
  const turnCounts=new Map();
  for(const value of raw){
    const m=value.toUpperCase().replace(/[\s:.;]/g,'').match(/^(\d{4})(\d{4})(\d{4})(\d{3})$/);
    if(m)turnCounts.set(m[4],(turnCounts.get(m[4])||0)+1);
  }
  const ranked=[...turnCounts].sort((a,b)=>b[1]-a[1]);
  if(!ranked.length||ranked[0][1]<2||ranked[0][1]-(ranked[1]?.[1]||0)<2)return '?';
  const turn=ranked[0][0],dayClass=d=>d===0?0:d===6?2:1;
  const matching=references.filter(r=>dayClass(r.day)===dayClass(day)&&r.reading.split(' ').at(-1)===turn);
  const unique=new Set(matching.map(r=>r.reading));
  if(unique.size!==1||new Set(matching.map(r=>r.index)).size<2)return '?';
  const result=[...unique][0];
  const exact=[...raw,...readings,...attempts.map(x=>x.join(' '))].map(v=>exactBaseRosterReading(v,day===0)).filter(Boolean);
  if(exact.some(v=>v!==result))return '?';
  return result;
}

export function resolveRawBaseRosterIdentity(readings) {
  const m=new Map();
  for(let r of readings){
    if(!/^\d{4}$/.test(r.text)||r.confidence<70)continue;
    const v=m.get(r.text)||[0,0];v[0]+=r.confidence;v[1]++;m.set(r.text,v);
  }
  const ranked=[...m].sort((a,b)=>b[1][0]-a[1][0]);
  return ranked[0]&&ranked[0][1][1]>=3&&ranked[0][1][0]-(ranked[1]?.[1]?.[0]||0)>=80?ranked[0][0]:'?';
}

function baseRosterRawIdentityCrop(raw,cell,next,pitch,variant,shear,angle,scale){
 const left=0,right=Math.round(cell.fields[0]-4),top=Math.round(cell.top+pitch*.29),bottom=Math.round(next-pitch*.025),w=right-left,h=bottom-top;
 if (w < 5 || h < 5) return null;
 const ctx=raw.getContext('2d'),r=ctx.getImageData(left,top,w,h),a=r.data,gray=[];
 for(let i=0;i<a.length;i+=4)gray.push((a[i]+a[i+1]+a[i+2])/3);
 const sorted=[...gray].sort((a,b)=>a-b),paper=sorted[Math.floor(sorted.length*.75)],ink=sorted[Math.floor(sorted.length*.06)],threshold=ink+(paper-ink)*variant;
 const mask=gray.map(g=>g<threshold?0:255);
 // Remove horizontal grid rules which span most of the printed label column.
 for(let y=0;y<h;y++){let dark=0;for(let x=0;x<w;x++)if(mask[y*w+x]===0)dark++;if(dark>w*.67)for(let x=0;x<w;x++)mask[y*w+x]=255;}
 // Remove the left/right edge lines, not glyphs in the middle of the band.
 for(let x=0;x<w;x++){let dark=0;for(let y=0;y<h;y++)if(mask[y*w+x]===0)dark++;if(dark>h*.85)for(let y=0;y<h;y++)mask[y*w+x]=255;}
 // Select the strongest band of text, ignoring remaining isolated pixels.
 const rows=[];for(let y=0;y<h;y++){let count=0;for(let x=0;x<w;x++)if(mask[y*w+x]===0)count++;rows.push(count)}
 let bestY=0,best=0;const band=Math.min(h,Math.round(pitch*.35));for(let y=0;y<h-band+1;y++){let score=rows.slice(y,y+band).reduce((a,b)=>a+b,0);if(score>best){best=score;bestY=y;}}
 const local=document.createElement('canvas');local.width=w;local.height=band;const c=local.getContext('2d'),d=c.createImageData(w,band);
 for(let y=0;y<band;y++)for(let x=0;x<w;x++){let at0=(bestY+y)*w+x;let val=mask[at0]===255?255:Math.max(0,Math.min(255,(gray[at0]-ink)*255/Math.max(1,paper-ink)));let at=(y*w+x)*4;d.data[at]=d.data[at+1]=d.data[at+2]=val;d.data[at+3]=255;}
 c.putImageData(d,0,0);
 const crop=document.createElement('canvas');crop.width=w*scale+60;crop.height=band*scale+60;const cc=crop.getContext('2d');cc.fillStyle='white';cc.fillRect(0,0,crop.width,crop.height);cc.translate(crop.width/2,crop.height/2);cc.rotate(angle);cc.transform(1,0,shear,1,0,0);cc.drawImage(local,-w*scale/2,-band*scale/2,w*scale,band*scale);return crop;
}

function baseRosterRawThresholdCrop(raw,x,y,right,bottom,scale,threshold,stretch=1){
 x=Math.max(0,Math.round(x));y=Math.max(0,Math.round(y));right=Math.min(raw.width,Math.round(right));bottom=Math.min(raw.height,Math.round(bottom));
 const w=right-x,h=bottom-y;if(w<5||h<5)return null;
 const crop=document.createElement('canvas');crop.width=Math.ceil(w*scale*stretch)+40;crop.height=h*scale+40;const c=crop.getContext('2d');c.fillStyle='white';c.fillRect(0,0,crop.width,crop.height);c.drawImage(raw,x,y,w,h,20,20,w*scale*stretch,h*scale);const raster=c.getImageData(0,0,crop.width,crop.height),a=raster.data;
 for(let i=0;i<a.length;i+=4){let g=(a[i]+a[i+1]+a[i+2])/3;let v=threshold?Math.max(0,Math.min(255,(g-threshold)*4+128)):g;a[i]=a[i+1]=a[i+2]=v;}
 for(let row=20;row<crop.height-20;row++){let dark=0;for(let col=20;col<crop.width-20;col++)if(a[(row*crop.width+col)*4]<180)dark++;if(dark>(crop.width-40)*.8){for(let col=20;col<crop.width-20;col++){let i=(row*crop.width+col)*4;a[i]=a[i+1]=a[i+2]=255;}}}
 c.putImageData(raster,0,0);return crop;
}

function baseRosterRawCellCrop(raw,cell,variant) {
 const x=Math.max(0,cell.fields[0]-2),right=Math.min(raw.width,cell.fields[4]-1),y=Math.max(0,cell.top-1),bottom=Math.min(raw.height,cell.bottom+1),w=right-x,h=bottom-y;
 if(w<5||h<5)return null;
 const img=raw.getContext('2d').getImageData(x,y,w,h),g=Array.from({length:w*h},(_,i)=>(img.data[i*4]+img.data[i*4+1]+img.data[i*4+2])/3),sorted=[...g].sort((a,b)=>a-b),paper=sorted[Math.floor(sorted.length*.82)],ink=sorted[Math.floor(sorted.length*.08)];
 const norm=g.map(v=>Math.max(0,Math.min(255,(v-ink)*255/Math.max(1,paper-ink)*variant)));
 // Only remove long straight rules, not character strokes; compute from raw local contrast.
 for(let yy=0;yy<h;yy++){let dark=0;for(let xx=0;xx<w;xx++)if(norm[yy*w+xx]<160)dark++;if(dark>w*.66)for(let xx=0;xx<w;xx++)norm[yy*w+xx]=255;}
 for(let xx=0;xx<w;xx++){let dark=0;for(let yy=1;yy<h-1;yy++)if(norm[yy*w+xx]<165)dark++;if(dark>(h-2)*.83)for(let yy=0;yy<h;yy++)norm[yy*w+xx]=255;}
 const source=document.createElement('canvas');source.width=w;source.height=h;const ctx=source.getContext('2d'),data=ctx.createImageData(w,h);for(let i=0;i<norm.length;i++){data.data[i*4]=data.data[i*4+1]=data.data[i*4+2]=norm[i];data.data[i*4+3]=255;}ctx.putImageData(data,0,0);return source;
}

async function readRawBaseRosterIdentity(raw,worker,check,grid,index,initial) {
 const cell=grid.rows[index][0],next=grid.rows[index+1]?.[0]?.top??cell.top+grid.pitch;
 const reads=[];
 async function read(crop,psm){if(!crop)return;try{check();await worker.setParameters({tessedit_pageseg_mode:psm,tessedit_char_whitelist:'0123456789'});const {data}=await worker.recognize(crop);check();reads.push({text:data.text.trim(),confidence:data.confidence});}finally{crop.width=1;crop.height=1;}}
 try {
  for(const [v,psm,shear,angle,scale] of [[.52,'7',0,0,4],[.68,'7',0,0,4],[.6,'8',0,0,4],[.72,'7',-.15,-.02,5],[.45,'7',-.3,0,5],[.6,'7',-.2,-.05,5],[.52,'7',-.12,0,5],[.75,'7',0,0,6]]) {
   await read(baseRosterRawIdentityCrop(raw,cell,next,grid.pitch,v,shear,angle,scale),psm);
  }
  let result=resolveRawBaseRosterIdentity(reads);
  if(result==='?') {
   for(const [th,top,psm,stretch] of [[120,0,'7',1.2],[145,-1,'7',1.2],[100,1,'7',1.2],[130,0,'13',1.2],[135,-3,'7',1],[145,-3,'7',1],[155,-1,'7',1],[150,-3,'13',1],[140,-2,'7',1.3],[155,-2,'7',1.3]]) {
    await read(baseRosterRawThresholdCrop(raw,0,cell.bottom+top,cell.fields[0]-2,next-1,4,th,stretch),psm);
   }
   result=resolveRawBaseRosterIdentity(reads);
  }
  // A clean original grid consensus remains usable only if the raw pass
  // has no competing high-confidence number.
  if(result==='?' && /^\d{4}$/.test(initial[0]) && initial[0]===initial[1] &&
     !reads.some(r=>r.confidence>=70 && /^\d{4}$/.test(r.text) && r.text!==initial[0])) return initial[0];
  return result;
 } finally {await worker.setParameters({tessedit_pageseg_mode:'7',tessedit_char_whitelist:'0123456789:.;SPspNnOoDdUuTtYy'});}
}

async function readRawBaseRosterTurn(raw,worker,check,cell) {
  const reads=[];
  try {
    for (const [offset,threshold,stretch,psm] of [
      [0,0,1,'7'],[-2,135,1.2,'8'],[1,150,1.1,'7'],
      [-1,120,1.3,'13'],[0,160,1,'7'],
    ]) {
      check();
      // Restrict to the actual Duty field, never the neighbouring day.
      const crop=baseRosterRawThresholdCrop(raw,cell.fields[3]+offset,
        cell.top+1,cell.fields[4]-1,cell.bottom-1,5,threshold,stretch);
      if(!crop)continue;
      try {
        const ctx=crop.getContext('2d'),raster=ctx.getImageData(0,0,crop.width,crop.height);
        suppressBaseRosterVerticalRules(raster.data,crop.width,crop.height);
        ctx.putImageData(raster,0,0);
        await worker.setParameters({tessedit_pageseg_mode:psm,tessedit_char_whitelist:'0123456789'});
        const {data}=await worker.recognize(crop,{}, {text:true});
        check();
        reads.push({text:data.text.trim(),confidence:data.confidence});
      }finally{crop.width=1;crop.height=1;}
    }
    return reads;
  }finally{await worker.setParameters({tessedit_pageseg_mode:'7',tessedit_char_whitelist:'0123456789:.;SPspNnOoDdUuTtYy'});}
}

async function readRawBaseRosterDay(raw,worker,check,cell) {
 const reads=[];
 try {
  for(const [v,psm,sc,ang] of [[1,'7',3,0],[1.2,'7',4,0],[1.4,'13',4,0],[1.7,'7',4,-.02],[1.1,'7',5,.02],[1.3,'13',3,-.03]]) {
   check();const source=baseRosterRawCellCrop(raw,cell,v);if(!source)continue;
   const crop=document.createElement('canvas');crop.width=source.width*sc+40;crop.height=source.height*sc+40;
   try {const c=crop.getContext('2d');c.fillStyle='white';c.fillRect(0,0,crop.width,crop.height);c.translate(crop.width/2,crop.height/2);c.rotate(ang);c.drawImage(source,-source.width*sc/2,-source.height*sc/2,source.width*sc,source.height*sc);await worker.setParameters({tessedit_pageseg_mode:psm,tessedit_char_whitelist:'0123456789:.;SPsp'});const {data}=await worker.recognize(crop);check();reads.push(data.text.trim());}
   finally {crop.width=1;crop.height=1;source.width=1;source.height=1;}
  }
  return reads;
 } finally {await worker.setParameters({tessedit_pageseg_mode:'7',tessedit_char_whitelist:'0123456789:.;SPspNnOoDdUuTtYy'});}
}

// The printed identity sits below the roster line number. Read it alone
// when the two grid OCR passes do not agree or have lost digits.
export function resolveBaseRosterIdentity(initial, retries = []) {
  const clean = values => values.map(value => value.trim()).filter(value => /^\d{4}$/.test(value));
  const first = clean(initial);
  const distinct = new Set(first);
  if (distinct.size === 1) return first[0];
  const counts = new Map();
  for (const value of clean(retries)) counts.set(value, (counts.get(value) || 0) + 1);
  const ranked = [...counts].sort((a,b) => b[1]-a[1]);
  if (!ranked.length || ranked[0][1] < 2 || ranked[0][1] === ranked[1]?.[1]) return '?';
  // If the original readings disagree, require three independent retry
  // readings and a lead of two. Do not infer identities from nearby rows.
  if (distinct.size > 1 && (ranked[0][1] < 3 || ranked[0][1] - (ranked[1]?.[1] || 0) < 2)) return '?';
  return ranked[0][0];
}

async function retryBaseRosterIdentity(canvas, worker, check, grid, index) {
  const cell = grid.rows[index][0];
  const next = grid.rows[index+1]?.[0]?.top ?? Math.min(canvas.height, cell.top + grid.pitch);
  const left = Math.max(0, Math.round(cell.x - grid.dayWidth * .64));
  const right = Math.min(canvas.width, Math.round(cell.x - grid.dayWidth * .012));
  const crop = document.createElement('canvas');
  const readings = [];
  try {
    for (const [psm, scale, inset, threshold] of [
      ['7',3,1,0], ['13',4,2,0], ['8',4,1,22], ['7',5,3,30],
      ['6',3,1,16],
    ]) {
      check();
      const top = Math.max(0, Math.round(cell.bottom + inset));
      const bottom = Math.min(canvas.height, Math.round(next - inset));
      const width = right-left, height = bottom-top;
      if (width <= 0 || height <= 0) continue;
      crop.width = width*scale+40;
      crop.height = height*scale+40;
      const ctx = crop.getContext('2d');
      ctx.fillStyle = 'white';
      ctx.fillRect(0,0,crop.width,crop.height);
      ctx.drawImage(canvas,left,top,width,height,20,20,width*scale,height*scale);
      if (threshold) {
        const raster = ctx.getImageData(0,0,crop.width,crop.height);
        flattenShadows(raster,threshold);
        ctx.putImageData(raster,0,0);
      }
      await worker.setParameters({tessedit_pageseg_mode:psm,tessedit_char_whitelist:'0123456789'});
      const {data} = await worker.recognize(crop,{}, {text:true});
      check();
      readings.push(data.text.trim());
    }
    return readings;
  } finally {
    crop.width=1; crop.height=1;
    await worker.setParameters({tessedit_pageseg_mode:'7',
      tessedit_char_whitelist:'0123456789:.;SPspNnOoDdUuTtYy'});
  }
}

export async function recogniseBaseRosterGrid(canvas, worker, check, fullPage, retrySource, photo = false, raw = null) {
  const grid = baseRosterGrid(canvas, fullPage.lines, photo);
  if (!grid) return null;
  const fields = await readBaseRosterGrid(canvas, worker, check, grid, true);
  const compact = await readBaseRosterGrid(canvas, worker, check, grid, false);
  let first = baseRosterFirstLine(fields, compact, grid, fullPage.lines);
  if (first === null) {
    const extra = await readBaseRosterLabels(canvas, worker, check, grid);
    first = baseRosterFirstLine(fields, compact, grid, fullPage.lines, extra);
  }
  if (first === null) return null;
  const table = ['WEEK | SUNDAY | MONDAY | TUESDAY | WEDNESDAY | THURSDAY | FRIDAY | SATURDAY'];
  const accepted = [], unresolved = [], originalIdentities = [];
  await worker.setParameters({tessedit_pageseg_mode: '7', tessedit_char_whitelist: '0123456789:.;SPspNnOoDdUuTtYy'});
  try {
    for (const [index, row] of fields.entries()) {
      const alternate = compact[index];
      const identities = [row[1], alternate[1]];
      originalIdentities.push(identities.map(v=>v.trim()));
      let identity = resolveBaseRosterIdentity(identities);
      if (identity === '?') {
        const retries = await retryBaseRosterIdentity(canvas, worker, check, grid, index);
        identity = resolveBaseRosterIdentity(identities, retries);
      }
      const cells = [];
      for (const [day, cell] of grid.rows[index].entries()) {
        const attempts = [row.slice(2 + day * 4, 6 + day * 4)];
        const whole = alternate[day + 2];
        const blank = isBlankBaseRosterCell(canvas, cell);
        // A blank Sunday is a rest day. A seemingly empty weekday on a
        // photographed roster may just be faint print: don't silently drop it.
        const options = {blank: blank && (!photo || day === 0), sunday: day === 0};
        const readings = [whole, baseRosterPositionedCellReading(fullPage.lines, cell)]
          .filter(Boolean);
        let reading = readBaseRosterDay(attempts, readings, options);
        if (reading === '?') {
          const retry = await retryBaseRosterDay(canvas, worker, check, cell);
          attempts.push(...retry.attempts);
          readings.push(...retry.whole);
          reading = readBaseRosterDay(attempts, readings, options);
          if (reading === '?' && retrySource) {
            readings.push(await retrySource(cell));
            reading = readBaseRosterDay(attempts, readings, options);
          }
          if (reading === '?') {
            readings.push(...await rereadBaseRosterCell(canvas, worker, check, cell));
            reading = readBaseRosterDay(attempts, readings, options);
          }
        }
        if (reading === '?') unresolved.push({index, day, attempts, readings});
        else accepted.push({index: first + index, day, reading});
        cells.push(reading);
      }
      table.push([first + index, ...cells].join(' | '));
      table.push(identity);
    }
  } finally {
    await worker.setParameters({tessedit_pageseg_mode: '3', tessedit_char_whitelist: ''});
  }
  if(raw) {
    try {
      // Read original pixels without the page-level shadow flattening.
      for(const item of unresolved) {
        const cell=grid.rows[item.index][item.day];
        item.rawReadings=await readRawBaseRosterDay(raw,worker,check,cell);
        if(resolveRawBaseRosterDay(item.rawReadings,item.day)==='?') {
          item.isolatedTurns=await readRawBaseRosterTurn(raw,worker,check,cell);
        }
      }
      for(let index=0;index<grid.rows.length;index++) {
        table[2+index*2]=await readRawBaseRosterIdentity(raw,worker,check,grid,index,originalIdentities[index]);
      }
    } finally {await worker.setParameters({tessedit_pageseg_mode:'3',tessedit_char_whitelist:''});}
  }
  return {fullText: table.join('\n'), lines: [], confidence: fullPage.confidence,
    baseRosterRecovery: JSON.stringify({accepted, unresolved})};
}

async function recogniseBaseRosterBands(canvas, worker, check, session, fullPage) {
  // Three to five printed roster lines per tile keeps adjacent tiny rows from
  // being fused, while remaining much quicker than 54 individual OCR calls.
  const step = Math.round(canvas.width * 0.14);
  const pad = Math.round(canvas.width * 0.025);
  const bounds = [0];
  while (bounds.at(-1) < canvas.height) {
    bounds.push(Math.min(canvas.height, bounds.at(-1) + step));
  }
  const results = [];
  session.sections = true;
  await worker.setParameters({tessedit_pageseg_mode: '6', preserve_interword_spaces: '1'});
  try {
    for (let index = 0; index < bounds.length - 1; index++) {
      check();
      session.page = index + 1;
      session.total = bounds.length - 1;
      const start = bounds[index];
      const end = bounds[index + 1];
      const top = Math.max(0, start - pad);
      const bottom = Math.min(canvas.height, end + pad);
      const scale = Math.min(2, 3000 / canvas.width,
        Math.sqrt(4800000 / (canvas.width * (bottom - top))));
      const tile = document.createElement('canvas');
      tile.width = Math.round(canvas.width * scale);
      tile.height = Math.round((bottom - top) * scale);
      tile.getContext('2d').drawImage(canvas, 0, top, canvas.width, bottom - top,
        0, 0, tile.width, tile.height);
      try {
        const {data} = await worker.recognize(tile, {}, {text: true, blocks: true});
        check();
        results.push(normaliseRecognition(data, {scale, offset: top, start, end}));
      } finally {
        tile.width = 1;
        tile.height = 1;
      }
    }
  } finally {
    session.sections = false;
    await worker.setParameters({tessedit_pageseg_mode: '3', preserve_interword_spaces: '1'});
  }
  const detailedLines = results.flatMap(result => result.lines);
  return {
    fullText: fullPage.fullText,
    lines: detailedLines.length ? detailedLines : fullPage.lines,
    orientationLines: fullPage.lines,
    confidence: results.length
      ? results.reduce((total, result) => total + result.confidence, 0) / results.length
      : fullPage.confidence,
  };
}

export function normaliseRecognition(data, region) {
  const lines = [];
  const rowTexts = [];
  for (const block of data.blocks || []) {
    for (const paragraph of block.paragraphs || []) {
      for (const line of paragraph.lines || []) {
        const offset = region?.offset || 0;
        const scale = region?.scale || 1;
        if (region) {
          const centre = ((line.bbox.y0 + line.bbox.y1) / 2) / scale + offset;
          if (centre < region.start || centre >= region.end) continue;
        }
        rowTexts.push(line.text || (line.words || []).map(w=>w.text).join(' '));
        // Keep words inside a cell together (e.g. "BOOK ON"), while retaining
        // large column gaps for the shared row reconstructor.
        const words = (line.words || []).filter(w => w.text?.trim() && w.bbox)
          .sort((a, b) => a.bbox.x0 - b.bbox.x0);
        let cell;
        for (const word of words) {
          const b = word.bbox;
          const charWidth = (b.x1 - b.x0) / Math.max(1, word.text.length);
          const gap = cell ? b.x0 - cell.right : Infinity;
          const threshold = Math.max((b.y1 - b.y0) * 0.6, charWidth * 2);
          if (!cell || gap > threshold) {
            cell = {text: word.text, left: b.x0, top: line.bbox?.y0 ?? b.y0, right: b.x1, bottom: line.bbox?.y1 ?? b.y1};
            lines.push(cell);
          } else {
            cell.text += ' ' + word.text;
            cell.right = b.x1;
            cell.top = Math.min(cell.top, line.bbox?.y0 ?? b.y0);
            cell.bottom = Math.max(cell.bottom, line.bbox?.y1 ?? b.y1);
          }
        }
      }
    }
  }
  if (region) {
    for (const line of lines) {
      line.left /= region.scale; line.right /= region.scale;
      line.top = line.top / region.scale + region.offset;
      line.bottom = line.bottom / region.scale + region.offset;
    }
  }
  return { fullText: region ? rowTexts.join('\n') : data.text || '', lines, confidence: Number(data.confidence) || 0 };
}

// Photos selected from the iPhone viewer can include large black bars above
// and below a comparatively small, shadowed sheet. Crop those bars and flatten
// broad lighting changes before OCR so names, payrolls and shift columns stay
// on the same row.
export function documentVerticalBounds(pixels, width, height) {
  const nearlyBlack = y => {
    let black = 0;
    for (let x = 0; x < width; x++) {
      const i = (y * width + x) * 4;
      if (Math.max(pixels[i], pixels[i + 1], pixels[i + 2]) < 24) black++;
    }
    return black >= width * 0.98;
  };
  let top = 0;
  let bottom = height;
  while (top < bottom && nearlyBlack(top)) top++;
  while (bottom > top && nearlyBlack(bottom - 1)) bottom--;
  return bottom - top >= height * 0.35 ? {top, bottom} : {top: 0, bottom: height};
}

function flattenShadows(imageData, inkContrast) {
  const {data: pixels, width, height} = imageData;
  const stride = width + 1;
  const sums = new Float64Array(stride * (height + 1));
  for (let y = 0; y < height; y++) {
    let row = 0;
    for (let x = 0; x < width; x++) {
      const i = (y * width + x) * 4;
      row += pixels[i] * 0.299 + pixels[i + 1] * 0.587 + pixels[i + 2] * 0.114;
      sums[(y + 1) * stride + x + 1] = sums[y * stride + x + 1] + row;
    }
  }
  const radius = Math.max(6, Math.round(width / 40));
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const x0 = Math.max(0, x - radius);
      const x1 = Math.min(width, x + radius + 1);
      const y0 = Math.max(0, y - radius);
      const y1 = Math.min(height, y + radius + 1);
      const background = (sums[y1 * stride + x1] - sums[y0 * stride + x1] -
        sums[y1 * stride + x0] + sums[y0 * stride + x0]) / ((x1 - x0) * (y1 - y0));
      const i = (y * width + x) * 4;
      const grey = pixels[i] * 0.299 + pixels[i + 1] * 0.587 + pixels[i + 2] * 0.114;
      const value = inkContrast == null
        ? Math.min(255, Math.round(255 * grey / Math.max(1, background)))
        : grey < background - inkContrast ? 0 : 255;
      pixels[i] = pixels[i + 1] = pixels[i + 2] = value;
    }
  }
}

function loadTesseract(base) {
  if (globalThis.Tesseract) return Promise.resolve(globalThis.Tesseract);
  if (!tesseractLoading) {
    tesseractLoading = new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = new URL('tesseract.min.js', base).href;
      script.onload = () => resolve(globalThis.Tesseract);
      script.onerror = () => { script.remove(); tesseractLoading = null; reject(new Error('Scanner files could not load. Check your connection and retry.')); };
      document.head.append(script);
    });
  }
  return tesseractLoading;
}

async function imageCanvas(bytes, name, original = false) {
  const url = URL.createObjectURL(new Blob([bytes]));
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    const size = canvasSize(image.naturalWidth, image.naturalHeight);
    const canvas = document.createElement('canvas');
    Object.assign(canvas, size);
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = 'white';
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
    if (original) return canvas;
    const raster = ctx.getImageData(0, 0, canvas.width, canvas.height);
    const bounds = documentVerticalBounds(raster.data, canvas.width, canvas.height);
    const cropped = bounds.top + canvas.height - bounds.bottom;
    if (cropped > canvas.height * 0.1 && canvas.width < 1400) {
      const sheetHeight = bounds.bottom - bounds.top;
      const sheet = document.createElement('canvas');
      const scale = Math.min(1800 / canvas.width,
        Math.sqrt(4800000 / (canvas.width * sheetHeight)));
      sheet.width = Math.round(canvas.width * scale);
      sheet.height = Math.round(sheetHeight * scale);
      const sheetContext = sheet.getContext('2d');
      sheetContext.drawImage(canvas, 0, bounds.top, canvas.width, sheetHeight,
        0, 0, sheet.width, sheet.height);
      const prepared = sheetContext.getImageData(0, 0, sheet.width, sheet.height);
      flattenShadows(prepared);
      sheetContext.putImageData(prepared, 0, 0);
      sheet.rosterPrepared = true;
      canvas.width = 1;
      canvas.height = 1;
      return sheet;
    }
    return canvas;
  } catch {
    throw new Error('This photo could not be opened. Take another photo, or choose a JPG or PNG image.');
  } finally { URL.revokeObjectURL(url); }
}

export function cancelScan() {
  active?.cancel();
}


// Match repeated printed type cells on this image only. Never use the
// roster as evidence for a payroll code or copy a neighbouring date.
export function repeatedSheetCodes(pixels, width, height, lines) {
  const dates = [], labels = [];
  for (const cell of lines) {
    const date = cell.text.match(/\b\d{2}\/\d{2}\/(?:\d{4}|\d{2})\b/g);
    const y = (cell.top + cell.bottom) / 2;
    const h = cell.bottom - cell.top;
    if (date?.length === 1 && h >= 7) dates.push({date: date[0], y, h});
    const code = cell.text.trim().toUpperCase();
    if (/^(AL|BH|ND)$/.test(code) && cell.left > width * .4) labels.push({...cell,code,y});
  }
  if (dates.length < 4 || labels.length < 2) return '';
  const median = a => a.sort((a,b)=>a-b)[Math.floor(a.length/2)];
  const size = median(dates.map(d=>d.h));
  const x = median(labels.map(l=>l.left));
  const right = median(labels.map(l=>l.right));
  if (right-x < size*.8 || right-x > size*2.8) return '';
  function signature(y) {
    const left = Math.max(0,Math.floor(x-size*.38));
    const stop = Math.min(width,Math.ceil(right+size*.55));
    const rows = [];
    for (let j=Math.max(0,Math.round(y-size*.75)); j<Math.min(height,Math.round(y+size*.75)); j++) {
      let row = '';
      for (let i=left;i<stop;i++) row += pixels[4*(j*width+i)] < 150 ? '1' : '0';
      rows.push(row);
    }
    while (rows.length && !rows[0].includes('1')) rows.shift();
    while (rows.length && !rows.at(-1).includes('1')) rows.pop();
    if (rows.length < size*.55 || rows.length > size*1.2) return '';
    return rows.join('/');
  }
  const known = new Map();
  for (const l of labels) {
    if (Math.abs(l.left-x)>size*.3) continue;
    const sig = signature(l.y);
    if (!sig) continue;
    if (!known.has(sig)) known.set(sig,new Set());
    known.get(sig).add(l.code);
  }
  const out = [];
  for (const row of dates) {
    if (dates.some(d=>d!==row && Math.abs(d.y-row.y)<size*.7)) continue;
    const codes = known.get(signature(row.y));
    if (codes?.size === 1 && !labels.some(l=>Math.abs(l.y-row.y)<size*.6))
      out.push(row.date+' '+[...codes][0]);
  }
  return out.join('\n');
}

export async function scanDocument(bytes, name, isPdf, report = () => {}, retryUpsideDown = false, detailedDailyReport = false, timesheet = false) {
  if (active) throw new Error('A document is already being scanned.');
  if (!bytes.length) throw new Error('The selected document is empty.');
  if (bytes.length > 40 * 1024 * 1024) throw new Error('Choose a document smaller than 40 MB.');
  const session = { cancelled: false, worker: null };
  active = session;
  let pdf, loadingTask, timer, failScan;
  const stopped = new Promise((_, reject) => {
    failScan = reject;
    session.cancel = () => { session.cancelled = true; reject(new Error('Scan cancelled.')); };
    timer = setTimeout(() => {
      session.cancelled = true;
      reject(new Error('Scanning took too long. Try fewer pages or a clearer photo.'));
    }, 10 * 60 * 1000);
  });
  const check = () => { if (session.cancelled) throw new Error('Scan cancelled.'); };
  const base = new URL(VENDOR, document.baseURI);
  // Preserve the original printed spacing for short absence codes. Keep
  // this second reading separate from the positioned page evidence.
  async function readTimesheet(result) {
    if (isPdf || detailedDailyReport || retryUpsideDown) return result;
    const text = result.fullText;
    const dates = text.match(/\b\d{2}\/\d{2}\/\d{2,4}\b/g) || [];
    if (!timesheet && (dates.length < 3 || !(/\b(?:planned\s+time|actual\s+time|absences|attendances)\b/i.test(text) ||
        (dates.length >= 7 && /\b(?:BH|ND|AL|RW|OW)\b/.test(text))))) return result;
    const original = await imageCanvas(bytes, name, true);
    try {
      check();
      await session.worker.setParameters({tessedit_pageseg_mode: '6', preserve_interword_spaces: '0'});
      const {data} = await session.worker.recognize(original, {}, {text:true, blocks:true});
      check();
      result.alternateText = data.text || '';
      // A close reading of the dated rows keeps narrow type cells legible.
      // Derive the crop from this image, never from a fixed phone size.
      const cells = normaliseRecognition(data).lines;
      const copies = repeatedSheetCodes(original.getContext('2d').getImageData(0,0,original.width,original.height).data,
          original.width,original.height,cells);
      result.timesheetRows = copies;
      const anchors = cells.filter(l => /\d{1,2}\/\d{1,2}\/\d{2}/.test(l.text));
      if (anchors.length >= 4) {
        const top = Math.max(0, Math.floor(Math.min(...anchors.map(l=>l.top))) - 90);
        const end = Math.min(original.height, Math.ceil(Math.max(...anchors.map(l=>l.bottom))) + 90);
        if (end > top && end - top < original.height * .85) {
          const strip = document.createElement('canvas');
          const scale = Math.min(2, 2600/original.width, Math.sqrt(4400000/(original.width*(end-top))));
          strip.width = Math.round(original.width * scale);
          strip.height = Math.round((end-top)*scale);
          try {
            strip.getContext('2d').drawImage(original,0,top,original.width,end-top,0,0,strip.width,strip.height);
            const {data: focus} = await session.worker.recognize(strip, {}, {text:true});
            check();
            result.timesheetRows = [copies, focus.text || ''].join('\n');
          } finally { strip.width = 1; strip.height = 1; }
        }
      }
      return result;
    } finally { original.width = 1; original.height = 1; }
  }
  async function recognise(canvas, page, total) {
    check();
    try {
      session.page = page; session.total = total;
      const {data} = await session.worker.recognize(canvas, {}, {text: true, blocks: true});
      check();
      const result = normaliseRecognition(data);
      if (!result.fullText.trim()) throw new Error('No readable text was found on page ' + page + '. Try a clearer photo.');
      canvas.width = 1; canvas.height = 1;
      return await readTimesheet(result);
    } finally { canvas.width = 1; canvas.height = 1; }
  }
  const ensureWorker = async () => {
    if (session.worker) return session.worker;
    report('Loading scanner… The first scan downloads its reading tools.', -1);
    const Tesseract = await loadTesseract(base);
    check();
    const worker = await Tesseract.createWorker('eng', 1, {
      workerPath: new URL('worker.min.js', base).href,
      corePath: new URL('core/', base).href,
      langPath: new URL('lang-best/', base).href.replace(/\/$/, ''),
      workerBlobURL: false,
      // HTTP caching retains the model without Safari IndexedDB worker locks.
      cacheMethod: 'none',
      errorHandler: error => failScan(new Error(error?.message || 'The reading engine stopped. Please retry.')),
      logger: m => {
        if (!session.cancelled && m.status === 'recognizing text') {
          report((session.sections ? 'Reading section ' : 'Reading page ') + (session.page || 1) + ' of ' + (session.total || 1),
            ((session.page || 1) - 1 + m.progress) / (session.total || 1));
        }
      },
    });
    session.worker = worker;
    if (session.cancelled) { await worker.terminate(); check(); }
    await worker.setParameters({tessedit_pageseg_mode: '3', preserve_interword_spaces: '1'});
    check();
    return worker;
  };
  const work = async () => {
    if (!isPdf) {
      const worker = await ensureWorker();
      const image = await imageCanvas(bytes, name, timesheet);
      if (retryUpsideDown) {
        const raw = document.createElement('canvas');
        raw.width=image.width;raw.height=image.height;
        raw.getContext('2d').drawImage(image,0,0);
        try {
          // Photographed paper is often grey rather than white. Normalise
          // local lighting before the grid's dark-rule projection and OCR.
          const context = image.getContext('2d');
          const raster = context.getImageData(0, 0, image.width, image.height);
          flattenShadows(raster);
          context.putImageData(raster, 0, 0);
          const {data} = await worker.recognize(image, {}, {text: true, blocks: true});
          check();
          const upright = normaliseRecognition(data);
          const rotated = document.createElement('canvas');
          rotated.width = image.width;
          rotated.height = image.height;
          const ctx = rotated.getContext('2d');
          ctx.translate(rotated.width, rotated.height);
          ctx.rotate(Math.PI);
          ctx.drawImage(image, 0, 0);
          try {
            const {data: oppositeData} = await worker.recognize(rotated, {}, {text: true, blocks: true});
            check();
            const opposite = normaliseRecognition(oppositeData);
            const flipped = baseRosterOrientationScore(opposite) > baseRosterOrientationScore(upright);
            const selected = flipped ? opposite : upright;
            const source = flipped ? rotated : image;
            const rawSource = flipped ? document.createElement('canvas') : raw;
            if(flipped) {rawSource.width=raw.width;rawSource.height=raw.height;const c=rawSource.getContext('2d');c.translate(raw.width,raw.height);c.rotate(Math.PI);c.drawImage(raw,0,0);}
            let grid;
            try {grid = await recogniseBaseRosterGrid(source, worker, check, selected, undefined, true, rawSource);}
            finally {if(flipped){rawSource.width=1;rawSource.height=1;}}
            const result = grid ?? repairBaseRosterLineNumbers(await recogniseBaseRosterBands(
              source, worker, check, session, selected));
            if (!result.fullText.trim()) throw new Error('No readable Base Roster text was found.');
            return [result];
          } finally { rotated.width = 1; rotated.height = 1; }
        } finally { image.width = 1; image.height = 1; raw.width=1;raw.height=1; }
      }
      if (image.rosterPrepared && !detailedDailyReport && !timesheet) {
        await worker.setParameters({tessedit_pageseg_mode: '6'});
        return [await recognise(image, 1, 1)];
      }
      // Prefer page-layout OCR for roster tables. It keeps narrow columns
      // (turn, book-on, book-off and hours) separate. The old portrait-band
      // pass uses single-block OCR and can fuse them into one unreadable token.
      if (detailedDailyReport || (image.height > 1000 && image.height > image.width * 1.15)) {
        await worker.setParameters({tessedit_pageseg_mode: '3'});
        const {data: pageData} = await worker.recognize(image, {}, {text: true, blocks: true});
        check();
        const pageResult = normaliseRecognition(pageData);
        try {
          const dailyReport = detailedDailyReport || /\b(?:Daily\s+Roster\s+Report|Report\s+for\s+(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday))\b/i
            .test(pageResult.fullText);
          if (dailyReport) {
            await worker.setParameters({tessedit_pageseg_mode: '6'});
            const {data} = await worker.recognize(image, {}, {text: true});
            check();
            pageResult.alternateText = data.text || '';
          }
          if (!dailyReport) await readTimesheet(pageResult);
          if (!detailedDailyReport && !needsDetailedRosterPass(pageResult.fullText)) return [pageResult];
          const first = Math.round(image.height * 0.16);
          const step = Math.round(image.width * 0.28);
          const pad = Math.round(image.width * 0.07);
          const bounds = [0, first];
          while (bounds.at(-1) < image.height) bounds.push(Math.min(image.height, bounds.at(-1) + step));
          const results = [];
          session.sections = true;
          await worker.setParameters({tessedit_pageseg_mode: '6'});
          for (let i=0; i<bounds.length-1; i++) {
            check();
            session.page=i+1; session.total=bounds.length-1;
            const start=bounds[i], end=bounds[i+1];
            const top=Math.max(0,start-pad), bottom=Math.min(image.height,end+pad);
            const scale=Math.min(2,3000/image.width,Math.sqrt(4800000/(image.width*(bottom-top))));
            const tile=document.createElement('canvas');
            tile.width=Math.round(image.width*scale); tile.height=Math.round((bottom-top)*scale);
            const context = tile.getContext('2d');
            context.drawImage(image,0,top,image.width,bottom-top,0,0,tile.width,tile.height);
            if (dailyReport) {
              // Suppress paper texture and shadows around the small duty clocks.
              const raster = context.getImageData(0, 0, tile.width, tile.height);
              flattenShadows(raster, 30);
              context.putImageData(raster, 0, 0);
            }
            try {
              const {data}=await worker.recognize(tile,{}, {text:true,blocks:true});
              check();
              results.push(normaliseRecognition(data,{scale,offset:top,start,end}));
            } finally {tile.width=1;tile.height=1;}
          }
          const detailedText=results.map(r=>r.fullText).join('\n');
          if(!detailedText.trim()) throw new Error('No readable text was found. Try a clearer photo.');
          // Keep the natural page reading as fullText and the enlarged band
          // reading as positioned lines. DailyScanText validates both parses,
          // merges complementary payroll rows, and never joins clocks across
          // different drivers.
          return [{...pageResult,lines:results.flatMap(r=>r.lines),
            confidence:results.reduce((n,r)=>n+r.confidence,0)/results.length}];
        } finally {image.width=1;image.height=1;}
      }
      return [await recognise(image, 1, 1)];
    }

    loadingTask = await loadPdf(bytes, base);
    pdf = await loadingTask.promise;
    check();
    if (pdf.numPages < 1 || pdf.numPages > 60) throw new Error('Choose a PDF with 1–60 pages.');
    const pages = [];
    let jobCardPack = false;
    for (let i = 1; i <= pdf.numPages; i++) {
      check();
      report('Preparing page ' + i + ' of ' + pdf.numPages, (i - 1) / pdf.numPages);
      const page = await pdf.getPage(i);
      const {items} = await page.getTextContent();
      const text = items.map(item => item.str ? item.str + (item.hasEOL ? '\n' : ' ') : '').join('');
      const header = readJobCardHeader(text) ??
        readJobCardHeader(text, positionedJobCardSummary(items, page.getViewport({scale: 1})));
      if (header) {
        jobCardPack = true;
        pages.push({fullText: header, lines: [], confidence: null});
        page.cleanup();
        continue;
      }
      const worker = await ensureWorker();
      if (i === 1 || jobCardPack) {
        session.page = i;
        session.total = pdf.numPages;
        const card = await recogniseScannedJobCard(page, worker, check);
        if (card) {
          jobCardPack = true;
          pages.push({fullText: card, lines: [], confidence: null});
          page.cleanup();
          continue;
        }
        await worker.setParameters({tessedit_pageseg_mode: '3'});
      }
      const renderScale = retryUpsideDown ? 3.3 : 2.5;
      const original = page.getViewport({scale: renderScale});
      const size = canvasSize(original.width, original.height);
      const viewport = page.getViewport({scale: renderScale * size.width / original.width});
      const canvas = document.createElement('canvas');
      canvas.width = Math.ceil(viewport.width);
      canvas.height = Math.ceil(viewport.height);
      try {
        await page.render({canvasContext: canvas.getContext('2d'), viewport, background: 'white'}).promise;
        check();
        if (!retryUpsideDown) {
          pages.push(await recognise(canvas, i, pdf.numPages));
        } else {
          const {data: uprightData} = await session.worker.recognize(
            canvas, {}, {text: true, blocks: true});
          check();
          const upright = normaliseRecognition(uprightData);
          report('Checking Base Roster page ' + i + ' orientation',
            (i - 0.5) / pdf.numPages);
          const rotated = document.createElement('canvas');
          rotated.width = canvas.width;
          rotated.height = canvas.height;
          const rotatedContext = rotated.getContext('2d');
          rotatedContext.fillStyle = 'white';
          rotatedContext.fillRect(0, 0, rotated.width, rotated.height);
          rotatedContext.translate(rotated.width, rotated.height);
          rotatedContext.rotate(Math.PI);
          rotatedContext.drawImage(canvas, 0, 0);
          try {
            const {data: rotatedData} = await session.worker.recognize(
              rotated, {}, {text: true, blocks: true});
            check();
            const opposite = normaliseRecognition(rotatedData);
            const useOpposite = baseRosterOrientationScore(opposite) >
              baseRosterOrientationScore(upright);
            const selected = useOpposite ? opposite : upright;
            const selectedCanvas = useOpposite ? rotated : canvas;
            const sourceViewport = useOpposite
              ? viewport.clone({rotation: (viewport.rotation + 180) % 360}) : viewport;
            const grid = await recogniseBaseRosterGrid(selectedCanvas, session.worker, check, selected,
              cell => readBaseRosterPdfCell(page, sourceViewport, cell, session.worker, check));
            const result = grid ?? repairBaseRosterLineNumbers(await recogniseBaseRosterBands(
              selectedCanvas, session.worker, check, session, selected));
            if (!result.fullText.trim()) {
              throw new Error('No readable text was found on page ' + i + '. Try a clearer photo.');
            }
            pages.push(result);
          } finally {
            rotated.width = 1;
            rotated.height = 1;
          }
        }
      } finally { page.cleanup(); canvas.width = 1; canvas.height = 1; }
    }
    return pages;
  };
  try {
    const pages = await Promise.race([work(), stopped]);
    return JSON.stringify(retryUpsideDown ? recoverBaseRosterPages(pages) : pages);
  } catch (error) {
    if (session.cancelled) throw error;
    throw new Error(error?.message || 'The scanner could not read this document. Try a clearer photo.');
  } finally {
    clearTimeout(timer);
    // Stop outstanding work before allowing the next scan.
    session.cancelled = true;
    await session.worker?.terminate().catch(() => {});
    await loadingTask?.destroy().catch(() => {});
    if (active === session) active = null;
  }
}
// Fast text-only preflight: never loads OCR and never sends searchable job
// cards to the cloud. An incomplete or non-job-card PDF uses the normal path.
export async function readSearchableJobCardPdf(bytes) {
  if (!bytes.length || bytes.length > 40 * 1024 * 1024) return null;
  let task;
  try {
    task = await loadPdf(bytes, new URL(VENDOR, document.baseURI));
    const pdf = await task.promise;
    if (pdf.numPages < 1 || pdf.numPages > 60) return null;
    const pages = [];
    for (let i = 1; i <= pdf.numPages; i++) {
      const page = await pdf.getPage(i);
      try {
        const {items} = await page.getTextContent();
        const text = items.map(item => item.str ? item.str + (item.hasEOL ? '\n' : ' ') : '').join('');
        const header = readJobCardHeader(text) ??
          readJobCardHeader(text, positionedJobCardSummary(items, page.getViewport({scale: 1})));
        if (!header) return null;
        pages.push({fullText: header, lines: [], confidence: null});
      } finally { page.cleanup(); }
    }
    return pages;
  } catch (_) { return null; }
  finally { await task?.destroy().catch(() => {}); }
}

if (typeof window !== 'undefined') {
  window.rosterReadSearchableJobCardPdf = async bytes =>
    JSON.stringify(await readSearchableJobCardPdf(bytes));
  window.rosterScanDocument = (...args) => scanDocument(...args).catch(error =>
    JSON.stringify({error: error?.message || 'The scanner could not read this document.'}));
  window.rosterCancelScan = cancelScan;
  window.rosterRecoverBaseRosterPages = encoded => JSON.stringify(recoverBaseRosterPages(JSON.parse(encoded)));
}

// Prepare a temporary JPEG for the free cloud scanner; the upload stays original.
export async function prepareCloudImage(bytes, name) {
  const canvas = await imageCanvas(bytes, name);
  try {
    for (const quality of [0.94, 0.88, 0.8, 0.7, 0.6]) {
      const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg', quality));
      if (!blob) throw new Error('The photo could not be prepared.');
      if (blob.size <= 990000) return new Uint8Array(await blob.arrayBuffer());
    }
    throw new Error('The photo could not fit the free scanner limit while retaining readable detail.');
  } finally { canvas.width = 1; canvas.height = 1; }
}
if (typeof window !== 'undefined') window.rosterPrepareCloudImage = prepareCloudImage;

// Isolate the top-right stamp and present three deskewed views to OCR.
// This image is classification-only; it never replaces the roster table.
export async function prepareCloudStamp(bytes, name) {
  const source = await imageCanvas(bytes, name);
  const tileWidth = 900, tileHeight = 600;
  const output = document.createElement('canvas');
  output.width = tileWidth * 3; output.height = tileHeight;
  const ctx = output.getContext('2d');
  ctx.fillStyle = 'white'; ctx.fillRect(0, 0, output.width, output.height);
  try {
    const sx = source.width * 0.40, sw = source.width * 0.60;
    const sh = source.height * 0.27;
    const scale = Math.min(780 / sw, 440 / sh);
    [-12, 0, 12].forEach((degrees, i) => {
      ctx.save();
      ctx.beginPath(); ctx.rect(i * tileWidth, 0, tileWidth, tileHeight); ctx.clip();
      ctx.translate(i * tileWidth + tileWidth / 2, tileHeight / 2);
      ctx.rotate(degrees * Math.PI / 180);
      ctx.filter = 'grayscale(1) contrast(1.6)';
      ctx.drawImage(source, sx, 0, sw, sh, -sw * scale / 2, -sh * scale / 2, sw * scale, sh * scale);
      ctx.restore();
    });
    const blob = await new Promise(resolve => output.toBlob(resolve, 'image/jpeg', 0.90));
    if (!blob || blob.size > 990000) throw new Error('Stamp image unavailable.');
    return new Uint8Array(await blob.arrayBuffer());
  } finally {
    source.width = 1; source.height = 1; output.width = 1; output.height = 1;
  }
}
if (typeof window !== 'undefined') window.rosterPrepareCloudStamp = prepareCloudStamp;
