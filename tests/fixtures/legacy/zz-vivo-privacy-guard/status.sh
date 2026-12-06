#!/system/bin/sh
MODDIR=${0%/*}
. "$MODDIR/lib.sh"
load_config || exit 1
printf '配置：总开关=%s，VCode=%s\n' "$MASTER_ENABLE" "$ENABLE_VCODE"
for fam in iptables ip6tables; do
    for table in filter mangle; do
        rules=$("$fam" -w 5 -t "$table" -S PG_OUT 2>/dev/null)
        output=$("$fam" -w 5 -t "$table" -S OUTPUT 2>/dev/null) || { echo "$fam/$table：无法读取"; continue; }
        count=$(printf '%s\n' "$rules" | grep -c '^-A PG_OUT ')
        jumps=$(printf '%s\n' "$output" | grep -c '^-A OUTPUT -j PG_OUT$')
        vcode=$(printf '%s\n' "$rules" | grep -c 'vcode-o[dr]\.vivo\.com\.cn')
        printf '%s/%s：规则=%s，入口=%s，VCode规则=%s\n' "$fam" "$table" "$count" "$jumps" "$vcode"
    done
done
for id in $COMPONENTS; do
    component_info "$id"
    current=$(component_state "$CMP") || current=unknown
    case "$current" in disabled) label=已禁用;; enabled) label=显式启用;; default) label=系统默认;; *) label=读取失败;; esac
    printf '%s：%s；请求禁用=%s' "${CMP##*.}" "$label" "$WANT"
    if [ -f "$STATE/$id.baseline" ]; then
        read -r baseline origin < "$STATE/$id.baseline"
        printf '；关闭后恢复=%s' "$baseline"
        [ "$origin" != legacy ] || printf '（旧版记录，恢复系统默认）'
    elif [ "$current" = disabled ] && [ "$WANT" = 0 ]; then
        printf '；无本模块恢复记录，未擅自启用'
    fi
    printf '\n'
done
