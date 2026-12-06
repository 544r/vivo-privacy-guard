#!/system/bin/sh
MODDIR=${0%/*}
. "$MODDIR/lib.sh"
lock_module || exit 1
load_config || exit 1
known_key "$1" || { error '未知配置项'; exit 1; }
case "$2" in 0|1) ;; *) error '配置值只能为 0 或 1'; exit 1;; esac
eval "$1=$2"
save_config || exit 1
echo '配置已保存，需执行 apply.sh 生效'
