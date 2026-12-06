#!/system/bin/sh
MODDIR=${0%/*}
. "$MODDIR/lib.sh"
lock_module || exit 1
: > "$LOG"
load_config || exit 1
apply_all || exit 1
log '全部已核实的操作完成'
echo '已应用；组件状态已复核'
