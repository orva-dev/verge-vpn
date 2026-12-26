#!/bin/bash
set -euo pipefail

STATE_FILE="/tmp/verge_tun_state.env"
PID_FILE="/tmp/verge_tun.pid"
CFG_FILE="/tmp/verge_tun.yml"
LOG_FILE="/tmp/verge_tun.log"

stop_tun() {
    local NET_SVC=""
    local SERVER_IP=""
    local PREV_DNS=""
    local ADDED_ROUTES="0"

    if [ -f "$STATE_FILE" ]; then
        # shellcheck disable=SC1090
        source "$STATE_FILE" || true
    fi

    if [ -f "$PID_FILE" ]; then
        local PID
        PID="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
            kill "$PID" 2>/dev/null || true
            sleep 0.1
            kill -9 "$PID" 2>/dev/null || true
        fi
    fi
    pkill -f "$CFG_FILE" 2>/dev/null || true

    if [ "$ADDED_ROUTES" = "1" ]; then
        route -n delete -net 0.0.0.0/1 2>/dev/null || true
        route -n delete -net 128.0.0.0/1 2>/dev/null || true
        route -n delete -net 198.18.0.0/15 2>/dev/null || true
        if [ -n "$SERVER_IP" ]; then
            route -n delete -host "$SERVER_IP" 2>/dev/null || true
        fi
        route -n delete -host 1.1.1.1 2>/dev/null || true
        route -n delete -host 1.0.0.1 2>/dev/null || true
        route -n delete -host 8.8.8.8 2>/dev/null || true
        route -n delete -host 8.8.4.4 2>/dev/null || true
        route -n delete -host 77.88.8.8 2>/dev/null || true
    fi

    if [ -n "$NET_SVC" ]; then
        if [ -z "$PREV_DNS" ] || [ "$PREV_DNS" = "EMPTY" ]; then
            networksetup -setdnsservers "$NET_SVC" Empty 2>/dev/null || true
        else
            # shellcheck disable=SC2086
            networksetup -setdnsservers "$NET_SVC" $PREV_DNS 2>/dev/null || true
        fi
    fi

    dscacheutil -flushcache 2>/dev/null || true
    killall -HUP mDNSResponder 2>/dev/null || true
    rm -f "$PID_FILE" "$CFG_FILE" "$STATE_FILE"
}

