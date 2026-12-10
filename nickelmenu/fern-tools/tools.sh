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

# Radio log: what is needed to date a MediaTek Wi-Fi and Bluetooth radio wedge
# (docs/wifi-radio.md). The kernel log, the system log and Fern's radio markers all
# live in RAM, so a restart erases them. This copies them to USB storage first.
# Read-only toward the radio: it never writes to /dev/wmt*, and changes no Wi-Fi,
# Bluetooth, Kobo or Fern setting. Nothing is sent anywhere.
radio_keep=5          # saved radio logs kept; older ones are deleted
radio_wait=2          # seconds each log reader may run (two readers, inside cmd_output's 9 s)
kernel_lines=8000     # newest kernel log lines kept: the whole ring buffer, normally
system_lines=2000     # newest radio lines kept from the system log
radio_pattern='wpa_supplicant|wpa_cli|dhcpcd|udhcpc|wlan|wifi|wi-fi|wireless|network|wmt|connsys|mtk_wcn|bluetooth|bluez|bluealsa|hci[0-9]|btif|nickelmenu|koreader-launch|usb|suspend|resume'

# Runs a command with its output in a file and stops it after $radio_wait seconds.
# Prints "stopped" when it had to stop it. Whatever was read is kept.
bounded() { # file command...
    file=$1; shift
    "$@" >"$file" 2>/dev/null &
    job=$!
    # The watcher has no stdout, so it can't keep cmd_output waiting.
    ( sleep "$radio_wait"; kill "$job" 2>/dev/null ) >/dev/null 2>&1 &
    watcher=$!
    wait "$job"
    status=$?
    kill "$watcher" 2>/dev/null
    [ "$status" -gt 128 ] && echo stopped
    return 0
}

# Stock firmware 6 starts syslogd with a log file (/etc/syslog-startup.conf:
# /var/log/messages, on tmpfs, rotated to messages.0). logread reads the other kind,
# an in-memory buffer, so it is the fallback when there is no file.
# Run only through bounded: exec makes the reader the background job itself, so
# stopping the job stops the reader instead of leaving it running.
system_log() {
    messages=$root/var/log/messages
    [ -f "$messages" ] && exec cat "$messages.0" "$messages" 2>/dev/null
    command -v logread >/dev/null 2>&1 || return 1
    exec logread
}

exists() { if [ -e "$1" ]; then echo present; else echo absent; fi; }

marker_state() { # path; the marker's time is when Fern recorded the fault
    if [ -e "$1" ]; then
        since=$(date -r "$1" '+%Y-%m-%d %H:%M:%S' 2>/dev/null) || since=
        echo "present${since:+ (since $since)}"
    else
        echo absent
    fi
}

