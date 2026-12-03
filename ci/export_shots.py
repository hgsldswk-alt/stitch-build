'''Copy named XCTest screenshots from an xcresult bundle.'''
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ('en', 'zh-Hans', 'zh-Hant', 'ja')
SCENES = ('01-home', '02-result', '03-seam', '04-mosaic', '05-paywall')
PAID = 'paid-01-paywall'
EXPECTED = {f'store-{lang}-{scene}' for lang in LANGUAGES for scene in SCENES} | {PAID}
PATTERN = re.compile(r'(?:store-(?:en|zh-Hans|zh-Hant|ja)-\d\d-[a-z]+|paid-\d{2}-[a-z-]+)(?=[_.\s]|$)')
PNG = b'\x89PNG\r\n\x1a\n'


def export_manifest(source, destination):
    manifest = json.loads((source / 'manifest.json').read_text(encoding='utf-8'))
    paths = {}
    extras = {}
    for test in manifest:
        for attachment in test.get('attachments', []):
            match = PATTERN.search(attachment.get('suggestedHumanReadableName', ''))
            if not match:
                continue
            if match[0] not in EXPECTED:
                if match[0].startswith('paid-') and Path(attachment['exportedFileName']).name == attachment['exportedFileName']:
                    extras[match[0]] = source / attachment['exportedFileName']
                continue
            shot = match[0]
            if shot in paths:
                raise ValueError(f'Duplicate screenshot: {shot}')
            name = attachment['exportedFileName']
            if Path(name).name != name:
                raise ValueError(f'Invalid attachment path: {name}')
            file = source / name
            with file.open('rb') as stream:
                if stream.read(8) != PNG:
                    raise ValueError(f'Invalid PNG: {shot}')
            paths[shot] = file
    if missing := EXPECTED - paths.keys():
        raise ValueError('Missing screenshots: ' + ', '.join(sorted(missing)))
    for lang in LANGUAGES:
        folder = destination / lang
        folder.mkdir(parents=True, exist_ok=True)
        for number, scene in enumerate(SCENES, 1):
            shutil.copy2(paths[f'store-{lang}-{scene}'], folder / f'{number}-{scene}.png')
    shutil.copy2(paths[PAID], destination / 'en' / f'{PAID}.png')
    for shot, file in extras.items():
        shutil.copy2(file, destination / 'en' / f'{shot}.png')
    return len(paths)


if __name__ == '__main__':
    if len(sys.argv) not in (2, 3):
        sys.exit('Usage: export_shots.py <StitchUI.xcresult> [destination]')
    destination = Path(sys.argv[2]) if len(sys.argv) == 3 else ROOT / '上架资料' / '截图'
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', sys.argv[1],
                        '--output-path', folder], check=True)
        count = export_manifest(Path(folder), destination)
    print(f'Exported {count} screenshots to {destination}')
