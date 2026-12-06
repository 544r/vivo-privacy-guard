#!/system/bin/sh
# Shared helpers. Each entry point sets MODDIR before sourcing this file.
#
# What this does, and what it deliberately does not do:
#   * vivo's PackageManager refuses every pm command aimed at
#     com.bbk.updater / com.vivo.cota (disable-user, suspend, hide, revoke
#     all return rc=0 but change nothing), so the package itself cannot be
#     disabled.
#   * The state that drives the "update available" entry lives in
#     Settings.Global; the updater rewrites it after every successful check.
#     Blocking the uid's egress keeps that check from succeeding, so the
#     flags stay 0 once cleared.
#   * The red badge itself is Settings.System bbk_update_notice (-1 = none,
#     anything else = count). Pinned to -1 as well.
#   * No file under /system, /system_ext or /vendor is touched. Everything
#     here is an iptables rule plus a settings key.

PKGS="com.bbk.updater com.vivo.cota"
# vivo_update_* / process_* / delayed_boot_* are the keys
# com.bbk.updater writes after a check (verified against its dex).
FLAGS="vivo_update_available process_active_update_available delayed_boot_active_update_available"
# Survives reboots without root: kills the "自动下载 / 夜间自动安装" path
# even in the window before this module's service runs.
HARDEN="ota_disable_automatic_update=1 vivo_update_intelligent_installation=0"
# Settings.System, not Global: this is what the red badge on
# 设置 -> 系统管理与升级 / 系统升级 is actually drawn from. Measured on
# PD2324 16.2.13.1: 1 -> content-desc "系统管理与升级,1", -1 -> no badge.
# com.bbk.updater rewrites it on every successful check, so it is pinned here
# as well. (-1 is the value 蓝河工具箱's "清除更新提醒" writes.)
SYSHARDEN="bbk_update_notice=-1"

# 软件参数更新 (设置 -> 关于手机 -> 版本信息) is not a separate app: it is the
# UnifiedConfig page inside com.vivo.abe, which runs as uid 1000 (system), so
# the uid rule used for the updater cannot be applied here.
#
# Measured on PD2324 17.3.6.11 with mihomo's own connection table: every page
# open created a NEW TLS connection to romsp-unifyconfig.vivo.com.cn:443
# (15:08:58 automatic, 15:22:10 and 15:23:43 page opens), and rejecting that
# SNI left the page stuck at "正在检查更新" while the rule reported 8 matched
# packets - the difference from the earlier vmcs-* guess, which never matched.
# Only a fresh handshake is affected; a keep-alive opened earlier survives,
# which is fine because each check dials a new connection.
PARAM_SNI="romsp-unifyconfig.vivo.com.cn"

vp_log() {
    [ -n "$LOG" ] || return 0
    printf '%s %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >>"$LOG" 2>/dev/null
}

vp_state() {
    v=$(cat "$MODDIR/pause.conf" 2>/dev/null)
    [ "$v" = "0" ] && echo 0 || echo 1
}

# uids can change when the updater is updated, so never hardcode them.
vp_uids() {
    pm list packages -U --user 0 2>/dev/null |
    while read -r line; do
        case "$line" in
            package:*) ;;
            *) continue ;;
        esac
        p=${line#package:}
        p=${p%% *}
        for want in $PKGS; do
            [ "$p" = "$want" ] || continue
            echo "${line##*uid:}"
        done
    done
}

vp_rule() { # tool uid
    "$1" -C OUTPUT -m owner --uid-owner "$2" -j REJECT 2>/dev/null
}

vp_add_rules() {
    n=0
    for u in $(vp_uids); do
        for t in iptables ip6tables; do
            vp_rule "$t" "$u" && continue
            "$t" -I OUTPUT 1 -m owner --uid-owner "$u" -j REJECT 2>/dev/null && n=$((n + 1))
        done
    done
    [ "$n" -gt 0 ] && vp_log "rules +$n"
}

vp_drop_rules() {
    n=0
    for u in $(vp_uids) 10152 10102; do
        for t in iptables ip6tables; do
            while vp_rule "$t" "$u"; do
                "$t" -D OUTPUT -m owner --uid-owner "$u" -j REJECT 2>/dev/null || break
                n=$((n + 1))
            done
        done
    done
    vp_log "rules -$n"
    vp_drop_sni
}

# TLS-SNI layer.  The host name sits in clear inside the first data packet of
# a handshake, so xt_string can reject precisely that connection; tcp-reset
# makes the page fail instead of spinning forever on "checking for update".
vp_sni_rule() { # tool host
    "$1" -C OUTPUT -p tcp --dport 443 -m owner --uid-owner 1000 \
        -m string --string "$2" --algo bm -j REJECT --reject-with tcp-reset \
        2>/dev/null
}

vp_add_sni() {
    n=0
    for h in $PARAM_SNI; do
        for t in iptables ip6tables; do
            vp_sni_rule "$t" "$h" && continue
            "$t" -I OUTPUT 1 -p tcp --dport 443 -m owner --uid-owner 1000 \
                -m string --string "$h" --algo bm -j REJECT \
                --reject-with tcp-reset 2>/dev/null && n=$((n + 1))
        done
    done
    [ "$n" -gt 0 ] && vp_log "param sni +$n"
}

vp_drop_sni() {
    n=0
    for h in $PARAM_SNI; do
        for t in iptables ip6tables; do
            while vp_sni_rule "$t" "$h"; do
                "$t" -D OUTPUT -p tcp --dport 443 -m owner --uid-owner 1000 \
                    -m string --string "$h" --algo bm -j REJECT \
                    --reject-with tcp-reset 2>/dev/null || break
                n=$((n + 1))
            done
        done
    done
    vp_log "param sni -$n"
}

vp_zero_flags() {
    changed=""
    for k in $FLAGS; do
        v=$(settings get global "$k" 2>/dev/null)
        case "$v" in
            0) continue ;;
        esac
        settings put global "$k" 0 2>/dev/null && changed="$changed $k($v)"
    done
    [ -n "$changed" ] && vp_log "flags reset:$changed"
}

vp_put() { # namespace key want
    [ "$(settings get "$1" "$2" 2>/dev/null)" = "$3" ] && return 0
    settings put "$1" "$2" "$3" 2>/dev/null
}

vp_harden() {
    for kv in $HARDEN; do
        vp_put global "${kv%%=*}" "${kv#*=}"
    done
    for kv in $SYSHARDEN; do
        vp_put system "${kv%%=*}" "${kv#*=}"
    done
}

vp_apply() {
    vp_harden
    vp_add_rules
    vp_add_sni
    vp_zero_flags
}

vp_report() {
    echo "state : $(vp_state)  (1=paused 0=restored)"
    echo "uids  : $(vp_uids | tr '\n' ' ')"
    for k in $FLAGS; do
        echo "  global $k = $(settings get global "$k" 2>/dev/null)"
    done
    for kv in $SYSHARDEN; do
        k=${kv%%=*}
        echo "  system $k = $(settings get system "$k" 2>/dev/null)"
    done
    for t in iptables ip6tables; do
        echo "$t:"
        "$t" -S OUTPUT 2>/dev/null | grep -aE -- '--uid-owner|--string' |
            sed 's/^/  /'
    done
}