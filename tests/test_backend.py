#!/usr/bin/env python3
import hashlib, json, os, shutil, subprocess, tempfile, time, unittest
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
KEYS=[line.split('=')[0] for line in (ROOT/'backend/default.conf').read_text().splitlines()]
IQOO='com.iqoo.secure/com.iqoo.secure.vaf.service.AntiFraudDetectService'
SCAN='com.iqoo.secure/com.iqoo.secure.virusscan.receiver.ScanActionReceiver'
PHONE='com.vivo.safecenter/com.vivo.safecenter.antiphonefraud.AntiPhoneFraudService'
BASE_MODEL={
    'uids':{'com.bbk.cloud':10090,'com.bbk.iqoo.logsystem':10124,'com.bbk.updater':10201,'com.vivo.cota':10202,'com.iqoo.secure':10203,'com.vivo.safecenter':10204},
    'components':{},'settings':{},'calls':[],'plans':[],
    'fw':{fam:{table:{'OUTPUT':['-A OUTPUT -j ASTERISK_TPROXY_OUTPUT'],'ASTERISK_TPROXY_OUTPUT':['-A ASTERISK_TPROXY_OUTPUT -j RETURN']} for table in ('filter','mangle')} for fam in ('iptables','ip6tables')}
}
class BackendTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='vg-test-');self.top=Path(self.tmp.name)
        self.base=self.top/'backend';shutil.copytree(ROOT/'backend',self.base);self.base.chmod(0o700)
        self.state=self.base/'state';self.state.mkdir();self.run_dir=self.base/'run';self.run_dir.mkdir()
        self.mods=self.top/'modules';self.mods.mkdir();self.service=self.top/'service.d';self.service.mkdir()
        self.bin=self.top/'bin';self.bin.mkdir()
        for name in ('iptables','ip6tables','iptables-restore','ip6tables-restore','pm','dumpsys','settings','ps'):(self.bin/name).symlink_to(ROOT/'tests/mock_system.py')
        self.env=dict(os.environ,VG_MODEL=str(self.top),VG_TEST_BASE=str(self.base),PATH=str(self.bin)+':'+os.environ['PATH'])
        self.put_model(json.loads(json.dumps(BASE_MODEL)))
        for name in ('backend.sh','migration.sh'):
            p=self.base/name;s=p.read_text().replace('BASE=/data/adb/vivo_guard_toolbox',f'BASE={self.base}').replace('MODS=/data/adb/modules',f'MODS={self.mods}').replace('SERVICE=/data/adb/service.d',f'SERVICE={self.service}').replace('[ "$(id -u)" = 0 ] || exit 77',':').replace('/system/bin/sh','/bin/sh');p.write_text(s)
        (self.base/'guardd').write_text('#!/bin/sh\nprintf "%s\\n" "$1" >> "$VG_TEST_BASE/guardd-calls"\ncase "$1" in status) echo DAEMON=stopped;; *) :;; esac\n');(self.base/'guardd').chmod(0o700)
        self.conf=dict(line.split('=',1) for line in (self.base/'default.conf').read_text().splitlines())
        self.save_conf()
    def tearDown(self):self.tmp.cleanup()
    def model(self):return json.loads((self.top/'model.json').read_text())
    def put_model(self,m):(self.top/'model.json').write_text(json.dumps(m))
    def save_conf(self):(self.base/'config.conf').write_text(''.join(k+'='+v+'\n' for k,v in self.conf.items()))
    def sh(self,script,ok=True):
        prefix=f'BASE={self.base};STATE={self.state};RUN={self.run_dir};MODS={self.mods};SERVICE={self.service};. "$BASE/lib.sh";. "$BASE/migration.sh";load_config || exit;'
        p=subprocess.run(['sh','-c',prefix+script],env=self.env,text=True,capture_output=True,timeout=30)
        if ok:self.assertEqual(p.returncode,0,p.stdout+p.stderr)
        return p
    def cli(self,*args,ok=True):
        p=subprocess.run(['sh',str(self.base/'backend.sh'),*args],env=self.env,text=True,capture_output=True,timeout=30)
        if ok:self.assertEqual(p.returncode,0,p.stdout+p.stderr)
        return p
    def legacy(self):
        source=ROOT/'tests/fixtures/legacy'
        if not source.is_dir():source=ROOT.parent/'module-apk-feasibility-20261206'
        for name in ('zz-vivo-privacy-guard','zz-vivo-update-pause','zz-iqoo-scan-guard'):
            shutil.copytree(source/name,self.mods/name)
        p=self.mods/'zz-vivo-privacy-guard'
        (p/'config.conf').write_text(''.join(k+'=1\n' for k in KEYS[:16]));(p/'state').mkdir();(p/'state/iqoo.baseline').write_text('enabled tracked\n')
        (self.mods/'zz-vivo-update-pause/pause.conf').write_text('0\n')
        (self.mods/'zz-iqoo-scan-guard/config.conf').write_text('DISABLE_SCAN=1\nDISABLE_SCAN_UI=0\nDISABLE_PUSH=0\n')
    def test_injection_duplicate_missing_rejected(self):
        for bad in ('MASTER_ENABLE=$(touch '+str(self.top/'owned')+')\n','MASTER_ENABLE=1\nMASTER_ENABLE=0\n','MASTER_ENABLE=1\n'):
            (self.base/'config.conf').write_text(bad);self.assertNotEqual(self.sh('emit_config',False).returncode,0)
        self.assertFalse((self.top/'owned').exists())
    def test_import_preserves_update_off_and_scan_choices(self):
        self.legacy();p=self.sh('import_config && emit_config')
        self.assertIn('UPDATE_PAUSE=0',p.stdout);self.assertIn('SCAN_ENABLE=1',p.stdout);self.assertIn('DISABLE_SCAN_UI=0',p.stdout)
    def test_uid_shared_and_system_refused(self):
        for uid,extra in ((1000,False),(10090,True)):
            m=self.model();m['uids']['com.bbk.cloud']=uid
            if extra:m['uids']['other.pkg']=uid
            self.put_model(m)
            (self.run_dir/'packages').unlink(missing_ok=True)
            self.assertNotEqual(self.sh('uid_of com.bbk.cloud',False).returncode,0)
    def test_component_baseline_and_external_change(self):
        self.conf['MASTER_ENABLE']='1';self.save_conf();m=self.model();m['components'][IQOO]='enabled';m['components'][PHONE]='disabled';self.put_model(m)
        self.sh('components_apply');self.assertEqual(self.model()['components'][IQOO],'disabled')
        self.conf['MASTER_ENABLE']='0';self.save_conf()
        self.sh('components_apply');self.assertEqual(self.model()['components'][IQOO],'enabled');self.assertEqual(self.model()['components'][PHONE],'disabled')
        self.conf['MASTER_ENABLE']='1';self.save_conf();self.sh('components_apply')
        m=self.model();m['components'][IQOO]='default';self.put_model(m)
        for f in self.run_dir.glob('package.*'):f.unlink()
        self.conf['MASTER_ENABLE']='0';self.save_conf();self.sh('components_apply')
        self.assertEqual(self.model()['components'][IQOO],'default')
    def test_failed_component_keeps_restore_record(self):
        self.conf['MASTER_ENABLE']='1';self.save_conf();self.sh('components_apply')
        m=self.model();m['deny_component']=IQOO;self.put_model(m)
        self.conf['MASTER_ENABLE']='0';self.save_conf();self.assertNotEqual(self.sh('components_apply',False).returncode,0)
        self.assertTrue((self.state/'iqoo.baseline').exists())
    def test_settings_null_restore_and_external_change(self):
        self.conf['UPDATE_PAUSE']='1';self.save_conf();self.sh('settings_apply')
        m=self.model();m['settings']['global:ota_disable_automatic_update']='0';self.put_model(m)
        self.conf['UPDATE_PAUSE']='0';self.save_conf();self.sh('settings_apply')
        self.assertEqual(self.model()['settings'],{'global:ota_disable_automatic_update':'0'})
    def test_firewall_preserves_proxy_idempotent_restore(self):
        self.conf['MASTER_ENABLE']='1';self.conf['UPDATE_PAUSE']='1';self.save_conf();self.sh('fw_apply && fw_check')
        first=len([p for p in self.model()['plans'] if not p['test']]);self.assertEqual(first,4)
        self.sh('fw_apply && fw_check');self.assertEqual(len([p for p in self.model()['plans'] if not p['test']]),first)
        self.conf['MASTER_ENABLE']='0';self.conf['UPDATE_PAUSE']='0';self.save_conf();self.sh('fw_apply && fw_check')
        self.assertEqual(self.model()['fw'],BASE_MODEL['fw'])
    def test_partial_commit_rolls_back_only_owned_changes(self):
        self.conf['MASTER_ENABLE']='1';self.save_conf();m=self.model();m['fail_commit']='iptables:mangle';self.put_model(m)
        self.assertNotEqual(self.sh('fw_apply',False).returncode,0)
        m=self.model();self.assertTrue(all(x['test'] for x in m['plans'][:4]))
        output=m['fw']['iptables']['filter']['OUTPUT'];self.assertIn('-A OUTPUT -j ASTERISK_NEW',output)
        self.assertEqual(m['fw']['iptables']['filter']['ASTERISK_TPROXY_OUTPUT'],BASE_MODEL['fw']['iptables']['filter']['ASTERISK_TPROXY_OUTPUT'])
        self.assertNotIn('VG_PRIV',m['fw']['iptables']['filter'])
    def test_foreign_chain_refused(self):
        m=self.model();m['fw']['iptables']['filter']['VG_PRIV']=[];self.put_model(m)
        self.assertNotEqual(self.sh('fw_apply',False).returncode,0)
        self.assertFalse(any(not p['test'] for p in self.model()['plans']))
    def test_full_migration_and_deactivate(self):
        self.legacy();m=self.model();m['components'][IQOO]='disabled';m['components'][SCAN]='disabled';self.put_model(m)
        req=self.base/('request-'+'a'*32+'.conf');req.write_text(self.sh('import_config && emit_config').stdout)
        self.cli('apply',str(req));self.assertTrue((self.base/'active').exists())
        self.assertFalse((self.mods/'zz-vivo-update-pause').exists());self.assertEqual((self.base/'legacy/zz-vivo-update-pause/pause.conf').read_text(),'0\n')
        self.assertTrue((self.service/'vivo-guard-toolbox.sh').exists())
        self.cli('deactivate');self.assertFalse((self.base/'active').exists());self.assertFalse((self.service/'vivo-guard-toolbox.sh').exists())
        self.assertEqual(self.model()['components'][IQOO],'enabled');self.assertEqual(self.model()['components'][SCAN],'default')
        self.assertEqual(self.model()['fw'],BASE_MODEL['fw'])
    def test_new_selection_does_not_erase_legacy_baseline(self):
        self.legacy();m=self.model();m['components'][SCAN]='disabled';self.put_model(m)
        self.conf['SCAN_ENABLE']='0';self.save_conf();self.sh('import_baselines && components_apply')
        self.assertEqual(self.model()['components'][SCAN],'default')
    def test_unsupported_legacy_version_refused_before_mutation(self):
        self.legacy();(self.mods/'zz-vivo-privacy-guard/lib.sh').write_text('# changed\n')
        req=self.base/('request-'+'b'*32+'.conf');req.write_text((self.base/'config.conf').read_text())
        self.assertNotEqual(self.cli('apply',str(req),ok=False).returncode,0)
        self.assertTrue((self.mods/'zz-vivo-privacy-guard').exists());self.assertFalse((self.base/'active').exists());self.assertFalse(self.model()['plans'])
    def test_legacy_update_on_not_silently_changed(self):
        self.legacy();(self.mods/'zz-vivo-update-pause/pause.conf').write_text('1\n')
        self.assertNotEqual(self.sh('verify_legacy',False).returncode,0)
        self.assertEqual((self.mods/'zz-vivo-update-pause/pause.conf').read_text(),'1\n')
    def test_status_is_observation_not_apply(self):
        (self.base/'active').touch();p=self.cli('status');self.assertIn('CHECK=ok',p.stdout)
        self.assertFalse(any(not p['test'] for p in self.model()['plans']))
        self.assertFalse(any(c[0]=='pm' and c[1]!='list' for c in self.model()['calls']))
        self.conf['MASTER_ENABLE']='1';self.save_conf();self.assertIn('CHECK=drift',self.cli('status').stdout)
    def test_corrupt_scan_config_fails_import(self):
        self.legacy();(self.mods/'zz-iqoo-scan-guard/config.conf').write_text('DISABLE_SCAN=1\n')
        self.assertNotEqual(self.sh('import_config',False).returncode,0)
    def test_status_discards_previous_read_cache(self):
        self.conf['MASTER_ENABLE']='1';self.save_conf();(self.base/'active').touch()
        self.cli('reconcile');self.assertIn('CHECK=ok',self.cli('status').stdout)
        m=self.model();m['components'][IQOO]='enabled';self.put_model(m)
        self.assertIn('CHECK=drift',self.cli('status').stdout)
    def enable_all(self):
        self.conf.update({key:'1' for key in self.conf});self.save_conf();(self.base/'active').touch();self.cli('repair')
        m=self.model();m['calls']=[];m['plans']=[];self.put_model(m)
    def test_status_batches_settings_and_remains_read_only(self):
        self.enable_all();before=self.model();out=self.cli('status').stdout
        self.assertIn('CHECK=ok',out)
        m=self.model();calls=m['calls']
        self.assertEqual([c for c in calls if c[0]=='settings'],[['settings','list','global'],['settings','list','system']])
        self.assertEqual(len(calls),9,calls)
        for key in ('fw','components','settings'):self.assertEqual(m[key],before[key])
        self.assertFalse(m['plans'])
    def test_parallel_checks_report_each_failed_layer(self):
        self.enable_all();m=self.model()
        m['components'][SCAN]='enabled';m['settings']['global:vivo_update_available']='1'
        m['fw']['iptables']['filter']['VG_PRIV']=[];self.put_model(m)
        out=self.cli('status').stdout
        for result in ('CHECK=drift','COMPONENTS=drift','SETTINGS=drift','FIREWALL=drift'):self.assertIn(result,out)
    def test_settings_snapshot_failure_or_missing_key_never_reports_success(self):
        self.enable_all();original=self.model()
        for mode in ('failed','missing','wrong','misleading-key'):
            m=json.loads(json.dumps(original))
            if mode=='failed':m['deny_settings_list']='system'
            elif mode=='missing':m['settings'].pop('system:bbk_update_notice')
            elif mode=='wrong':m['settings']['system:bbk_update_notice']='0'
            else:
                m['settings'].pop('system:bbk_update_notice');m['settings']['system:prefix_bbk_update_notice']='-1'
            self.put_model(m);out=self.cli('status').stdout
            self.assertIn('CHECK=drift',out,mode);self.assertIn('SETTINGS=drift',out,mode)
            self.assertIn('COMPONENTS=ok',out,mode);self.assertIn('FIREWALL=ok',out,mode)
    def test_ui_apply_returns_verified_state_without_second_full_check(self):
        self.enable_all();request=self.base/('request-'+'f'*32+'.conf')
        request.write_text((self.base/'config.conf').read_text().replace('SCAN_ENABLE=1','SCAN_ENABLE=0'))
        out=self.cli('ui','apply',str(request)).stdout
        for result in ('CHECK=ok','ACTIVE=1','SCAN_ENABLE=0','MASTER_ENABLE=1','UPDATE_PAUSE=1','BOOT=installed'):self.assertIn(result,out)
        calls=self.model()['calls']
        self.assertEqual(sum(c[0]=='pm' and c[1]=='list' for c in calls),1)
        self.assertEqual(sum(c[0] in ('iptables','ip6tables') for c in calls),12)
        self.assertEqual(sum(c[0:2]==['settings','list'] for c in calls),2)
        self.assertEqual(sum(c[0:2]==['settings','get'] for c in calls),6)
        self.assertEqual(self.model()['components'][SCAN],'default')
        # The next refresh must not reuse this transaction after outside drift.
        m=self.model();m['components'][IQOO]='enabled';m['settings']['global:vivo_update_available']='1';self.put_model(m)
        out=self.cli('status').stdout
        self.assertIn('CHECK=drift',out);self.assertIn('COMPONENTS=drift',out);self.assertIn('SETTINGS=drift',out)
    def test_ui_failure_does_not_return_a_success_snapshot(self):
        self.enable_all();m=self.model();m['settings']['global:vivo_update_available']='1'
        m['ignore_setting']='global:vivo_update_available';self.put_model(m)
        failed=self.cli('ui','repair',ok=False)
        self.assertNotEqual(failed.returncode,0);self.assertNotIn('CHECK=ok',failed.stdout)
        out=self.cli('status').stdout
        self.assertIn('CHECK=drift',out);self.assertIn('SETTINGS=drift',out)
        self.assertIn('UPDATE_PAUSE=1',out)
    def test_ui_deactivate_returns_inactive_state_after_restore(self):
        self.enable_all();out=self.cli('ui','deactivate').stdout
        for result in ('ACTIVE=0','CHECK=inactive','BOOT=absent','MASTER_ENABLE=0','UPDATE_PAUSE=0','SCAN_ENABLE=0'):self.assertIn(result,out)
        self.assertEqual(self.model()['fw'],BASE_MODEL['fw'])
        self.assertEqual(self.model()['settings'],{})
    def test_legacy_chain_cleanup_leaves_proxy_intact(self):
        self.legacy();m=self.model()
        for fam in m['fw'].values():
            for table in fam.values():
                table['PG_OUT']=['-A PG_OUT -p tcp -j DROP'];table['OUTPUT'].insert(0,'-A OUTPUT -j PG_OUT')
        self.put_model(m)
        req=self.base/('request-'+'c'*32+'.conf');req.write_text(self.sh('import_config && emit_config').stdout)
        self.cli('apply',str(req));self.assertIn('CHECK=ok',self.cli('status').stdout)
        for fam in self.model()['fw'].values():
            for table in fam.values():
                self.assertNotIn('PG_OUT',table);self.assertIn('-A OUTPUT -j ASTERISK_TPROXY_OUTPUT',table['OUTPUT'])
    def test_uid_reassignment_rebuilds_owned_rules(self):
        self.conf['MASTER_ENABLE']='1';self.save_conf();(self.base/'active').touch();self.cli('reconcile')
        m=self.model();m['uids']['com.bbk.cloud']=10999;self.put_model(m);self.cli('reconcile')
        rules='\n'.join(self.model()['fw']['iptables']['mangle']['VG_PRIV'])
        self.assertIn('--uid-owner 10999',rules);self.assertNotIn('--uid-owner 10090',rules)
    def test_rollback_without_archive_cannot_disable_current_config(self):
        self.conf['MASTER_ENABLE']='1';self.save_conf();(self.base/'active').touch()
        before=(self.base/'config.conf').read_text()
        self.assertNotEqual(self.cli('rollback',ok=False).returncode,0)
        self.assertEqual((self.base/'config.conf').read_text(),before)
        self.assertTrue((self.base/'active').exists())
    def test_periodic_pass_only_reads_six_update_settings(self):
        self.conf.update(MASTER_ENABLE='1',SCAN_ENABLE='1',UPDATE_PAUSE='1');self.save_conf()
        (self.base/'active').touch();self.cli('reconcile')
        m=self.model();m['calls']=[];m['plans']=[];self.put_model(m)
        before=(self.state/'last-time').read_bytes();self.cli('update-tick')
        calls=self.model()['calls'];self.assertEqual(len(calls),6)
        self.assertTrue(all(c[0:2]==['settings','get'] for c in calls),calls)
        self.assertFalse(self.model()['plans']);self.assertEqual((self.state/'last-time').read_bytes(),before)
    def test_periodic_pass_repairs_update_only_and_verifies_write(self):
        self.conf.update(MASTER_ENABLE='1',SCAN_ENABLE='1',UPDATE_PAUSE='1');self.save_conf()
        (self.base/'active').touch();self.cli('reconcile')
        m=self.model();m['settings']['global:vivo_update_available']='1';m['components'][SCAN]='enabled'
        m['fw']['iptables']['filter']['VG_PRIV']=[];m['calls']=[];m['plans']=[];self.put_model(m)
        self.cli('update-tick');m=self.model()
        self.assertEqual(m['settings']['global:vivo_update_available'],'0')
        self.assertEqual(m['components'][SCAN],'enabled');self.assertEqual(m['fw']['iptables']['filter']['VG_PRIV'],[])
        self.assertTrue(all(c[0]=='settings' for c in m['calls']))
        self.assertEqual(sum(c[1]=='put' for c in m['calls']),1)
        self.assertEqual(sum(c[1]=='get' for c in m['calls']),7)
    def test_periodic_pass_reports_denied_or_ignored_update_write(self):
        self.conf['UPDATE_PAUSE']='1';self.save_conf();(self.base/'active').touch();self.cli('reconcile')
        for mode in ('deny_setting','ignore_setting'):
            m=self.model();m.pop('deny_setting',None);m.pop('ignore_setting',None)
            m['settings']['global:vivo_update_available']='1';m[mode]='global:vivo_update_available';self.put_model(m)
            self.assertNotEqual(self.cli('update-tick',ok=False).returncode,0)
            self.assertEqual(self.model()['settings']['global:vivo_update_available'],'1')
    def test_periodic_pass_off_or_inactive_does_no_system_work(self):
        for active,enabled in ((True,'0'),(False,'1')):
            self.conf['UPDATE_PAUSE']=enabled;self.save_conf()
            if active:(self.base/'active').touch()
            else:(self.base/'active').unlink(missing_ok=True)
            m=self.model();m['calls']=[];self.put_model(m);self.cli('update-tick')
            self.assertFalse(self.model()['calls'])
    def test_boot_restores_all_without_starting_periodic_full_pass(self):
        self.conf.update(MASTER_ENABLE='1',SCAN_ENABLE='1',UPDATE_PAUSE='0');self.save_conf();(self.base/'active').touch()
        before=(self.base/'config.conf').read_bytes();self.cli('boot')
        self.assertEqual(self.model()['components'][SCAN],'disabled')
        self.assertTrue(self.model()['fw']['iptables']['filter']['VG_PRIV'])
        self.assertEqual((self.base/'config.conf').read_bytes(),before)
        self.assertEqual((self.base/'guardd-calls').read_text(),'sync\n')
        self.assertIn('MAINTENANCE=on-demand',self.cli('status').stdout)
    def stage_install(self):
        stage=self.base/('update-'+'d'*32);stage.mkdir(mode=0o700)
        names=('guardd','backend.sh','lib.sh','migration.sh','boot.sh','install.sh','default.conf','legacy-hashes.txt')
        for name in names:shutil.copyfile(self.base/name,stage/name)
        installer=stage/'install.sh'
        installer.write_text(installer.read_text().replace('SERVICE=/data/adb/service.d',f'SERVICE={self.service}').replace('INSTALL_SHELL=/system/bin/sh','INSTALL_SHELL=/bin/sh'))
        hashes=''.join(hashlib.sha256((stage/name).read_bytes()).hexdigest()+'  '+name+'\n' for name in names)
        (stage/'payload.sha256').write_text(hashes);(self.base/'install.marker').write_text('1\n')
        return stage
    def install(self,stage,ok=True):
        p=subprocess.run(['sh',str(stage/'install.sh'),str(stage)],env=self.env,capture_output=True,text=True,timeout=30)
        if ok:self.assertEqual(p.returncode,0,p.stdout+p.stderr)
        return p
    def test_payload_upgrade_keeps_choices_and_original_baselines(self):
        self.conf.update(MASTER_ENABLE='1',SCAN_ENABLE='1',UPDATE_PAUSE='1');self.save_conf();(self.base/'active').touch();self.cli('repair')
        stage=self.stage_install();self.old_boot='# previous known boot entry\n'
        (self.base/'boot.sh').write_text(self.old_boot);(self.service/'vivo-guard-toolbox.sh').write_text(self.old_boot)
        before=(self.base/'config.conf').read_bytes()
        baselines={p.name:p.read_bytes() for p in self.state.iterdir() if p.name.endswith('.baseline') or p.name.startswith('setting.')}
        self.install(stage)
        self.assertEqual((self.base/'config.conf').read_bytes(),before)
        self.assertEqual({n:(self.state/n).read_bytes() for n in baselines},baselines)
        self.assertEqual((self.service/'vivo-guard-toolbox.sh').read_bytes(),(stage/'boot.sh').read_bytes())
        self.assertIn('CHECK=ok',self.cli('status').stdout)
    def test_payload_upgrade_failure_rolls_back_code_and_keeps_config(self):
        self.conf.update(MASTER_ENABLE='1',SCAN_ENABLE='1');self.save_conf();(self.base/'active').touch();self.cli('repair')
        stage=self.stage_install()
        old=(self.base/'backend.sh').read_text()+'\n# old version\n';(self.base/'backend.sh').write_text(old)
        before=(self.base/'config.conf').read_bytes();m=self.model();m['components'][SCAN]='enabled';m['deny_component']=SCAN;self.put_model(m)
        self.assertNotEqual(self.install(stage,ok=False).returncode,0)
        self.assertEqual((self.base/'backend.sh').read_text(),old)
        self.assertEqual((self.base/'config.conf').read_bytes(),before)
        self.assertTrue((self.state/'scan_receiver.baseline').exists())
    def test_payload_upgrade_rejects_corruption_before_stopping_old_code(self):
        stage=self.stage_install();(stage/'backend.sh').write_text('corrupt\n')
        self.assertNotEqual(self.install(stage,ok=False).returncode,0)
        self.assertFalse((self.base/'guardd-calls').exists())
    def test_fresh_payload_install_does_not_enable_any_protection(self):
        stage=self.stage_install();(self.base/'config.conf').unlink()
        self.install(stage)
        self.assertFalse((self.base/'active').exists());self.assertFalse((self.base/'config.conf').exists())
        self.assertFalse(self.model()['calls']);self.assertFalse(self.model()['plans'])
        self.assertFalse((self.service/'vivo-guard-toolbox.sh').exists())
    def test_payload_upgrade_preserves_foreign_boot_script(self):
        stage=self.stage_install();boot=self.service/'vivo-guard-toolbox.sh';boot.write_text('# externally modified\n')
        self.assertNotEqual(self.install(stage,ok=False).returncode,0)
        self.assertEqual(boot.read_text(),'# externally modified\n');self.assertFalse((self.base/'guardd-calls').exists())
    def test_native_upgrade_restarts_updater_then_stops_when_disabled(self):
        # Exercise the real shared lock and process replacement, not only the
        # shell install transaction tested above. All Android commands are mocks.
        subprocess.run(['cc','-std=c11','-DVG_TEST','-Wall','-Wextra','-Werror','-O2',str(ROOT/'native/guardd.c'),'-o',str(self.base/'guardd')],check=True)
        native=lambda *args,exe=None:subprocess.run([str(exe or self.base/'guardd'),*args],env=self.env,capture_output=True,text=True,timeout=30)
        self.conf.update(MASTER_ENABLE='1',SCAN_ENABLE='1',UPDATE_PAUSE='1');self.save_conf();(self.base/'active').touch()
        try:
            self.cli('repair');before_status=native('status').stdout;self.assertIn('DAEMON=running',before_status)
            before=(self.base/'config.conf').read_bytes();stage=self.stage_install();(stage/'guardd').chmod(0o700)
            for p in stage.iterdir():
                if p.name!='guardd':p.chmod(0o600)
            r=native('install',str(stage),exe=stage/'guardd');self.assertEqual(r.returncode,0,r.stdout+r.stderr)
            after_status=native('status').stdout;self.assertIn('DAEMON=running',after_status)
            self.assertNotEqual(before_status,after_status);self.assertEqual((self.base/'config.conf').read_bytes(),before)
            req=self.base/('request-'+'e'*32+'.conf');req.write_text(before.decode().replace('UPDATE_PAUSE=1','UPDATE_PAUSE=0'))
            r=native('exec','apply',str(req));self.assertEqual(r.returncode,0,r.stdout+r.stderr)
            self.assertIn('DAEMON=stopped',native('status').stdout)
            self.assertIn('CHECK=ok',self.cli('status').stdout)
        finally:native('stop')

if __name__=='__main__':
    suite=unittest.defaultTestLoader.loadTestsFromTestCase(BackendTests)
    result=unittest.TextTestRunner(verbosity=2).run(suite)
    (ROOT/'tests/results.json').write_text(json.dumps({'tests':result.testsRun,'failures':len(result.failures),'errors':len(result.errors),'passed':result.wasSuccessful(),'scope':'isolated system model; no phone changes'},indent=2)+'\n')
    raise SystemExit(0 if result.wasSuccessful() else 1)
