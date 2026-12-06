#!/system/bin/sh
verify_legacy() {
    local id file expected actual path
    for id in $LEGACY; do
        path="$MODS/$id"
        [ -d "$path" ] || continue
        [ ! -L "$path" ] || { say_error '旧模块目录不能是链接'; return 1; }
        [ ! -f "$path/remove" ] || { say_error '旧模块已被标记卸载，请先取消卸载或重启后再接管'; return 1; }
        [ ! -d "$BASE/legacy/$id" ] || { say_error '发现同名旧模块及归档，拒绝覆盖备份'; return 1; }
        while read -r expected file; do
            case "$file" in "$id/"*) ;; *) continue;; esac
            [ ! -L "$MODS/$file" ] || return 1
            actual=$(sha256sum "$MODS/$file" 2>/dev/null); actual=${actual%% *}
            [ "$actual" = "$expected" ] || { say_error "旧模块版本或脚本已改变，尚不能安全接管：$file"; return 1; }
        done < "$BASE/legacy-hashes.txt"
    done
    if [ -f "$MODS/zz-vivo-update-pause/pause.conf" ]; then
        [ "$(cat "$MODS/zz-vivo-update-pause/pause.conf")" = 0 ] || {
            say_error '请先在旧 update pause 模块关闭暂停，再接管。旧版使用未标记规则，当前版本不会猜测并删除其他程序的同型规则。接管后可以在 APK 开启。'; return 1;
        }
    fi
}
stop_legacy_service() {
    local id="$1" script pid cmd i
    script="$MODS/$id/service.sh"
    # Match the executable script argument, not a loose process-name substring.
    for pid in $(ps -A -o PID,ARGS | awk -v s="$script" '$NF==s{print $1}'); do
        case "$pid" in ''|*[!0-9]*) return 1;; esac
        cmd=$(tr '\000' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
        case "$cmd" in "sh $script "|"/system/bin/sh $script "|"/data/adb/ksu/bin/busybox sh $script "|"busybox sh $script ") ;; *) say_error '旧维护进程身份已变化'; return 1;; esac
        kill -TERM "$pid" || return 1
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 15 ]; do sleep 0.2; i=$((i+1)); done
        if kill -0 "$pid" 2>/dev/null; then say_error '旧维护进程尚未退出，请稍后重试'; return 1; fi
    done
    # Refuse to move a module while another one of its control scripts runs.
    if ps -A -o PID,ARGS | awk -v p="$MODS/$id/" '{for(i=2;i<=NF;i++)if(index($i,p)==1&&$i~/\.sh$/)found=1} END{exit !found}'; then
        say_error "旧模块正在执行，请关闭其页面后重试：$id"; return 1
    fi
}
import_baselines() {
    local id baseline origin old="$MODS/zz-vivo-privacy-guard/state"
    for id in iqoo phone words; do
        if [ -f "$old/$id.baseline" ] && [ ! -f "$STATE/$id.baseline" ]; then
            read -r baseline origin < "$old/$id.baseline"
            case "$baseline" in default|enabled|disabled) ;; *) say_error "旧恢复记录损坏：$id"; return 1;; esac
            printf '%s imported\n' "$baseline" > "$STATE/$id.baseline" || return 1
        fi
    done
    if legacy_enabled zz-iqoo-scan-guard; then
        # The legacy scanner had no journal. Its known enabled switches, not
        # the user's NEW choices, determine which legacy changes are owned.
        (
            load_file "$MODS/zz-iqoo-scan-guard/config.conf" 'DISABLE_SCAN DISABLE_SCAN_UI DISABLE_PUSH' 1 || exit 1
            SCAN_ENABLE=1
            for id in $COMPONENT_IDS; do
                case "$id" in scan_*) ;; *) continue;; esac
                component_info "$id" || exit 1
                if [ "$WANT" = 1 ] && [ ! -f "$STATE/$id.baseline" ]; then
                    printf 'default legacy-default\n' > "$STATE/$id.baseline" || exit 1
                fi
            done
        ) || return 1
    fi
}
archive_legacy() {
    local id original
    mkdir -p "$BASE/legacy" || return 1
    for id in $LEGACY; do
        [ -d "$MODS/$id" ] || continue
        if [ ! -f "$STATE/$id.was-disabled" ]; then
            original=0; [ ! -f "$MODS/$id/disable" ] || original=1
            printf '%s\n' "$original" > "$STATE/$id.was-disabled" || return 1
        fi
        : > "$MODS/$id/disable" || return 1
        stop_legacy_service "$id" || return 1
        [ ! -e "$BASE/legacy/$id" ] || { say_error '归档目标已存在'; return 1; }
        mv "$MODS/$id" "$BASE/legacy/$id" || return 1
    done
}
clean_old_privacy_rules() {
    [ -d "$BASE/legacy/zz-vivo-privacy-guard" ] || return 0
    local fam table stem n changed=''
    for fam in iptables ip6tables; do for table in filter mangle; do
        stem="$RUN/old.$fam.$table"
        fw_snapshot "$fam" "$table" "$stem.before" || return 1
        grep -q '^-N PG_OUT$' "$stem.before" || continue
        printf '*%s\n' "$table" > "$stem.plan"
        n=$(awk '$0=="-A OUTPUT -j PG_OUT"{n++}END{print n+0}' "$stem.before")
        while [ "$n" -gt 0 ]; do printf '%s\n' '-D OUTPUT -j PG_OUT' >> "$stem.plan"; n=$((n-1)); done
        printf '%s\n' '-F PG_OUT' '-X PG_OUT' COMMIT >> "$stem.plan"
        "${fam}-restore" -w 5 --noflush --test < "$stem.plan" || return 1
        changed="$changed $fam:$table"
    done; done
    for stem in $changed; do
        fam=${stem%:*}; table=${stem#*:}
        "${fam}-restore" -w 5 --noflush < "$RUN/old.$fam.$table.plan" || return 1
    done
}
install_boot() {
    mkdir -p "$SERVICE" || return 1
    if [ -e "$SERVICE/vivo-guard-toolbox.sh" ] && ! cmp -s "$BASE/boot.sh" "$SERVICE/vivo-guard-toolbox.sh"; then
        say_error '同名开机脚本不是当前版本，拒绝覆盖'; return 1
    fi
    cp "$BASE/boot.sh" "$SERVICE/vivo-guard-toolbox.sh.next" && chmod 700 "$SERVICE/vivo-guard-toolbox.sh.next" && mv -f "$SERVICE/vivo-guard-toolbox.sh.next" "$SERVICE/vivo-guard-toolbox.sh"
}
rollback_legacy() {
    local id original found=0
    # Validate targets before changing either side.
    for id in $LEGACY; do
        if [ -d "$BASE/legacy/$id" ] && [ -e "$MODS/$id" ]; then say_error '原模块路径已有文件，无法退回'; return 1; fi
        [ ! -f "$STATE/$id.was-disabled" ] || found=1
    done
    [ "$found" = 1 ] || { say_error '没有已接管的旧模块，当前配置未改变'; return 1; }
    deactivate || return 1
    for id in $LEGACY; do
        [ -f "$STATE/$id.was-disabled" ] || continue
        original=$(cat "$STATE/$id.was-disabled") || return 1
        case "$original" in 0|1) ;; *) return 1;; esac
        if [ -d "$BASE/legacy/$id" ]; then mv "$BASE/legacy/$id" "$MODS/$id" || return 1; fi
        [ -d "$MODS/$id" ] || return 1
        if [ "$original" = 0 ]; then
            rm -f "$MODS/$id/disable"
            # These scripts were verified against the source manifest before
            # archiving; keep their original selections and startup behavior.
            /system/bin/sh "$MODS/$id/service.sh" </dev/null >/dev/null 2>&1 &
        fi
        rm -f "$STATE/$id.was-disabled"
    done
    rm -f "$STATE/migration.pending" "$STATE/migrated"
    log 'legacy modules returned; their own services resume asynchronously'
}