start_tun() {
    local SOCKS_PORT="$1"
    local SERVER_IP="$2"
    local NET_SVC="$3"
    local PHYS_GW="$4"
    local TUN_BIN="$5"
    local CLEAN_DNS="${6:-1}"

    stop_tun
    rm -f "$LOG_FILE"

    # Pick a free utun interface name
    local TUN_IF="utun9"
    for n in 9 10 11 12 13 14 15 16 17 18; do
        if ! ifconfig "utun${n}" >/dev/null 2>&1; then
            TUN_IF="utun${n}"
            break
        fi
    done

    local CURR_DNS
    CURR_DNS="$(networksetup -getdnsservers "$NET_SVC" 2>/dev/null || true)"
    local PREV_DNS="EMPTY"
    if [ -n "$CURR_DNS" ] && ! echo "$CURR_DNS" | grep -qi "aren't any"; then
        PREV_DNS="$(echo "$CURR_DNS" | tr '\n' ' ' | xargs)"
    fi

    # Native daemon mode via misc.pid-file (no nohup! works cleanly under osascript)
    # NO mapdns: keeps real DNS fast & unpoisoned, while kestrel-proxy sniffs TLS SNI / HTTP Host!
    cat > "$CFG_FILE" << EOF
tunnel:
  name: ${TUN_IF}
  mtu: 8500
  ipv4: 198.18.0.1
  icmp: 'off'
socks5:
  port: ${SOCKS_PORT}
  address: 127.0.0.1
  udp: 'udp'
misc:
  tcp-buffer-size: 131072
  connect-timeout: 10000
  tcp-read-write-timeout: 300000
  log-file: ${LOG_FILE}
  log-level: warn
  pid-file: ${PID_FILE}
  limit-nofile: 65535
EOF

    # Launch daemonized hev-socks5-tunnel with all stdio detached so osascript returns immediately
    "$TUN_BIN" "$CFG_FILE" </dev/null >/dev/null 2>&1

    # Wait up to ~2.4s for utun interface & live daemon PID
    local ready=0
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        if ifconfig "$TUN_IF" >/dev/null 2>&1 && [ -f "$PID_FILE" ]; then
            local TPID
            TPID="$(cat "$PID_FILE" 2>/dev/null || true)"
            if [ -n "$TPID" ] && kill -0 "$TPID" 2>/dev/null; then
                ready=1
                break
            fi
        fi
        sleep 0.12
    done

    if [ "$ready" != "1" ]; then
        pkill -f "$CFG_FILE" 2>/dev/null || true
        rm -f "$PID_FILE" "$CFG_FILE"
        exit 1
    fi

    cat > "$STATE_FILE" << EOF
NET_SVC="$NET_SVC"
SERVER_IP="$SERVER_IP"
PREV_DNS="$PREV_DNS"
TUN_IF="$TUN_IF"
ADDED_ROUTES="1"
EOF

    # Bypass routes out physical gateway for VPN server, clean DNS & local router
    if [ -n "$PHYS_GW" ]; then
        route -n add -host "$SERVER_IP" "$PHYS_GW" >/dev/null 2>&1 || route -n change -host "$SERVER_IP" "$PHYS_GW" >/dev/null 2>&1 || true
        route -n add -host 1.1.1.1 "$PHYS_GW" >/dev/null 2>&1 || route -n change -host 1.1.1.1 "$PHYS_GW" >/dev/null 2>&1 || true
        route -n add -host 1.0.0.1 "$PHYS_GW" >/dev/null 2>&1 || route -n change -host 1.0.0.1 "$PHYS_GW" >/dev/null 2>&1 || true
        route -n add -host 8.8.8.8 "$PHYS_GW" >/dev/null 2>&1 || route -n change -host 8.8.8.8 "$PHYS_GW" >/dev/null 2>&1 || true
        route -n add -host 8.8.4.4 "$PHYS_GW" >/dev/null 2>&1 || route -n change -host 8.8.4.4 "$PHYS_GW" >/dev/null 2>&1 || true
        route -n add -host 77.88.8.8 "$PHYS_GW" >/dev/null 2>&1 || route -n change -host 77.88.8.8 "$PHYS_GW" >/dev/null 2>&1 || true
    fi

    # Route all IPv4 traffic into utun (local subnets & bypass hosts remain more specific)
    route -n add -net 198.18.0.0/15 -interface "$TUN_IF" >/dev/null 2>&1 || true
    route -n add -net 0.0.0.0/1 -interface "$TUN_IF" >/dev/null 2>&1 || true
    route -n add -net 128.0.0.0/1 -interface "$TUN_IF" >/dev/null 2>&1 || true

    # Optionally set clean unpoisoned DNS over physical gateway (no FakeIP poisoning!)
    if [ "$CLEAN_DNS" = "1" ] && [ -n "$NET_SVC" ]; then
        networksetup -setdnsservers "$NET_SVC" 1.1.1.1 8.8.8.8 2>/dev/null || true
    fi
    dscacheutil -flushcache 2>/dev/null || true
    killall -HUP mDNSResponder 2>/dev/null || true
}

case "${1:-}" in
    start) start_tun "$2" "$3" "$4" "$5" "$6" "${7:-1}" ;;
    stop)  stop_tun ;;
    *)     echo "Usage: $0 {start <socks_port> <server_ip> <net_svc> <phys_gw> <tun_bin> [clean_dns]|stop}" >&2; exit 1 ;;
esac
