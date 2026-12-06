#!/system/bin/sh
# 供 WebUI 调用的固定动作入口。只接受 status / pause / restore 三个参数，
# 不做任意命令执行；逻辑全部复用 lib.sh。
MODDIR=${0%/*}
. "$MODDIR/lib.sh"

case "$1" in
    status)
        echo "conf=$(cat "$MODDIR/pause.conf" 2>/dev/null || echo 1)"
        echo "state=$(vp_state)"
        # 规则是否在位（0 = 在）
        for u in 10152 10102; do
            if vp_rule iptables "$u"; then
                echo "rule_$u=1"
            else
                echo "rule_$u=0"
            fi
        done
        if vp_sni_rule iptables "$PARAM_SNI"; then
            echo "sni=1"
        else
            echo "sni=0"
        fi
        echo "uids=$(vp_uids | tr '\n' ' ')"
        echo "flag_available=$(settings get global vivo_update_available 2>/dev/null)"
        echo "flag_process=$(settings get global process_active_update_available 2>/dev/null)"
        echo "flag_delayed=$(settings get global delayed_boot_active_update_available 2>/dev/null)"
        echo "notice=$(settings get system bbk_update_notice 2>/dev/null)"
        echo "autoupdate=$(settings get global ota_disable_automatic_update 2>/dev/null)"
        ;;
    pause)
        echo 1 >"$MODDIR/pause.conf"
        vp_apply
        echo "ok"
        ;;
    restore)
        echo 0 >"$MODDIR/pause.conf"
        vp_drop_rules
        echo "ok"
        ;;
    *)
        echo "usage: $0 status|pause|restore" >&2
        exit 2
        ;;
esac