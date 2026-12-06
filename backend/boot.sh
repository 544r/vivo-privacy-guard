#!/system/bin/sh
# Installed only after an explicit activation in the APK.
BASE=/data/adb/vivo_guard_toolbox
i=0
while [ "$(getprop sys.boot_completed)" != 1 ] && [ "$i" -lt 180 ]; do
    sleep 5
    i=$((i+1))
done
[ "$(getprop sys.boot_completed)" = 1 ] || exit 1
[ -f "$BASE/active" ] || exit 0
"$BASE/guardd" exec boot
