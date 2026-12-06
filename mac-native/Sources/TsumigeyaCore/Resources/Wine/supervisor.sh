#!/bin/sh
# Wine 会派生 Windows 子进程。等待整个专属环境退出，避免过早放开存档导入及卸载。
wine=$1
shift
server="$(dirname "$wine")/wineserver"
status="$WINEPREFIX.exit"
phase="$WINEPREFIX.phase"
log="$WINEPREFIX.last-launch.log"
waiter=""
write_status() {
    printf '%s\n' "$1" > "$status.tmp.$$" && mv -f "$status.tmp.$$" "$status"
}
write_phase() {
    printf '%s\n' "$1" > "$phase.tmp.$$" && mv -f "$phase.tmp.$$" "$phase"
}
clear_phase() {
    rm -f "$phase" "$phase.tmp.$$"
}
stop() {
    trap '' TERM INT
    "$server" -k
    "$server" -w
    if [ -n "$waiter" ]; then
        kill "$waiter" 2>/dev/null || true
        wait "$waiter" 2>/dev/null || true
    fi
    clear_phase
    write_status 143
    exit 143
}
trap stop TERM INT
# /bin/sh 受 SIP 保护会在入口剥离 DYLD_*，由非 DYLD 变量在子进程前重新导出。
if [ -n "$TSUMIGEYA_WINE_FRAMEWORKS" ]; then
    export DYLD_FALLBACK_LIBRARY_PATH="$TSUMIGEYA_WINE_FRAMEWORKS:/usr/lib"
    export DYLD_FALLBACK_FRAMEWORK_PATH="$TSUMIGEYA_WINE_FRAMEWORKS"
fi
if [ "$TSUMIGEYA_WINE_APPEND_LOG" != "1" ]; then
    : > "$log"
fi
# 首次初始化、重修字体映射或应用兼容配置时标记 initializing，便于界面区分环境准备与正式运行。
if [ ! -f "$WINEPREFIX/system.reg" ] || [ -f "$WINEPREFIX.fonts.reg" ] || [ -f "$WINEPREFIX.config.reg" ]; then
    write_phase initializing
    if [ ! -f "$WINEPREFIX/system.reg" ]; then
        "$wine" wineboot -u >> "$log" 2>&1 &
        wait $! || { clear_phase; write_status 1; exit 1; }
    fi
    if [ -f "$WINEPREFIX.fonts.reg" ]; then
        "$wine" regedit /S "$WINEPREFIX.fonts.reg" >> "$log" 2>&1 &
        wait $! || { clear_phase; write_status 1; exit 1; }
        rm -f "$WINEPREFIX.fonts.reg"
    fi
    if [ -f "$WINEPREFIX.config.reg" ]; then
        "$wine" regedit /S "$WINEPREFIX.config.reg" >> "$log" 2>&1 &
        wait $! || { clear_phase; write_status 1; exit 1; }
        mv -f "$WINEPREFIX.config.reg" "$WINEPREFIX.config.reg.applied"
    fi
fi
write_phase running
"$wine" "$@" >> "$log" 2>&1 &
child=$!
wait "$child"
result=$?
# 即使入口交接后退出，也要等同一 WINEPREFIX 的实际游戏结束。
"$server" -w &
waiter=$!
wait "$waiter"
clear_phase
write_status "$result"
exit "$result"
