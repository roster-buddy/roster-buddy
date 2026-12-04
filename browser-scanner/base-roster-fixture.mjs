import assert from 'node:assert/strict';
import {mkdir, writeFile} from 'node:fs/promises';
import path from 'node:path';

// Fictional data only. Reproduce the 34 + 20 line photographed grid with
// narrow duty columns, blank Sundays, notes, overnight shifts and spare turns.
const shifts = [
  '05:10 13:55 08:45 201', '06:20 14:50 08:30 207',
  '14:30 23:15 08:45 Sp', '16:15 00:45 08:30 213',
  '07:00 15:45 08:45 221', '07:00 15:45 08:45 222',
  '07:00 15:45 08:45 225', '13:45 23:10 09:25 215',
  '04:50 12:40 07:50 Sp',
];
export function expectedRoster() {
  return Array.from({length:54}, (_, index) => {
    const rest = 1 + (index % 3) * 2;
    const cells = Array.from({length:7}, (_, day) => {
      if (day === 0) return index % 3 === 0
        ? '08:00 16:10 08:10 ' + (101 + index % 7) : 'No Duty';
      if (day === rest || day === rest + 1) return 'No Duty';
      const duty = shifts[(index * 3 + day) % shifts.length].split(' ');
      if (day === 6 && duty[3] !== 'Sp') duty[3] = String(601 + index % 9);
      return duty.join(' ');
    });
    return {line:index+1, identity:String(7101+index), cells};
  });
}

export async function verifyBaseRosterPhotos(page, browserName, output) {
  const expected = expectedRoster();
  const pages = [], errors = [];
  for (const [pageIndex, rows] of [expected.slice(0,34), expected.slice(34)].entries()) {
    const image = await page.evaluate(({rows, pageIndex}) => {
      const canvas = document.createElement('canvas');
      const width = 1800, left = 90, dayWidth = 240, pitch = 72, top = 108;
      canvas.width = width;
      canvas.height = top + rows.length * pitch + 45;
      const ctx = canvas.getContext('2d');
      const paper = ctx.createLinearGradient(0,0,width,canvas.height);
      paper.addColorStop(0, '#e3e1dc');
      paper.addColorStop(.55, '#f3f2ed');
      paper.addColorStop(1, '#dcdad4');
      ctx.fillStyle = paper;
      ctx.fillRect(0,0,width,canvas.height);
      function rule(x1,y1,x2,y2) {
        ctx.beginPath(); ctx.moveTo(x1,y1); ctx.lineTo(x2,y2); ctx.stroke();
      }
      ctx.strokeStyle='#4c4c4c'; ctx.lineWidth=1.6;
      const right = left + dayWidth * 7;
      const bottom = top + rows.length*pitch;
      ctx.fillStyle='#151515'; ctx.font='24px Arial';
      ['Sunday','Monday','Tuesday',pageIndex ? 'Wednsday':'Wednesday','Thursday','Friday','Saturday'].forEach((day,d) => {
        const x = left + d*dayWidth;
        ctx.fillText(day,x+4,39);
        ctx.font='19px Arial';
        ['On','Off','Hrs','Duty'].forEach((label,f)=>ctx.fillText(label,x+f*dayWidth/4+4,76));
        ctx.font='24px Arial';
      });
      for (let d=0; d<=7; d++) rule(left+d*dayWidth,16,left+d*dayWidth,bottom);
      rule(8,top,right,top);
      rows.forEach((row,index)=>{
        const y=top+index*pitch, lower=y+31;
        rule(8,lower,right,lower);
        rule(8,y+pitch,right,y+pitch);
        ctx.fillStyle='#151515'; ctx.font='24px Arial';
        ctx.fillText(String(row.line),13,y+24);
        ctx.fillText(row.identity,13,y+60);
        row.cells.forEach((cell,d)=>{
          const x=left+d*dayWidth;
          if (cell==='No Duty' && d!==0) {
            ctx.font='22px Arial';
            ctx.fillText('No Duty',x+dayWidth-92,y+24);
          }
          for(let f=1;f<4;f++){
            if(cell!=='No Duty'||d===0||f!==3) rule(x+f*dayWidth/4,y,x+f*dayWidth/4,lower);
          }
          if(cell==='No Duty') return;
          ctx.fillStyle='#151515'; ctx.font='21px Arial';
          cell.split(' ').forEach((value,f)=>ctx.fillText(value,x+f*dayWidth/4+3,y+24));
          ctx.font='19px Arial';
          ctx.fillText(cell.endsWith('Sp')?'(4)':'Example route',x+4,y+59);
        });
      });
      return new Promise(resolve=>canvas.toBlob(async blob=>
        resolve([...new Uint8Array(await blob.arrayBuffer())]), 'image/jpeg', .94));
    }, {rows,pageIndex});
    const fileName = 'fictional-base-roster-page-'+(pageIndex+1)+'.jpg';
    try {
      const result = await page.evaluate(async ({image,fileName}) => {
        const scanner=await import('/roster_scanner.mjs');
        return JSON.parse(await scanner.scanDocument(new Uint8Array(image),fileName,false,()=>{},true));
      }, {image,fileName});
      assert.equal(result.length,1);
      pages.push(result[0]);
      const text=result[0].fullText.split('\n');
      const header='WEEK | SUNDAY | MONDAY | TUESDAY | WEDNESDAY | THURSDAY | FRIDAY | SATURDAY';
      if(text[0]!==header || text.length!==1+rows.length*2) {
        errors.push('page '+(pageIndex+1)+': incorrect grid or row count');
        continue;
      }
      for (const [index,row] of rows.entries()) {
        const cells=text[1+index*2].split('|').map(c=>c.trim());
        if(cells[0]!==String(row.line)||cells.length!==8)
          errors.push('line '+row.line+': invalid line number or weekday columns');
        if(text[2+index*2].trim()!==row.identity)
          errors.push('line '+row.line+': printed identity expected '+row.identity+', got '+text[2+index*2]);
        for(const [day,wanted] of row.cells.entries()){
          if(cells[day+1]!==wanted)
            errors.push('line '+row.line+', day '+day+': expected '+wanted+', got '+cells[day+1]);
        }
      }
    } catch(error) {
      errors.push('page '+(pageIndex+1)+': '+error.message);
    }
  }
  const dir=path.join(output,'base-roster');
  await mkdir(dir,{recursive:true});
  await writeFile(path.join(dir,browserName+'.json'),JSON.stringify({expected,pages,errors},null,2));
  assert.deepEqual(errors,[],browserName+' full base roster OCR mismatches');
  console.log('PASS '+browserName+': all 54 roster lines, 378 day cells and printed identities match exactly');
}
