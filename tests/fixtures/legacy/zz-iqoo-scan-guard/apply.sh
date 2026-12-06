#!/system/bin/sh
# i管家 扫描守卫 - 禁用病毒扫描组件
MODDIR=${0%/*}
CONF="$MODDIR/config.conf"
LOG="$MODDIR/last_apply.log"
[ -f "$CONF" ] && . "$CONF"

: > "$LOG"
log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }

disable_comp() {
  c="$1"
  # 不能把 pm 的输出直接重定向到模块目录（adb_data_file 标签会导致 Failed transaction）
  out=$(pm disable --user 0 "$c" 2>&1); rc=$?
  log "disable ${c#*/} rc=$rc $(echo "$out" | tr '\n' ' ')"
}

# 核心：装包广播 + 实际扫描服务
if [ "${DISABLE_SCAN:-1}" = "1" ]; then
  for c in \
    com.iqoo.secure/com.iqoo.secure.virusscan.receiver.ScanActionReceiver \
    com.iqoo.secure/com.iqoo.secure.service.VirusScanService
  do
    disable_comp "$c"
  done
fi

# 可选：病毒扫描 / 安全检测界面
if [ "${DISABLE_SCAN_UI:-0}" = "1" ]; then
  for c in \
    com.iqoo.secure/com.iqoo.secure.ui.securitycheck.activity.SecurityCheckActivity \
    com.iqoo.secure/com.iqoo.secure.ui.securitycheck.activity.SecurityCheckAutoActivity \
    com.iqoo.secure/com.iqoo.secure.ui.virusscan.VirusScanActivity \
    com.iqoo.secure/com.iqoo.secure.ui.virusscan.VirusScanSetting \
    com.iqoo.secure/com.iqoo.secure.ui.virusscan.VirusDetailActivity
  do
    disable_comp "$c"
  done
fi

# 可选：i管家 推送
if [ "${DISABLE_PUSH:-0}" = "1" ]; then
  disable_comp "com.iqoo.secure/com.iqoo.secure.push.PushMessageReceiverImpl"
fi

log "apply done: scan=${DISABLE_SCAN:-1} ui=${DISABLE_SCAN_UI:-0} push=${DISABLE_PUSH:-0}"
echo "OK"