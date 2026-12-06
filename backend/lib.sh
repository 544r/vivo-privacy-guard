#!/system/bin/sh
# This file is trusted code. No configuration file is sourced as shell code.
KEYS='MASTER_ENABLE ENABLE_STSDK ENABLE_VCODE ENABLE_AD ENABLE_INSTALL_STATS ENABLE_DIAGNOSTIC ENABLE_APPSTORE_FILING ENABLE_FRAUD ENABLE_TELESAFE ENABLE_360 ENABLE_UID_CLOUD ENABLE_UID_LOGSYSTEM FORCE_WITH_PROXY DISABLE_IQOO_FRAUD DISABLE_PHONE_FRAUD DISABLE_WORD_DETECT UPDATE_PAUSE SCAN_ENABLE DISABLE_SCAN DISABLE_SCAN_UI DISABLE_PUSH'
PRIV_KEYS='MASTER_ENABLE ENABLE_STSDK ENABLE_VCODE ENABLE_AD ENABLE_INSTALL_STATS ENABLE_DIAGNOSTIC ENABLE_APPSTORE_FILING ENABLE_FRAUD ENABLE_TELESAFE ENABLE_360 ENABLE_UID_CLOUD ENABLE_UID_LOGSYSTEM FORCE_WITH_PROXY DISABLE_IQOO_FRAUD DISABLE_PHONE_FRAUD DISABLE_WORD_DETECT'
LEGACY='zz-vivo-privacy-guard zz-vivo-update-pause zz-iqoo-scan-guard'
COMPONENT_IDS='iqoo phone words scan_receiver scan_service scan_check scan_auto scan_activity scan_setting scan_detail scan_push'
SETTINGS='global:vivo_update_available:0 global:process_active_update_available:0 global:delayed_boot_active_update_available:0 global:ota_disable_automatic_update:1 global:vivo_update_intelligent_installation:0 system:bbk_update_notice:-1'
say_error() { printf '%s\n' "$*" >&2; log "ERROR $*"; }
log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$BASE/backend.log"; }
valid_key() { case " $KEYS " in *" $1 "*) return 0;; *) return 1;; esac; }
load_file() {
    local file="$1" allowed="$2" required="$3" k v seen=' '
    [ -f "$file" ] || { say_error "缺少配置：$file"; return 1; }
    while IFS='=' read -r k v || [ -n "$k" ]; do
        case "$k" in ''|'#'*) continue;; esac
        case " $allowed " in *" $k "*) ;; *) say_error "未知配置项：$k"; return 1;; esac
        valid_key "$k" || return 1
        case "$v" in 0|1) ;; *) say_error "无效配置值：$k"; return 1;; esac
        case "$seen" in *" $k "*) say_error "重复配置项：$k"; return 1;; esac
        eval "$k=$v"; seen="$seen$k "
    done < "$file"
    if [ "$required" = 1 ]; then
        for k in $allowed; do case "$seen" in *" $k "*) ;; *) say_error "缺少配置项：$k"; return 1;; esac; done
    fi
}
emit_config() { local k; for k in $KEYS; do eval "printf '%s=%s\n' '$k' \"\$$k\""; done; }
load_config() { load_file "$BASE/config.conf" "$KEYS" 1; }
save_config() { emit_config > "$BASE/config.next" && chmod 600 "$BASE/config.next" && mv -f "$BASE/config.next" "$BASE/config.conf"; }
defaults() { load_file "$BASE/default.conf" "$KEYS" 1; }
legacy_enabled() { [ -d "$MODS/$1" ] && [ ! -f "$MODS/$1/disable" ] && [ ! -f "$MODS/$1/remove" ]; }
import_config() {
    defaults || return 1
    if [ -d "$MODS/zz-vivo-privacy-guard" ]; then
        load_file "$MODS/zz-vivo-privacy-guard/config.conf" "$PRIV_KEYS" 1 || return 1
        legacy_enabled zz-vivo-privacy-guard || MASTER_ENABLE=0
    fi
    if [ -d "$MODS/zz-vivo-update-pause" ]; then
        UPDATE_PAUSE=$(cat "$MODS/zz-vivo-update-pause/pause.conf") || return 1
        case "$UPDATE_PAUSE" in 0|1) ;; *) say_error '旧更新暂停配置损坏，请在旧模块确认开关'; return 1;; esac
        legacy_enabled zz-vivo-update-pause || UPDATE_PAUSE=0
    fi
    if [ -d "$MODS/zz-iqoo-scan-guard" ]; then
        load_file "$MODS/zz-iqoo-scan-guard/config.conf" 'DISABLE_SCAN DISABLE_SCAN_UI DISABLE_PUSH' 1 || return 1
        if legacy_enabled zz-iqoo-scan-guard; then SCAN_ENABLE=1; fi
    fi
}
packages() {
    [ -f "$RUN/packages" ] && return 0
    local out
    out=$(pm list packages -U --user 0 2>&1) || { say_error '无法读取应用 UID'; return 1; }
    printf '%s\n' "$out" > "$RUN/packages"
}
uid_of() {
    packages || return 1
    local uid count
    uid=$(awk -v p="package:$1" '$1==p {sub(/^uid:/,"",$2);print $2}' "$RUN/packages")
    case "$uid" in ''|*[!0-9]*) say_error "应用缺失或 UID 不明确：$1"; return 1;; esac
    [ "$uid" -ge 10000 ] || { say_error "拒绝拦截系统共享 UID：$1"; return 1; }
    count=$(awk -v u="uid:$uid" '$2==u{n++}END{print n+0}' "$RUN/packages")
    [ "$count" = 1 ] || { say_error "拒绝拦截多个应用共用的 UID：$1"; return 1; }
    printf '%s\n' "$uid"
}
component_info() {
    local cls key scope
    case "$1" in
        iqoo) CMP='com.iqoo.secure/com.iqoo.secure.vaf.service.AntiFraudDetectService'; key=DISABLE_IQOO_FRAUD; scope=$MASTER_ENABLE;;
        phone) CMP='com.vivo.safecenter/com.vivo.safecenter.antiphonefraud.AntiPhoneFraudService'; key=DISABLE_PHONE_FRAUD; scope=$MASTER_ENABLE;;
        words) CMP='com.vivo.safecenter/com.vivo.safecenter.detection.DetectWordsService'; key=DISABLE_WORD_DETECT; scope=$MASTER_ENABLE;;
        scan_receiver) cls=virusscan.receiver.ScanActionReceiver; key=DISABLE_SCAN; scope=$SCAN_ENABLE;;
        scan_service) cls=service.VirusScanService; key=DISABLE_SCAN; scope=$SCAN_ENABLE;;
        scan_check) cls=ui.securitycheck.activity.SecurityCheckActivity; key=DISABLE_SCAN_UI; scope=$SCAN_ENABLE;;
        scan_auto) cls=ui.securitycheck.activity.SecurityCheckAutoActivity; key=DISABLE_SCAN_UI; scope=$SCAN_ENABLE;;
        scan_activity) cls=ui.virusscan.VirusScanActivity; key=DISABLE_SCAN_UI; scope=$SCAN_ENABLE;;
        scan_setting) cls=ui.virusscan.VirusScanSetting; key=DISABLE_SCAN_UI; scope=$SCAN_ENABLE;;
        scan_detail) cls=ui.virusscan.VirusDetailActivity; key=DISABLE_SCAN_UI; scope=$SCAN_ENABLE;;
        scan_push) cls=push.PushMessageReceiverImpl; key=DISABLE_PUSH; scope=$SCAN_ENABLE;;
        *) return 1;;
    esac
    [ -z "$cls" ] || CMP="com.iqoo.secure/com.iqoo.secure.$cls"
    eval "WANT=\$$key"
    [ "$scope" = 1 ] || WANT=0
}
component_state() {
    local dump file="$RUN/package.${1%%/*}"
    if [ ! -f "$file" ]; then
        dump=$(dumpsys package "${1%%/*}" 2>&1) || return 1
        printf '%s\n' "$dump" > "$file"
    fi
    awk -v target="${1#*/}" '
        /^[[:space:]]*User 0:.*installed=true/ && !seen {active=1;seen=1;next}
        active && /^[[:space:]]*User [0-9]+:/ {active=0}
        active && /disabledComponents:/ {section="disabled";next}
        active && /enabledComponents:/ {section="enabled";next}
        active {v=$0;gsub(/^[[:space:]]+|[[:space:]]+$/,"",v);if(v==target&&section!="")result=section;if(v~/:$/)section=""}
        END {if(!seen)exit 1;print(result==""?"default":result)}' "$file"
}
set_component() {
    local cmd out actual
    case "$2" in disabled) cmd=disable;; enabled) cmd=enable;; default) cmd=default-state;; *) return 1;; esac
    out=$(pm "$cmd" --user 0 "$1" 2>&1)
    rm -f "$RUN/package.${1%%/*}"
    actual=$(component_state "$1") || return 1
    [ "$actual" = "$2" ] || { say_error "组件操作未生效：${1#*/}；$out"; return 1; }
    log "component ${1#*/} -> $actual"
}
components_apply() {
    local id current baseline origin file
    for id in $COMPONENT_IDS; do
        component_info "$id" || return 1
        file="$STATE/$id.baseline"
        [ "$WANT" = 1 ] || [ -f "$file" ] || continue
        current=$(component_state "$CMP") || { say_error "组件所属应用不可用：$CMP"; return 1; }
        if [ "$WANT" = 1 ]; then
            [ -f "$file" ] || printf '%s tracked\n' "$current" > "$file" || return 1
            [ "$current" = disabled ] || set_component "$CMP" disabled || return 1
        else
            read -r baseline origin < "$file"
            case "$baseline" in default|enabled|disabled) ;; *) say_error "恢复记录损坏：$id"; return 1;; esac
            # A third party may have changed this after our last disable.
            if [ "$current" = disabled ] && [ "$current" != "$baseline" ]; then
                set_component "$CMP" "$baseline" || return 1
            elif [ "$current" != "$baseline" ]; then log "preserved external component state $id=$current"; fi
            rm -f "$file"
        fi
    done
}
components_check() {
    local id current failed=0
    for id in $COMPONENT_IDS; do
        component_info "$id" || return 1
        if [ "$WANT" = 1 ]; then
            current=$(component_state "$CMP") || current=unknown
            printf 'COMP_%s=%s\n' "$id" "$current"
            [ "$current" = disabled ] || failed=1
        elif [ -f "$STATE/$id.baseline" ]; then failed=1; fi
    done
    return "$failed"
}
settings_apply() {
    local item ns key want current original file out
    for item in $SETTINGS; do
        ns=${item%%:*}; item=${item#*:}; key=${item%%:*}; want=${item#*:}; file="$STATE/setting.$key"
        [ "$UPDATE_PAUSE" = 1 ] || [ -f "$file" ] || continue
        current=$(settings get "$ns" "$key" 2>&1) || return 1
        case "$current" in null|0|1|-1) ;; *)
            case "$current" in ''|*[!0-9-]*) say_error "设置值格式未知：$key"; return 1;; esac;;
        esac
        if [ "$UPDATE_PAUSE" = 1 ]; then
            [ -f "$file" ] || printf '%s\n' "$current" > "$file" || return 1
            [ "$current" != "$want" ] || continue
            out=$(settings put "$ns" "$key" "$want" 2>&1) || return 1
            [ "$(settings get "$ns" "$key")" = "$want" ] || { say_error "设置未生效：$key"; return 1; }
        else
            original=$(cat "$file") || return 1
            case "$original" in null) ;; ''|*[!0-9-]*) say_error "设置恢复记录损坏：$key"; return 1;; esac
            if [ "$current" = "$want" ] && [ "$current" != "$original" ]; then
                if [ "$original" = null ]; then out=$(settings delete "$ns" "$key" 2>&1); else out=$(settings put "$ns" "$key" "$original" 2>&1); fi
                [ "$(settings get "$ns" "$key")" = "$original" ] || { say_error "设置恢复未生效：$key"; return 1; }
            elif [ "$current" != "$original" ]; then log "preserved external setting $key=$current"; fi
            rm -f "$file"
        fi
    done
}
settings_check() {
    local item ns key want failed=0 file
    # One snapshot per namespace avoids starting the settings command six
    # times for a foreground check. Never reuse this across invocations or
    # in update-tick, whose six targeted reads remain unchanged.
    if [ "$UPDATE_PAUSE" = 1 ]; then
        for ns in global system; do
            settings list "$ns" > "$RUN/settings.$ns" 2>/dev/null || return 1
        done
    fi
    for item in $SETTINGS; do
        ns=${item%%:*}; item=${item#*:}; key=${item%%:*}; want=${item#*:}
        if [ "$UPDATE_PAUSE" = 1 ]; then
            file="$RUN/settings.$ns"
            awk -v key="$key" -v want="$want" '
                index($0,key "=")==1 {n++;value=substr($0,length(key)+2)}
                END {exit !(n==1 && value==want)}' "$file" || failed=1
        elif [ -f "$STATE/setting.$key" ]; then failed=1; fi
    done
    return "$failed"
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
fw_desired() {
    local table="$1" file="$2" d port uid target=REJECT
    [ "$table" != mangle ] || target=DROP
    : > "$file"
    if [ "$MASTER_ENABLE" = 1 ] && { [ "$table" = filter ] || [ "$FORCE_WITH_PROXY" = 1 ]; }; then
        for d in $(selected_domains); do for port in 80 443; do
            printf '%s\n' "-A VG_PRIV -p tcp -m tcp --dport $port -m string --string \"$d\" --algo bm -j $target" >> "$file"
        done; done
        if [ "$ENABLE_UID_CLOUD" = 1 ]; then uid=$(uid_of com.bbk.cloud) || return 1; printf '%s\n' "-A VG_PRIV -m owner --uid-owner $uid -j $target" >> "$file"; fi
        if [ "$ENABLE_UID_LOGSYSTEM" = 1 ]; then uid=$(uid_of com.bbk.iqoo.logsystem) || return 1; printf '%s\n' "-A VG_PRIV -m owner --uid-owner $uid -j $target" >> "$file"; fi
    fi
    if [ "$UPDATE_PAUSE" = 1 ]; then
        for d in com.bbk.updater com.vivo.cota; do
            uid=$(uid_of "$d") || return 1
            printf '%s\n' "-A VG_UPD -m owner --uid-owner $uid -j $target" >> "$file"
        done
        printf '%s\n' "-A VG_UPD -p tcp -m tcp --dport 443 -m owner --uid-owner 1000 -m string --string \"romsp-unifyconfig.vivo.com.cn\" --algo bm -j $target" >> "$file"
    fi
}
fw_snapshot() {
    local fam="$1" table="$2" file="$3" out
    out=$("$fam" -w 5 -t "$table" -S 2>&1) || { say_error "无法读取网络规则：$fam/$table"; return 1; }
    printf '%s\n' "$out" > "$file"
}
fw_matches() {
    local snap="$1" desired="$2" chain expected actual first count=0
    { sed -n '/^-A VG_PRIV /p' "$snap"; sed -n '/^-A VG_UPD /p' "$snap"; } |
        sed 's/ --to 65535//g;s/ --reject-with icmp-port-unreachable//g;s/ --reject-with icmp6-port-unreachable//g' > "$RUN/current.rules"
    cmp -s "$RUN/current.rules" "$desired" || return 1
    for chain in VG_PRIV VG_UPD; do
        expected=0; grep -q "^-A $chain " "$desired" && expected=1
        actual=$(awk -v c="$chain" '$0=="-A OUTPUT -j "c{n++}END{print n+0}' "$snap")
        [ "$actual" = "$expected" ] || return 1
        if [ "$expected" = 1 ]; then
            count=$((count+1))
            first=$(awk -v n="$count" '$1=="-A"&&$2=="OUTPUT"{i++;if(i==n)print $0}' "$snap")
            [ "$first" = "-A OUTPUT -j $chain" ] || return 1
        else
            grep -q "^-N $chain$" "$snap" && return 1
        fi
    done
    return 0
}
fw_plan() {
    local table="$1" snap="$2" desired="$3" out="$4" chain n position=0
    printf '*%s\n' "$table" > "$out"
    for chain in VG_PRIV VG_UPD; do
        printf ':%s - [0:0]\n-F %s\n' "$chain" "$chain" >> "$out"
        n=$(awk -v c="$chain" '$0=="-A OUTPUT -j "c{n++}END{print n+0}' "$snap")
        while [ "$n" -gt 0 ]; do printf '%s\n' "-D OUTPUT -j $chain" >> "$out"; n=$((n-1)); done
    done
    cat "$desired" >> "$out"
    for chain in VG_PRIV VG_UPD; do
        if grep -q "^-A $chain " "$desired"; then position=$((position+1)); printf '%s\n' "-I OUTPUT $position -j $chain" >> "$out"
        else printf '%s\n' "-X $chain" >> "$out"; fi
    done
    printf 'COMMIT\n' >> "$out"
}
fw_rollback_plan() {
    local table="$1" before="$2" now="$3" out="$4" chain n
    printf '*%s\n' "$table" > "$out"
    for chain in VG_PRIV VG_UPD; do
        printf ':%s - [0:0]\n-F %s\n' "$chain" "$chain" >> "$out"
        n=$(awk -v c="$chain" '$0=="-A OUTPUT -j "c{n++}END{print n+0}' "$now")
        while [ "$n" -gt 0 ]; do printf '%s\n' "-D OUTPUT -j $chain" >> "$out"; n=$((n-1)); done
        sed -n "/^-A $chain /p" "$before" >> "$out"
        grep -q "^-N $chain$" "$before" || printf '%s\n' "-X $chain" >> "$out"
    done
    awk '$1=="-A"&&$2=="OUTPUT"{n++;if($0=="-A OUTPUT -j VG_PRIV"||$0=="-A OUTPUT -j VG_UPD")print "-I OUTPUT "n" -j "$4}' "$before" >> "$out"
    printf 'COMMIT\n' >> "$out"
}
fw_prepare() {
    local table fam stem
    FW_CHANGED=''
    for table in filter mangle; do fw_desired "$table" "$RUN/$table.desired" || return 1; done
    for fam in iptables ip6tables; do for table in filter mangle; do
        stem="$RUN/$fam.$table"
        fw_snapshot "$fam" "$table" "$stem.before" || return 1
        if [ ! -f "$STATE/firewall-owned" ] && grep -qE '^-N VG_(PRIV|UPD)$' "$stem.before"; then say_error '同名规则链已存在但缺少归属记录，拒绝接管'; return 1; fi
        fw_matches "$stem.before" "$RUN/$table.desired" && continue
        fw_plan "$table" "$stem.before" "$RUN/$table.desired" "$stem.plan"
        "${fam}-restore" -w 5 --noflush --test < "$stem.plan" || { say_error "网络规则预检失败：$fam/$table"; return 1; }
        FW_CHANGED="$FW_CHANGED $fam:$table"
    done; done
}
fw_apply() {
    local item fam table stem done_items='' failed=0
    fw_prepare || return 1
    [ -n "$FW_CHANGED" ] || return 0
    : > "$STATE/firewall-owned"
    for item in $FW_CHANGED; do
        fam=${item%:*}; table=${item#*:}; stem="$RUN/$fam.$table"
        if "${fam}-restore" -w 5 --noflush < "$stem.plan"; then done_items="$item $done_items"
        else say_error "网络规则应用失败：$item"; failed=1; break; fi
    done
    if [ "$failed" = 1 ]; then
        for item in $done_items; do
            fam=${item%:*}; table=${item#*:}; stem="$RUN/$fam.$table"
            fw_snapshot "$fam" "$table" "$stem.current" || continue
            fw_rollback_plan "$table" "$stem.before" "$stem.current" "$stem.rollback"
            "${fam}-restore" -w 5 --noflush < "$stem.rollback" || say_error "规则回退失败：$item"
        done
        return 1
    fi
    log 'owned firewall rules reconciled'
}
fw_check() {
    local table fam failed=0
    for table in filter mangle; do fw_desired "$table" "$RUN/$table.desired" || return 1; done
    for fam in iptables ip6tables; do for table in filter mangle; do
        fw_snapshot "$fam" "$table" "$RUN/check" || return 1
        fw_matches "$RUN/check" "$RUN/$table.desired" || failed=1
    done; done
    return "$failed"
}
