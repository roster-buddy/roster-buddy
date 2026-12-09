import test from 'node:test';
import assert from 'node:assert/strict';
import {baseRosterOrientationScore, canvasSize, countPayrollRosterRows, countStructuredRosterRows,
  documentVerticalBounds, needsDetailedRosterPass, findBaseRosterPhotoGrid, baseRosterFirstLine,
  normaliseRecognition, repairBaseRosterLineNumbers} from '../web/roster_scanner.mjs';

test('Base Roster orientation favours weekday columns over upside-down noise', () => {
  const upsideDown = {
    fullText: 'fais oBny rT osSswoig 0061 hox ppny 8051',
    lines: Array.from({length: 40}, () => ({})),
  };
  const upright = {
    fullText: 'Sunday Monday Tuesday Wednesday Thursday Friday Saturday\n' +
      '35 07:45 16:30 8.45 205 No Duty No Duty 16:53 00:06 8.45 Sp\n' +
      '3535 Walsall Ruge Redditch',
    lines: Array.from({length: 10}, () => ({})),
  };
  assert.ok(baseRosterOrientationScore(upright) >
    baseRosterOrientationScore(upsideDown));
});

test('Base Roster line numbers are recovered from the fixed printed grid', () => {
  const lines = [
    {text: 'Sunday', left: 100, top: 20, right: 160, bottom: 35},
    {text: 'Saturday', left: 700, top: 20, right: 770, bottom: 35},
    ...['1', '2', '3', 'a4', '5', '6', '7', '8'].map((text, index) => ({
      text,
      left: 40,
      top: 70 + index * 54,
      right: 55,
      bottom: 84 + index * 54,
    })),
    ...Array.from({length: 8}, (_, index) => ({
      text: String(3500 + index),
      left: 40,
      top: 96 + index * 54,
      right: 80,
      bottom: 110 + index * 54,
    })),
    {text: 'No Duty', left: 110, top: 70, right: 170, bottom: 84},
  ];
  const repaired = repairBaseRosterLineNumbers({fullText: '', lines});
  const numbers = repaired.lines.filter(line => /^\d{1,2}$/.test(line.text))
    .map(line => Number(line.text));
  assert.deepEqual(numbers, [1, 2, 3, 4, 5, 6, 7, 8]);
});

test('large photos keep table aspect ratio within iPad memory limits', () => {
  const size = canvasSize(12000, 8000);
  assert.ok(size.width * size.height <= 4805000);
  assert.ok(size.width <= 3000);
  assert.ok(Math.abs(size.width / size.height - 1.5) < 0.01);
  assert.deepEqual(canvasSize(1600, 1200), {width: 1600, height: 1200});
  assert.throws(() => canvasSize(0, 1200));
});

test('iPhone viewer bars are cropped without cropping a dark document', () => {
  const pixels = new Uint8ClampedArray(10 * 20 * 4).fill(255);
  for (let y = 0; y < 5; y++) {
    for (let x = 0; x < 10; x++) pixels.fill(0, (y * 10 + x) * 4, (y * 10 + x) * 4 + 3);
  }
  for (let y = 16; y < 20; y++) {
    for (let x = 0; x < 10; x++) pixels.fill(0, (y * 10 + x) * 4, (y * 10 + x) * 4 + 3);
  }
  assert.deepEqual(documentVerticalBounds(pixels, 10, 20), {top: 5, bottom: 16});
  assert.deepEqual(documentVerticalBounds(new Uint8ClampedArray(10 * 20 * 4), 10, 20),
    {top: 0, bottom: 20});
});

test('recognition preserves word boxes used to reconstruct roster columns', () => {
  const result = normaliseRecognition({text: '21910  04:25  12:58', confidence: 87,
    blocks: [{paragraphs: [{lines: [{words: [
      {text: '21910', bbox: {x0: 10, y0: 20, x1: 60, y1: 40}},
      {text: '04:25', bbox: {x0: 150, y0: 20, x1: 200, y1: 40}},
      {text: '', bbox: {x0: 0, y0: 0, x1: 0, y1: 0}},
    ]}]}]}]});
  assert.equal(result.confidence, 87);
  assert.equal(result.lines.length, 2);
  assert.equal(result.lines[1].left, 150);
  assert.equal(result.lines[0].text, '21910');
});

