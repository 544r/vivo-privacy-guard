#!/system/bin/sh
# One validated, complete update per WebUI operation.
MODDIR=${0%/*}
. "$MODDIR/lib.sh"
lock_module || exit 1
: > "$LOG"
load_config || exit 1
seen=' '
for entry in "$@"; do
    key=${entry%%=*}; value=${entry#*=}
    known_key "$key" || { error "未知配置项：$key"; exit 1; }
    case "$value" in 0|1) ;; *) error '配置值只能为 0 或 1'; exit 1;; esac
    case "$seen" in *" $key "*) error "重复配置项：$key"; exit 1;; esac
    seen="$seen$key "
    eval "$key=$value"
done
for key in $KEYS; do
    case "$seen" in *" $key "*) ;; *) error "配置不完整：$key"; exit 1;; esac
done
cp "$CONF" "$STATE/previous.conf" || exit 1
# Save requested state even on apply failure; status shows pending differences.
save_config || exit 1
apply_all || exit 1
echo '配置已保存并应用'
