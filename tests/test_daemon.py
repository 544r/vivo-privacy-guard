#!/usr/bin/env python3
import json, os, shutil, subprocess, tempfile, time, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]

class DaemonTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp=tempfile.TemporaryDirectory(prefix='vg-native-');cls.binary=Path(cls.tmp.name)/'guardd'
        subprocess.run(['cc','-std=c11','-DVG_TEST','-Wall','-Wextra','-Werror','-O2',str(ROOT/'native/guardd.c'),'-o',str(cls.binary)],check=True)
    @classmethod
    def tearDownClass(cls):cls.tmp.cleanup()
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(prefix='vg-native-run-');self.base=Path(self.temp.name);self.base.chmod(0o700)
        shutil.copyfile(self.binary,self.base/'guardd');(self.base/'guardd').chmod(0o700)
        self.env=dict(os.environ,VG_TEST_BASE=str(self.base))
        (self.base/'config.conf').write_text('UPDATE_PAUSE=1\n')
        (self.base/'active').touch()
        (self.base/'backend.sh').write_text('''#!/bin/sh
case "$1" in
 update-tick) echo tick >> "$VG_TEST_BASE/ticks";;
 pause) echo started > "$VG_TEST_BASE/started"; sleep 30;;
 args) shift; printf '%s\\n' "$@";;
esac
''')
    def tearDown(self):self.call('stop');self.temp.cleanup()
    def call(self,*args):return subprocess.run([str(self.base/'guardd'),*args],env=self.env,text=True,capture_output=True,timeout=20)
    def wait_tick(self,count):
        end=time.monotonic()+5
        while time.monotonic()<end:
            p=self.base/'ticks'
            if p.exists() and len(p.read_text().splitlines())>=count:return
            time.sleep(.05)
        self.fail('daemon did not execute')
    def test_detached_singleton_wake_stop(self):
        self.assertEqual(self.call('start').returncode,0)
        time.sleep(.15);self.assertFalse((self.base/'ticks').exists(),'start must not duplicate the full apply')
        self.call('wake');self.wait_tick(1)
        status=self.call('status').stdout;self.assertIn('DAEMON=running',status)
        self.assertEqual(self.call('start').returncode,0);self.assertEqual(self.call('status').stdout,status)
        self.call('wake');self.wait_tick(2)
        self.assertEqual(self.call('stop').returncode,0);self.assertIn('DAEMON=stopped',self.call('status').stdout)
    def test_updates_off_does_not_start_daemon(self):
        (self.base/'config.conf').write_text('UPDATE_PAUSE=0\n')
        self.assertEqual(self.call('sync').returncode,0)
        self.assertEqual(self.call('start').returncode,0)
        self.assertIn('DAEMON=stopped',self.call('status').stdout)
        self.assertFalse((self.base/'ticks').exists())
    def test_disabling_updates_stops_existing_daemon(self):
        self.assertEqual(self.call('sync').returncode,0)
        self.assertIn('DAEMON=running',self.call('status').stdout)
        (self.base/'config.conf').write_text('UPDATE_PAUSE=0\n')
        self.assertEqual(self.call('sync').returncode,0)
        self.assertIn('DAEMON=stopped',self.call('status').stdout)
        self.assertFalse((self.base/'ticks').exists())
    def test_timer_runs_only_updater(self):
        self.env['VG_TEST_INTERVAL']='1'
        self.assertEqual(self.call('start').returncode,0);self.wait_tick(1)
        self.call('stop');self.assertGreaterEqual(len((self.base/'ticks').read_text().splitlines()),1)
    def test_install_uses_lock_and_passes_stage_without_shell_expansion(self):
        stage=self.base/('update-'+'a'*32);stage.mkdir(mode=0o700)
        script=stage/'install.sh';script.write_text('printf "%s" "$1" > "$VG_TEST_BASE/installed-stage"\n');script.chmod(0o600)
        self.assertEqual(self.call('install',str(stage)).returncode,0)
        self.assertEqual((self.base/'installed-stage').read_text(),str(stage))
        self.assertEqual(self.call('install',str(stage/'..')).returncode,64)
        stage.chmod(0o755)
        self.assertEqual(self.call('install',str(stage)).returncode,77)
    def test_timeout_is_bounded(self):
        start=time.monotonic();p=self.call('exec','pause')
        self.assertEqual(p.returncode,124);self.assertLess(time.monotonic()-start,8)
    def test_no_shell_interpolation_of_arguments(self):
        value='$(touch '+str(self.base/'unexpected')+')'
        p=self.call('exec','args',value)
        self.assertEqual(p.returncode,0);self.assertIn(value,p.stdout);self.assertFalse((self.base/'unexpected').exists())
    def test_inactive_backend_does_not_remain_running(self):
        (self.base/'active').unlink();self.call('start');time.sleep(.15)
        self.assertIn('DAEMON=stopped',self.call('status').stdout)
    def test_unsafe_directory_permissions_rejected(self):
        self.base.chmod(0o777)
        self.assertEqual(self.call('exec','args','hello').returncode,77)
        self.base.chmod(0o700)

if __name__=='__main__':
    r=unittest.TextTestRunner(verbosity=2).run(unittest.defaultTestLoader.loadTestsFromTestCase(DaemonTests))
    (ROOT/'tests/native-results.json').write_text(json.dumps({'tests':r.testsRun,'passed':r.wasSuccessful(),'scope':'Linux process lifecycle, not Android cgroup/force-stop validation'},indent=2)+'\n')
    raise SystemExit(0 if r.wasSuccessful() else 1)