test('empty OCR output remains empty rather than inventing records', () => {
  assert.deepEqual(normaliseRecognition({}), {fullText: '', lines: [], confidence: 0});
});

test('header words inside one cell stay together for column mapping', () => {
  const result = normaliseRecognition({text: 'BOOK ON   BOOK OFF', blocks: [{
    paragraphs: [{lines: [{words: [
      {text: 'BOOK', bbox: {x0: 0, y0: 0, x1: 40, y1: 20}},
      {text: 'ON', bbox: {x0: 46, y0: 0, x1: 66, y1: 20}},
      {text: 'BOOK', bbox: {x0: 160, y0: 0, x1: 200, y1: 20}},
      {text: 'OFF', bbox: {x0: 206, y0: 0, x1: 236, y1: 20}},
    ]}]}],
  }]});
  assert.deepEqual(result.lines.map(l => l.text), ['BOOK ON', 'BOOK OFF']);
});


test('structured roster rows favour full-page table recognition', () => {
  const clean = [
    'B Moore 1910 WOD 208 08:11 17:10 8.59 Amended Turn',
    'A Jesson 3280 WOD DI DI 10:00 22:00 8.45',
    'J Brooks 3849 WOD TW TW 12:00 20:45 8.45',
  ].join('\n');
  assert.equal(countStructuredRosterRows(clean), 3);
  assert.equal(countStructuredRosterRows(
    'B Moore 1910 WOD 2085:08:11.517:102-58759 Amended Turn'
  ), 0);
});

test('partly read roster pages receive an enlarged detail pass', () => {
  const complete = [
    'D Lawrence 1167 WOD ALLOC 201 04:25 12:53 8.45',
    'N Cotton 5380 WOD ALLOC 9001 04:25 13:10 8.45',
    'N Appleby 2175 WOD RK 202 04:48 12:10 8.28',
    'A Passmore 4365 WOD ALLOC 203 04:54 13:22 8.45',
    'PJ Pratt 1040 WOD 204 04:56 12:58 8.02',
  ].join('\n');
  const partial = [
    complete,
    'M Winfindale 0979 WOD LD LD 08:11 OTELT 8.59',
    'S Ellison 2335 WOD RL RL 12:30',
    'MA Khukon 1378 WOD D3 D3 12:45',
    'N Carter 0049 WOD ALLOC 215 17:11',
    'B Morris 1192 WOD ALD',
  ].join('\n');
  assert.equal(countPayrollRosterRows(partial), 10);
  assert.equal(countStructuredRosterRows(partial), 5);
  assert.equal(needsDetailedRosterPass(partial), true);
  assert.equal(needsDetailedRosterPass(complete), false);
});

test('36-row 48-hour report rereads one damaged D3 clock', () => {
  const report = [
    'NAJ Macpherson 3075 WOD D3 D3= 2041904 “13:22 8.28',
    ...Array.from({length: 32}, (_, i) =>
      `A Driver ${(4000 + i)} WOD ALLOC 201 04:25 12:53 8.28`),
    'G Aitken 1890 WOD ALD ALD 08:45',
    'A Passmore 4365 WOD ALW ALW 08:20',
    'S Rose 1190 WOD ALW ALW 08:45',
  ].join('\n');
  assert.equal(countPayrollRosterRows(report), 36);
  assert.equal(needsDetailedRosterPass(report), true);
  assert.equal(needsDetailedRosterPass(report.replace(
    'D3= 2041904 “13:22', 'D3 04:54 13:22'
  )), false);
});

test('checks isolated Base Roster fields before accepting the shift', async () => {
  const {readBaseRosterDay} = await import('../web/roster_scanner.mjs');
  assert.equal(readBaseRosterDay([['17:11', '01:31', '08:20', '215']], '171101310820215'),
    '17:11 01:31 08:20 215');
  assert.equal(readBaseRosterDay([['17:11', '01:31', '08:20', '15']], ''), '?');
  assert.equal(readBaseRosterDay([['17:14', '01:31', '08:20', '215']], ''), '?');
  assert.equal(readBaseRosterDay([['', '', 'No', 'Duty']], ''), 'No Duty');
  assert.equal(readBaseRosterDay([['', '', '', '']], ''), '?');
  assert.equal(readBaseRosterDay([['', '', '', '']], '', {blank: true}), '');
  assert.equal(readBaseRosterDay([], '', {blank: true, sunday: true}), 'No Duty');
  assert.equal(readBaseRosterDay([['17:59', '00:12', '06:13', '9']],
    '17:5900:1206:139', {sunday: true}), '17:59 00:12 06:13 9');
  assert.equal(readBaseRosterDay([['04:45', '23:30', '18:45', 'Sp']], ''), '?');
  assert.equal(readBaseRosterDay([['15:25', '00:06', '08:41', '2121']],
    '15:2500:0608:412121'), '?');
});

