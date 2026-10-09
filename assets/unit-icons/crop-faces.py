from pathlib import Path
from datetime import datetime
import json, shutil, io, time
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT.parent / 'unit-portraits' / 'source'
TARGET = ROOT / 'source'
# Face-centered square crops measured on 180 x 180 source previews.
CROPS = {
    1:(90,67,110), 2:(93,66,110), 101:(90,63,120),
    102:(90,73,146), 103:(80,48,94), 104:(87,59,118),
    105:(89,62,118), 106:(92,50,78), 107:(90,65,130),
    108:(91,68,96), 109:(114,57,114), 110:(90,57,106),
    111:(90,64,122), 112:(91,75,146), 113:(99,57,114),
    114:(92,60,112), 115:(98,59,75), 116:(91,48,93),
    117:(99,59,118), 118:(67,65,98), 119:(113,60,119),
    120:(81,45,89), 121:(92,54,98), 122:(100,58,82),
    123:(92,43,83), 124:(88,57,106), 125:(91.8,64,85.833333),
    126:(101,61,122), 127:(101,53,88), 128:(90,51,96),
    129:(91,66.5,133), 130:(86,67,126), 131:(88,45,88),
    132:(86,51,96), 133:(70,53,104), 134:(89,76,112),
    135:(81,69,134), 136:(88,66,132), 137:(80,67,80),
    138:(91,62,120), 139:(91,65.5,54), 140:(91,61,120),
}

def main():
    files = sorted(SOURCE.glob('*.png'), key=lambda p:int(p.stem))
    assert {int(p.stem) for p in files} == set(CROPS)
    backup = ROOT / 'backup-before-face-crop-20261009'
    backup.mkdir(exist_ok=True)
    records = []
    for source in files:
        destination = TARGET / source.name
        if destination.exists() and not (backup/source.name).exists():
            shutil.copy2(destination, backup/source.name)
        with Image.open(source) as im:
            cx, cy, side = CROPS[int(source.stem)]
            size = round(side * min(im.size)/180)
            left = max(0,min(im.width-size,round(cx*im.width/180-size/2)))
            top = max(0,min(im.height-size,round(cy*im.height/180-size/2)))
            box = (left,top,left+size,top+size)
            out = im.convert('RGBA').crop(box).resize((256,256),Image.Resampling.LANCZOS)
            buffer = io.BytesIO()
            out.save(buffer,format='PNG')
            payload = buffer.getvalue()
            if not destination.exists() or destination.read_bytes() != payload:
                for attempt in range(20):
                    try:
                        destination.write_bytes(payload)
                        break
                    except OSError:
                        if attempt == 19:
                            raise
                        time.sleep(0.3)
            records.append({'file':source.name,'source_size':im.size,'crop':box})
        with Image.open(destination) as saved:
            assert saved.size == (256,256) and saved.mode == 'RGBA' and saved.format == 'PNG'
    (ROOT/'face-crops.json').write_text(json.dumps(records,indent=2),encoding='utf-8')
    sheet = Image.new('RGB',(7*180,6*204),(45,45,48))
    draw = ImageDraw.Draw(sheet)
    for i,source in enumerate(files):
        x,y = (i%7)*180,(i//7)*204
        with Image.open(TARGET/source.name) as im:
            thumb=im.resize((180,180),Image.Resampling.LANCZOS)
            sheet.paste(thumb,(x,y),thumb)
        draw.text((x+8,y+184),source.stem,fill='white')
    sheet.save(ROOT/'face-icons-review.png')
    print(f'Created and verified {len(files)} RGBA PNG icons at 256x256. Backup: {backup}')

if __name__ == '__main__':
    main()
