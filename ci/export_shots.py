"""Export VideoMerge's four-language XCTest screenshots from a result bundle."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

LANGUAGES = ('en', 'zh-Hans', 'zh-Hant', 'ja')
SCENES = ('01-home', '02-editor', '03-transitions', '04-result', '05-code')
EXPECTED = {f'store-{lang}-{scene}' for lang in LANGUAGES for scene in SCENES}
STORE_DESTINATION = Path(__file__).resolve().parents[1] / '上架资料' / '截图'
SHOT = re.compile(r'store-(?:en|zh-Hans|zh-Hant|ja)-\d\d-[a-z0-9-]+(?=[_.\s]|$)')
PNG = b'\x89PNG\r\n\x1a\n'


def export_manifest(source, destination, store_destination=None):
    manifest = json.loads((source / 'manifest.json').read_text(encoding='utf-8'))
    files = {}
    for test in manifest:
        for attachment in test.get('attachments', []):
            if attachment.get('isAssociatedWithFailure'):
                continue
            match = SHOT.search(attachment.get('suggestedHumanReadableName', ''))
            if not match or match.group() not in EXPECTED:
                continue
            shot = match.group()
            if shot in files:
                raise ValueError(f'Duplicate XCTest attachment: {shot}')
            name = attachment['exportedFileName']
            if Path(name).name != name:
                raise ValueError(f'Invalid attachment path: {name}')
            file = source / name
            with file.open('rb') as stream:
                if stream.read(len(PNG)) != PNG:
                    raise ValueError(f'Expected PNG in attachment: {shot}')
            files[shot] = file
    if missing := EXPECTED - files.keys():
        raise ValueError('Missing XCTest attachments: ' + ', '.join(sorted(missing)))
    destination.mkdir(parents=True, exist_ok=True)
    for name, file in files.items():
        shutil.copy2(file, destination / (name + '.png'))
    if store_destination is not None:
        for lang in LANGUAGES:
            lang_dir = store_destination / lang
            lang_dir.mkdir(parents=True, exist_ok=True)
            for index, scene in enumerate(SCENES, 1):
                shutil.copy2(files[f'store-{lang}-{scene}'], lang_dir / f'{index}-{scene}.png')
    return set(files)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit('Usage: export_shots.py <flow.xcresult> <output-directory>')
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', sys.argv[1],
                        '--output-path', folder], check=True)
        names = export_manifest(Path(folder), Path(sys.argv[2]), STORE_DESTINATION)
    print(f'Exported {len(names)} named screenshots')
