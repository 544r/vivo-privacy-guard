#!/system/bin/sh
# 管理器动作按钮：只读，不再切换。
# 原因：切换动作会先把规则删掉，updater 抓那几秒就能查到新版本并弹通知。
# 真正的开关在模块页的 WebUI 里（webroot/index.html），带二次确认。
case "$0" in */*) MODDIR=${0%/*} ;; *) MODDIR=$(pwd) ;; esac
LOG=/data/adb/zz-vivo-update-pause.log
. "$MODDIR/lib.sh"

echo "== vivo update pause =="
vp_report
echo
echo "要切换状态，请在模块详情页打开界面（WebUI）操作。"