test('accepts distinct Base Roster turns with the same hours', async () => {
  const {readBaseRosterDay} = await import('../web/roster_scanner.mjs');
  for (const turn of ['221', '222', '225']) {
    assert.equal(
      readBaseRosterDay([['07:00', '15:45', '08:45', turn]], '070015450845' + turn),
      '07:00 15:45 08:45 ' + turn,
    );
  }
});


test('photo grid recognises a two-page format without OCR weekday headings', () => {
  for (const count of [34, 20]) {
    const width = 1000, dayWidth = 130, pitch = 39, start = 60, left = 48;
    const height = start + count * pitch + 30;
    const data = new Uint8ClampedArray(width * height * 4).fill(255);
    function ink(x, y) {
      const i = (y * width + x) * 4;
      data[i] = data[i + 1] = data[i + 2] = 70;
    }
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        const i = (y * width + x) * 4;
        data[i] = data[i + 1] = data[i + 2] = 170 + Math.round(45 * x / width);
      }
    }
    for (let i = 0; i <= 7; i++) {
      for (let y = 10; y <= start + count * pitch; y++) ink(left + i * dayWidth, y);
    }
    for (let row = 0; row <= count; row++) {
      for (const y of [start + row * pitch, start + row * pitch + 17]) {
        if (row === count && y !== start + row * pitch) continue;
        for (let x = left; x <= left + 7 * dayWidth; x++) ink(x, y);
      }
    }
    const grid = findBaseRosterPhotoGrid(data, width, height);
    assert.equal(grid?.rows.length, count);
    assert.equal(grid.rows[0][3].top, start);
    assert.equal(grid.rows.at(-1)[3].bottom, start + (count - 1) * pitch + 17);
  }
});


test('base roster line validation uses four different printed rows from page OCR', () => {
  const fields = Array.from({length: 8}, () => ['', '']);
  const compact = fields.map(row => [...row]);
  const grid = {dayWidth: 180, rows: fields.map((_, i) => [
    {x: 80, top: 90 + 54 * i, bottom: 114 + 54 * i}
  ])};
  const labels = [0, 1, 4, 6].map(i => ({text: String(i + 1),
    left: 12, top: 94 + 54 * i, bottom: 110 + 54 * i}));
  assert.equal(baseRosterFirstLine(fields, compact, grid, labels), 1);
  assert.equal(baseRosterFirstLine(fields, compact, grid, [...labels.slice(0, 1), ...labels.slice(0, 1), ...labels.slice(0, 1), ...labels.slice(0, 1)]), null);
  const identities = labels.map(l => ({...l, text: '3456', top: l.top + 25, bottom: l.bottom + 25}));
  assert.equal(baseRosterFirstLine(fields, compact, grid, identities), null);
  const shifted = labels.map(l => ({...l, text: String(Number(l.text) + 34)}));
  assert.equal(baseRosterFirstLine(fields, compact, grid, shifted), 35);
});


