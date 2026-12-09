#!/bin/sh
# Helper for the Fern tools in the NickelMenu long-press list.
# Kobo Libra Colour (390), firmware 6.0.279225, Qt6 NickelMenu fork-v1.5 (Fern build).
# Installed at /mnt/onboard/.adds/fern-tools/tools.sh and run by NickelMenu with /bin/sh.
#
# NickelMenu's cmd_output throws away the output when a command exits non-zero and
# shows only "process exited with status N". So every message meant for the reader
# is printed with exit 0. Only "confirm" uses its exit status, and it runs quiet.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
# The Mac checks add stand-ins for Kobo-only commands such as logread.
[ -n "${FERN_TOOLS_ROOT:-}" ] && PATH=$FERN_TOOLS_ROOT/bin:$PATH
export PATH
cd / || exit 1

# Empty on the Kobo. The Mac checks point it at a scratch folder.
root=${FERN_TOOLS_ROOT:-}
board=$root/mnt/onboard
reader=$board/.adds/koreader

say() { printf '%s\n' "$1"; exit 0; }

reader_running() { pidof koreader.sh reader.lua >/dev/null 2>&1; }

wifi_address() {
    # Same lookup as the SSH helper: the kernel's wireless interfaces first.
    for dev in $(awk 'NR > 2 {sub(/:$/, "", $1); print $1}' "$root/proc/net/wireless" 2>/dev/null) wlan0 mlan0; do
        [ -d "$root/sys/class/net/$dev" ] || continue
        address=$(ip -4 addr show dev "$dev" 2>/dev/null |
            awk '$1 == "inet" {split($2, a, "/"); print a[1]; exit}')
        if [ -n "$address" ]; then echo "$address"; return 0; fi
    done
    return 1
}

# Read-only. Seven short lines (eight in safe mode), well under cmd_output's 500-character limit.
info() {
    address=$(wifi_address) || address='not connected'
    echo "Wi-Fi address: $address"

    ssh=off
    if [ -r "$board/.adds/local-ssh/control.sh" ]; then
        status=$(/bin/sh "$board/.adds/local-ssh/control.sh" status 2>/dev/null) && ssh="on at $status"
    fi
    echo "SSH: $ssh"

    battery=unknown
    for supply in battery bd71827_bat; do
        level=$(cat "$root/sys/class/power_supply/$supply/capacity" 2>/dev/null) || continue
        state=$(cat "$root/sys/class/power_supply/$supply/status" 2>/dev/null) || state=
        battery="$level%${state:+, $state}"
        break
    done
    echo "Battery: $battery"

    space=$(df -kP "$board" 2>/dev/null |
        awk 'NR == 2 {printf "%.1f GB free of %.1f GB", $4 / 1048576, $2 / 1048576}')
    echo "Storage: ${space:-unknown}"

    base=$(head -n 1 "$reader/git-rev" 2>/dev/null) || base=
    echo "Fern base: ${base:+KOReader }${base:-not installed}"
    if [ -e "$reader/patches/.patches_disabled" ]; then
        echo 'Fern safe mode: ON (patches are off)'
    fi

    firmware=$(awk -F, 'NR == 1 {print $3}' "$board/.kobo/version" 2>/dev/null)
    echo "Firmware: ${firmware:-unknown}"

    menu=$(head -n 1 "$board/.adds/.nm.initialized" 2>/dev/null) || menu=
    echo "Menu: ${menu:-unknown}"
    exit 0
}

