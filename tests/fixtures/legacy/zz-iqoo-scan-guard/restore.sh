#!/system/bin/sh
# i管家 扫描守卫 - 恢复所有被本模块禁用的组件
MODDIR=${0%/*}
LOG="$MODDIR/last_apply.log"

log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }

enable_comp() {
  c="$1"
  out=$(pm enable --user 0 "$c" 2>&1); rc=$?
  log "enable ${c#*/} rc=$rc $(echo "$out" | tr '\n' ' ')"
}

for c in \
  com.iqoo.secure/com.iqoo.secure.virusscan.receiver.ScanActionReceiver \
  com.iqoo.secure/com.iqoo.secure.service.VirusScanService \
  com.iqoo.secure/com.iqoo.secure.ui.securitycheck.activity.SecurityCheckActivity \
  com.iqoo.secure/com.iqoo.secure.ui.securitycheck.activity.SecurityCheckAutoActivity \
  com.iqoo.secure/com.iqoo.secure.ui.virusscan.VirusScanActivity \
  com.iqoo.secure/com.iqoo.secure.ui.virusscan.VirusScanSetting \
  com.iqoo.secure/com.iqoo.secure.ui.virusscan.VirusDetailActivity \
  com.iqoo.secure/com.iqoo.secure.push.PushMessageReceiverImpl
do
  enable_comp "$c"
done

log "restore done"
echo "OK"