test('unresolved base roster cells can use independent full-page reading and OCR clock confusions', async () => {
  const {readBaseRosterDay, baseRosterPositionedCellReading} = await import('../web/roster_scanner.mjs');
  const cell = {x: 100, right: 250, top: 20, bottom: 40};
  const lines = [
    {text:'13:37', left:102, right:135, top:23, bottom:36},
    {text:'23:11', left:137, right:170, top:23, bottom:36},
    {text:'09:34', left:172, right:207, top:23, bottom:36},
    {text:'210', left:212, right:246, top:23, bottom:36},
    {text:'999', left:252, right:290, top:23, bottom:36},
    {text:'notes', left:102, right:140, top:43, bottom:56},
  ];
  const pageReading = baseRosterPositionedCellReading(lines, cell);
  assert.equal(pageReading, '13:37 23:11 09:34 210');
  assert.equal(readBaseRosterDay([['13:37','23:11','09:34','210']], [pageReading]),
    '13:37 23:11 09:34 210');
  assert.equal(readBaseRosterDay([['05:10','13:59','08:49','206']], ['O5;1013:59O8:49206']),
    '05:10 13:59 08:49 206');
  assert.equal(readBaseRosterDay([['13:37','23:11','09:34','210']], ['13:3723:1109:34211']), '?');
  assert.equal(readBaseRosterDay([['13:37','23:11','09:35','210']], ['13:3723:1109:35210']), '?');
});


test('isolated base roster retries suppress thin grid rules but preserve short digit strokes', async () => {
  const {suppressBaseRosterVerticalRules} = await import('../web/roster_scanner.mjs');
  const width=100,height=100,pad=20;
  const data=new Uint8ClampedArray(width*height*4).fill(255);
  const ink=(x,y)=>{const i=(y*width+x)*4;data[i]=data[i+1]=data[i+2]=0;};
  for(let y=20;y<80;y++){ink(30,y);ink(31,y);}
  for(let y=33;y<65;y++)ink(50,y);
  for(let x=49;x<57;x++)ink(x,45);
  suppressBaseRosterVerticalRules(data,width,height,pad);
  assert.equal(data[(40*width+30)*4],255);
  assert.equal(data[(40*width+31)*4],255);
  assert.equal(data[(40*width+50)*4],0);
  assert.equal(data[(45*width+56)*4],0);
});


test('unreadable identities require repeated isolated evidence; conflicts remain flagged', async () => {
  const {resolveBaseRosterIdentity} = await import('../web/roster_scanner.mjs');
  assert.equal(resolveBaseRosterIdentity(['','71'], ['7102','7102','']), '7102');
  assert.equal(resolveBaseRosterIdentity(['?',''], ['7139','7138']), '?');
  assert.equal(resolveBaseRosterIdentity(['7102','7103'], ['7102','7102']), '?');
  assert.equal(resolveBaseRosterIdentity(['7102','7103'], ['7102','7102','7102','7103']), '7102');
  assert.equal(resolveBaseRosterIdentity(['',''], ['7102']), '?');
  assert.equal(resolveBaseRosterIdentity(['7102','7102']), '7102');
});


test('repeated numbered duties corroborate only a uniquely observed local shift', async () => {
  const {corroborateBaseRosterDay,readBaseRosterDay} = await import('../web/roster_scanner.mjs');
  const shift = '13:37 23:11 09:34 210';
  const refs = [{index:0,day:1,reading:shift},{index:3,day:4,reading:shift}];
  const local = [['13:37','23:11','09:34','210']];
  assert.equal(readBaseRosterDay(local, ''), '?');
  assert.equal(corroborateBaseRosterDay(local, [], 2, refs),shift);
  assert.equal(corroborateBaseRosterDay(local, [], 6, refs),'?');
  assert.equal(corroborateBaseRosterDay(local, [], 2, refs.slice(0,1)),'?');
  assert.equal(corroborateBaseRosterDay([['13:37','23:11','09:34','']], [], 2, refs),'?');
  assert.equal(corroborateBaseRosterDay([['13:37','23:11','','210']], [], 2, refs),'?');
  assert.equal(corroborateBaseRosterDay(local, ['13:3723:1109:34211'], 2, refs),'?');
  assert.equal(corroborateBaseRosterDay(local, ['14:3723:1108:34210'], 2, refs),'?');
  assert.equal(corroborateBaseRosterDay(local, [], 2, [{...refs[0]}, {...refs[0],day:2}]),'?');
});


