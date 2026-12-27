#define _POSIX_C_SOURCE 200809L

#include "sable_cfg.h"
#include "sable_crypto.h"
#include "sable_proto.h"
#include "sable_tun.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#ifndef MSG_DONTWAIT
#define MSG_DONTWAIT 0
#endif

static volatile sig_atomic_t g_stop = 0;
static volatile sig_atomic_t g_reload_udp = 0;

static void handle_signal(int sig) {
    if (sig == SIGHUP) g_reload_udp = 1;
    else g_stop = 1;
}

/* TUN writes are packet-oriented. Retry interruptions only. A short
 * write or a full queue drops this packet, never send a partial tail. */
static void deliver_packet(int fd, const void *packet, size_t length) {
    ssize_t written;
    do {
        written = write(fd, packet, length);
    } while (written < 0 && errno == EINTR && !g_stop);
}

static int resolve_ipv4(const char *host, uint16_t port, struct sockaddr_in *out) {
    struct addrinfo hints, *res = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    char pstr[16];
    snprintf(pstr, sizeof(pstr), "%u", (unsigned)port);
    if (getaddrinfo(host, pstr, &hints, &res) != 0 || !res) return -1;
    memcpy(out, res->ai_addr, sizeof(*out));
    freeaddrinfo(res);
    return 0;
}

static void tune_udp_socket(int fd, int buf_kb) {
    int sz = buf_kb * 1024;
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &sz, sizeof(sz));
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &sz, sizeof(sz));
}

static void tune_tcp_socket(int fd) {
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
#ifdef TCP_QUICKACK
    setsockopt(fd, IPPROTO_TCP, TCP_QUICKACK, &one, sizeof(one));
#endif
}

/* Non-blocking buffered TCP tx helper */
typedef struct {
    uint8_t buf[8192];
    size_t  len;
} tx_queue_t;

static int tx_flush(int fd, tx_queue_t *q) {
    while (q->len > 0) {
        ssize_t n = send(fd, q->buf, q->len, MSG_DONTWAIT);
        if (n > 0) {
            if ((size_t)n < q->len) {
                memmove(q->buf, q->buf + n, q->len - (size_t)n);
            }
            q->len -= (size_t)n;
        } else if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            return 0;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else {
            return -1;
        }
    }
    return 0;
}

/* Queue raw bytes. If allow_drop=1 (L3 data), drops whole frame on backpressure to avoid bufferbloat. */
static int tx_send(int fd, tx_queue_t *q, const uint8_t *data, size_t len, int allow_drop) {
    if (q->len == 0) {
        ssize_t n = send(fd, data, len, MSG_DONTWAIT);
        if (n == (ssize_t)len) return 0;
        if (n > 0) {
            size_t rem = len - (size_t)n;
            if (rem > sizeof(q->buf)) return -1;
            memcpy(q->buf, data + n, rem);
            q->len = rem;
            return 0;
        }
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            if (allow_drop) return 0; /* Tail-drop on full socket */
            if (len > sizeof(q->buf)) return -1;
            memcpy(q->buf, data, len);
            q->len = len;
            return 0;
        }
        return -1;
    }
    if (allow_drop) return 0; /* Tail-drop while queue is draining */
    if (q->len + len > sizeof(q->buf)) return -1;
    memcpy(q->buf + q->len, data, len);
    q->len += len;
    return tx_flush(fd, q);
}

static uint64_t next_keepalive_jitter(void) {
    uint8_t r = 0;
    sable_random_bytes(&r, 1);
    /* Random interval 22..37 seconds to defeat fixed-interval DPI heuristics */
    return 22000ULL + ((uint64_t)r % 16ULL) * 1000ULL;
}

/* ------------------------------------------------------------------------- */
/* Keygen command                                                            */
/* ------------------------------------------------------------------------- */

