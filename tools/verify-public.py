import hashlib
import json
import plistlib
import struct
import subprocess
import sys
from pathlib import Path


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def verify(app):
    contents = app / 'Contents'
    resources = contents / 'Resources'
    require(app.name == 'Perch.app', 'Expected Perch.app')
    require({p.name for p in contents.iterdir()} == {'Info.plist', 'MacOS', 'Resources', '_CodeSignature'},
            'Unexpected app bundle directory')
    require({p.name for p in (contents / 'MacOS').iterdir()} == {'GPTDragon'}, 'Unexpected entry under MacOS')
    require({p.name for p in resources.iterdir()} == {
        'AppIcon.icns', 'LICENSE.txt', 'NoticeSounds', 'Perch-角色包导入教程.md', 'PerchGlow'
    }, 'Unexpected public resources')
    require(not any(p.is_symlink() for p in app.rglob('*')), 'Public bundle contains a symlink')

    metadata = plistlib.loads((contents / 'Info.plist').read_bytes())
    require(metadata.get('PerchPublicBuild') is True and metadata.get('CFBundleIdentifier') == 'local.codex.perch',
            'The app does not use the public profile')
    require(metadata.get('GPTDragonNativeApprovalTrial') is True and 'GPTDragonPermissionHookEnabled' not in metadata,
            'Unexpected approval setup')
    require('PerchSupportURL' not in metadata, 'The first release must hide the support entry')
    require((resources / 'AppIcon.icns').read_bytes().startswith(b'icns'), 'Invalid public icon')

    glow = resources / 'PerchGlow'
    manifest = json.loads((glow / 'manifest.json').read_bytes())
    actions = {'idle', 'work', 'blocked', 'wait', 'complete', 'greet', 'lift', 'sing', 'left', 'right'}
    require(manifest['id'] == 'perch-glow' and manifest['license'] == 'MIT' and set(manifest['actions']) == actions,
            'Invalid public mascot manifest')
    require({p.name for p in glow.iterdir()} == actions | {'manifest.json', 'preview.png'}, 'Unexpected mascot files')
    frames = 0
    for action, clip in manifest['actions'].items():
        require(1 <= clip['frames'] <= 240 and 1 <= clip['fps'] <= 30, f'Invalid timing in {action}')
        expected = {f'{index:03}.png' for index in range(clip['frames'])}
        directory = glow / action
        require({p.name for p in directory.iterdir()} == expected, f'Missing or extra frame in {action}')
        for path in directory.iterdir():
            with path.open('rb') as png:
                header = png.read(26)
            require(header[:8] == b'\x89PNG\r\n\x1a\n' and struct.unpack('>II', header[16:24]) == (384, 416)
                    and header[25] in (4, 6), f'Unexpected dimensions or alpha in {path.name}')
        frames += len(expected)

    sounds = {'approval', 'complete', 'question', 'quota-critical', 'quota-low', 'quota-reset'}
    require({p.name for p in (resources / 'NoticeSounds').iterdir()} == {f'{name}.wav' for name in sounds},
            'Unexpected sound assets')
    subprocess.run(['/usr/bin/codesign', '--verify', '--strict', str(app)], check=True)
    executable = str(contents / 'MacOS' / 'GPTDragon')
    archs = subprocess.check_output(['/usr/bin/lipo', '-archs', executable], text=True).split()
    require(archs == ['arm64'], f'Unexpected architectures {archs}')
    print(f"Perch {metadata['CFBundleShortVersionString']} · arm64 · {len(actions)} actions · {frames} alpha PNG frames · {len(sounds)} sounds")


if __name__ == '__main__':
    verify(Path(sys.argv[1]).resolve(strict=True))
    if len(sys.argv) > 2:
        for name in sys.argv[2:]:
            path = Path(name)
            with path.open('rb') as f:
                digest = hashlib.sha256()
                for chunk in iter(lambda: f.read(1 << 20), b''):
                    digest.update(chunk)
            print(f'{digest.hexdigest()}  {path.name}')
