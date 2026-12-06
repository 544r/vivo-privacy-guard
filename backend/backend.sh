#!/system/bin/sh
umask 077
BASE=/data/adb/vivo_guard_toolbox
MODS=/data/adb/modules
SERVICE=/data/adb/service.d
STATE="$BASE/state"
RUN="$BASE/run"
export LC_ALL=C
[ "$(id -u)" = 0 ] || exit 77
# KernelSU supplies awk even on Android builds without the system applet.
if ! command -v awk >/dev/null 2>&1; then
    [ -x /data/adb/ksu/bin/busybox ] || { echo '缺少 awk / KernelSU busybox' >&2; exit 78; }
    awk() { /data/adb/ksu/bin/busybox awk "$@"; }
fi
mkdir -p "$STATE" "$RUN" || exit 1
# guardd holds operation.lock for the whole invocation. A fixed run directory
# avoids leaking one directory per heartbeat; it contains only our temp files.
rm -f "$RUN"/*
trap 'rm -f "$RUN"/*' EXIT
if [ -f "$BASE/backend.log" ] && [ "$(wc -c < "$BASE/backend.log")" -gt 32768 ]; then
    mv -f "$BASE/backend.log" "$BASE/backend.previous.log"
fi
. "$BASE/lib.sh"
. "$BASE/migration.sh"
record_result() {
    printf '%s\n' "$1" > "$STATE/last-result"
    date '+%F %T' > "$STATE/last-time"
}
check_all() {
    local failed=0 fw_pid components_pid settings_pid
    # These are independent observations. Keep each result separate and wait
    # for every child while guardd still owns the operation lock.
    ( if fw_check; then echo FIREWALL=ok; else echo FIREWALL=drift; exit 1; fi ) > "$RUN/check.firewall" &
    fw_pid=$!
    ( if components_check; then echo COMPONENTS=ok; else echo COMPONENTS=drift; exit 1; fi ) > "$RUN/check.components" &
    components_pid=$!
    ( if settings_check; then echo SETTINGS=ok; else echo SETTINGS=drift; exit 1; fi ) > "$RUN/check.settings" &
    settings_pid=$!
    wait "$fw_pid" || failed=1
    wait "$components_pid" || failed=1
    wait "$settings_pid" || failed=1
    cat "$RUN/check.firewall" "$RUN/check.components" "$RUN/check.settings"
    return "$failed"
}
apply_all() {
    fw_apply && components_apply && settings_apply || { record_result error; return 1; }
    # Applying the command is not evidence of success: read back every layer.
    if check_all > "$RUN/readback"; then record_result ok; return 0; fi
    say_error '实际状态与目标仍不一致，已保留恢复记录'
    record_result error; return 1
}
reconcile() {
    [ -f "$BASE/active" ] || return 0
    load_config || return 1
    if [ -f "$STATE/migration.pending" ]; then archive_legacy || return 1; fi
    apply_all || return 1
    if [ -f "$STATE/migration.pending" ]; then
        clean_old_privacy_rules || return 1
        # Removing the old OUTPUT hooks can move our new hooks closer to head.
        fw_apply && check_all > "$RUN/readback" || return 1
        mv -f "$STATE/migration.pending" "$STATE/migrated" || return 1
    fi
}
update_tick() {
    [ -f "$BASE/active" ] || return 0
    load_config || return 1
    [ "$UPDATE_PAUSE" = 1 ] || return 0
    # Periodic work must never grow into privacy/scanner/firewall maintenance.
    [ ! -f "$STATE/migration.pending" ] || return 1
    settings_apply
}
apply_and_sync() {
    local result=0
    reconcile || result=1
    # Turning update pause off ends periodic work even after a partial failure.
    "$BASE/guardd" sync || result=1
    return "$result"
}
activate() {
    local input="$1" id name
    name=${input#"$BASE/request-"}; name=${name%.conf}
    [ "$input" = "$BASE/request-$name.conf" ] && [ "${#name}" = 32 ] || return 64
    case "$name" in *[!a-f0-9]*) return 64;; esac
    load_file "$input" "$KEYS" 1 || return 1
    if [ ! -f "$BASE/active" ]; then
        verify_legacy || return 1
        # Preflight all firewall families before archiving a single module.
        fw_prepare || return 1
        import_baselines || return 1
        save_config || return 1
        : > "$STATE/migration.pending"
        install_boot || return 1
        : > "$BASE/active"
    else
        [ ! -f "$STATE/migration.pending" ] || { say_error '接管尚未完成，请先修复或退回旧模块'; return 1; }
        fw_prepare || return 1
        save_config || return 1
    fi
    rm -f "$input"
    if apply_and_sync; then return 0; fi
    # Keep intent and ownership for an explicit repair. Periodic work is
    # restricted to updater settings and cannot hide a failed full apply.
    record_result error
    say_error '应用尚未完成。配置和恢复记录已保留，可修复重试，或恢复并停用。'
    return 1
}
deactivate() {
    [ -f "$BASE/config.conf" ] || return 0
    load_config || return 1
    MASTER_ENABLE=0; UPDATE_PAUSE=0; SCAN_ENABLE=0
    save_config || return 1
    apply_all || return 1
    if [ -f "$STATE/migration.pending" ]; then clean_old_privacy_rules || return 1; fi
    if [ -e "$SERVICE/vivo-guard-toolbox.sh" ]; then
        cmp -s "$BASE/boot.sh" "$SERVICE/vivo-guard-toolbox.sh" || { say_error '开机脚本被外部修改，请先检查'; return 1; }
        rm -f "$SERVICE/vivo-guard-toolbox.sh" || return 1
    fi
    rm -f "$BASE/active" "$STATE/migration.pending"
    "$BASE/guardd" stop || { say_error '后台还在退出，请稍后刷新'; return 1; }
    log 'restored and deactivated'
}
status() {
    local active=0 check=inactive id
    [ ! -f "$BASE/active" ] || active=1
    printf 'VERSION=0.1.3\nACTIVE=%s\n' "$active"
    if [ -f "$BASE/config.conf" ]; then load_config || return 1; else import_config || return 1; fi
    emit_config
    if [ "$active" = 1 ] && [ "$UPDATE_PAUSE" = 1 ]; then
        printf 'MAINTENANCE=updates\n'
    else printf 'MAINTENANCE=on-demand\n'; fi
    for id in $LEGACY; do [ ! -d "$MODS/$id" ] || printf 'LEGACY_%s=present\n' "$id"; done
    [ ! -f "$STATE/migration.pending" ] || printf 'MIGRATION=pending\n'
    [ ! -f "$STATE/migrated" ] || printf 'MIGRATION=complete\n'
    if [ "$active" = 1 ]; then
        if [ "$1" = verified ] && [ -f "$RUN/readback" ]; then
            # Only the successful UI transaction in THIS locked invocation
            # may reuse its readback. A standalone status always reads afresh.
            cat "$RUN/readback"
            check=ok
        else
            rm -f "$RUN"/package.*
            if check_all; then check=ok; else check=drift; fi
        fi
        [ ! -f "$STATE/migration.pending" ] || check=pending
    fi
    printf 'CHECK=%s\n' "$check"
    printf 'LAST_RESULT=%s\nLAST_TIME=%s\n' "$(cat "$STATE/last-result" 2>/dev/null)" "$(cat "$STATE/last-time" 2>/dev/null)"
    "$BASE/guardd" status
    if [ -f "$SERVICE/vivo-guard-toolbox.sh" ]; then
        if cmp -s "$BASE/boot.sh" "$SERVICE/vivo-guard-toolbox.sh"; then printf 'BOOT=installed\n'; else printf 'BOOT=changed\n'; fi
    else printf 'BOOT=absent\n'; fi
}
dispatch() {
case "$1" in
    status) status;;
    preview)
        found=0; for id in $LEGACY; do [ ! -d "$MODS/$id" ] || found=1; done
        [ "$found" = 1 ] || { say_error '未检测到可导入的旧模块，当前配置未改变'; exit 1; }
        import_config && emit_config;;
    apply) [ "$#" = 2 ] && activate "$2";;
    reconcile) reconcile;;
    update-tick) update_tick;;
    boot) [ ! -f "$BASE/active" ] || apply_and_sync;;
    repair)
        [ -f "$BASE/active" ] || { say_error '尚未启用，请先点击开始使用'; exit 1; }
        install_boot && apply_and_sync;;
    deactivate) deactivate;;
    rollback) rollback_legacy;;
    log) tail -n 50 "$BASE/backend.log" 2>/dev/null;;
    *) say_error '不支持的操作'; exit 64;;
esac
}
if [ "$1" = ui ]; then
    shift
    case "$1" in apply|repair|deactivate|rollback) ;; *) exit 64;; esac
    result=0
    dispatch "$@" || result=$?
    if [ "$result" = 0 ]; then status verified || result=$?; fi
    exit "$result"
fi
dispatch "$@"
