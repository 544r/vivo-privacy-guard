"""Validate the distributable, including two Android install-time constraints."""
from pathlib import Path
import hashlib,json,re,struct,subprocess,zipfile
import xml.etree.ElementTree as ET
ROOT=Path(__file__).resolve().parents[1]
version=ET.parse(ROOT/'app/AndroidManifest.xml').getroot().attrib['{http://schemas.android.com/apk/res/android}versionName']
apk=ROOT/f'dist/vivo-guard-toolbox-{version}.apk'
with zipfile.ZipFile(apk) as z:
    names=z.namelist()
    assert len(names)==len(set(names)), 'Duplicate ZIP entries'
    assert 'classes.dex' in names
    res=z.getinfo('resources.arsc');assert res.compress_type==zipfile.ZIP_STORED,'Android R+ rejects compressed resources.arsc'
    data=apk.read_bytes();offset=res.header_offset
    name_len,extra_len=struct.unpack_from('<HH',data,offset+26)
    assert (offset+30+name_len+extra_len)%4==0,'Resource table misaligned'
    assert not any('signing/' in n or 'password' in n or '/tests/' in n for n in names)
    for line in z.read('assets/backend/payload.sha256').decode().splitlines():
        expected,name=line.split();actual=hashlib.sha256(z.read('assets/backend/'+name)).hexdigest()
        assert expected==actual,name
    for p in (ROOT/'backend').iterdir():
        if p.is_file(): assert z.read('assets/backend/'+p.name)==p.read_bytes().replace(b'\r\n',b'\n'),'Stale backend: '+p.name
    config=z.read('assets/backend/default.conf').decode()
    assert 'UPDATE_PAUSE=0\n' in config
    for n in names:
        if n.endswith(('.sh','.conf','.txt')) and n.startswith('assets/backend/'):
            assert b'\r' not in z.read(n), 'CRLF in shell asset '+n
    binary=z.read('assets/backend/guardd');assert binary[:4]==b'\x7fELF'
    assert int.from_bytes(binary[18:20],'little')==183,'Expected ARM64'
manifest=(ROOT/'app/AndroidManifest.xml').read_text(encoding='utf8')
assert 'uses-permission' not in manifest and 'VpnService' not in manifest
ui=(ROOT/'app/src/cn/local/vivoguard/MainActivity.java').read_text(encoding='utf8')
for line in config.splitlines():assert '"'+line.split('=')[0]+'"' in ui, 'Missing UI control '+line
archive=ROOT/f'dist/vivo-guard-toolbox-{version}-source.zip'
with zipfile.ZipFile(archive) as z:assert not any('signing/' in name or name.endswith('.p12') for name in z.namelist())
print('PASS APK assets, ARM64 binary, private key exclusion, UI key coverage, resource alignment and uncompressed table')
(ROOT/'tests/artifact-results.json').write_text(json.dumps({'passed':True,'apk_sha256':hashlib.sha256(apk.read_bytes()).hexdigest(),'scope':'APK structure and payload integrity; not installation/runtime on Android'},indent=2)+'\n')
