#!/system/bin/sh
# Only PG_OUT and the three listed components belong to this module.
CONF="$MODDIR/config.conf"
STATE="$MODDIR/state"
LOG="$MODDIR/last_apply.log"
KEYS="MASTER_ENABLE ENABLE_STSDK ENABLE_VCODE ENABLE_AD ENABLE_INSTALL_STATS ENABLE_DIAGNOSTIC ENABLE_APPSTORE_FILING ENABLE_FRAUD ENABLE_TELESAFE ENABLE_360 ENABLE_UID_CLOUD ENABLE_UID_LOGSYSTEM FORCE_WITH_PROXY DISABLE_IQOO_FRAUD DISABLE_PHONE_FRAUD DISABLE_WORD_DETECT"
COMPONENTS="iqoo phone words"
log() { printf '%s %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$LOG"; }
error() { log "ERROR $*"; printf '%s\n' "$*" >&2; }
known_key() { case " $KEYS " in *" $1 "*) return 0;; *) return 1;; esac; }

load_config() {
    local k v seen=" "
    for k in $KEYS; do eval "$k=0"; done
    [ -r "$CONF" ] || { error '配置文件无法读取'; return 1; }
    while IFS='=' read -r k v || [ -n "$k" ]; do
        case "$k" in ''|'#'*) continue;; esac
        known_key "$k" || { error "未知配置项：$k"; return 1; }
        case "$v" in 0|1) ;; *) error "无效配置值：$k"; return 1;; esac
        case "$seen" in *" $k "*) error "重复配置项：$k"; return 1;; esac
        eval "$k=$v"
        seen="$seen$k "
    done < "$CONF"
    for k in $KEYS; do
        case "$seen" in *" $k "*) ;; *) error "缺少配置项：$k"; return 1;; esac
    done
}

lock_module() {
    local attempts=0 owner
    mkdir -p "$STATE" || return 1
    chmod 700 "$STATE"
    # Android mksh closes its internal exec redirection FDs on child exec.
    # An atomic directory works with both Android mksh and the test shell.
    while ! mkdir "$STATE/operation.lock" 2>/dev/null; do
        attempts=$((attempts+1))
        owner=$(cat "$STATE/operation.lock/pid" 2>/dev/null)
        case "$owner" in
            ''|*[!0-9]*)
                if [ "$attempts" -ge 3 ]; then rmdir "$STATE/operation.lock" 2>/dev/null || :; fi;;
            *)
                if ! kill -0 "$owner" 2>/dev/null; then
                    rm -f "$STATE/operation.lock/pid"
                    rmdir "$STATE/operation.lock" 2>/dev/null || :
                fi;;
        esac
        [ "$attempts" -lt 15 ] || { error '另一次操作仍在执行，请稍后重试'; return 1; }
        sleep 1
    done
    printf '%s\n' "$$" > "$STATE/operation.lock/pid" || return 1
    trap 'release_lock' EXIT
    trap 'exit 1' HUP INT TERM
}

release_lock() {
    if [ "$(cat "$STATE/operation.lock/pid" 2>/dev/null)" = "$$" ]; then
        rm -f "$STATE/operation.lock/pid"
        rmdir "$STATE/operation.lock" 2>/dev/null || :
    fi
}

save_config() {
    local k
    : > "$STATE/config.next" || return 1
    for k in $KEYS; do eval "printf '%s=%s\n' '$k' \"\$$k\""; done > "$STATE/config.next"
    chmod 600 "$STATE/config.next"
    mv -f "$STATE/config.next" "$CONF"
}

component_info() {
    case "$1" in
        iqoo) CMP='com.iqoo.secure/com.iqoo.secure.vaf.service.AntiFraudDetectService'; WANT=$DISABLE_IQOO_FRAUD;;
        phone) CMP='com.vivo.safecenter/com.vivo.safecenter.antiphonefraud.AntiPhoneFraudService'; WANT=$DISABLE_PHONE_FRAUD;;
        words) CMP='com.vivo.safecenter/com.vivo.safecenter.detection.DetectWordsService'; WANT=$DISABLE_WORD_DETECT;;
        *) return 1;;
    esac
    [ "$MASTER_ENABLE" = 1 ] || WANT=0
}

