#!/bin/sh
# Kobo Libra Colour (390), firmware 6.0.279225, Qt6 NickelMenu fork-v1.5.
# Called from the main NickelMenu. No arguments can supply or fabricate cable state.
set -u
cd / || exit 1
board=/mnt/onboard
udev=/run/kobo/udev
extcon=/sys/class/extcon/extcon0/state
gadgets=/sys/kernel/config/usb_gadget
handler=/usr/libexec/nickel/udev-plug.sh
die() { printf '%s\n' "$1" >&2; exit 1; }
case "${1:-}" in native) wanted=add;; reconcile) wanted=remove;; *) die 'Unknown mode.';; esac

awk -F, '$3=="6.0.279225" && $6 ~ /390[[:space:]]*$/ {ok=1} END {exit !ok}' "$board/.kobo/version" ||
    die 'Unexpected reader or firmware.'
awk '$2=="/mnt/onboard" && $3=="vfat" && $4 ~ /(^|,)rw(,|$)/ {ok=1} END {exit !ok}' /proc/mounts ||
    die 'Onboard storage is unavailable.'
nickel=$(pidof nickel) || die 'Return to Kobo Home.'
case "$nickel" in ''|*[!0-9]*) die 'Return to Kobo Home.';; esac
grep -Eq '^State:[[:space:]]+[RSDI]' "/proc/$nickel/status" || die 'Return to Kobo Home.'
if pidof koreader.sh reader.lua >/dev/null 2>&1; then die 'Exit KOReader first.'; fi
for pid in $(pidof luajit ffmpeg 2>/dev/null); do
    case "$(readlink "/proc/$pid/exe" 2>/dev/null)" in "$board/.adds/koreader/"*) die 'KOReader still has a process running.';; esac
done

# The stock firmware manages configfs gadgets, including the mass-storage LUN.
# Refuse an active controller or assigned LUN even if the local mount still exists.
[ -d "$gadgets" ] || die 'USB gadget state is unavailable.'
for entry in "$gadgets"/*/UDC "$gadgets"/*/functions/mass_storage.*/lun.*/file; do
    [ -e "$entry" ] || continue
    value=$(cat "$entry") || die 'Cannot read the USB gadget state.'
    [ -z "$value" ] || die 'A USB gadget or storage export is already active.'
done
if grep -Eq '^g_(mass_storage|file_storage|multi|ether|serial|ffs) ' /proc/modules; then
    die 'A legacy USB gadget is active.'
fi

# Respect the ordinary confirmation flow even if a developer manually enabled auto USB.
conf="$board/.kobo/Kobo/Kobo eReader.conf"
[ -r "$conf" ] || die 'Cannot read the USB preference.'
awk -F= '/^\[/ {dev=($0 ~ /^\[DeveloperSettings\][[:space:]]*$/)}
    dev && tolower($1) ~ /^[[:space:]]*autousbgadget[[:space:]]*$/ {
        v=tolower($2); gsub(/[[:space:]]/,"",v); if (v!="false" && v!="0") auto=1
    } END {exit auto ? 1 : 0}' "$conf" || die 'Automatic USB export is enabled.'

# A queued real cable transition or an occupied firmware lock should finish by itself.
[ ! -s "$udev/backlog" ] || die 'Hardware events are queued.'
[ -f "$udev/lock" ] && (flock -n 9) 9<"$udev/lock" || die 'The hardware event lock is busy.'

if [ "$wanted" = remove ]; then
    [ -x "$handler" ] && [ -p "$udev/fifo" ] && [ ! -L "$udev/fifo" ] ||
        die 'Home is not listening to its normal event FIFO.'
    listening=0
    for fd in "/proc/$nickel/fd/"*; do
        [ "$fd" -ef "$udev/fifo" ] || continue
        # Nickel needs read access; the low access-mode bits of the octal flags are 0 or 2.
        flags=$(awk '/^flags:/ {print $2}' "/proc/$nickel/fdinfo/${fd##*/}")
        case "$flags" in *[0246]) listening=1; break;; esac
    done
    [ "$listening" = 1 ] || die 'Home is not listening to its normal event FIFO.'
fi

# Forward only single, real 0/1 fields used in the stock PC-charger decision.
# Reject a dedicated charger, disconnected cable, ambiguous combination, or repeated key.
state=$(awk -F= '
    $1=="USB" || $1=="SDP" || $1=="CDP" || $1=="DCP" {
        if (seen[$1]++ || $0 !~ /^(USB|SDP|CDP|DCP)=[01]$/) bad=1
        val[$1]=$2; keep[++n]=$0
    }
    END {
        if (bad || val["USB"]!="1" || val["DCP"]=="1" || (val["SDP"]+val["CDP"]!=1)) exit 1
        for (i=1;i<=n;i++) print keep[i]
    }' "$extcon") || die 'Connect a USB data cable to the Mac.'
[ "$(cat "$udev/plug")" = "$wanted" ] || die 'The cable state changed or is unavailable.'

if [ "$wanted" = add ]; then
    # chain_success invokes the public NickelMenu action inside Nickel.
    exit 0
fi
# No synthetic remove. The stock duplicate check and locking stay in effect.
unset USB SDP CDP DCP
STATE="$state" "$handler" </dev/null >/dev/null 2>&1 || die 'The stock USB handler failed.'
[ "$(cat "$udev/plug")" = add ] || die 'The firmware did not accept the data cable.'
