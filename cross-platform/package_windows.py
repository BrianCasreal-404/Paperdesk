from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import json, sys, hashlib

src = Path(sys.argv[1])
checksums = json.loads(Path('node_modules/electron/checksums.json').read_text())
assert hashlib.sha256(src.read_bytes()).hexdigest() == checksums[src.name]
root = 'Paperdesk/'
app = root + 'resources/app/'
out = Path('Paperdesk-Windows-x64.zip')
with ZipFile(src) as base, ZipFile(out, 'w', compression=ZIP_DEFLATED, compresslevel=3) as archive:
    for item in base.namelist():
        if item == 'resources/default_app.asar':
            continue
        target = 'Paperdesk.exe' if item == 'electron.exe' else item
        archive.writestr(root + target, base.read(item))
    archive.writestr(app + 'package.json', json.dumps(dict(name='paperdesk',productName='Paperdesk',version='2.1.0',main='desktop.cjs')))
    for item in ['desktop.cjs','Paperdesk.html','icon.png']:
        archive.write(item,app+item)
    archive.write('README.md',root+'README.txt')
with ZipFile(out) as z:
    assert z.testzip() is None
    assert z.read(root+'Paperdesk.exe')[:2] == b'MZ'
    assert z.read(app+'Paperdesk.html') == Path('Paperdesk.html').read_bytes()
    assert z.read(app+'desktop.cjs') == Path('desktop.cjs').read_bytes()
print(out, out.stat().st_size, hashlib.sha256(out.read_bytes()).hexdigest())
