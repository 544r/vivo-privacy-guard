#!/system/bin/sh
MODDIR=${0%/*}
. "$MODDIR/lib.sh"
lock_module || exit 1
: > "$LOG"
load_config || exit 1
# Persistent pause: reboot will not silently re-enable the saved selections.
MASTER_ENABLE=0
save_config || exit 1
apply_all || exit 1
echo '已持久暂停；本模块网络规则已移除，管理的组件已恢复'
