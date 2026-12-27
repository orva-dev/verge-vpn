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
    local TUN_IF=""
    local TUN_NET="198.18.0.0/15"
    local ADDED_ROUTES="0"
    local ADDED_SRV_HOST="0"
    local ADDED_DNS_HOSTS="0"
    local ADDED_V6="0"
    local MODIFIED_WIFI_DNS="0"

    if [ -f "$STATE_FILE" ]; then
        # shellcheck disable=SC1090
        source "$STATE_FILE" || true
    fi

    # Always clear our volatile RAM-only configd DNS service (instant, zero Wi-Fi mutation)
    scutil << 'EOF' >/dev/null 2>&1 || true
remove State:/Network/Service/io.verge.kestrel.tun/DNS
remove State:/Network/Service/io.verge.kestrel.tun/IPv4
remove State:/Network/Service/io.verge.kestrel.tun
quit
EOF

    if [ -f "$PID_FILE" ]; then
        local PID
        PID="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
            kill "$PID" 2>/dev/null || true
            sleep 0.12
            kill -9 "$PID" 2>/dev/null || true
        fi
    fi
    pkill -f "$CFG_FILE" 2>/dev/null || true

    if [ "$ADDED_ROUTES" = "1" ]; then
        if [ -n "$TUN_IF" ]; then
            route -n delete -net 0.0.0.0/1 -interface "$TUN_IF" 2>/dev/null || route -n delete -net 0.0.0.0/1 2>/dev/null || true
            route -n delete -net 128.0.0.0/1 -interface "$TUN_IF" 2>/dev/null || route -n delete -net 128.0.0.0/1 2>/dev/null || true
            route -n delete -net "$TUN_NET" -interface "$TUN_IF" 2>/dev/null || true
            route -n delete -net 100.64.0.0/10 -interface "$TUN_IF" 2>/dev/null || true
        else
            route -n delete -net 0.0.0.0/1 2>/dev/null || true
            route -n delete -net 128.0.0.0/1 2>/dev/null || true
            route -n delete -net 198.18.0.0/15 2>/dev/null || true
            route -n delete -net 100.64.0.0/10 2>/dev/null || true
        fi

        if [ "$ADDED_V6" = "1" ]; then
            if [ -n "$TUN_IF" ]; then
                route -n delete -inet6 ::/1 -interface "$TUN_IF" 2>/dev/null || route -n delete -inet6 ::/1 2>/dev/null || true
                route -n delete -inet6 8000::/1 -interface "$TUN_IF" 2>/dev/null || route -n delete -inet6 8000::/1 2>/dev/null || true
            else
                route -n delete -inet6 ::/1 2>/dev/null || true
                route -n delete -inet6 8000::/1 2>/dev/null || true
            fi
        fi

        if [ "$ADDED_SRV_HOST" = "1" ] && [ -n "$SERVER_IP" ]; then
            route -n delete -host "$SERVER_IP" 2>/dev/null || true
        fi
        if [ "$ADDED_DNS_HOSTS" = "1" ]; then
            route -n delete -host 77.88.8.8 2>/dev/null || true
            route -n delete -host 1.1.1.1 2>/dev/null || true
        fi
    fi

    if [ "$MODIFIED_WIFI_DNS" = "1" ] && [ -n "$NET_SVC" ]; then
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

    # Auto-detect physical gateway if caller passed empty string
    if [ -z "$PHYS_GW" ]; then
        PHYS_GW="$(netstat -rn -f inet | awk '$1 == "default" && $4 !~ /^utun/ && $2 !~ /^link#/ { print $2; exit }' || true)"
    fi

    # Pick a free utun interface name
    local TUN_IF="utun9"
    for n in 9 10 11 12 13 14 15 16 17 18 19 20; do
        if ! ifconfig "utun${n}" >/dev/null 2>&1; then
            TUN_IF="utun${n}"
            break
        fi
    done

    # Avoid colliding with a third-party VPN already holding 198.18.0.1
    local TUN_IPV4="198.18.0.1"
    local MAPDNS_IP="198.18.0.2"
    local TUN_NET="198.18.0.0/15"
    if ifconfig 2>/dev/null | grep -q "inet 198\.18\.0\.1 "; then
        TUN_IPV4="198.19.0.1"
        MAPDNS_IP="198.19.0.2"
        TUN_NET="198.19.0.0/16"
    fi

    local CURR_DNS
    CURR_DNS="$(networksetup -getdnsservers "$NET_SVC" 2>/dev/null || true)"
    local PREV_DNS="EMPTY"
    if [ -n "$CURR_DNS" ] && ! echo "$CURR_DNS" | grep -qi "aren't any"; then
        PREV_DNS="$(echo "$CURR_DNS" | tr '\n' ' ' | xargs)"
    fi

    # Unified Kestrel v6 TUN profile (matches iPhone reference config):
    #   - MTU 1420 (prevents fragmentation/stalls on Wi-Fi, Ethernet & cellular hotspot)
    #   - In-tunnel mapdns (198.18.0.2 -> 100.64.0.0/10) blocking ISP UDP/53 hijacking
    #   - IPv6 capture (fc00::1) preventing IPv6 leaks on dual-stack home Wi-Fi routers
    #   - Long TCP timeout (30 min) for Antigravity/AI gRPC streams; fast UDP timeout (1.5s) for instant QUIC->TCP fallback
    cat > "$CFG_FILE" << EOF