component_state() {
    # Restrict parsing to this package's first User 0 settings block.
    local dump
    dump=$(dumpsys package "${1%%/*}" 2>/dev/null) || return 1
    printf '%s\n' "$dump" | awk -v target="${1#*/}" '
        /^[[:space:]]*User 0:.*installed=/ && !seen { active=1; seen=1; next }
        active && /^[[:space:]]*User [0-9]+:/ { active=0 }
        active && /disabledComponents:/ { section="disabled"; next }
        active && /enabledComponents:/ { section="enabled"; next }
        active {
            value=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
            if (value==target && section!="") result=section
            if (value ~ /:$/) section=""
        }
        END { if (!seen) exit 1; print (result=="" ? "default" : result) }'
}

set_component_state() {
    local cmd out actual
    case "$2" in disabled) cmd=disable;; enabled) cmd=enable;; default) cmd=default-state;; *) return 1;; esac
    # Capture Binder output in memory, not directly in a root-private log FD.
    out=$(pm "$cmd" --user 0 "$1" 2>&1)
    actual=$(component_state "$1") || { error "无法复核组件：$1"; return 1; }
    if [ "$actual" != "$2" ]; then
        error "组件未恢复到目标状态：$1，期望=$2，实际=$actual；$out"
        return 1
    fi
    log "component $1 -> $actual"
}

apply_components() {
    local id current baseline origin result=0
    for id in $COMPONENTS; do
        component_info "$id"
        current=$(component_state "$CMP") || { error "无法读取组件状态：$CMP"; result=1; continue; }
        if [ "$WANT" = 1 ]; then
            if [ ! -f "$STATE/$id.baseline" ]; then
                # An independently disabled component is not ours to restore.
                printf '%s %s\n' "$current" tracked > "$STATE/$id.baseline" || return 1
            fi
            [ "$current" = disabled ] || set_component_state "$CMP" disabled || result=1
        elif [ -f "$STATE/$id.baseline" ]; then
            read -r baseline origin < "$STATE/$id.baseline"
            case "$baseline" in default|enabled|disabled) ;; *) error "组件恢复记录损坏：$id"; result=1; continue;; esac
            if [ "$current" = "$baseline" ] || set_component_state "$CMP" "$baseline"; then
                rm -f "$STATE/$id.baseline"
            else
                result=1
            fi
        fi
    done
    return "$result"
}

uid_of() {
    local uid pkg="$1" rows
    rows=$(pm list packages -U --user 0 2>/dev/null) || return 1
    uid=$(printf '%s\n' "$rows" | awk -v p="package:$pkg" '$1==p {sub(/^uid:/,"",$2); print $2}')
    case "$uid" in ''|*[!0-9]*) error "无法安全确定 $pkg 的 UID"; return 1;; esac
    [ "$uid" -ge 10000 ] || { error "拒绝阻断系统共享 UID：$uid"; return 1; }
    # Fail closed on ambiguous shared application UIDs as well.
    [ "$(printf '%s\n' "$rows" | awk -v u="uid:$uid" '$2==u{n++} END{print n+0}')" = 1 ] || {
        error "拒绝阻断多个应用共享的 UID：$uid"; return 1;
    }
    printf '%s\n' "$uid"
}

selected_domains() {
    [ "$ENABLE_STSDK" = 0 ] || printf '%s\n' stsdk.vivo.com.cn st.vivo.com.cn
    [ "$ENABLE_VCODE" = 0 ] || printf '%s\n' vcode-od.vivo.com.cn vcode-or.vivo.com.cn
    [ "$ENABLE_AD" = 0 ] || printf '%s\n' adlog.vivo.com.cn adreq.vivo.com.cn adxlog.vivo.com.cn
    [ "$ENABLE_INSTALL_STATS" = 0 ] || printf '%s\n' stinmmtn.vivo.com.cn pluginstat.vivo.com.cn st-sentinel.vivo.com.cn
    [ "$ENABLE_DIAGNOSTIC" = 0 ] || printf '%s\n' err-up.vivo.com.cn
    [ "$ENABLE_APPSTORE_FILING" = 0 ] || printf '%s\n' az.appstore.vivo.com.cn
    [ "$ENABLE_FRAUD" = 0 ] || printf '%s\n' antifraudweb.vivo.com.cn isecure.vivo.com.cn
    [ "$ENABLE_TELESAFE" = 0 ] || printf '%s\n' telesafe.qq.com
    [ "$ENABLE_360" = 0 ] || printf '%s\n' msch.f.360.cn mvd.f.360.cn mclean.f.360.cn mvconf.f.360.cn openapi.shouji.360.cn
    return 0
}

