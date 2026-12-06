"""Offline Android SDK build. No Gradle daemon, remote plugin or runtime library."""
from pathlib import Path
import hashlib, json, os, shutil, subprocess, sys, zipfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent
SDK = Path(os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or str(Path(os.environ.get('LOCALAPPDATA', '.')) / 'Android/Sdk'))
JDK = Path(os.environ.get('JAVA_HOME', r'C:\Program Files\Eclipse Adoptium\jdk-17.0.20.8-hotspot')) / 'bin'
BT = SDK/'build-tools/36.0.0'
NDK = SDK/'ndk/27.2.12479018/toolchains/llvm/prebuilt/windows-x86_64'
BUILD = ROOT/'build'
DIST = ROOT/'dist'
VERSION = ET.parse(ROOT/'app/AndroidManifest.xml').getroot().attrib['{http://schemas.android.com/apk/res/android}versionName']
for p in (BUILD, DIST, BUILD/'classes', BUILD/'dex', BUILD/'generated', BUILD/'assets/backend', ROOT/'signing'):
    p.mkdir(parents=True, exist_ok=True)

def run(args):
    subprocess.run([str(a) for a in args], check=True)

def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

def build():
    # Remove compiler outputs only, so deleted UI classes cannot survive in DEX.
    for folder in ('classes','dex','generated'):
        for p in (BUILD/folder).rglob('*'):
            if p.is_file(): p.unlink()
    run([NDK/'bin/clang.exe','--target=aarch64-linux-android29','--sysroot='+str(NDK/'sysroot'),
         '-std=c11','-Oz','-Wall','-Wextra','-Werror','-fstack-protector-strong','-D_FORTIFY_SOURCE=2',
         '-fPIE','-pie','-Wl,-z,relro,-z,now','-Wl,-z,max-page-size=16384',
         ROOT/'native/guardd.c','-o',BUILD/'assets/backend/guardd'])
    run([NDK/'bin/llvm-strip.exe',BUILD/'assets/backend/guardd'])
    for p in (ROOT/'backend').iterdir():
        if p.is_file():
            (BUILD/'assets/backend'/p.name).write_bytes(p.read_bytes().replace(b'\r\n',b'\n'))
    source = ROOT.parent/'module-apk-feasibility-20261206'
    manifest = []
    for name in ('zz-vivo-privacy-guard','zz-vivo-update-pause','zz-iqoo-scan-guard'):
        for p in sorted((source/name).glob('*')):
            if p.suffix=='.sh' or p.name=='module.prop':
                manifest.append(f'{digest(p)}  {name}/{p.name}')
                fixture=ROOT/'tests/fixtures/legacy'/name/p.name
                fixture.parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(p,fixture)
    # Source package includes this manifest so building elsewhere stays possible.
    target = ROOT/'backend/legacy-hashes.txt'
    if manifest: target.write_bytes(('\n'.join(manifest)+'\n').encode('ascii'))
    if not target.exists(): raise RuntimeError('Legacy source manifest missing')
    shutil.copyfile(target,BUILD/'assets/backend/legacy-hashes.txt')
    payload = BUILD/'assets/backend'
    hashes = [f'{digest(p)}  {p.name}' for p in sorted(payload.iterdir()) if p.name!='payload.sha256']
    (payload/'payload.sha256').write_bytes(('\n'.join(hashes)+'\n').encode('ascii'))
    android = SDK/'platforms/android-36/android.jar'
    run([BT/'aapt2.exe','compile','--dir',ROOT/'app/res','-o',BUILD/'resources.zip'])
    run([BT/'aapt2.exe','link','-o',BUILD/'base.apk','--manifest',ROOT/'app/AndroidManifest.xml',
         '-I',android,'--java',BUILD/'generated','-A',BUILD/'assets',BUILD/'resources.zip'])
    sources = sorted((ROOT/'app/src').rglob('*.java')) + sorted((BUILD/'generated').rglob('*.java'))
    run([JDK/'javac.exe','-encoding','UTF-8','-source','8','-target','8','-Xlint:unchecked','-classpath',android,'-d',BUILD/'classes',*sources])
    run([JDK/'java.exe','-cp',BT/'lib/d8.jar','com.android.tools.r8.D8','--release','--min-api','29','--lib',android,'--output',BUILD/'dex',*sorted((BUILD/'classes').rglob('*.class'))])
    # Repack AAPT output so local and central ZIP headers are consistent.
    with zipfile.ZipFile(BUILD/'base.apk') as base, zipfile.ZipFile(BUILD/'unsigned.apk','w',zipfile.ZIP_DEFLATED) as z:
        for item in base.infolist():
            z.writestr(item.filename,base.read(item.filename),compress_type=zipfile.ZIP_STORED if item.filename=='resources.arsc' else zipfile.ZIP_DEFLATED)
        for p in sorted((BUILD/'dex').glob('*.dex')): z.write(p,p.name)
    run([BT/'zipalign.exe','-f','-P','16','4',BUILD/'unsigned.apk',BUILD/'aligned.apk'])
    keystore = ROOT/'signing/vivo-guard.p12'
    password_file = ROOT/'signing/password.txt'
    if not keystore.exists():
        import secrets
        password_file.write_text(secrets.token_urlsafe(32),encoding='ascii')
        run([JDK/'keytool.exe','-genkeypair','-keystore',keystore,'-storetype','PKCS12','-alias','vivo-guard',
             '-storepass:file',password_file,'-keypass:file',password_file,'-keyalg','RSA','-keysize','3072',
             '-validity','10000','-dname','CN=Vivo Guard Local, OU=Local Development, O=Local, C=CN'])
    apk = DIST/f'vivo-guard-toolbox-{VERSION}.apk'
    run([JDK/'java.exe','-jar',BT/'lib/apksigner.jar','sign','--ks',keystore,'--ks-key-alias','vivo-guard',
         '--ks-pass','file:'+str(password_file),'--out',apk,BUILD/'aligned.apk'])
    result = subprocess.run([str(JDK/'java.exe'),'-jar',str(BT/'lib/apksigner.jar'),'verify','--verbose','--print-certs',str(apk)],capture_output=True,text=True,check=True)
    (DIST/'signature-verification.txt').write_text(result.stdout,encoding='utf8')
    print(result.stdout)
    run([BT/'zipalign.exe','-c','-P','16','4',apk])
    for p in (apk,): p.with_suffix(p.suffix+'.sha256').write_text(digest(p)+'  '+p.name+'\n',encoding='ascii')
    manifest = {'version':VERSION,'apk':apk.name,'sha256':digest(apk),'bytes':apk.stat().st_size,
                'backend_payload_sha256':digest(payload/'payload.sha256'),
                'device_validation':'Pending validation of this APK build',
                'network_compatibility':'See device-validation evidence for backend migration; not re-tested by building the APK',
                'cpu_seconds_per_hour':'Not measured'}
    manifest['offline_tests']={}
    for name in ('results.json','native-results.json','ui-state-results.json'):
        report=ROOT/'tests'/name
        if report.exists():manifest['offline_tests'][name]=json.loads(report.read_text(encoding='utf8'))
    (DIST/'build-manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf8')
    package_sources()
    print(json.dumps(manifest,ensure_ascii=False,indent=2))

def package_sources():
    archive = DIST/f'vivo-guard-toolbox-{VERSION}-source.zip'
    with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
        for folder in ('app','backend','native','tests','docs'):
            for p in sorted((ROOT/folder).rglob('*')):
                if p.is_file() and '__pycache__' not in p.parts and not (p.parent == ROOT/'tests' and (p.name == 'results.json' or p.name.endswith('-results.json'))):
                    z.write(p,p.relative_to(ROOT).as_posix())
        for name in ('README.md','CHANGELOG.md','build.py','.gitignore','.gitattributes'):
            z.write(ROOT/name,name)
    archive.with_suffix('.zip.sha256').write_text(digest(archive)+'  '+archive.name+'\n',encoding='ascii')

if __name__=='__main__': build()
