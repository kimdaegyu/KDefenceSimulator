import fs from 'node:fs/promises';
import {createRequire} from 'node:module';
import {pathToFileURL} from 'node:url';
const require=createRequire('C:/Users/user/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/_entry.cjs');
const {Workbook,SpreadsheetFile,FileBlob}=await import(pathToFileURL(require.resolve('@oai/artifact-tool')).href);
const base='D:/KDefenceSimulator/tmp/dialogue-three-stages';
const w=await SpreadsheetFile.importXlsx(await FileBlob.load(base+'/before.xlsx'));
const s=w.worksheets.getItemAt(0);
if(process.argv.includes('--preview')){
 const b=await w.render({sheetName:s.name,range:'B17:H19',scale:1,format:'png'});
 await fs.writeFile(base+'/before.png',new Uint8Array(await b.arrayBuffer()));
 console.log(JSON.stringify(s.getRange('A1:R19').values));
}else{
 const values=s.getRange('A1:R19').values;const changes=[];
 for(let r=1;r<values.length;r++)for(let c=0;c<values[0].length;c++){
  const old=values[r][c];let next=old;
  if(['LastClearedStageId','TriggerStageId'].includes(values[0][c])&&Number(old)===10)next=typeof old==='string'?'3':3;
  if(values[0][c]==='GroupDesc'&&typeof old==='string')next=old.replace('10스테이지','3스테이지');
  if(next!==old){s.getCell(r,c).values=[[next]];changes.push({row:r+1,col:c+1,old,next});}
 }
 if(changes.length!==17)throw Error('Unexpected change count '+changes.length);
 w.recalculate();
 const b=await w.render({sheetName:s.name,range:'B17:H19',scale:1,format:'png'});
 await fs.writeFile(base+'/after.png',new Uint8Array(await b.arrayBuffer()));
 await(await SpreadsheetFile.exportXlsx(w)).save(base+'/edited.xlsx');
 await fs.writeFile(base+'/changes.json',JSON.stringify(changes,null,2));
 console.log('Updated '+changes.length+' cells');
}