make_plan() {
    local fam="$1" table="$2" action="$3" file="$4" before="$5" output="$6" n d port target
    printf '*%s\n:PG_OUT - [0:0]\n-F PG_OUT\n' "$table" > "$file"
    n=$(awk '$0=="-A OUTPUT -j PG_OUT"{n++} END{print n+0}' "$output")
    [ "$action" != rollback ] || n="$7"
    while [ "$n" -gt 0 ]; do printf '%s\n' '-D OUTPUT -j PG_OUT' >> "$file"; n=$((n-1)); done
    if [ "$action" = rollback ]; then
        # Keep unrelated chains/rules and their order intact during rollback.
        sed -n '/^-A PG_OUT /p' "$before" >> "$file"
        awk '$1=="-A"{n++;if($0=="-A OUTPUT -j PG_OUT") print "-I OUTPUT " n " -j PG_OUT"}' "$output" >> "$file"
        if ! grep -q '^-N PG_OUT' "$before"; then printf '%s\n' '-X PG_OUT' >> "$file"; fi
    elif [ "$action" = enabled ]; then
        target=REJECT; [ "$table" != mangle ] || target=DROP
        for d in $DOMAINS; do
            for port in 80 443; do
                printf '%s\n' "-A PG_OUT -p tcp --dport $port -m string --string \"$d\" --algo bm -j $target" >> "$file"
            done
        done
        for n in $UIDS; do printf '%s\n' "-A PG_OUT -m owner --uid-owner $n -j $target" >> "$file"; done
        printf '%s\n' '-I OUTPUT 1 -j PG_OUT' >> "$file"
    else
        printf '%s\n' '-X PG_OUT' >> "$file"
    fi
    printf 'COMMIT\n' >> "$file"
}

apply_firewall() {
    local fam table stem action uid rollback_jumps done_stems="" failed=0
    DOMAINS=""; UIDS=""
    if [ "$MASTER_ENABLE" = 1 ]; then
        DOMAINS=$(selected_domains)
        if [ "$ENABLE_UID_CLOUD" = 1 ]; then uid=$(uid_of com.bbk.cloud) || return 1; UIDS="$UIDS $uid"; fi
        if [ "$ENABLE_UID_LOGSYSTEM" = 1 ]; then uid=$(uid_of com.bbk.iqoo.logsystem) || return 1; UIDS="$UIDS $uid"; fi
    fi
    mkdir -p "$STATE/firewall" || return 1
    for fam in iptables ip6tables; do
        for table in filter mangle; do
            stem="$STATE/firewall/$fam-$table"
            "$fam" -w 10 -t "$table" -S OUTPUT > "$stem.output" || return 1
            "$fam" -w 10 -t "$table" -S PG_OUT > "$stem.before" 2>/dev/null || :
            action=enabled
            if [ "$MASTER_ENABLE" = 0 ] || { [ "$table" = mangle ] && [ "$FORCE_WITH_PROXY" = 0 ]; }; then action=disabled; fi
            make_plan "$fam" "$table" "$action" "$stem.next" "$stem.before" "$stem.output"
            rollback_jumps=1; [ "$action" = enabled ] || rollback_jumps=0
            make_plan "$fam" "$table" rollback "$stem.rollback" "$stem.before" "$stem.output" "$rollback_jumps"
            # Preflight all four tables before any table is committed.
            "${fam}-restore" -w 10 --noflush --test < "$stem.next" 2>>"$LOG" || {
                error "规则预检失败：$fam/$table，未应用"; return 1;
            }
        done
    done
    for fam in iptables ip6tables; do
        for table in filter mangle; do
            stem="$STATE/firewall/$fam-$table"
            if "${fam}-restore" -w 10 --noflush < "$stem.next" 2>>"$LOG"; then
                done_stems="$stem $done_stems"
            else
                error "规则应用失败：$fam/$table，开始回退已修改表"
                failed=1; break
            fi
        done
        [ "$failed" = 0 ] || break
    done
    if [ "$failed" = 1 ]; then
        for stem in $done_stems; do
            fam=${stem##*/}; fam=${fam%-*}
            "${fam}-restore" -w 10 --noflush < "$stem.rollback" 2>>"$LOG" || error "规则回退失败：$stem"
        done
        return 1
    fi
    log "firewall applied master=$MASTER_ENABLE vcode=$ENABLE_VCODE proxy=$FORCE_WITH_PROXY"
}

apply_all() {
    apply_firewall || return 1
    apply_components || { error '网络规则已应用；部分组件操作失败，详见实际状态'; return 1; }
}
