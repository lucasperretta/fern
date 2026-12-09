#!/bin/sh
set -eu
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

source_dir=/mnt/onboard/.adds/local-ssh
state=/home/root/.local-ssh
bin=$state/dropbear
pidfile=$state/listener.pid
hostkey=$state/settings/SSH/dropbear_ed25519_host_key
digest=dd3144c3fa47194bfb8e761ac7ec030b12bf5b04e520e2acff38fa3672d154c8
port=2222

fail() { echo "$*" >&2; exit 1; }

# Only match this installation, even if another program uses the same filename.
owned() {
    case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
    [ -f "$bin" ] && [ "$bin" -ef "/proc/$1/exe" ]
}

all_pids() {
    for proc in /proc/[0-9]*; do
        candidate=${proc#/proc/}
        if owned "$candidate"; then echo "$candidate"; fi
    done
}

# Match the listener's actual socket descriptor to the requested IPv4 endpoint.
listening() {
    owned "$1" || return 1
    inode=$(awk -v addr="$2" -v port="$port" '
        BEGIN {
            split(addr, b, ".")
            target = sprintf("%02X%02X%02X%02X:%04X", b[4], b[3], b[2], b[1], port)
        }
        $2 == target && $4 == "0A" {print $10; exit}
    ' /proc/net/tcp)
    [ -n "$inode" ] || return 1
    for fd in /proc/"$1"/fd/*; do
        [ "$(readlink "$fd" 2>/dev/null || :)" != "socket:[$inode]" ] || return 0
    done
    return 1
}

wifi_address() {
    # Use the kernel's wireless interface list, including drivers named eth0.
    for dev in $(awk 'NR > 2 {sub(/:$/, "", $1); print $1}' /proc/net/wireless 2>/dev/null) wlan0 mlan0; do
        [ -d "/sys/class/net/$dev" ] || continue
        address=$(ip -4 addr show dev "$dev" 2>/dev/null |
            awk '$1 == "inet" {split($2,a,"/"); print a[1]; exit}')
        if [ -n "$address" ]; then echo "$dev $address"; return 0; fi
    done
    return 1
}

import_host_key() {
    import=$source_dir/hostkey.import
    if [ -e "$import" ]; then
        [ -s "$import" ] || fail "The staged SSH host key is empty."
        if [ -e "$hostkey" ]; then
            cmp -s "$import" "$hostkey" || fail "Staged host key differs from the installed key."
        else
            cp "$import" "$hostkey.new"
            chmod 600 "$hostkey.new"
            mv "$hostkey.new" "$hostkey"
            sync
        fi
        rm "$import" || fail "Could not remove the staged host key."
    fi
    [ -s "$hostkey" ] || fail "SSH host key is missing. Restore the USB import."
}

stop_server() {
    listener=$(cat "$pidfile" 2>/dev/null || :)
    if owned "$listener"; then kill -TERM "$listener" 2>/dev/null || :; fi
    # A second pass catches a connection forked just before shutdown.
    for signal in TERM TERM KILL; do
        ids=$(all_pids)
        [ -n "$ids" ] || break
        for id in $ids; do
            if owned "$id"; then kill "-$signal" "$id" 2>/dev/null || :; fi
        done
        sleep 1
    done
    [ -z "$(all_pids)" ] || fail "A dedicated SSH process is still running."
    rm -f "$pidfile"
    echo "SSH is off. Its listener and connections are closed."
}

start_server() {
    import_host_key
    link=$(wifi_address) || fail "Connect the Kobo to Wi-Fi, then tap Start SSH."
    iface=${link%% *}
    address=${link#* }
    listener=$(cat "$pidfile" 2>/dev/null || :)
    if listening "$listener" "$address"; then echo "SSH is on at $address:$port."; return; fi
    [ -z "$(all_pids)" ] || fail "Tap Stop SSH, then Start SSH to use the current Wi-Fi address."
    awk '$2 == "/dev/pts" && $3 == "devpts" {ok=1} END {exit !ok}' /proc/mounts ||
        fail "The Kobo terminal filesystem is unavailable."
    [ -s "$source_dir/authorized_keys" ] || fail "USB client public key is missing."
    if [ -e settings/SSH/authorized_keys ]; then
        cmp -s "$source_dir/authorized_keys" settings/SSH/authorized_keys ||
            fail "USB client public key differs from the installed key."
    else
        cp "$source_dir/authorized_keys" settings/SSH/authorized_keys.new
        chmod 600 settings/SSH/authorized_keys.new
        mv settings/SSH/authorized_keys.new settings/SSH/authorized_keys
    fi
    # Verify the copied bytes before executing them. Preserve the inode for Stop.
    if [ ! -f "$bin" ] || [ "$(sha256sum "$bin" | awk '{print $1}')" != "$digest" ]; then
        cp "$source_dir/dropbear" "$bin.new"
        [ "$(sha256sum "$bin.new" | awk '{print $1}')" = "$digest" ] || fail "Dropbear checksum mismatch."
        chmod 700 "$bin.new"
        mv "$bin.new" "$bin"
    fi
    rm -f "$pidfile"
    setsid "$bin" -F -s -j -k -r "$hostkey" -D "$state/settings/SSH" \
        -P "$pidfile" -l "$iface" -p "$address:$port" </dev/null >/dev/null 2>&1 9>&- &
    for try in 1 2 3; do
        sleep 1
        listener=$(cat "$pidfile" 2>/dev/null || :)
        if listening "$listener" "$address"; then
            echo "SSH is on at $address:$port."
            return
        fi
    done
    stop_server >/dev/null
    fail "SSH could not listen at $address:$port. Check the Kobo system log."
}

status_server() {
    link=$(wifi_address) || return 1
    address=${link#* }
    listener=$(cat "$pidfile" 2>/dev/null || :)
    listening "$listener" "$address" || return 1
    connection=$(awk -v addr="$address" -v port="$port" '
        BEGIN {
            split(addr, b, ".")
            target = sprintf("%02X%02X%02X%02X:%04X", b[4], b[3], b[2], b[1], port)
        }
        $2 == target && $4 == "01" { print "connected"; found=1; exit }
        END { if (!found) print "idle" }
    ' /proc/net/tcp)
    echo "$address:$port $connection"
}

case "${1:-}" in start|stop|status|ownership) ;; *) fail "Use start, stop, status or ownership." ;; esac
[ "$(id -u)" = 0 ] || fail "These controls need the Kobo root account."
case "$1" in
    status) status_server; exit ;;
    ownership)
        if [ -n "$(all_pids)" ]; then echo owned; else echo off; fi
        exit
        ;;
esac
mkdir -p "$state/settings/SSH"
chmod 700 "$state" "$state/settings" "$state/settings/SSH"
cd "$state"
exec 9>"$state/control.lock"
flock -n 9 || fail "Another SSH control is running. Try again."
case "$1" in start) start_server ;; stop) stop_server ;; esac
