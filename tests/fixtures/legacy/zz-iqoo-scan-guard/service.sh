#!/system/bin/sh
MODDIR=${0%/*}
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 60 ]; do
  sleep 2
  i=$((i+1))
done
sleep 3
sh "$MODDIR/apply.sh" >/dev/null 2>&1