radio_log() {
    dir=$board/.adds/fern-tools
    saved=$(date '+%Y-%m-%d %H:%M:%S %Z' 2>/dev/null) || saved=
    stamp=$(echo "$saved" | awk '{gsub(/-/, "", $1); gsub(/:/, "", $2); print $1 "-" $2}')
    case "$stamp" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]) ;;
        *) stamp=unknown-time ;;
    esac
    name=radio-log-$stamp.txt
    work=$dir/.radio-log-$$
    # A run stopped at cmd_output's limit leaves its work files. Remove those of runs
    # that have ended; only this tool's own work files match.
    ls -a "$dir" 2>/dev/null | grep -E '^\.radio-log-[0-9]+(\.kernel|\.system)?$' | while read -r old; do
        pid=${old#.radio-log-}
        [ -d "$root/proc/${pid%%.*}" ] || rm -f "$dir/$old"
    done
    # Only the result line reaches the screen: cmd_output shows stderr too, and the
    # shell reports the readers it stops there.
    exec 2>/dev/null
    trap 'rm -f "$work" "$work.kernel" "$work.system"' EXIT
    # Not ":": a failed redirection on a special builtin ends the whole shell.
    true >"$work" || say 'Could not save the radio log. Check the free storage.'

    notes= kernel=0 system=0
    true >"$work.kernel"
    if ! command -v dmesg >/dev/null 2>&1; then
        notes="$notes The kernel log was not available."
    elif [ "$(bounded "$work.kernel" dmesg)" = stopped ]; then
        notes="$notes The kernel log reader stopped after $radio_wait s; the part read was kept."
    elif [ ! -s "$work.kernel" ]; then
        notes="$notes The kernel log was not available."
    fi
    [ -s "$work.kernel" ] && kernel=$(tail -n "$kernel_lines" "$work.kernel" | wc -l | tr -d ' ')

    if [ "$(bounded "$work.system" system_log)" = stopped ]; then
        notes="$notes The system log reader stopped after $radio_wait s; the part read was kept."
    elif [ ! -s "$work.system" ]; then
        notes="$notes The system log was not available."
    fi
    if [ -s "$work.system" ]; then
        system=$(grep -i -E "$radio_pattern" "$work.system" | tail -n "$system_lines" | wc -l | tr -d ' ')
        [ "$system" -gt 0 ] || notes="$notes The system log has no radio lines."
    fi

    fault=$(marker_state "$root/tmp/fern-wifi-radio-fault")
    uptime=$(awk '{print $1}' "$root/proc/uptime" 2>/dev/null)
    if grep -q '^wlan_drv_gen4m ' "$root/proc/modules" 2>/dev/null; then module=loaded; else module='not loaded'; fi
    {
        echo 'Fern radio log'
        echo 'This file stays on the Kobo. It can contain network names and device addresses: check it before sharing it.'
        echo "Saved: ${saved:-unknown}"
        echo "Uptime: ${uptime:-unknown} s. Kernel log times count from boot: a line at T s is (uptime - T) s older than the time saved."
        echo
        echo '== Radio state =='
        echo "Wi-Fi radio fault marker (/tmp/fern-wifi-radio-fault): $fault"
        echo "Wi-Fi power-off failure marker (/tmp/fern-wifi-off-failed): $(marker_state "$root/tmp/fern-wifi-off-failed")"
        echo "Wi-Fi interface wlan0: $(exists "$root/sys/class/net/wlan0")"
        echo "Wi-Fi driver module wlan_drv_gen4m: $module"
        echo "Bluetooth adapter hci0: $(exists "$root/sys/class/bluetooth/hci0")"
        echo
        echo "== System log: radio lines (newest $system_lines) =="
        [ -s "$work.system" ] && grep -i -E "$radio_pattern" "$work.system" | tail -n "$system_lines" | cut -c 1-512
        echo
        echo "== Kernel log: whole ring buffer (newest $kernel_lines lines) =="
        [ -s "$work.kernel" ] && tail -n "$kernel_lines" "$work.kernel" | cut -c 1-512
        echo
        echo 'End of radio log.'
    } >"$work"
    # A full disk leaves the file short: only a complete file is kept.
    if [ "$(tail -n 1 "$work" 2>/dev/null)" != 'End of radio log.' ] || ! mv -f "$work" "$dir/$name"; then
        say 'Could not save the radio log. Check the free storage.'
    fi
    sync
    # Keep the newest few. Only files this tool names are ever deleted.
    ls "$dir" 2>/dev/null | grep -E '^radio-log-[0-9]{8}-[0-9]{6}\.txt$' | sort -r |
        tail -n +$((radio_keep + 1)) | while read -r old; do rm -f "$dir/$old"; done

    message="Saved $name in .adds/fern-tools: $kernel kernel lines, $system system log lines.$notes"
    case "$fault" in present*) message="$message Fern has recorded a Wi-Fi radio fault." ;; esac
    say "$message Copy it over USB before you restart."
}

# The power guard answers first, so a failed account check can never confirm.
[ "${1:-}" = confirm ] && confirm "${2:-}"
[ "$(id -u)" = 0 ] || [ -n "$root" ] || say 'These tools need the Kobo root account.'
case "${1:-}" in
    info) info ;;
    safe-mode) safe_mode ;;
    clear-cache) clear_cache ;;
    save-log) save_log ;;
    radio-log) radio_log ;;
    # Non-zero, so a mismatched install can never pass for a confirmed tap.
    *) printf '%s\n' 'Unknown tool.'; exit 2 ;;
esac
