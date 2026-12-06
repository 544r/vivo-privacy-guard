#!/system/bin/sh
MODDIR=${0%/*}
count=0
while [ "$(getprop sys.boot_completed)" != 1 ] && [ "$count" -lt 120 ]; do
    sleep 2
    count=$((count+1))
done
sh "$MODDIR/apply.sh" >/dev/null 2>&1