static int cmd_keygen(void) {
    uint8_t priv[32], pub[32], psk[32];
    char hex_priv[65], hex_pub[65], hex_psk[65];

    if (sable_random_bytes(priv, 32) != 0 || sable_random_bytes(psk, 32) != 0) {
        fprintf(stderr, "sable: CSPRNG failure\n");
        return 1;
    }
    sable_x25519_pubkey(pub, priv);
    sable_hex_encode(hex_priv, priv, 32);
    sable_hex_encode(hex_pub, pub, 32);
    sable_hex_encode(hex_psk, psk, 32);

    printf("private_key = %s\n", hex_priv);
    printf("public_key  = %s\n", hex_pub);
    printf("psk         = %s\n", hex_psk);

    sable_secure_zero(priv, sizeof(priv));
    sable_secure_zero(psk, sizeof(psk));
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Client daemon (OpenWrt mips_24kc / Linux)                                 */
/* ------------------------------------------------------------------------- */

static int open_client_udp(const struct sockaddr_in *srv) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return -1;
    sable_set_nonblock(fd);
    tune_udp_socket(fd, 256);
    if (connect(fd, (const struct sockaddr *)srv, sizeof(*srv)) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

static int open_client_tcp(const struct sockaddr_in *srv) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    sable_set_nonblock(fd);
    tune_tcp_socket(fd);
    int r = connect(fd, (const struct sockaddr *)srv, sizeof(*srv));
    if (r < 0 && errno != EINPROGRESS) {
        close(fd);
        return -1;
    }
    return fd;
}

static int run_client(const sable_cfg_t *cfg) {
    if (!cfg->has_psk || !cfg->has_priv || !cfg->has_server_pub || !cfg->server_host[0]) {
        fprintf(stderr, "sable client: missing required keys or server_host\n");
        return 1;
    }

    struct sockaddr_in udp_addr, tcp_addr;
    uint16_t uport = cfg->server_udp_port ? cfg->server_udp_port : 443;
    uint16_t tport = cfg->server_tcp_port ? cfg->server_tcp_port : 443;
    if (resolve_ipv4(cfg->server_host, uport, &udp_addr) != 0 ||
        resolve_ipv4(cfg->server_host, tport, &tcp_addr) != 0) {
        fprintf(stderr, "sable client: failed to resolve %s\n", cfg->server_host);
        return 1;
    }

    int tun_fd = sable_tun_open(cfg->tun_dev, cfg->mtu, cfg->tun_ip);
    if (tun_fd < 0) return 1;

    sable_session_t sess;
    sable_session_init(&sess, cfg->psk, cfg->priv_key, cfg->server_pub,
                       cfg->mtu, cfg->obfs_mode, cfg->pad_small);

    int use_tcp = (cfg->transport == SABLE_TRANS_TCP) ? 1 : 0;
    int sock_fd = -1;
    int tcp_connecting = 0;
    int tcp_tls_hs_done = 0;
    int udp_hs_fails = 0;

    uint8_t tcp_rx[8192];
    size_t  tcp_rx_len = 0;
    tx_queue_t tcp_tx;
    memset(&tcp_tx, 0, sizeof(tcp_tx));

    uint64_t last_rx_ms = sable_now_ms();
    uint64_t last_tx_ms = 0;
    uint64_t ka_interval_ms = next_keepalive_jitter();
    uint64_t last_hs_try_ms = 0;

    uint8_t pkt_buf[SABLE_BUF_SIZE];
    uint8_t tls_buf[1024];

    fprintf(stderr, "sable client: started dev=%s mtu=%u server=%s mode=%s\n",
            cfg->tun_dev, (unsigned)cfg->mtu, cfg->server_host,
            cfg->transport == SABLE_TRANS_UDP ? "udp" :
            (cfg->transport == SABLE_TRANS_TCP ? "tcp" : "auto"));

    while (!g_stop) {
        uint64_t now = sable_now_ms();

        /* Manual UDP retry trigger on SIGHUP in auto mode */
        if (g_reload_udp && cfg->transport == SABLE_TRANS_AUTO && use_tcp) {
            g_reload_udp = 0;
            if (sock_fd >= 0) close(sock_fd);
            sock_fd = -1;
            use_tcp = 0;
            udp_hs_fails = 0;
            fprintf(stderr, "sable client: SIGHUP -> probing UDP transport\n");
        }

        /* Ensure transport socket exists */
        if (sock_fd < 0) {
            tcp_rx_len = 0;
            tcp_tx.len = 0;
            tcp_tls_hs_done = 0;
            if (use_tcp) {
                sock_fd = open_client_tcp(&tcp_addr);
                tcp_connecting = (sock_fd >= 0);
            } else {
                sock_fd = open_client_udp(&udp_addr);
                tcp_connecting = 0;
            }
            if (sock_fd < 0) {
                struct pollfd dummy = { .fd = -1 };
                poll(&dummy, 0, 1000);
                continue;
            }
            last_hs_try_ms = 0;
        }

        /* Trigger initial handshake or seamless rekey */
        int need_hs = !sess.cur.valid || sable_needs_rekey(&sess, now);
        if (need_hs && !tcp_connecting && (now - last_hs_try_ms >= 2000ULL)) {
            if (!use_tcp && cfg->transport == SABLE_TRANS_AUTO && udp_hs_fails >= 3) {
                fprintf(stderr, "sable client: UDP blocked/unresponsive -> falling back to TCP-443 (TLS 1.3)\n");
                close(sock_fd);
                sock_fd = -1;
                use_tcp = 1;
                udp_hs_fails = 0;
                continue;
            }
            uint8_t flags = (sess.cur.valid ? SABLE_FLAG_REKEY : 0) | (use_tcp ? SABLE_FLAG_TCP : 0);
            int init_len = sable_client_build_init(&sess, pkt_buf, sizeof(pkt_buf), now, flags);
            if (init_len > 0) {
                if (!use_tcp) {
                    send(sock_fd, pkt_buf, (size_t)init_len, MSG_DONTWAIT);
                    udp_hs_fails++;
                } else if (!tcp_tls_hs_done) {
                    int ch_len = sable_tls_wrap_client_hello(pkt_buf, (size_t)init_len,
                                                             cfg->decoy_sni, tls_buf, sizeof(tls_buf));
                    if (ch_len > 0 && tx_send(sock_fd, &tcp_tx, tls_buf, (size_t)ch_len, 0) < 0) {
                        close(sock_fd); sock_fd = -1; continue;
                    }
                } else {
                    /* Seamless in-band TCP rekey wrapped in TLS AppData record */
                    uint8_t rec[5 + SABLE_INIT_MAX_LEN];
                    rec[0] = 0x17; rec[1] = 0x03; rec[2] = 0x03;
                    sable_store16_be(rec + 3, (uint16_t)init_len);
                    memcpy(rec + 5, pkt_buf, (size_t)init_len);
                    if (tx_send(sock_fd, &tcp_tx, rec, (size_t)(5 + init_len), 0) < 0) {
                        close(sock_fd); sock_fd = -1; continue;
                    }
                }
                last_hs_try_ms = now;
                last_tx_ms = now;
            }
        }

        /* Keepalive with random jitter */
        if (sess.cur.valid && !tcp_connecting && (now - last_tx_ms >= ka_interval_ms)) {
            size_t off = 0, flen = 0;
            if (sable_encrypt_frame_inplace(&sess, pkt_buf, sizeof(pkt_buf), 0,
                                            SABLE_FTYPE_KEEPALIVE, now, use_tcp,
                                            &off, &flen) == 0) {
                if (!use_tcp) {
                    send(sock_fd, pkt_buf + off, flen, MSG_DONTWAIT);
                } else if (tx_send(sock_fd, &tcp_tx, pkt_buf + off, flen, 1) < 0) {
                    close(sock_fd); sock_fd = -1; continue;
                }
                last_tx_ms = now;
                ka_interval_ms = next_keepalive_jitter();
            }
        }

        /* Dead peer detection -> switch to TCP in auto mode or reconnect */
        if (sess.cur.valid && (now - last_rx_ms >= 65000ULL)) {
            fprintf(stderr, "sable client: peer timeout, resetting transport\n");
            sess.cur.valid = 0;
            sess.prev.valid = 0;
            close(sock_fd);
            sock_fd = -1;
            if (!use_tcp && cfg->transport == SABLE_TRANS_AUTO) {
                use_tcp = 1;
            }
            last_rx_ms = now;
            continue;
        }

        struct pollfd pfds[2];
        pfds[0].fd = tun_fd;
        pfds[0].events = (sess.cur.valid && !tcp_connecting) ? POLLIN : 0;
        pfds[1].fd = sock_fd;
        pfds[1].events = POLLIN | ((tcp_connecting || tcp_tx.len > 0) ? POLLOUT : 0);

        int pr = poll(pfds, 2, 250);
        if (pr <= 0) continue;
        now = sable_now_ms();

        /* Socket writable: finish async TCP connect or flush TX queue */
        if (pfds[1].revents & POLLOUT) {
            if (tcp_connecting) {
                int err = 0;
                socklen_t elen = sizeof(err);
                if (getsockopt(sock_fd, SOL_SOCKET, SO_ERROR, &err, &elen) < 0 || err != 0) {
                    fprintf(stderr, "sable client: TCP connect failed (%d)\n", err);
                    close(sock_fd); sock_fd = -1;
                    continue;
                }
                tcp_connecting = 0;
                last_hs_try_ms = 0; /* Send ClientHello immediately on next tick */
            }
            if (tcp_tx.len > 0 && tx_flush(sock_fd, &tcp_tx) < 0) {
                close(sock_fd); sock_fd = -1;
                continue;
            }
        }

        /* Socket readable */
        if (pfds[1].revents & (POLLIN | POLLERR | POLLHUP)) {
            if (!use_tcp) {
                /* Drain up to 16 UDP packets per wakeup */
                for (int b = 0; b < 16; b++) {
                    ssize_t n = recv(sock_fd, pkt_buf, sizeof(pkt_buf), MSG_DONTWAIT);
                    if (n <= 0) break;
                    uint8_t ftype = 0;
                    size_t ip_off = 0, ip_len = 0;
                    if (sess.hs_pending &&
                        sable_client_handle_resp(&sess, pkt_buf, (size_t)n, now) == 0) {
                        udp_hs_fails = 0;
                        last_rx_ms = now;
                        fprintf(stderr, "sable client: UDP session established (sid=%08x)\n",
                                sess.cur.local_sid);
                    } else if (sable_decrypt_frame_inplace(&sess, pkt_buf, (size_t)n, now,
                                                           &ftype, &ip_off, &ip_len) == 0) {
                        last_rx_ms = now;
                        if (ftype == SABLE_FTYPE_DATA && ip_len > 0) {
                            deliver_packet(tun_fd, pkt_buf + ip_off, ip_len);
                        }
                    }
                }
            } else {
                ssize_t n = recv(sock_fd, tcp_rx + tcp_rx_len,
                                 sizeof(tcp_rx) - tcp_rx_len, MSG_DONTWAIT);
                if (n <= 0) {
                    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
                        /* noop */
                    } else {
                        fprintf(stderr, "sable client: TCP disconnected\n");
                        close(sock_fd); sock_fd = -1;
                        continue;
                    }
                } else {
                    tcp_rx_len += (size_t)n;
                    if (!tcp_tls_hs_done) {
                        uint8_t resp_raw[SABLE_RESP_MAX_LEN];
                        size_t rlen = 0, consumed = 0;
                        int res = sable_tls_unwrap_server_hello(tcp_rx, tcp_rx_len,
                                                                resp_raw, sizeof(resp_raw),
                                                                &rlen, &consumed);
                        if (res == SABLE_TCP_IS_SABLE) {
                            memmove(tcp_rx, tcp_rx + consumed, tcp_rx_len - consumed);
                            tcp_rx_len -= consumed;
                            if (sable_client_handle_resp(&sess, resp_raw, rlen, now) == 0) {
                                tcp_tls_hs_done = 1;
                                last_rx_ms = now;
                                fprintf(stderr, "sable client: TCP-443 TLS session established (sid=%08x)\n",
                                        sess.cur.local_sid);
                            } else {
                                close(sock_fd); sock_fd = -1; continue;
                            }
                        } else if (res < 0) {
                            close(sock_fd); sock_fd = -1; continue;
                        }
                    }
                    /* Parse TLS 1.3 ApplicationData records (17 03 03 len_be16 payload) */
                    while (tcp_tls_hs_done && tcp_rx_len >= 5) {
                        if (tcp_rx[0] != 0x17 || tcp_rx[1] != 0x03) {
                            close(sock_fd); sock_fd = -1; break;
                        }
                        uint16_t rlen = sable_load16_be(tcp_rx + 3);
                        if (rlen > sizeof(pkt_buf)) {
                            close(sock_fd); sock_fd = -1; break;
                        }
                        if (tcp_rx_len < (size_t)5 + rlen) break;
                        memcpy(pkt_buf, tcp_rx + 5, rlen);
                        memmove(tcp_rx, tcp_rx + 5 + rlen, tcp_rx_len - (5 + rlen));
                        tcp_rx_len -= (5 + rlen);

                        uint8_t ftype = 0;
                        size_t ip_off = 0, ip_len = 0;
                        if (sess.hs_pending &&
                            sable_client_handle_resp(&sess, pkt_buf, rlen, now) == 0) {
                            last_rx_ms = now;
                            fprintf(stderr, "sable client: TCP in-band rekey done (sid=%08x)\n",
                                    sess.cur.local_sid);
                        } else if (sable_decrypt_frame_inplace(&sess, pkt_buf, rlen, now,
                                                               &ftype, &ip_off, &ip_len) == 0) {
                            last_rx_ms = now;
                            if (ftype == SABLE_FTYPE_DATA && ip_len > 0) {
                                deliver_packet(tun_fd, pkt_buf + ip_off, ip_len);
                            }
                        }
                    }
                }
            }
        }

        /* TUN readable: drain up to 16 packets, zero-copy in-place encrypt */
        if (sock_fd >= 0 && (pfds[0].revents & POLLIN)) {
            for (int b = 0; b < 16; b++) {
                ssize_t n = read(tun_fd, pkt_buf + SABLE_HEADROOM, cfg->mtu);
                if (n <= 0) break;
                size_t off = 0, flen = 0;
                if (sable_encrypt_frame_inplace(&sess, pkt_buf, sizeof(pkt_buf),
                                                (size_t)n, SABLE_FTYPE_DATA,
                                                now, use_tcp, &off, &flen) == 0) {
                    if (!use_tcp) {
                        send(sock_fd, pkt_buf + off, flen, MSG_DONTWAIT);
                    } else if (tx_send(sock_fd, &tcp_tx, pkt_buf + off, flen, 1) < 0) {
                        close(sock_fd); sock_fd = -1; break;
                    }
                    last_tx_ms = now;
                }
            }
        }
    }

    if (sock_fd >= 0) close(sock_fd);
    close(tun_fd);
    sable_session_wipe(&sess);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Server daemon (Ubuntu 24.04 x86_64: UDP + TCP-443 with Decoy Proxy)       */
/* ------------------------------------------------------------------------- */

#ifndef SABLE_CLIENT_ONLY

#define MAX_TCP_CONNS 32

enum {
    TCONN_FREE = 0,
    TCONN_INSPECT,
    TCONN_SABLE,
    TCONN_DECOY
};

typedef struct {
    int        state;
    int        cfd;
    int        dfd;         /* Decoy backend socket (nginx 127.0.0.1:8443) */
    int        peer_idx;    /* Index into peers[] if TCONN_SABLE */
    uint64_t   last_act_ms;
    uint8_t    c_rx[8192];
    size_t     c_rx_len;
    tx_queue_t c_tx;        /* Server -> client */
    tx_queue_t d_tx;        /* Client -> decoy backend */
} tcp_conn_t;

typedef struct {
    sable_session_t    sess;
    uint32_t           tunnel_ip_be;
    struct sockaddr_in udp_ep;
    int                has_udp_ep;
    int                tcp_slot;   /* -1 if using UDP */
    int                use_tcp;
} server_peer_t;

typedef struct {
    server_peer_t *peers;
    int            count;
} peer_table_t;

static sable_session_t *peer_lookup_cb(const uint8_t client_pub[32], void *ctx) {
    peer_table_t *pt = (peer_table_t *)ctx;
    for (int i = 0; i < pt->count; i++) {
        if (sable_ct_memcmp(pt->peers[i].sess.peer_static_pub, client_pub, 32) == 0) {
            return &pt->peers[i].sess;
        }
    }
    return NULL;
}

static void tcp_conn_close(tcp_conn_t *c, server_peer_t *peers, int slot) {
    if (c->cfd >= 0) close(c->cfd);
    if (c->dfd >= 0) close(c->dfd);
    if (c->state == TCONN_SABLE && c->peer_idx >= 0 &&
        peers[c->peer_idx].tcp_slot == slot) {
        peers[c->peer_idx].tcp_slot = -1;
        peers[c->peer_idx].use_tcp = 0;
    }
    c->state = TCONN_FREE;
    c->cfd = -1;
    c->dfd = -1;
    c->peer_idx = -1;
    c->c_rx_len = 0;
    c->c_tx.len = 0;
    c->d_tx.len = 0;
}

static int start_decoy_relay(tcp_conn_t *c, const struct sockaddr_in *decoy_addr) {
    int dfd = socket(AF_INET, SOCK_STREAM, 0);
    if (dfd < 0) return -1;
    sable_set_nonblock(dfd);
    tune_tcp_socket(dfd);
    int r = connect(dfd, (const struct sockaddr *)decoy_addr, sizeof(*decoy_addr));
    if (r < 0 && errno != EINPROGRESS) {
        close(dfd);
        return -1;
    }
    c->dfd = dfd;
    c->state = TCONN_DECOY;
    /* Forward untouched initial ClientHello / probe bytes straight to decoy nginx */
    if (c->c_rx_len > 0) {
        size_t take = c->c_rx_len > sizeof(c->d_tx.buf) ? sizeof(c->d_tx.buf) : c->c_rx_len;
        memcpy(c->d_tx.buf, c->c_rx, take);
        c->d_tx.len = take;
        c->c_rx_len = 0;
    }
    return 0;
}

static int run_server(const sable_cfg_t *cfg) {
    if (!cfg->has_psk || !cfg->has_priv || cfg->peer_count <= 0) {
        fprintf(stderr, "sable server: missing psk, private_key, or peer entries\n");
        return 1;
    }

    int tun_fd = sable_tun_open(cfg->tun_dev, cfg->mtu, cfg->tun_ip);
    if (tun_fd < 0) return 1;

    uint8_t srv_pub[32];
    sable_x25519_pubkey(srv_pub, cfg->priv_key);

    static server_peer_t peers[SABLE_MAX_PEERS];
    memset(peers, 0, sizeof(peers));
    for (int i = 0; i < cfg->peer_count; i++) {
        sable_session_init(&peers[i].sess, cfg->psk, cfg->priv_key,
                           cfg->peers[i].pub, cfg->mtu,
                           cfg->obfs_mode, cfg->pad_small);
        peers[i].tunnel_ip_be = cfg->peers[i].tunnel_ip_be;
        peers[i].tcp_slot = -1;
    }
    peer_table_t ptable = { .peers = peers, .count = cfg->peer_count };

    int udp_fd = -1;
    if (cfg->listen_udp_port > 0) {
        struct sockaddr_in bind_u;
        if (resolve_ipv4(cfg->listen_ip, cfg->listen_udp_port, &bind_u) != 0) return 1;
        udp_fd = socket(AF_INET, SOCK_DGRAM, 0);
        int one = 1;
        setsockopt(udp_fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
        tune_udp_socket(udp_fd, 4096);
        sable_set_nonblock(udp_fd);
        if (bind(udp_fd, (struct sockaddr *)&bind_u, sizeof(bind_u)) < 0) {
            perror("bind(udp)"); return 1;
        }
    }

    int tcp_listen_fd = -1;
    struct sockaddr_in decoy_addr;
    memset(&decoy_addr, 0, sizeof(decoy_addr));
    if (cfg->listen_tcp_port > 0) {
        struct sockaddr_in bind_t;
        if (resolve_ipv4(cfg->listen_ip, cfg->listen_tcp_port, &bind_t) != 0) return 1;
        resolve_ipv4(cfg->decoy_host, cfg->decoy_port, &decoy_addr);
        tcp_listen_fd = socket(AF_INET, SOCK_STREAM, 0);
        int one = 1;
        setsockopt(tcp_listen_fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
        sable_set_nonblock(tcp_listen_fd);
        if (bind(tcp_listen_fd, (struct sockaddr *)&bind_t, sizeof(bind_t)) < 0 ||
            listen(tcp_listen_fd, 64) < 0) {
            perror("bind/listen(tcp)"); return 1;
        }
    }

    static tcp_conn_t conns[MAX_TCP_CONNS];
    for (int i = 0; i < MAX_TCP_CONNS; i++) {
        conns[i].state = TCONN_FREE;
        conns[i].cfd = -1;
        conns[i].dfd = -1;
        conns[i].peer_idx = -1;
    }

    uint8_t pkt_buf[SABLE_BUF_SIZE];
    uint8_t resp_buf[SABLE_RESP_MAX_LEN];
    uint8_t sh_buf[1024];

    fprintf(stderr, "sable server: dev=%s peers=%d udp=:%u tcp=:%u decoy=%s:%u\n",
            cfg->tun_dev, cfg->peer_count,
            (unsigned)cfg->listen_udp_port, (unsigned)cfg->listen_tcp_port,
            cfg->decoy_host, (unsigned)cfg->decoy_port);

    while (!g_stop) {
        struct pollfd pfds[3 + MAX_TCP_CONNS * 2];
        int pmap_slot[3 + MAX_TCP_CONNS * 2];
        int pmap_is_decoy[3 + MAX_TCP_CONNS * 2];
        int nfds = 0;

        int idx_tun = nfds;
        pfds[nfds].fd = tun_fd; pfds[nfds].events = POLLIN; nfds++;

        int idx_udp = -1;
        if (udp_fd >= 0) {
            idx_udp = nfds;
            pfds[nfds].fd = udp_fd; pfds[nfds].events = POLLIN; nfds++;
        }

        int idx_tcpl = -1;
        if (tcp_listen_fd >= 0) {
            idx_tcpl = nfds;
            pfds[nfds].fd = tcp_listen_fd; pfds[nfds].events = POLLIN; nfds++;
        }

        int tcp_start = nfds;
        for (int i = 0; i < MAX_TCP_CONNS; i++) {
            if (conns[i].state == TCONN_FREE) continue;
            pfds[nfds].fd = conns[i].cfd;
            pfds[nfds].events = POLLIN | (conns[i].c_tx.len > 0 ? POLLOUT : 0);
            pmap_slot[nfds] = i;
            pmap_is_decoy[nfds] = 0;
            nfds++;

            if (conns[i].state == TCONN_DECOY && conns[i].dfd >= 0) {
                pfds[nfds].fd = conns[i].dfd;
                pfds[nfds].events = POLLIN | (conns[i].d_tx.len > 0 ? POLLOUT : 0);
                pmap_slot[nfds] = i;
                pmap_is_decoy[nfds] = 1;
                nfds++;
            }
        }

        int pr = poll(pfds, (nfds_t)nfds, 250);
        uint64_t now = sable_now_ms();

        /* Expire idle inspect / decoy connections */
        for (int i = 0; i < MAX_TCP_CONNS; i++) {
            if (conns[i].state == TCONN_INSPECT && now - conns[i].last_act_ms > 4000ULL) {
                tcp_conn_close(&conns[i], peers, i);
            } else if (conns[i].state == TCONN_DECOY && now - conns[i].last_act_ms > 60000ULL) {
                tcp_conn_close(&conns[i], peers, i);
            }
        }
        if (pr <= 0) continue;

        /* 1. Accept new TCP-443 connections */
        if (idx_tcpl >= 0 && (pfds[idx_tcpl].revents & POLLIN)) {
            for (int a = 0; a < 8; a++) {
                int cfd = accept(tcp_listen_fd, NULL, NULL);
                if (cfd < 0) break;
                sable_set_nonblock(cfd);
                tune_tcp_socket(cfd);
                int slot = -1;
                for (int i = 0; i < MAX_TCP_CONNS; i++) {
                    if (conns[i].state == TCONN_FREE) { slot = i; break; }
                }
                if (slot < 0) { close(cfd); continue; }
                conns[slot].state = TCONN_INSPECT;
                conns[slot].cfd = cfd;
                conns[slot].dfd = -1;
                conns[slot].peer_idx = -1;
                conns[slot].last_act_ms = now;
                conns[slot].c_rx_len = 0;
                conns[slot].c_tx.len = 0;
                conns[slot].d_tx.len = 0;
            }
        }

        /* 2. UDP incoming (silent drop on ANY invalid/unauthenticated packet!) */
        if (idx_udp >= 0 && (pfds[idx_udp].revents & POLLIN)) {
            for (int b = 0; b < 32; b++) {
                struct sockaddr_in src;
                socklen_t slen = sizeof(src);
                ssize_t n = recvfrom(udp_fd, pkt_buf, sizeof(pkt_buf), MSG_DONTWAIT,
                                     (struct sockaddr *)&src, &slen);
                if (n <= 0) break;

                /* Try fast O(1) DATA decrypt by session_id first */
                int handled = 0;
                if ((size_t)n >= SABLE_DATA_OVERHEAD) {
                    uint32_t sid = sable_load32_be(pkt_buf);
                    for (int i = 0; i < cfg->peer_count; i++) {
                        sable_session_t *ps = &peers[i].sess;
                        if ((ps->cur.valid && ps->cur.local_sid == sid) ||
                            (ps->prev.valid && ps->prev.local_sid == sid)) {
                            uint8_t ftype = 0;
                            size_t ip_off = 0, ip_len = 0;
                            if (sable_decrypt_frame_inplace(ps, pkt_buf, (size_t)n, now,
                                                            &ftype, &ip_off, &ip_len) == 0) {
                                peers[i].udp_ep = src;
                                peers[i].has_udp_ep = 1;
                                peers[i].use_tcp = 0;
                                if (ftype == SABLE_FTYPE_DATA && ip_len > 0) {
                                    deliver_packet(tun_fd, pkt_buf + ip_off, ip_len);
                                }
                                handled = 1;
                            }
                            break;
                        }
                    }
                }
                if (handled) continue;

                /* Otherwise check if valid INIT (O(1) probe_tag check -> silent drop if bad) */
                sable_session_t *matched = NULL;
                int rlen = sable_server_handle_init(cfg->psk, cfg->priv_key, srv_pub,
                                                    pkt_buf, (size_t)n, now,
                                                    peer_lookup_cb, &ptable,
                                                    &matched, resp_buf, sizeof(resp_buf));
                if (rlen > 0 && matched != NULL) {
                    int idx = (int)((server_peer_t *)matched - peers);
                    peers[idx].udp_ep = src;
                    peers[idx].has_udp_ep = 1;
                    peers[idx].use_tcp = 0;
                    sendto(udp_fd, resp_buf, (size_t)rlen, MSG_DONTWAIT,
                           (struct sockaddr *)&src, slen);
                }
                /* Else: SILENT DROP (no reply, no ICMP) */
            }
        }

        /* 3. Active TCP connections (Inspect -> SABLE or Decoy Relay) */
        for (int p = tcp_start; p < nfds; p++) {
            int slot = pmap_slot[p];
            int is_decoy = pmap_is_decoy[p];
            tcp_conn_t *c = &conns[slot];
            if (c->state == TCONN_FREE) continue;

            short ev = pfds[p].revents;
            if (!ev) continue;

            if (!is_decoy) {
                if ((ev & POLLOUT) && c->c_tx.len > 0) {
                    if (tx_flush(c->cfd, &c->c_tx) < 0) {
                        tcp_conn_close(c, peers, slot); continue;
                    }
                }
                if (ev & (POLLIN | POLLERR | POLLHUP)) {
                    if (c->state == TCONN_DECOY) {
                        uint8_t tmp[4096];
                        ssize_t n = recv(c->cfd, tmp, sizeof(tmp), MSG_DONTWAIT);
                        if (n <= 0) {
                            if (!(n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))) {
                                tcp_conn_close(c, peers, slot); continue;
                            }
                        } else {
                            c->last_act_ms = now;
                            if (tx_send(c->dfd, &c->d_tx, tmp, (size_t)n, 0) < 0) {
                                tcp_conn_close(c, peers, slot); continue;
                            }
                        }
                    } else {
                        ssize_t n = recv(c->cfd, c->c_rx + c->c_rx_len,
                                         sizeof(c->c_rx) - c->c_rx_len, MSG_DONTWAIT);
                        if (n <= 0) {
                            if (!(n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))) {
                                tcp_conn_close(c, peers, slot); continue;
                            }
                        } else {
                            c->c_rx_len += (size_t)n;
                            c->last_act_ms = now;

                            if (c->state == TCONN_INSPECT) {
                                uint8_t raw_init[SABLE_INIT_MAX_LEN];
                                size_t raw_len = 0, consumed = 0;
                                int dec = sable_tls_inspect_client_hello(
                                    cfg->psk, c->c_rx, c->c_rx_len,
                                    raw_init, sizeof(raw_init), &raw_len, &consumed);
                                if (dec == SABLE_TCP_DECOY) {
                                    /* Active probe or regular HTTPS user -> transparent relay to nginx */
                                    if (start_decoy_relay(c, &decoy_addr) != 0) {
                                        tcp_conn_close(c, peers, slot);
                                    }
                                    continue;
                                } else if (dec == SABLE_TCP_IS_SABLE) {
                                    sable_session_t *matched = NULL;
                                    int rlen = sable_server_handle_init(
                                        cfg->psk, cfg->priv_key, srv_pub,
                                        raw_init, raw_len, now,
                                        peer_lookup_cb, &ptable,
                                        &matched, resp_buf, sizeof(resp_buf));
                                    if (rlen <= 0 || matched == NULL) {
                                        /* Failed static peer auth or replay -> decoy fallback */
                                        if (start_decoy_relay(c, &decoy_addr) != 0) {
                                            tcp_conn_close(c, peers, slot);
                                        }
                                        continue;
                                    }
                                    /* Echo ClientHello.session_id (= raw_init[20..51]) */
                                    int sh_len = sable_tls_wrap_server_hello(
                                        resp_buf, (size_t)rlen, raw_init + 20,
                                        sh_buf, sizeof(sh_buf));
                                    memmove(c->c_rx, c->c_rx + consumed, c->c_rx_len - consumed);
                                    c->c_rx_len -= consumed;
                                    if (sh_len <= 0 || tx_send(c->cfd, &c->c_tx, sh_buf, (size_t)sh_len, 0) < 0) {
                                        tcp_conn_close(c, peers, slot); continue;
                                    }
                                    int pidx = (int)((server_peer_t *)matched - peers);
                                    /* Detach old TCP slot of this peer if any */
                                    if (peers[pidx].tcp_slot >= 0 && peers[pidx].tcp_slot != slot) {
                                        tcp_conn_close(&conns[peers[pidx].tcp_slot], peers, peers[pidx].tcp_slot);
                                    }
                                    peers[pidx].tcp_slot = slot;
                                    peers[pidx].use_tcp = 1;
                                    c->peer_idx = pidx;
                                    c->state = TCONN_SABLE;
                                }
                            }

                            /* Process TLS 1.3 AppData records in TCONN_SABLE */
                            while (c->state == TCONN_SABLE && c->c_rx_len >= 5) {
                                if (c->c_rx[0] != 0x17 || c->c_rx[1] != 0x03) {
                                    tcp_conn_close(c, peers, slot); break;
                                }
                                uint16_t rec_len = sable_load16_be(c->c_rx + 3);
                                if (rec_len > sizeof(pkt_buf)) {
                                    tcp_conn_close(c, peers, slot); break;
                                }
                                if (c->c_rx_len < (size_t)5 + rec_len) break;
                                memcpy(pkt_buf, c->c_rx + 5, rec_len);
                                memmove(c->c_rx, c->c_rx + 5 + rec_len, c->c_rx_len - (5 + rec_len));
                                c->c_rx_len -= (5 + rec_len);

                                server_peer_t *sp = &peers[c->peer_idx];
                                uint8_t ftype = 0;
                                size_t ip_off = 0, ip_len = 0;
                                if (sable_decrypt_frame_inplace(&sp->sess, pkt_buf, rec_len, now,
                                                                &ftype, &ip_off, &ip_len) == 0) {
                                    if (ftype == SABLE_FTYPE_DATA && ip_len > 0) {
                                        deliver_packet(tun_fd, pkt_buf + ip_off, ip_len);
                                    }
                                } else {
                                    /* Check for seamless in-band rekey INIT */
                                    sable_session_t *matched = NULL;
                                    int rlen = sable_server_handle_init(
                                        cfg->psk, cfg->priv_key, srv_pub,
                                        pkt_buf, rec_len, now,
                                        peer_lookup_cb, &ptable,
                                        &matched, resp_buf, sizeof(resp_buf));
                                    if (rlen > 0 && matched == &sp->sess) {
                                        uint8_t rec[5 + SABLE_RESP_MAX_LEN];
                                        rec[0] = 0x17; rec[1] = 0x03; rec[2] = 0x03;
                                        sable_store16_be(rec + 3, (uint16_t)rlen);
                                        memcpy(rec + 5, resp_buf, (size_t)rlen);
                                        if (tx_send(c->cfd, &c->c_tx, rec, (size_t)(5 + rlen), 0) < 0) {
                                            tcp_conn_close(c, peers, slot); break;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                /* Decoy backend socket events */
                if ((ev & POLLOUT) && c->d_tx.len > 0) {
                    if (tx_flush(c->dfd, &c->d_tx) < 0) {
                        tcp_conn_close(c, peers, slot); continue;
                    }
                }
                if (ev & (POLLIN | POLLERR | POLLHUP)) {
                    uint8_t tmp[4096];
                    ssize_t n = recv(c->dfd, tmp, sizeof(tmp), MSG_DONTWAIT);
                    if (n <= 0) {
                        if (!(n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))) {
                            tcp_conn_close(c, peers, slot); continue;
                        }
                    } else {
                        c->last_act_ms = now;
                        if (tx_send(c->cfd, &c->c_tx, tmp, (size_t)n, 0) < 0) {
                            tcp_conn_close(c, peers, slot); continue;
                        }
                    }
                }
            }
        }

        /* 4. TUN readable: route IPv4 dst -> peer -> encrypt in-place -> UDP or TCP */
        if (pfds[idx_tun].revents & POLLIN) {
            for (int b = 0; b < 32; b++) {
                ssize_t n = read(tun_fd, pkt_buf + SABLE_HEADROOM, cfg->mtu);
                if (n < 20) break;
                uint8_t *ip = pkt_buf + SABLE_HEADROOM;
                if ((ip[0] >> 4) != 4) continue; /* IPv4 L3 routing */
                uint32_t dst_ip_be;
                memcpy(&dst_ip_be, ip + 16, 4);

                for (int i = 0; i < cfg->peer_count; i++) {
                    if (peers[i].tunnel_ip_be != dst_ip_be) continue;
                    int over_tcp = peers[i].use_tcp && peers[i].tcp_slot >= 0;
                    if (!over_tcp && !peers[i].has_udp_ep) break;

                    size_t off = 0, flen = 0;
                    if (sable_encrypt_frame_inplace(&peers[i].sess, pkt_buf, sizeof(pkt_buf),
                                                    (size_t)n, SABLE_FTYPE_DATA,
                                                    now, over_tcp, &off, &flen) == 0) {
                        if (over_tcp) {
                            tcp_conn_t *tc = &conns[peers[i].tcp_slot];
                            if (tx_send(tc->cfd, &tc->c_tx, pkt_buf + off, flen, 1) < 0) {
                                tcp_conn_close(tc, peers, peers[i].tcp_slot);
                            }
                        } else if (udp_fd >= 0) {
                            sendto(udp_fd, pkt_buf + off, flen, MSG_DONTWAIT,
                                   (struct sockaddr *)&peers[i].udp_ep, sizeof(peers[i].udp_ep));
                        }
                    }
                    break;
                }
            }
        }
    }

    for (int i = 0; i < MAX_TCP_CONNS; i++) {
        if (conns[i].state != TCONN_FREE) tcp_conn_close(&conns[i], peers, i);
    }
    for (int i = 0; i < cfg->peer_count; i++) sable_session_wipe(&peers[i].sess);
    if (udp_fd >= 0) close(udp_fd);
    if (tcp_listen_fd >= 0) close(tcp_listen_fd);
    close(tun_fd);
    return 0;
}
#endif /* SABLE_CLIENT_ONLY */

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);
    signal(SIGINT,  handle_signal);
    signal(SIGTERM, handle_signal);
    signal(SIGHUP,  handle_signal);

    if (argc < 2) {
        fprintf(stderr, "Usage:\n"
                        "  %s keygen\n"
                        "  %s client <config>\n"
#ifndef SABLE_CLIENT_ONLY
                        "  %s server <config>\n"
#endif
                        , argv[0], argv[0]
#ifndef SABLE_CLIENT_ONLY
                        , argv[0]
#endif
        );
        return 1;
    }

    if (strcmp(argv[1], "keygen") == 0) {
        return cmd_keygen();
    }

    if (argc < 3) {
        fprintf(stderr, "sable: config path required\n");
        return 1;
    }

    sable_cfg_t cfg;
    if (sable_cfg_load(&cfg, argv[2]) != 0) {
        fprintf(stderr, "sable: failed to load config %s\n", argv[2]);
        return 1;
    }

    int rc = 1;
    if (strcmp(argv[1], "client") == 0) {
        rc = run_client(&cfg);
    }
#ifndef SABLE_CLIENT_ONLY
    else if (strcmp(argv[1], "server") == 0) {
        rc = run_server(&cfg);
    }
#endif
    else {
        fprintf(stderr, "sable: unknown mode '%s'\n", argv[1]);
    }

    sable_secure_zero(&cfg, sizeof(cfg));
    return rc;
}