# Two-tap confirmation for Restart and Power off. NickelMenu has no yes/no dialog.
# First tap: remember the time and exit 1 (the menu shows "tap again").
# Second tap 1 to 10 seconds later: exit 0 (the menu runs the action). The 1-second
# minimum keeps a touch delivered twice from confirming on its own.
# The marker lives in /tmp, which is cleared at every boot, and also records the
# boot ID, so a marker that somehow survives a restart never matches.
confirm() {
    case "${1:-}" in restart|poweroff) ;; *) exit 2 ;; esac
    marker=$root/tmp/fern-tools-confirm-$1
    # Uptime in hundredths of a second, so the 1-second minimum is a real gap
    # and not just a crossed second boundary.
    # %.0f rounds and stays exact past 32 bits; busybox awk caps %d at 2^31.
    now=$(awk '{printf "%.0f", $1 * 100}' "$root/proc/uptime" 2>/dev/null)
    case "$now" in ''|*[!0-9]*) exit 2 ;; esac
    boot=$(cat "$root/proc/sys/kernel/random/boot_id" 2>/dev/null) || boot=
    armed_boot= armed=
    read -r armed_boot armed <"$marker" 2>/dev/null
    rm -f "$marker"
    # Leading zeros would be read as octal by the shell, so they never match.
    case "$armed" in ''|0?*|*[!0-9]*) armed= ;; esac
    [ "$armed_boot" = "boot:${boot:-none}" ] || armed=
    if [ -n "$armed" ] && [ $((now - armed)) -ge 100 ] && [ $((now - armed)) -le 1000 ]; then
        exit 0
    fi
    echo "boot:${boot:-none} $now" >"$marker" || exit 2
    exit 1
}

# KOReader v2026.07.1 skips every user patch while this marker file exists
# (frontend/userpatch.lua). Fern's launcher and the patches themselves stay untouched.
safe_mode() {
    marker=$reader/patches/.patches_disabled
    [ -d "$reader/patches" ] || say 'Fern patches folder not found. Nothing changed.'
    reader_running && say 'Close Fern first. Nothing changed.'
    if [ -e "$marker" ]; then
        rm -f "$marker" || say 'Could not turn safe mode off.'
        sync
        say 'Safe mode is OFF. Fern loads its patches again on the next launch.'
    fi
    touch "$marker" 2>/dev/null || say 'Could not turn safe mode on.'
    sync
    say 'Safe mode is ON. The next launch opens plain KOReader without Fern patches. Battery level, sleep, the SSH entry and read-along page layout can be wrong in this mode. Tap Fern safe mode again to turn it off.'
}

# Removes only the rendered-page cache. Books, settings and progress are elsewhere.
clear_cache() {
    cache=$reader/cache/cr3cache
    reader_running && say 'Close Fern first. Nothing changed.'
    [ -d "$cache" ] || say 'The page cache is already empty.'
    size=$(du -sh "$cache" 2>/dev/null | awk '{print $1}')
    rm -rf "$cache" || say 'Could not clear the page cache.'
    mkdir -p "$cache"
    sync
    say "Cleared ${size:-the page cache}. Each book takes longer to open the first time."
}

# Copies the menu and launcher lines of the system log to USB storage.
save_log() {
    out=$board/.adds/fern-tools/menu-log.txt
    command -v logread >/dev/null 2>&1 || say 'The system log is not available. Nothing saved.'
    logread 2>/dev/null | grep -i -E 'nickelmenu|koreader-launch' | tail -n 400 >"$out.new"
    [ -s "$out.new" ] || { rm -f "$out.new"; say 'No menu or launcher lines in the system log. Nothing saved.'; }
    mv "$out.new" "$out" || say 'Could not save the log.'
    sync
    lines=$(wc -l <"$out" | tr -d ' ')
    say "Saved $lines log lines to .adds/fern-tools/menu-log.txt. Copy it over USB."
}

# The power guard answers first, so a failed account check can never confirm.
[ "${1:-}" = confirm ] && confirm "${2:-}"
[ "$(id -u)" = 0 ] || [ -n "$root" ] || say 'These tools need the Kobo root account.'
case "${1:-}" in
    info) info ;;
    safe-mode) safe_mode ;;
    clear-cache) clear_cache ;;
    save-log) save_log ;;
    # Non-zero, so a mismatched install can never pass for a confirmed tap.
    *) printf '%s\n' 'Unknown tool.'; exit 2 ;;
esac
