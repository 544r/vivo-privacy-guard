#!/system/bin/sh
MODDIR=${0%/*}
echo "== config =="
cat "$MODDIR/config.conf" 2>/dev/null
echo "== disabled components =="
dumpsys package com.iqoo.secure 2>/dev/null | sed -n '/disabledComponents:/,/enabledComponents:/p' | grep 'com.iqoo.secure' | sed 's/^ *//'
echo "== enabled components =="
dumpsys package com.iqoo.secure 2>/dev/null | sed -n '/enabledComponents:/,/^$/p' | grep 'com.iqoo.secure' | sed 's/^ *//'