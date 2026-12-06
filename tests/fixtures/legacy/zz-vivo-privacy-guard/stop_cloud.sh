#!/system/bin/sh
# 停止 com.bbk.cloud（临时；再次被显式启动会醒）
am force-stop com.bbk.cloud >/dev/null 2>&1
rc=$?
if [ $rc -eq 0 ]; then
  echo "已停止 com.bbk.cloud（网络仍由 UID 规则拦截）"
else
  echo "am force-stop 失败 rc=$rc"
fi
exit $rc