test('fixed turn recovery fills unreadable times only from consistent current-roster evidence', async () => {
  const {recoverBaseRosterDayByTurn, recoverBaseRosterPages} = await import('../web/roster_scanner.mjs');
  const shift = '13:59 23:10 09:11 211';
  const refs = [{index:3,day:4,reading:shift},{index:19,day:3,reading:shift}];
  const local = [['13:59','','','211'],['','','','211']];
  assert.equal(recoverBaseRosterDayByTurn(local,[],1,refs),shift);
  assert.equal(recoverBaseRosterDayByTurn([['','','','211'],['','','','211']],[],1,refs),shift);
  assert.equal(recoverBaseRosterDayByTurn(local.slice(0,1),[],1,refs),'?');
  assert.equal(recoverBaseRosterDayByTurn(local,[],6,refs),'?');
  assert.equal(recoverBaseRosterDayByTurn([['','','','Sp'],['','','','Sp']],[],1,refs),'?');
  assert.equal(recoverBaseRosterDayByTurn(local,[],1,[...refs,{index:40,day:1,reading:'14:00 23:10 09:10 211'}]),'?');
  assert.equal(recoverBaseRosterDayByTurn([...local,['14:00','23:10','09:10','211']],[],1,refs),'?');
  assert.equal(recoverBaseRosterDayByTurn([...local,['','','','210']],[],1,refs),'?');
  assert.equal(recoverBaseRosterDayByTurn([['','','','211'],['','','','211']],[],1,refs.slice(0,1)),'?');
  const page1 = {fullText:'HEADER\n27 | No Duty | ? | No Duty | No Duty | No Duty | No Duty | No Duty\n7134',
    baseRosterRecovery:JSON.stringify({accepted:[refs[0]],unresolved:[{index:0,day:1,attempts:local,readings:[]}]})};
  const page2 = {fullText:'HEADER',baseRosterRecovery:JSON.stringify({accepted:[refs[1]],unresolved:[]})};
  assert.match(recoverBaseRosterPages([page1,page2])[0].fullText,/13:59 23:10 09:11 211/);
  const conflict = {fullText:'HEADER',baseRosterRecovery:JSON.stringify({accepted:[{index:41,day:2,reading:'14:00 23:10 09:10 211'}],unresolved:[]})};
  assert.match(recoverBaseRosterPages([recoverBaseRosterPages([page1,page2])[0],page2,conflict])[0].fullText,/\?/);
});


test('raw photo recovery requires repeated complete duty readings or a verified fixed turn', async () => {
  const {exactBaseRosterReading,resolveRawBaseRosterDay,recoverRawBaseRosterTurn,resolveRawBaseRosterIdentity}=await import('../web/roster_scanner.mjs');
  const correct='06:20 14:50 08:30 207';
  const raw=['062014500830207','06:2014:5008:30207','06:2014:5008:39207'];
  assert.equal(exactBaseRosterReading(raw[0],false),correct);
  assert.equal(exactBaseRosterReading(raw[2],false),null);
  assert.equal(resolveRawBaseRosterDay(raw,1),correct);
  assert.equal(resolveRawBaseRosterDay(raw.slice(0,1),1),'?');
  assert.equal(resolveRawBaseRosterDay([...raw,'062014400820207'],1),'?');
  const refs=[{index:4,day:1,reading:correct},{index:9,day:3,reading:correct}];
  const damaged=['062014500839207','062014500831207','062014590830207'];
  assert.equal(recoverRawBaseRosterTurn([],[],damaged,2,refs),correct);
  assert.equal(recoverRawBaseRosterTurn([],[],damaged,6,refs),'?');
  assert.equal(recoverRawBaseRosterTurn([],['062014400820207'],damaged,2,refs),'?');
  assert.equal(recoverRawBaseRosterTurn([],[],damaged,2,[...refs,{index:12,day:4,reading:'06:20 14:40 08:20 207'}]),'?');
  const labels=[{text:'7104',confidence:94},{text:'7104',confidence:96},{text:'7104',confidence:95},{text:'7109',confidence:79}];
  assert.equal(resolveRawBaseRosterIdentity(labels),'7104');
  assert.equal(resolveRawBaseRosterIdentity(labels.slice(0,2)),'?');
  assert.equal(resolveRawBaseRosterIdentity([...labels,{text:'7109',confidence:96},{text:'7109',confidence:95}]),'?');
});


