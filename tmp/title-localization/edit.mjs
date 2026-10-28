import fs from 'node:fs/promises';
import { FileBlob, SpreadsheetFile } from 'file:///C:/Users/user/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/@oai/artifact-tool/dist/artifact_tool.mjs';
const path = 'D:/KDefenceSimulator/src/ReplicatedStorage/Shared/Table/AchievementDataSheet.xlsx';
const wb = await SpreadsheetFile.importXlsx(await FileBlob.load(path));
const sheet = wb.worksheets.getItemAt(0);
const before = sheet.getRange('A1:E3').values;
console.log(JSON.stringify(before));
if (process.argv.includes('--edit')) {
  if (before[1][0] !== 1 || before[2][0] !== 2 || before[0][1] !== 'TitleKey') throw Error('Unexpected rows');
  sheet.getRange('B2:B3').values = [['Achievement.Title1'], ['Achievement.Title2']];
  sheet.getRange('B1:B3').format.columnWidth = 25;
  wb.recalculate();
  const after = sheet.getRange('A1:E3').values;
  for (let r=0;r<3;r++) for(let c=0;c<5;c++) if(!(c===1 && r>0) && before[r][c]!==after[r][c]) throw Error('Unrelated value changed');
  await (await SpreadsheetFile.exportXlsx(wb)).save(path);
  console.log(JSON.stringify(after));
}
const img = await wb.render({sheetName: sheet.name, range:'A1:E3', scale:2, format:'png'});
await fs.writeFile(`D:/KDefenceSimulator/tmp/title-localization/${process.argv.includes('--edit')?'after':'before'}.png`,new Uint8Array(await img.arrayBuffer()));
