#!/system/bin/sh
# 用法: setcfg.sh KEY 0|1
M=${0%/*}
K="$1"; V="$2"
case "$K" in
  DISABLE_SCAN|DISABLE_SCAN_UI|DISABLE_PUSH) ;;
  *) echo "bad key"; exit 1 ;;
esac
case "$V" in 0|1) ;; *) echo "bad value"; exit 1 ;; esac
sed -i "s/^$K=.*/$K=$V/" "$M/config.conf"
grep -q "^$K=" "$M/config.conf" || echo "$K=$V" >> "$M/config.conf"
echo "OK $K=$V"