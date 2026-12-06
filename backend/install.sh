#!/system/bin/sh
# Called only by the staged guardd, while holding the shared operation lock.
set -eu
umask 077
stage=$1
BASE=${stage%/update-*}
SERVICE=/data/adb/service.d
INSTALL_SHELL=/system/bin/sh
names='guardd backend.sh lib.sh migration.sh boot.sh install.sh default.conf legacy-hashes.txt payload.sha256'
[ -f "$BASE/install.marker" ] || exit 77
[ ! -L "$stage" ] && [ -d "$stage" ] || exit 77
for name in $names; do
    [ -f "$stage/$name" ] && [ ! -L "$stage/$name" ] || exit 77
done
(cd "$stage" && sha256sum -c payload.sha256 >/dev/null) || exit 77
# Validate saved choices without changing them or running an old payload.
if [ -f "$BASE/config.conf" ]; then
    ( . "$stage/lib.sh"; load_config ) || exit 77
elif [ -f "$BASE/active" ]; then exit 77; fi
boot="$SERVICE/vivo-guard-toolbox.sh"
if [ -e "$boot" ]; then
    [ ! -L "$boot" ] && cmp -s "$BASE/boot.sh" "$boot" || {
        echo '开机脚本已被外部修改，尚未升级' >&2; exit 77;
    }
fi
mkdir "$stage/backup"
old_running=0
if [ -x "$BASE/guardd" ]; then
    case "$("$BASE/guardd" status)" in *DAEMON=running*) old_running=1;; esac
fi
for name in $names; do
    if [ -e "$BASE/$name" ]; then
        [ ! -L "$BASE/$name" ] && [ -f "$BASE/$name" ] || exit 77
        cp -p "$BASE/$name" "$stage/backup/$name"
    fi
    cp "$stage/$name" "$BASE/$name.next"
    if [ "$name" = guardd ]; then chmod 700 "$BASE/$name.next"; else chmod 600 "$BASE/$name.next"; fi
done
had_boot=0
if [ -f "$boot" ]; then cp -p "$boot" "$stage/backup/service-entry"; had_boot=1; fi
switched=0
finish() {
    result=$?
    trap - EXIT HUP INT TERM
    if [ "$result" != 0 ] && [ "$switched" = 1 ]; then
        # Preserve config, recovery journals and legacy archives on failure.
        [ ! -x "$BASE/guardd" ] || "$BASE/guardd" stop || :
        failed=0
        for name in $names; do
            if [ -f "$stage/backup/$name" ]; then
                cp -p "$stage/backup/$name" "$BASE/$name.next" && mv -f "$BASE/$name.next" "$BASE/$name" || failed=1
            else rm -f "$BASE/$name" || failed=1; fi
        done
        if [ "$had_boot" = 1 ]; then
            cp -p "$stage/backup/service-entry" "$boot.next" && mv -f "$boot.next" "$boot" || failed=1
        else rm -f "$boot" || failed=1; fi
        if [ "$old_running" = 1 ] && [ "$failed" = 0 ]; then "$BASE/guardd" start || :; fi
        echo '后端升级未完成；已尝试恢复旧程序，设置及恢复记录保留' >&2
    fi
    for name in $names; do rm -f "$BASE/$name.next" || :; done
    exit "$result"
}
trap finish EXIT
trap 'exit 143' HUP INT TERM
[ ! -x "$BASE/guardd" ] || "$BASE/guardd" stop
switched=1
# The manifest is moved last; a partially installed payload is not current.
for name in $names; do mv -f "$BASE/$name.next" "$BASE/$name"; done
if [ "$had_boot" = 1 ]; then
    cp "$BASE/boot.sh" "$boot.next" && chmod 700 "$boot.next" && mv -f "$boot.next" "$boot"
fi
if [ -f "$BASE/active" ]; then
    # We already own operation.lock; do not recursively invoke guardd exec.
    "$INSTALL_SHELL" "$BASE/backend.sh" repair
fi
switched=0
echo '后端已更新，原配置保留'