tunnel:
  name: ${TUN_IF}
  mtu: 1420
  ipv4: ${TUN_IPV4}
  ipv6: 'fc00::1'
  icmp: 'off'
socks5:
  port: ${SOCKS_PORT}
  address: 127.0.0.1
  udp: 'udp'
mapdns:
  address: ${MAPDNS_IP}
  port: 53
  network: 100.64.0.0
  netmask: 255.192.0.0
  cache-size: 4096
misc:
  tcp-buffer-size: 65536
  connect-timeout: 10000
  tcp-read-write-timeout: 1800000
  udp-new-timeout: 1500
  udp-read-write-timeout: 5000
  log-file: ${LOG_FILE}
  log-level: warn
  pid-file: ${PID_FILE}
  limit-nofile: 65535
EOF

    # Launch daemonized hev-socks5-tunnel with detached stdio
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

    # Only bypass VPN server IP out physical gateway!
    # Do NOT bypass 1.1.1.1 / 8.8.8.8 / 77.88.8.8 globally - otherwise apps & DNS-leak tests
    # could bypass utun! kestrel-proxy uses IP_BOUND_IF on its own socket for Smart RU direct DNS.
    local ADDED_SRV_HOST="0"
    local ADDED_DNS_HOSTS="0"
    if [ -n "$PHYS_GW" ]; then
        if ! netstat -rn -f inet | awk -v ip="$SERVER_IP" '$1 == ip { found=1 } END { exit !found }'; then
            route -n add -host "$SERVER_IP" "$PHYS_GW" >/dev/null 2>&1 && ADDED_SRV_HOST="1" || true
        fi
    fi

    # Route IPv4 + mapdns FakeIP + IPv6 into our utun (closes home router IPv6 leaks cleanly)
    route -n add -net "$TUN_NET" -interface "$TUN_IF" >/dev/null 2>&1 || true
    route -n add -net 100.64.0.0/10 -interface "$TUN_IF" >/dev/null 2>&1 || true
    route -n add -net 0.0.0.0/1 -interface "$TUN_IF" >/dev/null 2>&1 || true
    route -n add -net 128.0.0.0/1 -interface "$TUN_IF" >/dev/null 2>&1 || true

    local ADDED_V6="0"
    if route -n add -inet6 ::/1 -interface "$TUN_IF" >/dev/null 2>&1; then
        route -n add -inet6 8000::/1 -interface "$TUN_IF" >/dev/null 2>&1 || true
        ADDED_V6="1"
    fi

    cat > "$STATE_FILE" << EOF
NET_SVC="$NET_SVC"
SERVER_IP="$SERVER_IP"
PREV_DNS="$PREV_DNS"
TUN_IF="$TUN_IF"
TUN_NET="$TUN_NET"
ADDED_ROUTES="1"
ADDED_SRV_HOST="$ADDED_SRV_HOST"
ADDED_DNS_HOSTS="$ADDED_DNS_HOSTS"
ADDED_V6="$ADDED_V6"
MODIFIED_WIFI_DNS="0"
EOF

    # Register volatile RAM-only configd DNS service bound directly to $TUN_IF!
    # 1) mDNSResponder sends DNS queries to $MAPDNS_IP via $TUN_IF (never en0/router)
    # 2) Persistent Wi-Fi DNS settings stay untouched, so crashes/reboots never break DNS
    if [ "$CLEAN_DNS" = "1" ]; then
        scutil << EOF >/dev/null 2>&1 || true
d.init
d.add PrimaryRank First
set State:/Network/Service/io.verge.kestrel.tun
d.init
d.add Addresses * ${TUN_IPV4}
d.add InterfaceName ${TUN_IF}
d.add Router ${TUN_IPV4}
set State:/Network/Service/io.verge.kestrel.tun/IPv4
d.init
d.add ConfirmedServiceID io.verge.kestrel.tun
d.add InterfaceName ${TUN_IF}
d.add ServerAddresses * ${MAPDNS_IP}
d.add SupplementalMatchDomains * ""
d.add SearchOrder # 10000
set State:/Network/Service/io.verge.kestrel.tun/DNS
quit
EOF
    fi
    dscacheutil -flushcache 2>/dev/null || true
    killall -HUP mDNSResponder 2>/dev/null || true
}

case "${1:-}" in
    start) start_tun "$2" "$3" "$4" "$5" "$6" "${7:-1}" ;;
    stop)  stop_tun ;;
    *)     echo "Usage: $0 {start <socks_port> <server_ip> <net_svc> <phys_gw> <tun_bin> [clean_dns]|stop}" >&2; exit 1 ;;
esac
