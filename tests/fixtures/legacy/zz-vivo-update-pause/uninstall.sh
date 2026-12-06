#!/system/bin/sh
# Module removed: put the network back the way we found it. The settings keys
# are left at 0 on purpose - restoring "1" would only re-arm the red dot.
case "$0" in */*) MODDIR=${0%/*} ;; *) MODDIR=$(pwd) ;; esac
LOG=/data/adb/zz-vivo-update-pause.log
. "$MODDIR/lib.sh"

# Stop the polling loop so it cannot re-add the rules after we drop them.
if [ -f /data/adb/zz-vivo-update-pause.pid ]; then
    read -r _ pid </data/adb/zz-vivo-update-pause.pid 2>/dev/null
    # mksh traps SIGTERM, so the loop only goes away with SIGKILL.
    [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
    rm -f /data/adb/zz-vivo-update-pause.pid
fi

vp_drop_rules
rm -f "$LOG"
exit 0