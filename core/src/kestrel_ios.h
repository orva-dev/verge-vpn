#ifndef KESTREL_IOS_H
#define KESTREL_IOS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t tx_bytes;
    uint64_t rx_bytes;
    uint64_t vpn_conns;
    uint64_t direct_conns;
    uint64_t blocked_ads;
    uint64_t custom_proxy_fail;
    int32_t  active_conns;
    int32_t  mobile_bypass_active;
    int32_t  pool_ready;
    char     active_sni[64];
} kestrel_ios_stats_t;

/*
 * Starts embedded Kestrel v6 proxy listeners on 127.0.0.1:socks_port
 * (and optional 127.0.0.1:http_port if http_port > 0) inside the current process.
 * Returns 0 on success (listeners are already bound & listening), negative on error.
 */
int kestrel_ios_start(const char *srv_host, uint16_t srv_port, const char *sni,
                      const char *psk_hex, const char *srv_pub_hex, const char *cli_priv_hex,
                      uint16_t socks_port, uint16_t http_port,
                      int split_ru, int adblock,
                      const char *adblock_file, const char *custom_proxy_file);

/*
 * Binds outbound server and Smart RU DIRECT sockets to a physical interface
 * (e.g. "en0" for Wi-Fi, "pdp_ip0" for Cellular) via IP_BOUND_IF / IPV6_BOUND_IF
 * so traffic never loops back into NEPacketTunnelProvider's utun interface.
 * Pass NULL or "" to clear.
 */
void kestrel_ios_set_bind_if(const char *ifname);

/*
 * Enables or disables Mobile Whitelist Bypass mode (Miranda / RF mobile TSPU):
 *   - Browser-grade iOS TLS 1.3 ClientHello + 3-segment TCP SNI fragmentation
 *   - Automatic Russian Whitelist SNI cascade (max.ru -> vk.com -> yandex.ru ->
 *     miranda-media.ru -> ozon.ru -> gosuslugi.ru -> fallback base SNI) with auto-pinning
 *   - Flushes pre-warmed pool immediately so new mode takes effect on the next packet
 * Pass preferred_sni (or NULL/"" for auto cascade).
 */
void kestrel_ios_set_mobile_bypass(int enabled, const char *preferred_sni);

/*
 * Updates Smart RU, AdBlock, and Custom Residential SOCKS5 proxy settings live
 * without restarting the VPN tunnel.
 * proxy_mode: 0 = off, 1 = all VPN traffic, 2 = AI & sensitive domains only.
 */
void kestrel_ios_update_runtime(int split_ru, int adblock,
                                int proxy_mode,
                                const char *proxy_host, uint16_t proxy_port,
                                const char *proxy_user, const char *proxy_pass);

/*
 * Closes and wipes all pre-warmed pooled tunnels and flushes the in-memory DNS cache.
 * Call from NWPathMonitor when network transitions (Wi-Fi <-> 5G/LTE).
 */
void kestrel_ios_reset_pool(void);

/*
 * Reads current live telemetry counters atomically.
 */
void kestrel_ios_get_stats(kestrel_ios_stats_t *out);

/*
 * Stops listeners and pool workers cleanly and schedules crypto key wipe / cleanup.
 */
void kestrel_ios_stop(void);

#ifdef __cplusplus
}
#endif

#endif /* KESTREL_IOS_H */
