from pathlib import Path
from zipfile import ZipFile
import json,re,csv,io
from xml.sax.saxutils import escape
from openpyxl import load_workbook
from openpyxl.utils import get_column_letter
root=Path('D:/KDefenceSimulator'); base=root/'tmp/dialogue-three-stages'
changes=json.loads((base/'changes.json').read_text(encoding='utf-8'))
edited=load_workbook(base/'edited.xlsx').active
# Transfer only Artifact-authored cell values into the original OOXML package.
# All styles, workbook settings, other cells and ZIP members remain unchanged.
with ZipFile(base/'before.xlsx') as zin:
 xml=zin.read('xl/worksheets/sheet1.xml').decode('utf-8')
 for ch in changes:
  addr=f"{get_column_letter(ch['col'])}{ch['row']}"
  value=edited[addr].value
  assert value==ch['next']
  pattern=rf'<(?P<prefix>\w+:)?c\b(?P<attrs>[^>]*\br="{addr}"[^>]*)>.*?</(?:\w+:)?c>'
  def replace(match):
   attrs=re.sub(r'\s+t="[^"]*"','',match.group('attrs'));pfx=match.group('prefix') or ''
   if isinstance(value,str):return f'<{pfx}c{attrs} t="str"><{pfx}v>{escape(value)}</{pfx}v></{pfx}c>'
   return f'<{pfx}c{attrs} t="n"><{pfx}v>{value}</{pfx}v></{pfx}c>'
  xml,n=re.subn(pattern,replace,xml,count=1,flags=re.S);assert n==1,addr
 with ZipFile(root/'src/ReplicatedStorage/Shared/Table/DialogueGroupDataSheet.xlsx','w') as zout:
  for member in zin.infolist():zout.writestr(member,xml.encode('utf-8') if member.filename=='xl/worksheets/sheet1.xml' else zin.read(member.filename))
# Keep original quoting, encoding and line endings in the runtime CSV.
p=root/'src/ReplicatedStorage/Shared/Table/DialogueGroupDataSheet.txt'
raw=p.read_bytes(); text=raw.decode('utf-8'); lines=text.splitlines(keepends=True)
for ch in changes:
 index=ch['row']-1
 fields=re.findall(r'(?:"(?:[^"]|"")*"|[^,\r\n]*)(?:,|(?=\r?\n?$))',lines[index])
 fields=[f for f in fields if f]
 col=ch['col']-1
 old=fields[col];comma=',' if old.endswith(',') else ''; quoted=old.startswith('"')
 val=str(ch['next']); fields[col]=('"'+val.replace('"','""')+'"' if quoted else val)+comma
 end='\r\n' if lines[index].endswith('\r\n') else '\n'
 lines[index]=''.join(fields)+end
p.write_bytes(''.join(lines).encode('utf-8'))
guide=root/'docs/DialogueData-Guide.ko.md'
guide.write_bytes(guide.read_bytes().replace('12지역 10스테이지'.encode(), '12지역 3스테이지'.encode()))
before=load_workbook(base/'before.xlsx').active;after=load_workbook(root/'src/ReplicatedStorage/Shared/Table/DialogueGroupDataSheet.xlsx').active
expected={(c['row'],c['col']):c['next'] for c in changes}
for row in before:
 for cell in row:
  actual=after.cell(cell.row,cell.column)
  assert actual.value==expected.get((cell.row,cell.column),cell.value),cell.coordinate
  assert actual._style==cell._style,cell.coordinate
assert after.freeze_panes==before.freeze_panes
with p.open(encoding='utf-8',newline='') as f:rows=list(csv.reader(f))
assert rows==[['' if v is None else str(v) for v in row] for row in after.values]
stages=list(csv.DictReader((root/'src/ReplicatedStorage/Shared/Table/AreaStageDataSheet.txt').open(encoding='utf-8-sig')))
pairs={(int(r['AreaId']),int(r['StageId'])) for r in stages}
for row in list(csv.DictReader(io.StringIO(p.read_text(encoding='utf-8')))):
 for a,s in [('LastClearedAreaId','LastClearedStageId'),('TriggerAreaId','TriggerStageId')]:
  pair=(int(row[a]),int(row[s]))
  if pair[1]:assert pair in pairs,(row['Id'],pair)
print('PASS: 17 intended cells changed; all other values/styles preserved; XLSX/TXT match; all stage references exist.')
