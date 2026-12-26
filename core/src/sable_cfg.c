#include "sable_cfg.h"
#include "sable_proto.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

int sable_hex_decode(uint8_t *out, size_t out_len, const char *hex) {
    if (strlen(hex) != out_len * 2) return -1;
    for (size_t i = 0; i < out_len; i++) {
        int hi = hex_val(hex[2 * i]);
        int lo = hex_val(hex[2 * i + 1]);
        if (hi < 0 || lo < 0) return -1;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    return 0;
}

void sable_hex_encode(char *out, const uint8_t *in, size_t in_len) {
    static const char lut[] = "0123456789abcdef";
    for (size_t i = 0; i < in_len; i++) {
        out[2 * i]     = lut[(in[i] >> 4) & 0x0f];
        out[2 * i + 1] = lut[in[i] & 0x0f];
    }
    out[in_len * 2] = '\0';
}

static char *trim(char *s) {
    while (*s && isspace((unsigned char)*s)) s++;
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1])) s[--n] = '\0';
    return s;
}

int sable_cfg_load(sable_cfg_t *cfg, const char *path) {
    memset(cfg, 0, sizeof(*cfg));
    snprintf(cfg->tun_dev, sizeof(cfg->tun_dev), "sable0");
    cfg->mtu = SABLE_DEFAULT_MTU;
    cfg->transport = SABLE_TRANS_AUTO;
    cfg->obfs_mode = SABLE_OBFS_QUIC_HINT;
    cfg->pad_small = 16;
    snprintf(cfg->listen_ip, sizeof(cfg->listen_ip), "0.0.0.0");
    snprintf(cfg->decoy_host, sizeof(cfg->decoy_host), "127.0.0.1");
    cfg->decoy_port = 8443;

    FILE *f = fopen(path, "r");
    if (!f) return -1;

    char line[512];
    int lineno = 0;
    while (fgets(line, sizeof(line), f)) {
        lineno++;
        char *p = trim(line);
        if (*p == '\0' || *p == '#' || *p == ';') continue;
        char *eq = strchr(p, '=');
        if (!eq) {
            fprintf(stderr, "sable: config syntax error at line %d\n", lineno);
            fclose(f);
            return -1;
        }
        *eq = '\0';
        char *k = trim(p);
        char *v = trim(eq + 1);

        if (strcmp(k, "tun_dev") == 0) {
            snprintf(cfg->tun_dev, sizeof(cfg->tun_dev), "%s", v);
        } else if (strcmp(k, "tun_ip") == 0) {
            snprintf(cfg->tun_ip, sizeof(cfg->tun_ip), "%s", v);
        } else if (strcmp(k, "mtu") == 0) {
            cfg->mtu = (uint16_t)atoi(v);
        } else if (strcmp(k, "psk") == 0) {
            if (sable_hex_decode(cfg->psk, 32, v) != 0) goto bad;
            cfg->has_psk = 1;
        } else if (strcmp(k, "private_key") == 0) {
            if (sable_hex_decode(cfg->priv_key, 32, v) != 0) goto bad;
            cfg->has_priv = 1;
        } else if (strcmp(k, "server_pub") == 0) {
            if (sable_hex_decode(cfg->server_pub, 32, v) != 0) goto bad;
            cfg->has_server_pub = 1;
        } else if (strcmp(k, "server_host") == 0) {
            snprintf(cfg->server_host, sizeof(cfg->server_host), "%s", v);
        } else if (strcmp(k, "server_udp_port") == 0) {
            cfg->server_udp_port = (uint16_t)atoi(v);
        } else if (strcmp(k, "server_tcp_port") == 0) {
            cfg->server_tcp_port = (uint16_t)atoi(v);
        } else if (strcmp(k, "transport") == 0) {
            if (strcmp(v, "udp") == 0) cfg->transport = SABLE_TRANS_UDP;
            else if (strcmp(v, "tcp") == 0) cfg->transport = SABLE_TRANS_TCP;
            else cfg->transport = SABLE_TRANS_AUTO;
        } else if (strcmp(k, "decoy_sni") == 0) {
            snprintf(cfg->decoy_sni, sizeof(cfg->decoy_sni), "%s", v);
        } else if (strcmp(k, "obfs_mode") == 0) {
            cfg->obfs_mode = (strcmp(v, "none") == 0) ? SABLE_OBFS_NONE : SABLE_OBFS_QUIC_HINT;
        } else if (strcmp(k, "pad_small") == 0) {
            int ps = atoi(v);
            cfg->pad_small = (uint8_t)(ps < 0 ? 0 : (ps > 32 ? 32 : ps));
        } else if (strcmp(k, "listen_ip") == 0) {
            snprintf(cfg->listen_ip, sizeof(cfg->listen_ip), "%s", v);
        } else if (strcmp(k, "listen_udp_port") == 0) {
            cfg->listen_udp_port = (uint16_t)atoi(v);
        } else if (strcmp(k, "listen_tcp_port") == 0) {
            cfg->listen_tcp_port = (uint16_t)atoi(v);
        } else if (strcmp(k, "decoy_host") == 0) {
            snprintf(cfg->decoy_host, sizeof(cfg->decoy_host), "%s", v);
        } else if (strcmp(k, "decoy_port") == 0) {
            cfg->decoy_port = (uint16_t)atoi(v);
        } else if (strcmp(k, "peer") == 0) {
            /* Format: peer = <64-hex-pubkey>,<tunnel_ipv4> */
            if (cfg->peer_count >= SABLE_MAX_PEERS) continue;
            char *comma = strchr(v, ',');
            if (!comma) goto bad;
            *comma = '\0';
            char *pub_hex = trim(v);
            char *ip_str  = trim(comma + 1);
            sable_peer_cfg_t *pc = &cfg->peers[cfg->peer_count];
            if (sable_hex_decode(pc->pub, 32, pub_hex) != 0) goto bad;
            struct in_addr ina;
            if (inet_pton(AF_INET, ip_str, &ina) != 1) goto bad;
            pc->tunnel_ip_be = ina.s_addr;
            snprintf(pc->tunnel_ip_str, sizeof(pc->tunnel_ip_str), "%s", ip_str);
            cfg->peer_count++;
        }
    }
    fclose(f);
    return 0;

bad:
    fprintf(stderr, "sable: invalid value at line %d\n", lineno);
    fclose(f);
    return -1;
}
