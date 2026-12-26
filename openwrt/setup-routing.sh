#!/bin/sh
# Lightweight selective routing on OpenWrt (8 MB Flash, 128 MB RAM)
# Uses dnsmasq-full nftset + nftables fwmark + ip rule (NO geoip.dat / geosite.dat!)
# Prerequisites on Archer C6 v2:
#   opkg remove dnsmasq && opkg install dnsmasq-full kmod-tun ip-tiny nftables-json

set -eu

TUN_DEV="sable0"
RT_TABLE="77"
FWMARK="0x4d"
DOMAINS_FILE="/etc/sable/domains.lst"

# 1. Example compact domain list (~2-5 KB instead of 15 MB geosite.dat)
mkdir -p /etc/sable
if [ ! -f "$DOMAINS_FILE" ]; then
cat << 'EOF' > "$DOMAINS_FILE"
youtube.com
googlevideo.com
ytimg.com
instagram.com
cdninstagram.com
discord.com
discord.gg
x.com
openai.com
chatgpt.com
EOF
fi

# 2. Generate dnsmasq nftset config (populated dynamically on DNS queries)
DNSMASQ_CONF="/tmp/dnsmasq.d/sable-nftset.conf"
mkdir -p /tmp/dnsmasq.d
: > "$DNSMASQ_CONF"
while IFS= read -r dom; do
    [ -z "$dom" ] && continue
    case "$dom" in \#*) continue ;; esac
    echo "nftset=/${dom}/4#inet#sable#vpn_v4" >> "$DNSMASQ_CONF"
done < "$DOMAINS_FILE"

# 3. nftables table: dynamic IP set + fwmark + MSS clamping + NAT masquerade
nft -f - << EOF
table inet sable {
    set vpn_v4 {
        type ipv4_addr
        flags timeout
        timeout 6h
        size 4096
    }

    chain prerouting {
        type filter hook prerouting priority mangle; policy accept;
        ip daddr @vpn_v4 meta mark set ${FWMARK}
    }

    chain forward {
        type filter hook forward priority filter; policy accept;
        oifname "${TUN_DEV}" tcp flags syn tcp option maxseg size set rt mtu
        iifname "${TUN_DEV}" tcp flags syn tcp option maxseg size set rt mtu
    }

    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "${TUN_DEV}" masquerade
    }
}
EOF

# 4. Policy routing: marked packets go into table 77 -> sable0
ip rule del fwmark "$FWMARK" table "$RT_TABLE" 2>/dev/null || true
ip rule add fwmark "$FWMARK" table "$RT_TABLE" priority 100
ip route replace default dev "$TUN_DEV" table "$RT_TABLE"

# Reload dnsmasq to pick up nftset rules
/etc/init.d/dnsmasq restart
echo "SABLE selective routing active (table=${RT_TABLE}, mark=${FWMARK}, dev=${TUN_DEV})."
