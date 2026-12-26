#ifndef SABLE_CFG_H
#define SABLE_CFG_H

#include <stddef.h>
#include <stdint.h>

#define SABLE_MAX_PEERS 16

enum {
    SABLE_TRANS_AUTO = 0,
    SABLE_TRANS_UDP  = 1,
    SABLE_TRANS_TCP  = 2
};

typedef struct {
    uint8_t  pub[32];
    uint32_t tunnel_ip_be; /* IPv4 in network byte order */
    char     tunnel_ip_str[32];
} sable_peer_cfg_t;

typedef struct {
    char     tun_dev[16];
    char     tun_ip[32];      /* e.g. "10.77.0.2/24" */
    uint16_t mtu;

    uint8_t  psk[32];
    int      has_psk;
    uint8_t  priv_key[32];
    int      has_priv;

    /* Client fields */
    uint8_t  server_pub[32];
    int      has_server_pub;
    char     server_host[128];
    uint16_t server_udp_port;
    uint16_t server_tcp_port;
    int      transport;       /* auto / udp / tcp */
    char     decoy_sni[128];
    uint8_t  obfs_mode;       /* 0=none, 1=quic_hint */
    uint8_t  pad_small;       /* 0..32 */

    /* Server fields */
    char     listen_ip[64];
    uint16_t listen_udp_port;
    uint16_t listen_tcp_port;
    char     decoy_host[64];
    uint16_t decoy_port;
    sable_peer_cfg_t peers[SABLE_MAX_PEERS];
    int      peer_count;
} sable_cfg_t;

int  sable_hex_decode(uint8_t *out, size_t out_len, const char *hex);
void sable_hex_encode(char *out, const uint8_t *in, size_t in_len);
int  sable_cfg_load(sable_cfg_t *cfg, const char *path);

#endif /* SABLE_CFG_H */
