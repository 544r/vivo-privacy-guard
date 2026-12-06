from pathlib import Path
import json,os,subprocess
ROOT=Path(__file__).resolve().parents[1]
JDK=Path(os.environ.get('JAVA_HOME',r'C:\Program Files\Eclipse Adoptium\jdk-17.0.20.8-hotspot'))/'bin'
out=ROOT/'build/ui-state-test';out.mkdir(parents=True,exist_ok=True)
subprocess.run([str(JDK/'javac.exe'),'-encoding','UTF-8','-d',str(out),str(ROOT/'app/src/cn/local/vivoguard/GuardState.java'),str(ROOT/'tests/GuardStateTest.java')],check=True)
subprocess.run([str(JDK/'java.exe'),'-cp',str(out),'cn.local.vivoguard.GuardStateTest'],check=True)
(ROOT/'tests/ui-state-results.json').write_text(json.dumps({'passed':True,'scope':'Preservation and readback of settings for automatic apply; no Android UI simulation'},indent=2)+'\n',encoding='utf8')