test('fixed turn recovery ignores synthetic clock combinations but not actual conflicting readings', async () => {
  const {recoverFixedTurnFromLocalEvidence,recoverBaseRosterDayByTurn,recoverBaseRosterPages}=await import('../web/roster_scanner.mjs');
  const correct='13:59 23:10 09:11 211';
  const refs=[{index:3,day:4,reading:correct},{index:19,day:3,reading:correct},{index:29,day:5,reading:correct}];
  const local=[['13:59','','09:11','211'],['14:00','23:10','','211'],['','','09:10','211']];
  // 14:00 and 09:10 came from different noisy readings, not a complete duty.
  assert.equal(recoverBaseRosterDayByTurn(local,[],1,refs),'?');
  assert.equal(recoverFixedTurnFromLocalEvidence(local,[],[],[],1,refs),correct);
  assert.equal(recoverFixedTurnFromLocalEvidence([...local,['14:00','23:10','09:10','211']],[],[],[],1,refs),'?');
  assert.equal(recoverFixedTurnFromLocalEvidence(local,[],[],[],6,refs),'?');
  assert.equal(recoverFixedTurnFromLocalEvidence(local,[],[],[],1,refs.slice(0,1)),'?');
  assert.equal(recoverFixedTurnFromLocalEvidence(local,[],[],[],1,[...refs,{index:40,day:2,reading:'14:00 23:10 09:10 211'}]),'?');
  const isolated=[{text:'211',confidence:92},{text:'211',confidence:91},{text:'211',confidence:96}];
  assert.equal(recoverFixedTurnFromLocalEvidence([],[],[],isolated,1,refs),correct);
  assert.equal(recoverFixedTurnFromLocalEvidence([],[],[],isolated.slice(0,2),1,refs),'?');
  assert.equal(recoverFixedTurnFromLocalEvidence(local,[],[],[...isolated,{text:'212',confidence:95}],1,refs),'?');
  const page={fullText:'HEADER\n27 | No Duty | ? | No Duty | No Duty | No Duty | No Duty | No Duty\n7100',
    baseRosterRecovery:JSON.stringify({accepted:refs,unresolved:[{index:0,day:1,attempts:local,readings:[]}]})};
  assert.match(recoverBaseRosterPages([page])[0].fullText,/13:59 23:10 09:11 211/);
});


test('original Sunday PDF headers use embedded text, including single-digit turns', async () => {
  const {readJobCardHeader} = await import('../web/roster_scanner.mjs');
  const rows = [["1","07:19","15:53","08:34"],["2","07:44","13:38","05:54"],["3","07:53","17:38","09:45"],["4","08:43","17:14","08:31"],["5","08:27","15:14","06:47"],["6","13:59","22:53","08:54"],["7","15:35","00:13","08:38"],["8","15:40","00:27","08:47"],["9","17:40","00:54","07:14"],["10","17:59","23:40","05:41"],["9001","07:19","16:04","08:45"],["9002","08:00","16:45","08:45"],["9003","09:00","17:45","08:45"],["9004","14:00","22:45","08:45"],["9005","15:00","23:45","08:45"],["9006","16:09","00:54","08:45"]];
  for (const [turn,on,off,hours] of rows) {
    const raw = `Created 07/12/26 1158 - Please return to DTCM LTP WO${turn} SUN\nLTP WO${turn}\nDVR\nOn\n${on}\nOff\n${off}\nHrs\n${hours}\nDays SUN\nFrom 13/12/26\nTo\n09/05/27\nBTP West Mids\nWO103 CONDUCTOR`;
    const result = readJobCardHeader(raw);
    assert.ok(result, 'turn ' + turn);
    assert.ok(result.startsWith(`LTP WO${turn} SUN\nDays SUN\nFrom 13/12/2026 To 09/05/2027\nOn ${on}\nOff ${off}\nHrs ${hours}`));
    assert.ok(result.endsWith(raw));
    assert.equal(readJobCardHeader(raw.replace('09/05/27','')), null);
  }
});


test('job card validity dates use full years, reject invalid or reversed ranges', async () => {
  const {readJobCardHeader} = await import('../web/roster_scanner.mjs');
  const raw = 'STP WO208 SX\nBOOK ON 08:11\nBOOK OFF 17:10\nHrs 08:59\nFrom 9/11/26\nTo 13/11/2026';
  assert.match(readJobCardHeader(raw), /From 09\/11\/2026 To 13\/11\/2026/);
  assert.equal(readJobCardHeader(raw.replace('9/11/26', '31/11/26')), null);
  assert.equal(readJobCardHeader(raw.replace('9/11/26', '14/11/26')), null);
});
