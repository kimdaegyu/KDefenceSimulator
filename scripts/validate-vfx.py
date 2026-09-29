"""Read-only XLSX/TXT validation and actual Luau module tests with a small engine mock.

Usage: python scripts/validate-vfx.py --luau PATH_TO_OFFICIAL_LUAU_EXE
No project dependency is installed. The mock checks logic, not Roblox rendering/replication.
"""
from pathlib import Path
import argparse
import csv
import json
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
TABLE = ROOT / 'src/ReplicatedStorage/Shared/Table'
NS = {'s': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}


def workbook_rows(path):
    with zipfile.ZipFile(path) as z:
        book = ET.fromstring(z.read('xl/workbook.xml'))
        assert len(book.find('s:sheets', NS)) == 1, path
        strings = []
        if 'xl/sharedStrings.xml' in z.namelist():
            strings = [''.join(n.itertext()) for n in ET.fromstring(z.read('xl/sharedStrings.xml'))]
        rows = []
        for row in ET.fromstring(z.read('xl/worksheets/sheet1.xml')).findall('.//s:row', NS):
            values = []
            for cell in row.findall('s:c', NS):
                col = 0
                for ch in ''.join(c for c in cell.attrib['r'] if c.isalpha()):
                    col = col * 26 + ord(ch) - 64
                while len(values) < col:
                    values.append('')
                kind = cell.attrib.get('t', '')
                value = cell.findtext('s:v', '', NS)
                assert cell.find('s:f', NS) is None, f'Unexpected formula: {path}'
                if kind == 's':
                    value = strings[int(value)]
                elif kind == 'inlineStr':
                    value = ''.join(cell.find('s:is', NS).itertext())
                values[col - 1] = value
            rows.append(values)
        return rows


def validate_sheets():
    total = 0
    missing = 0
    paths = set(TABLE.glob('*VFX*Sheet.xlsx'))
    element_sheet = TABLE / 'ElementDataSheet.xlsx'
    if element_sheet.exists():
        paths.add(element_sheet)
    for path in sorted(paths):
        txt = list(csv.reader(path.with_suffix('.txt').open(encoding='utf-8-sig')))
        xlsx = workbook_rows(path)
        assert len(txt) == len(xlsx), path
        for i, (left, right) in enumerate(zip(txt, xlsx)):
            right += [''] * (len(left) - len(right))
            assert left == right, (path, i + 1, left, right)
        total += len(txt) - 1
        for col, header in enumerate(txt[0]):
            if header.endswith('TextureAssetId'):
                missing += sum(row[col] == '' for row in txt[1:])
    assert total == 79, total
    print(f'XLSX/TXT: 9 sheets, {total} identical rows, {missing} empty texture cells')


def quoted(text):
    return json.dumps(text, ensure_ascii=False)


def run_luau(executable):
    mock = (ROOT / 'scripts/tests/vfx-engine-mock.luau').read_text(encoding='utf-8')
    chunks = [mock]
    modules = {
        'Enums': 'src/ReplicatedStorage/Shared/Enums.luau',
        'ProjectileEnums': 'src/ReplicatedStorage/Shared/ProjectileEnums.luau',
        'CsvParser': 'src/ReplicatedStorage/Shared/CsvParser.luau',
        'DataLoader': 'src/ReplicatedStorage/Shared/DataLoader.luau',
        'VFXData': 'src/ReplicatedStorage/Shared/Data/VFXData.luau',
        'CombatVFXUtil': 'src/ReplicatedStorage/Shared/Util/CombatVFXUtil.luau',
        'UnitFlashVFX': 'src/ReplicatedStorage/Shared/Util/UnitFlashVFX.luau',
        'VFXTest': 'src/ReplicatedStorage/Shared/Tests/VFXTest.luau',
        'StatusEffectService': 'src/ServerScriptService/Services/StatusEffectService.luau',
        'AuraEffectController': 'src/ReplicatedStorage/Controllers/AuraEffectController.luau',
    }
    for name, path in modules.items():
        chunks.append(f'sources[{quoted(name)}] = {quoted((ROOT / path).read_text(encoding="utf-8"))}')
    for path in sorted(TABLE.glob('*Sheet.txt')):
        chunks.append(f'sheets[{quoted(path.stem)}] = {quoted(path.read_text(encoding="utf-8-sig"))}')
    chunks.append((ROOT / 'scripts/tests/vfx-runtime-checks.luau').read_text(encoding='utf-8'))
    with tempfile.TemporaryDirectory(prefix='ghost-rush-vfx-tests-') as directory:
        runner = Path(directory) / 'runner.luau'
        runner.write_text('\n'.join(chunks), encoding='utf-8')
        subprocess.run([executable, str(runner)], check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--luau')
    args = parser.parse_args()
    validate_sheets()
    if args.luau:
        run_luau(args.luau)
