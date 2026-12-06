#!/system/bin/sh
# KernelSU service stage. Runs after late-load, i.e. right after the exploit
# hands root to KernelSU, and keeps the lock applied for the rest of the boot.
case "$0" in */*) MODDIR=${0%/*} ;; *) MODDIR=$(pwd) ;; esac
LOG=/data/adb/zz-vivo-update-pause.log
PIDF=/data/adb/zz-vivo-update-pause.pid
. "$MODDIR/lib.sh"

[ -f "$MODDIR/pause.conf" ] || echo 1 >"$MODDIR/pause.conf"

# Only one loop per boot: a manual start plus the one KernelSU spawns would
# otherwise both poll every minute.
BOOT=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if [ -f "$PIDF" ]; then
    read -r old_boot old_pid <"$PIDF" 2>/dev/null
    if [ "$old_boot" = "$BOOT" ] && [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
        exit 0
    fi
fi
echo "$BOOT $$" >"$PIDF"

# Keep the log small; nobody reads it unless something looks wrong.
[ -f "$LOG" ] && [ "$(wc -c <"$LOG" 2>/dev/null)" -gt 65536 ] && : >"$LOG"
vp_log "service start pid=$$ state=$(vp_state)"

while :; do
    [ "$(vp_state)" = "1" ] && vp_apply
    sleep 60
done