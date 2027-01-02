#define _POSIX_C_SOURCE 200809L
#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#endif

/*
 * Kestrel Proxy Engine v6 (Verge v1.3 Ultra-Low-Latency Stream Tunnel)
 * Pure C99, zero external dependencies, pthreads:
 *   - TLS 1.3 ClientHello/ServerHello camouflage + O(1) BLAKE2s-128 decoy fallback
 *   - 1-RTT X25519 + ChaCha20-Poly1305 AEAD (16KB RFC 8446 records, heap-reused coalesced I/O)
 *   - Client 10-slot 3-worker pre-warmed tunnel pool + 0-RTT Fast CONNECT (0xFD)
 *   - Custom Residential SOCKS5 Proxy Chain over VPN (encrypted 0xFC opcode, all / ai modes)
 *   - Raw-IP TLS SNI & HTTP Host sniffing for L3 TUN (utun) + macOS IP_BOUND_IF bypass
 *   - Server-side O(1) in-memory DNS cache, 2048-slot replay guard, TCP_QUICKACK & S5 pool
 *   - Full-duplex poll() relay with true TCP half-close (SHUT_WR) & jittered encrypted keepalive
 *   - O(1) FNV-1a domain suffix hash table for AdBlock, Smart RU Split & Server Routing
 */

#include "sable_crypto.h"
#include "sable_proto.h"
#include "sable_cfg.h"
#include "sable_tun.h"
#ifdef KESTREL_IOS_EMBEDDED
#include "kestrel_ios.h"
#endif

#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/time.h>
#ifdef __APPLE__
#include <net/if.h>
#include <sys/resource.h>
#endif
#include <time.h>
#include <unistd.h>

#define KESTREL_CHUNK_MAX      16000
#define KESTREL_REC_MAX        (KESTREL_CHUNK_MAX + 258 + SABLE_TAG_LEN)
#ifdef KESTREL_IOS_EMBEDDED
/* Jetsam-safe memory profile for iOS NEPacketTunnelProvider (50 MB hard cap, target <= 18 MB) */
#define KESTREL_BATCH_CHUNKS   2
#define KESTREL_POOL_SIZE      4
#ifdef __APPLE__
#define KESTREL_POOL_WORKERS   3
#else
#define KESTREL_POOL_WORKERS   1
#endif
#define KESTREL_MAX_CONNS      128
#define KESTREL_STACK_RELAY    (64 * 1024)
#define KESTREL_STACK_WORKER   (96 * 1024)
#define KESTREL_RAW_BUF_SZ     16384
#else
#define KESTREL_BATCH_CHUNKS   4
#define KESTREL_POOL_SIZE      10
#define KESTREL_POOL_WORKERS   4
#define KESTREL_MAX_CONNS      512
#define KESTREL_STACK_RELAY    (128 * 1024)
#define KESTREL_STACK_WORKER   (256 * 1024)
#define KESTREL_RAW_BUF_SZ     32768
#endif
#define KESTREL_BATCH_PLAIN    (KESTREL_CHUNK_MAX * KESTREL_BATCH_CHUNKS)
#define KESTREL_BATCH_WIRE     ((5 + KESTREL_REC_MAX) * KESTREL_BATCH_CHUNKS)


#define KESTREL_HALFCLOSE_MS   15000
#define KESTREL_POOL_TTL_MS    180000

#define KESTREL_MAX_SEQ        (1ULL << 62)
#define KESTREL_REPLAY_SLOTS   2048

#define KESTREL_S5_POOL_SIZE   4
#define KESTREL_S5_POOL_TTL_MS 40000
#define KESTREL_DNS_CACHE_CAP  256
#define KESTREL_DNS_TTL_MS     180000

#define KESTREL_PROXY_CONNECT  0xFC
#define KESTREL_FAST_CONNECT   0xFD

#define KESTREL_MAX_UPSTREAMS  8

#define CUSTOM_PROXY_OFF       0
#define CUSTOM_PROXY_ALL       1
#define CUSTOM_PROXY_AI        2

static volatile sig_atomic_t g_stop = 0;
static atomic_uint_fast64_t g_tx_bytes = 0;
static atomic_uint_fast64_t g_rx_bytes = 0;
static atomic_uint_fast64_t g_vpn_conns = 0;
static atomic_uint_fast64_t g_direct_conns = 0;
static atomic_uint_fast64_t g_blocked_ads = 0;
static atomic_uint_fast64_t g_custom_proxy_fail = 0;
static atomic_uint_fast64_t g_direct_dns_blocked_until_ms = 0;
static atomic_int           g_active_conns = 0;

#if defined(__APPLE__) || defined(KESTREL_IOS_EMBEDDED)
static pthread_mutex_t g_bind_if_mu = PTHREAD_MUTEX_INITIALIZER;
static char            g_bind_if[32] = {0};
#endif

#ifndef KESTREL_IOS_EMBEDDED
static void on_sig(int sig) {
    (void)sig;
    g_stop = 1;
}
#endif

/* ------------------------------------------------------------------------- */
/* Socket Tuning & Reliable I/O                                              */
/* ------------------------------------------------------------------------- */

/* Negotiate enough window scale in the SYN for long-haul desktop tunnels.
 * Keep local, direct and embedded sockets on their smaller memory budgets. */
static void tune_tcp(int fd, int tunnel) {
    (void)tunnel;
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &one, sizeof(one));

#ifdef SO_NOSIGPIPE
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif

#if defined(__linux__)
#ifdef TCP_QUICKACK
    setsockopt(fd, IPPROTO_TCP, TCP_QUICKACK, &one, sizeof(one));
#endif
    int idle = 25, intvl = 10, cnt = 3;
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPIDLE,  &idle,  sizeof(idle));
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &intvl, sizeof(intvl));
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT,   &cnt,   sizeof(cnt));
    int buf = 2 * 1024 * 1024;
#else
#ifdef TCP_KEEPALIVE
    int idle = 25;
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPALIVE, &idle, sizeof(idle));
#endif
#ifdef TCP_KEEPINTVL
    int intvl = 10;
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &intvl, sizeof(intvl));
#endif
#ifdef TCP_KEEPCNT
    int cnt = 3;
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &cnt, sizeof(cnt));
#endif
#ifdef KESTREL_IOS_EMBEDDED
    int buf = 128 * 1024;
#else
    int buf = 1024 * 1024;
#ifdef __APPLE__
    if (tunnel) buf = 8 * 1024 * 1024;
#endif
#endif
#endif

    const int options[] = { SO_RCVBUF, SO_SNDBUF };
    for (size_t i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
        for (int size = buf; size >= 128 * 1024; size /= 2) {
            if (setsockopt(fd, SOL_SOCKET, options[i], &size, sizeof(size)) == 0) break;
        }
    }
}

static void clear_sock_timeouts(int fd) {
    struct timeval tv = { .tv_sec = 0, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
}

static void set_sock_timeout_sec(int fd, int sec) {
    struct timeval tv = { .tv_sec = sec, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
}

static int read_exact_eof(int fd, uint8_t *buf, size_t len) {
    size_t got = 0;
    while (got < len) {
        ssize_t n = recv(fd, buf + got, len - got, 0);
        if (n == 0) return (got == 0) ? -2 : -1;
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        got += (size_t)n;
    }
    return 0;
}

static int read_exact(int fd, uint8_t *buf, size_t len) {
    return (read_exact_eof(fd, buf, len) == 0) ? 0 : -1;
}

static int write_exact(int fd, const uint8_t *buf, size_t len) {
    size_t sent = 0;
    while (sent < len) {
#ifdef MSG_NOSIGNAL
        ssize_t n = send(fd, buf + sent, len - sent, MSG_NOSIGNAL);
#else
        ssize_t n = send(fd, buf + sent, len - sent, 0);
#endif
        if (n <= 0) {
            if (n < 0 && errno == EINTR) continue;
            return -1;
        }
        sent += (size_t)n;
    }
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Fast In-Memory IPv4 DNS Cache (0ms repeat lookups)                        */
/* ------------------------------------------------------------------------- */

typedef struct {
    char           host[128];
    struct in_addr addr;
    uint64_t       expires_ms;
} dns_entry_t;

static pthread_mutex_t g_dns_mu = PTHREAD_MUTEX_INITIALIZER;
static dns_entry_t     g_dns_cache[KESTREL_DNS_CACHE_CAP];

static uint64_t fnv1a_lower(const char *s, size_t len) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < len; i++) {
        h ^= (uint64_t)(unsigned char)tolower((unsigned char)s[i]);
        h *= 1099511628211ULL;
    }
    return h;
}

static int dns_cache_lookup(const char *host, struct in_addr *out) {
    size_t len = strlen(host);
    if (len == 0 || len >= sizeof(g_dns_cache[0].host)) return 0;
    size_t idx = (size_t)fnv1a_lower(host, len) & (KESTREL_DNS_CACHE_CAP - 1);
    uint64_t now = sable_now_ms();
    int hit = 0;
    pthread_mutex_lock(&g_dns_mu);
    if (g_dns_cache[idx].expires_ms > now &&
        strcasecmp(g_dns_cache[idx].host, host) == 0) {
        *out = g_dns_cache[idx].addr;
        hit = 1;
    }
    pthread_mutex_unlock(&g_dns_mu);
    return hit;
}

static void dns_cache_put(const char *host, struct in_addr addr) {
    size_t len = strlen(host);
    if (len == 0 || len >= sizeof(g_dns_cache[0].host)) return;
    size_t idx = (size_t)fnv1a_lower(host, len) & (KESTREL_DNS_CACHE_CAP - 1);
    uint64_t exp = sable_now_ms() + KESTREL_DNS_TTL_MS;
    pthread_mutex_lock(&g_dns_mu);
    memcpy(g_dns_cache[idx].host, host, len + 1);
    g_dns_cache[idx].addr = addr;
    g_dns_cache[idx].expires_ms = exp;
    pthread_mutex_unlock(&g_dns_mu);
}

static void dns_cache_invalidate(const char *host) {
    size_t len = strlen(host);
    if (len == 0 || len >= sizeof(g_dns_cache[0].host)) return;
    size_t idx = (size_t)fnv1a_lower(host, len) & (KESTREL_DNS_CACHE_CAP - 1);
    pthread_mutex_lock(&g_dns_mu);
    if (strcasecmp(g_dns_cache[idx].host, host) == 0) {
        g_dns_cache[idx].expires_ms = 0;
    }
    pthread_mutex_unlock(&g_dns_mu);
}

static void dns_cache_clear(void) {
    pthread_mutex_lock(&g_dns_mu);
    memset(g_dns_cache, 0, sizeof(g_dns_cache));
    pthread_mutex_unlock(&g_dns_mu);
}

static int is_fake_ip_v4(uint32_t ip) {
    uint32_t a = (ip >> 24) & 0xFF;
    uint32_t b = (ip >> 16) & 0xFF;
    /* FakeIP benchmarks 198.18.0.0/15, mapdns CGNAT pool 100.64.0.0/10, reserved 240.0.0.0/4 */
    if (a == 198 && (b == 18 || b == 19)) return 1;
    if (a == 100 && b >= 64 && b <= 127) return 1;
    if (a >= 240) return 1;
    return 0;
}

static int should_skip_bind_sa(const struct sockaddr *sa, int family) {
    if (family == AF_INET) {
        const struct sockaddr_in *sin = (const struct sockaddr_in *)sa;
        uint32_t ip = ntohl(sin->sin_addr.s_addr);
        uint32_t a = (ip >> 24) & 0xFF;
        /* Loopback 127.0.0.0/8, FakeIP 198.18.0.0/15, mapdns CGNAT 100.64.0.0/10, reserved 240.0.0.0/4 */
        if (a == 127) return 1;
        if (is_fake_ip_v4(ip)) return 1;
        return 0;
    }
    if (family == AF_INET6) {
        const struct sockaddr_in6 *sin6 = (const struct sockaddr_in6 *)sa;
        return IN6_IS_ADDR_LOOPBACK(&sin6->sin6_addr);
    }
    return 0;
}

static void bind_socket_to_phys_if(int fd, int family) {
#ifdef __APPLE__
    char bif_buf[32] = {0};
    pthread_mutex_lock(&g_bind_if_mu);
    if (g_bind_if[0]) snprintf(bif_buf, sizeof(bif_buf), "%s", g_bind_if);
    pthread_mutex_unlock(&g_bind_if_mu);
    const char *bif = bif_buf[0] ? bif_buf : getenv("KESTREL_BIND_IF");
    if (bif && bif[0]) {
        unsigned int ifidx = if_nametoindex(bif);
        if (ifidx > 0) {
            if (family == AF_INET) {
                setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &ifidx, sizeof(ifidx));
            } else if (family == AF_INET6) {
                setsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF, &ifidx, sizeof(ifidx));
            }
        }
        return;
    }
#endif
    const char *bip = getenv("KESTREL_BIND_IP");
    if (bip && bip[0] && family == AF_INET) {
        struct sockaddr_in bsa;
        memset(&bsa, 0, sizeof(bsa));
        bsa.sin_family = AF_INET;
        if (inet_pton(AF_INET, bip, &bsa.sin_addr) == 1) {
            bind(fd, (struct sockaddr *)&bsa, sizeof(bsa));
        }
    }
}

/*
 * Lightweight RFC 1035 direct UDP DNS A-record lookup bound to the physical NIC.
 * Essential when system DNS is set to in-tunnel mapdns (198.18.0.2 -> 100.64.0.0/10):
 * lets Smart RU Direct domains resolve their real IPv4 via physical NIC without looping!
 */
static size_t dns_skip_name(const uint8_t *msg, size_t len, size_t off) {
    int hops = 0;
    while (off < len && hops++ < 64) {
        uint8_t lab = msg[off];
        if (lab == 0) return off + 1;
        if ((lab & 0xC0) == 0xC0) {
            if (off + 2 > len) return len + 1;
            return off + 2;
        }
        if (lab > 63 || off + 1 + lab > len) return len + 1;
        off += 1 + (size_t)lab;
    }
    return len + 1;
}

/*
 * Returns:
 *   0  -> resolved non-FakeIP IPv4 into *out
 *  -2  -> DNS server replied (UDP/53 is reachable!), but domain has no A record / NXDOMAIN
 *  -1  -> timeout or socket error (UDP/53 may be blocked)
 */
static int resolve_ipv4_udp_one(const char *host, const char *dns_server,
                                struct in_addr *out, int timeout_ms) {
    uint8_t q[512];
    uint8_t txid[2];
    if (sable_random_bytes(txid, 2) != 0) {
        txid[0] = 0x56; txid[1] = 0x47;
    }
    memset(q, 0, 12);
    q[0] = txid[0]; q[1] = txid[1];
    q[2] = 0x01; /* Standard query, RD=1 */
    q[5] = 0x01; /* QDCOUNT=1 */

    size_t pos = 12;
    const char *p = host;
    while (*p) {
        if (*p == '.') { p++; continue; }
        const char *dot = strchr(p, '.');
        size_t l = dot ? (size_t)(dot - p) : strlen(p);
        if (l == 0 || l > 63 || pos + 1 + l + 5 > sizeof(q)) return -2;
        q[pos++] = (uint8_t)l;
        memcpy(q + pos, p, l);
        pos += l;
        p += l;
        if (*p == '.') p++;
    }
    if (pos <= 12 || pos + 5 > sizeof(q)) return -2;
    q[pos++] = 0x00; /* Root label */
    q[pos++] = 0x00; q[pos++] = 0x01; /* QTYPE = A */
    q[pos++] = 0x00; q[pos++] = 0x01; /* QCLASS = IN */

    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd < 0) return -1;
    bind_socket_to_phys_if(fd, AF_INET);

    struct sockaddr_in dst;
    memset(&dst, 0, sizeof(dst));
    dst.sin_family = AF_INET;
    dst.sin_port = htons(53);
    if (inet_pton(AF_INET, dns_server, &dst.sin_addr) != 1) {
        close(fd);
        return -1;
    }

    if (sendto(fd, q, pos, 0, (struct sockaddr *)&dst, sizeof(dst)) != (ssize_t)pos) {
        close(fd);
        return -1;
    }

    int got_reply = 0;
    int rem = timeout_ms;
    while (rem > 0 && !g_stop) {
        int step = rem > 200 ? 200 : rem;
        struct pollfd pfd = { .fd = fd, .events = POLLIN };
        int pr = poll(&pfd, 1, step);
        if (pr < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (pr == 0) {
            rem -= step;
            continue;
        }
        uint8_t resp[512];
        ssize_t n = recv(fd, resp, sizeof(resp), 0);
        if (n < 12) continue;
        if (resp[0] != txid[0] || resp[1] != txid[1]) continue;
        if ((resp[2] & 0x80) == 0) continue; /* Not a response */
        got_reply = 1;
        if ((resp[3] & 0x0F) != 0) break;    /* DNS error (NXDOMAIN/SERVFAIL) - UDP/53 IS alive */

        uint16_t qd = sable_load16_be(resp + 4);
        uint16_t an = sable_load16_be(resp + 6);
        size_t off = 12;
        for (uint16_t i = 0; i < qd; i++) {
            off = dns_skip_name(resp, (size_t)n, off);
            if (off + 4 > (size_t)n) { off = (size_t)n + 1; break; }
            off += 4;
        }
        for (uint16_t i = 0; i < an && off <= (size_t)n; i++) {
            off = dns_skip_name(resp, (size_t)n, off);
            if (off + 10 > (size_t)n) break;
            uint16_t rtype  = sable_load16_be(resp + off);
            uint16_t rclass = sable_load16_be(resp + off + 2);
            uint16_t rdlen  = sable_load16_be(resp + off + 8);
            off += 10;
            if (off + rdlen > (size_t)n) break;
            if (rtype == 1 && rclass == 1 && rdlen == 4) {
                struct in_addr cand;
                memcpy(&cand, resp + off, 4);
                if (!is_fake_ip_v4(ntohl(cand.s_addr))) {
                    *out = cand;
                    close(fd);
                    return 0;
                }
            }
            off += rdlen;
        }
        break;
    }

    close(fd);
    return got_reply ? -2 : -1;
}

static int resolve_ipv4_direct(const char *host, struct in_addr *out, int timeout_ms) {
    uint64_t now = sable_now_ms();
    if (now < atomic_load(&g_direct_dns_blocked_until_ms)) {
        return -1;
    }
    static const char *servers[] = { "77.88.8.8", "77.88.8.1", "1.1.1.1" };
    int per_srv = timeout_ms > 500 ? (timeout_ms / 2) : timeout_ms;
    int any_reply = 0;

    for (size_t i = 0; i < sizeof(servers) / sizeof(servers[0]) && !g_stop; i++) {
        int r = resolve_ipv4_udp_one(host, servers[i], out, per_srv);
        if (r == 0) return 0;
        if (r == -2) {
            /* DNS server answered (NXDOMAIN/NODATA) -> UDP/53 is NOT blocked; do NOT trigger cooldown! */
            any_reply = 1;
            break;
        }
    }
    if (!any_reply) {
        /* Every direct DNS server timed out -> carrier likely blocks raw UDP/53 (strict cellular whitelist) */
        atomic_store(&g_direct_dns_blocked_until_ms, sable_now_ms() + 10000ULL);
    }
    return -1;
}

static int connect_nonblock_sa(const struct sockaddr *sa, socklen_t salen, int family,
                               int socktype, int proto, int timeout_ms, int tunnel) {
    int fd = socket(family, socktype, proto);
    if (fd < 0) return -1;

    /*
     * Bind outbound sockets to the physical NIC (e.g. en0 / pdp_ip0 via KESTREL_BIND_IF)
     * so L3 TUN mode (utun) NEVER loops kestrel-proxy's own server or DIRECT traffic!
     * Always skip binding for loopback & FakeIP/mapdns ranges.
     */
    if (!should_skip_bind_sa(sa, family)) {
        bind_socket_to_phys_if(fd, family);
    }

    if (tunnel) tune_tcp(fd, 1);
    sable_set_nonblock(fd);
    int r = connect(fd, sa, salen);
    if (r == 0 || errno == EINPROGRESS) {
        int rem_ms = timeout_ms;
        int pr = 0;
        while (rem_ms > 0 && !g_stop) {
            int step = rem_ms > 250 ? 250 : rem_ms;
            struct pollfd pfd = { .fd = fd, .events = POLLOUT };
            pr = poll(&pfd, 1, step);
            if (pr != 0) break;
            rem_ms -= step;
        }
        if (pr > 0 && !g_stop) {
            int err = 0;
            socklen_t el = sizeof(err);
            if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &el) == 0 && err == 0) {
                int fl = fcntl(fd, F_GETFL, 0);
                fcntl(fd, F_SETFL, fl & ~O_NONBLOCK);
                if (!tunnel) tune_tcp(fd, 0);
                return fd;
            }
        }
    }
    close(fd);
    return -1;
}

static int dial_tcp_family(const char *host, uint16_t port, int timeout_ms, int family, int tunnel) {
    /* Fast path: IPv4 literal or DNS cache hit -> zero getaddrinfo() overhead */
    if (family == AF_INET) {
        struct in_addr cached;
        int is_lit = (inet_pton(AF_INET, host, &cached) == 1);
        if (is_lit && is_fake_ip_v4(ntohl(cached.s_addr))) {
            /* Never dial mapdns / benchmark FakeIP directly out of the physical NIC */
            return -1;
        }
        int is_cached = !is_lit && dns_cache_lookup(host, &cached);
        if (is_lit || is_cached) {
            struct sockaddr_in sa;
            memset(&sa, 0, sizeof(sa));
            sa.sin_family = AF_INET;
            sa.sin_port = htons(port);
            sa.sin_addr = cached;
            int fd = connect_nonblock_sa((struct sockaddr *)&sa, sizeof(sa),
                                         AF_INET, SOCK_STREAM, IPPROTO_TCP, timeout_ms, tunnel);
            if (fd >= 0 || is_lit) return fd;
            dns_cache_invalidate(host);
        }
    }

    struct addrinfo hints, *res = NULL, *rp = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_family = family;
    char pstr[16];
    snprintf(pstr, sizeof(pstr), "%u", (unsigned)port);
    int saw_fake_ip = 0;
    int fd = -1;
    if (getaddrinfo(host, pstr, &hints, &res) == 0 && res) {
        for (rp = res; rp != NULL; rp = rp->ai_next) {
            if (rp->ai_family == AF_INET) {
                const struct sockaddr_in *sin = (const struct sockaddr_in *)rp->ai_addr;
                if (is_fake_ip_v4(ntohl(sin->sin_addr.s_addr))) {
                    saw_fake_ip = 1;
                    continue;
                }
            }
            fd = connect_nonblock_sa(rp->ai_addr, rp->ai_addrlen,
                                     rp->ai_family, rp->ai_socktype, rp->ai_protocol, timeout_ms, tunnel);
            if (fd >= 0) {
                if (rp->ai_family == AF_INET) {
                    const struct sockaddr_in *sin = (const struct sockaddr_in *)rp->ai_addr;
                    dns_cache_put(host, sin->sin_addr);
                }
                break;
            }
        }
        freeaddrinfo(res);
    }

    /*
     * When system DNS is in-tunnel mapdns (198.18.0.2 -> 100.64.0.0/10), getaddrinfo()
     * returns a FakeIP. Resolve real IPv4 directly via physical NIC (77.88.8.8 / 1.1.1.1)!
     */
    if (fd < 0 && family == AF_INET && saw_fake_ip) {
        struct in_addr direct_addr;
        if (resolve_ipv4_direct(host, &direct_addr, 900) == 0) {
            struct sockaddr_in sa;
            memset(&sa, 0, sizeof(sa));
            sa.sin_family = AF_INET;
            sa.sin_port = htons(port);
            sa.sin_addr = direct_addr;
            fd = connect_nonblock_sa((struct sockaddr *)&sa, sizeof(sa),
                                     AF_INET, SOCK_STREAM, IPPROTO_TCP, timeout_ms, tunnel);
            if (fd >= 0) {
                dns_cache_put(host, direct_addr);
            }
        }
    }
    return fd;
}

static int dial_tcp_profile(const char *host, uint16_t port, int timeout_ms, int tunnel) {
    struct in6_addr v6;
    if (inet_pton(AF_INET6, host, &v6) == 1)
        return dial_tcp_family(host, port, timeout_ms, AF_INET6, tunnel);
    int fd = dial_tcp_family(host, port, timeout_ms, AF_INET, tunnel);
    struct in_addr v4;
    if (fd >= 0 || inet_pton(AF_INET, host, &v4) == 1) return fd;
    return dial_tcp_family(host, port, timeout_ms, AF_INET6, tunnel);
}

static int dial_tcp(const char *host, uint16_t port, int timeout_ms) {
    return dial_tcp_profile(host, port, timeout_ms, 0);
}

/* ------------------------------------------------------------------------- */
/* O(1) Domain Suffix Hash Table (FNV-1a 64-bit, open addressing)            */
/* ------------------------------------------------------------------------- */

typedef struct {
    char  **slots;
    size_t  cap;
    size_t  count;
} domain_set_t;

static void domain_set_init(domain_set_t *ds, size_t initial_cap) {
    size_t c = 256;
    while (c < initial_cap) c <<= 1;
    ds->slots = (char **)calloc(c, sizeof(char *));
    ds->cap   = ds->slots ? c : 0;
    ds->count = 0;
}

static void domain_set_free(domain_set_t *ds) {
    if (!ds->slots) return;
    for (size_t i = 0; i < ds->cap; i++) {
        free(ds->slots[i]);
    }
    free(ds->slots);
    ds->slots = NULL;
    ds->cap   = 0;
    ds->count = 0;
}

static void domain_set_grow(domain_set_t *ds) {
    size_t ncap = ds->cap ? (ds->cap << 1) : 256;
    char **nslots = (char **)calloc(ncap, sizeof(char *));
    if (!nslots) return;
    size_t mask = ncap - 1;
    for (size_t i = 0; i < ds->cap; i++) {
        if (!ds->slots[i]) continue;
        uint64_t h = fnv1a_lower(ds->slots[i], strlen(ds->slots[i]));
        size_t idx = (size_t)h & mask;
        while (nslots[idx]) idx = (idx + 1) & mask;
        nslots[idx] = ds->slots[i];
    }
    free(ds->slots);
    ds->slots = nslots;
    ds->cap   = ncap;
}

static void domain_set_add(domain_set_t *ds, const char *raw) {
    if (!raw || !ds->cap) return;
    while (*raw && (isspace((unsigned char)*raw) || *raw == '.')) raw++;
    size_t len = strlen(raw);
    while (len > 0 && (isspace((unsigned char)raw[len - 1]) || raw[len - 1] == '.')) len--;
    if (len == 0 || len > 250 || raw[0] == '#') return;

    char clean[256];
    for (size_t i = 0; i < len; i++) {
        clean[i] = (char)tolower((unsigned char)raw[i]);
    }
    clean[len] = '\0';

    if ((ds->count + 1) * 2 >= ds->cap) {
        domain_set_grow(ds);
    }
    size_t mask = ds->cap - 1;
    size_t idx = (size_t)fnv1a_lower(clean, len) & mask;
    while (ds->slots[idx]) {
        if (strcmp(ds->slots[idx], clean) == 0) return;
        idx = (idx + 1) & mask;
    }
    char *dup = (char *)malloc(len + 1);
    if (!dup) return;
    memcpy(dup, clean, len + 1);
    ds->slots[idx] = dup;
    ds->count++;
}

static int domain_set_load_file(domain_set_t *ds, const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) return -1;
    char line[512];
    int added = 0;
    while (fgets(line, sizeof(line), f)) {
        char *p = line;
        while (*p && isspace((unsigned char)*p)) p++;
        if (*p == '\0' || *p == '#') continue;
        char *end = p;
        while (*end && !isspace((unsigned char)*end) && *end != '#') end++;
        *end = '\0';
        if (*p) {
            size_t before = ds->count;
            domain_set_add(ds, p);
            if (ds->count > before) added++;
        }
    }
    fclose(f);
    return added;
}

static int domain_set_contains_exact(const domain_set_t *ds, const char *s, size_t len) {
    if (!ds->cap || ds->count == 0) return 0;
    size_t mask = ds->cap - 1;
    size_t idx = (size_t)fnv1a_lower(s, len) & mask;
    while (ds->slots[idx]) {
        if (strlen(ds->slots[idx]) == len && strncasecmp(ds->slots[idx], s, len) == 0) {
            return 1;
        }
        idx = (idx + 1) & mask;
    }
    return 0;
}

static int domain_set_match(const domain_set_t *ds, const char *host) {
    if (!ds->cap || ds->count == 0 || !host || !host[0]) return 0;
    char h[256];
    size_t len = strlen(host);
    if (len >= sizeof(h)) len = sizeof(h) - 1;
    while (len > 0 && host[len - 1] == '.') len--;
    for (size_t i = 0; i < len; i++) h[i] = (char)tolower((unsigned char)host[i]);
    h[len] = '\0';

    const char *p = h;
    size_t rem = len;
    for (;;) {
        if (domain_set_contains_exact(ds, p, rem)) return 1;
        const char *dot = strchr(p, '.');
        if (!dot || dot[1] == '\0') break;
        rem -= (size_t)(dot - p + 1);
        p = dot + 1;
    }
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Verge v1.2 Stream Record Framing (TLS 1.3 AppData 17 03 03 + AEAD)        */
/* ------------------------------------------------------------------------- */

typedef struct {
    int      fd;
    uint8_t  tx_key[32];
    uint8_t  rx_key[32];
    uint64_t tx_seq;
    uint64_t rx_seq;
    uint8_t  prebuf[2048];
    size_t   pre_off;
    size_t   pre_len;
    uint64_t created_ms;
    uint64_t next_ka_ms;
    unsigned padded_data;
} kestrel_stream_t;

static void ks_close_and_wipe(kestrel_stream_t *ks) {
    int sfd = ks->fd;
    sable_secure_zero(ks, sizeof(*ks));
    ks->fd = -1;
    if (sfd >= 0) close(sfd);
}

static int ks_read_exact_eof(kestrel_stream_t *ks, uint8_t *buf, size_t len) {
    size_t got = 0;
    if (ks->pre_off < ks->pre_len) {
        size_t avail = ks->pre_len - ks->pre_off;
        size_t take = avail < len ? avail : len;
        memcpy(buf, ks->prebuf + ks->pre_off, take);
        ks->pre_off += take;
        got += take;
        if (ks->pre_off == ks->pre_len) {
            ks->pre_off = 0;
            ks->pre_len = 0;
        }
    }
    while (got < len) {
        ssize_t n = recv(ks->fd, buf + got, len - got, 0);
        if (n == 0) return (got == 0) ? -2 : -1;
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        got += (size_t)n;
    }
    return 0;
}

static unsigned keepalive_ms(void) {
    uint16_t rnd = 0;
    sable_random_bytes((uint8_t *)&rnd, sizeof rnd);
    return 18000 + rnd % 27001;
}

/* All records carry an authenticated 16-bit payload length. Zero denotes
 * a keepalive. Padding is inside AEAD, so zero filling is sufficient. */
static int kstream_send_ex(kestrel_stream_t *ks, const uint8_t *pt, size_t len, uint8_t *scratch_wire) {
    if (ks->tx_seq >= KESTREL_MAX_SEQ) return -1;
    uint8_t *wire = scratch_wire;
    int owned = 0;
    if (!wire) {
        wire = (uint8_t *)malloc(KESTREL_BATCH_WIRE);
        if (!wire) return -1;
        owned = 1;
    }

    int rc = 0;
    size_t off = 0;
    do {
        if (ks->tx_seq >= KESTREL_MAX_SEQ) { rc = -1; break; }
        size_t wpos = 0;
        for (int c = 0; c < KESTREL_BATCH_CHUNKS && (off < len || !c); c++) {
            size_t chunk = len - off;
            if (chunk > KESTREL_CHUNK_MAX) chunk = KESTREL_CHUNK_MAX;
            size_t pad = 0;
            if (!len || ks->padded_data < 3) {
                uint16_t rnd;
                if (sable_random_bytes((uint8_t *)&rnd, sizeof rnd)) { rc = -1; break; }
                pad = len ? 1 + rnd % 96 : 32 + rnd % 225;
                if (len) ks->padded_data++;
            }
            size_t inner = 2 + chunk + pad;
            uint16_t rec_len = (uint16_t)(inner + SABLE_TAG_LEN);
            uint8_t *hdr = wire + wpos;
            hdr[0] = 0x17; hdr[1] = 0x03; hdr[2] = 0x03;
            sable_store16_be(hdr + 3, rec_len);

            uint8_t nonce[12];
            memset(nonce, 0, 4);
            sable_store64_be(nonce + 4, ks->tx_seq++);

            sable_store16_be(hdr + 5, (uint16_t)chunk);
            if (chunk) memcpy(hdr + 7, pt + off, chunk);
            memset(hdr + 7 + chunk, 0, pad);
            sable_aead_encrypt(hdr + 5, hdr + 5 + inner,
                               hdr + 5, inner,
                               hdr, 5, ks->tx_key, nonce);
            wpos += 5 + (size_t)rec_len;
            off += chunk;
        }
        if (rc || write_exact(ks->fd, wire, wpos) != 0) { rc = -1; break; }
    } while (off < len);
    if (owned) free(wire);
    return rc;
}

static int kstream_send(kestrel_stream_t *ks, const uint8_t *pt, size_t len) {
    return kstream_send_ex(ks, pt, len, NULL);
}

static ssize_t kstream_recv_ex(kestrel_stream_t *ks, uint8_t *out, size_t cap, uint8_t *scratch_raw) {
    if (ks->rx_seq >= KESTREL_MAX_SEQ) return -1;
    uint8_t hdr[5];
    int rr = ks_read_exact_eof(ks, hdr, 5);
    if (rr == -2) return -2;
    if (rr != 0) return -1;
    if (hdr[0] != 0x17 || hdr[1] != 0x03) return -1;
    uint16_t rec_len = sable_load16_be(hdr + 3);
    if (rec_len < 2 + SABLE_TAG_LEN || rec_len > KESTREL_REC_MAX) return -1;
    size_t pt_len = (size_t)rec_len - SABLE_TAG_LEN;


    uint8_t *raw = scratch_raw;
    int owned = 0;
    if (!raw) {
        raw = (uint8_t *)malloc(KESTREL_REC_MAX);
        if (!raw) return -1;
        owned = 1;
    }

    if (ks_read_exact_eof(ks, raw, rec_len) != 0) {
        if (owned) free(raw);
        return -1;
    }

    uint8_t nonce[12];
    memset(nonce, 0, 4);
    sable_store64_be(nonce + 4, ks->rx_seq++);

    int ok = sable_aead_decrypt(raw, raw, pt_len, raw + pt_len,
                                hdr, 5, ks->rx_key, nonce);
    size_t n = ok ? 0 : sable_load16_be(raw);
    if (n > cap || n > pt_len - 2 || pt_len - 2 - n > 256) ok = -1;
    if (!ok && n) memcpy(out, raw + 2, n);
    if (owned) free(raw);
    return ok ? -1 : (ssize_t)n;
}

#ifndef KESTREL_IOS_EMBEDDED
static ssize_t kstream_recv(kestrel_stream_t *ks, uint8_t *out, size_t cap) {
    return kstream_recv_ex(ks, out, cap, NULL);
}
#endif

/* ------------------------------------------------------------------------- */
/* Full-Duplex Relays with Proper Half-Close (SHUT_WR) & Encrypted Keepalive */
/* ------------------------------------------------------------------------- */

typedef struct {
    kestrel_stream_t *ks;
    int               plain_fd;
    int               count_stats;
    int               send_keepalive;
    atomic_int       *peer_eof;
} relay_pair_t;

static void *relay_plain_to_ks(void *arg) {
    relay_pair_t *rp = (relay_pair_t *)arg;
    uint8_t *buf  = (uint8_t *)malloc(KESTREL_BATCH_PLAIN);
    uint8_t *wire = (uint8_t *)malloc(KESTREL_BATCH_WIRE);
    if (!buf || !wire) {
        free(buf);
        free(wire);
        shutdown(rp->ks->fd, SHUT_RDWR);
        shutdown(rp->plain_fd, SHUT_RDWR);
        return NULL;
    }

    int err_abort = 0;
    for (;;) {
        int wait_ms = atomic_load(rp->peer_eof) ? KESTREL_HALFCLOSE_MS : (int)keepalive_ms();
        struct pollfd pfd = { .fd = rp->plain_fd, .events = POLLIN };
        int pr = poll(&pfd, 1, wait_ms);
        if (pr < 0) {
            if (errno == EINTR) continue;
            err_abort = 1;
            break;
        }
        if (pr == 0) {
            if (atomic_load(rp->peer_eof)) break;
            if (rp->send_keepalive) {
                if (kstream_send_ex(rp->ks, NULL, 0, wire) != 0) {
                    err_abort = 1;
                    break;
                }
            }
            continue;
        }
        if (pfd.revents & (POLLERR | POLLNVAL)) {
            err_abort = 1;
            break;
        }
        ssize_t n = recv(rp->plain_fd, buf, KESTREL_BATCH_PLAIN, 0);
        if (n == 0) break;
        if (n < 0) {
            if (errno == EINTR) continue;
            err_abort = 1;
            break;
        }
        if (kstream_send_ex(rp->ks, buf, (size_t)n, wire) != 0) {
            err_abort = 1;
            break;
        }
        if (rp->count_stats) atomic_fetch_add(&g_tx_bytes, (uint64_t)n);
    }

    free(buf);
    free(wire);
    if (err_abort) {
        shutdown(rp->ks->fd, SHUT_RDWR);
        shutdown(rp->plain_fd, SHUT_RDWR);
    } else {
        shutdown(rp->ks->fd, SHUT_WR);
    }
    return NULL;
}

static uint64_t relay_encrypted_duplex(kestrel_stream_t *ks, int plain_fd,
                                       int count_stats, int send_keepalive) {
    clear_sock_timeouts(ks->fd);
    clear_sock_timeouts(plain_fd);

    uint8_t *buf = (uint8_t *)malloc(KESTREL_CHUNK_MAX);
    uint8_t *raw = (uint8_t *)malloc(KESTREL_REC_MAX);
    if (!buf || !raw) {
        free(buf);
        free(raw);
        return 0;
    }

    atomic_int peer_eof = 0;
    relay_pair_t rp = {
        .ks = ks,
        .plain_fd = plain_fd,
        .count_stats = count_stats,
        .send_keepalive = send_keepalive,
        .peer_eof = &peer_eof
    };
    pthread_t th;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, KESTREL_STACK_RELAY);
    if (pthread_create(&th, &attr, relay_plain_to_ks, &rp) != 0) {
        pthread_attr_destroy(&attr);
        free(buf);
        free(raw);
        return 0;
    }
    pthread_attr_destroy(&attr);

    int err_abort = 0;
    uint64_t rx_total = 0;
    for (;;) {
        ssize_t n = kstream_recv_ex(ks, buf, KESTREL_CHUNK_MAX, raw);
        if (n == 0) continue;
        if (n == -2) break;
        if (n < 0) {
            err_abort = 1;
            break;
        }
        if (write_exact(plain_fd, buf, (size_t)n) != 0) {
            err_abort = 1;
            break;
        }
        rx_total += (uint64_t)n;
        if (count_stats) atomic_fetch_add(&g_rx_bytes, (uint64_t)n);
    }

    atomic_store(&peer_eof, 1);
    if (err_abort) {
        shutdown(plain_fd, SHUT_RDWR);
        shutdown(ks->fd, SHUT_RDWR);
    } else {
        shutdown(plain_fd, SHUT_WR);
    }
    pthread_join(th, NULL);
    free(buf);
    free(raw);
    return rx_total;
}

typedef struct {
    int         src;
    int         dst;
    int         is_tx;
    int         count_stats;
    atomic_int *peer_eof;
} raw_pair_t;

static void *raw_copy_thread(void *arg) {
    raw_pair_t *rp = (raw_pair_t *)arg;
    uint8_t buf[KESTREL_RAW_BUF_SZ];
    int err_abort = 0;
    for (;;) {
        int wait_ms = atomic_load(rp->peer_eof) ? KESTREL_HALFCLOSE_MS : 60000;
        struct pollfd pfd = { .fd = rp->src, .events = POLLIN };
        int pr = poll(&pfd, 1, wait_ms);
        if (pr < 0) {
            if (errno == EINTR) continue;
            err_abort = 1;
            break;
        }
        if (pr == 0) {
            if (atomic_load(rp->peer_eof)) break;
            continue;
        }
        ssize_t n = recv(rp->src, buf, sizeof(buf), 0);
        if (n == 0) break;
        if (n < 0) {
            if (errno == EINTR) continue;
            err_abort = 1;
            break;
        }
        if (write_exact(rp->dst, buf, (size_t)n) != 0) {
            err_abort = 1;
            break;
        }
        if (rp->count_stats) {
            if (rp->is_tx) atomic_fetch_add(&g_tx_bytes, (uint64_t)n);
            else atomic_fetch_add(&g_rx_bytes, (uint64_t)n);
        }
    }
    if (err_abort) {
        shutdown(rp->dst, SHUT_RDWR);
        shutdown(rp->src, SHUT_RDWR);
    } else {
        shutdown(rp->dst, SHUT_WR);
    }
    return NULL;
}

static void relay_raw_duplex(int a, int b, int count_stats) {
    clear_sock_timeouts(a);
    clear_sock_timeouts(b);

    atomic_int peer_eof = 0;
    raw_pair_t p = { .src = a, .dst = b, .is_tx = 1, .count_stats = count_stats, .peer_eof = &peer_eof };
    pthread_t th;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, KESTREL_STACK_WORKER);
    if (pthread_create(&th, &attr, raw_copy_thread, &p) != 0) {
        pthread_attr_destroy(&attr);
        return;
    }
    pthread_attr_destroy(&attr);

    uint8_t buf[KESTREL_RAW_BUF_SZ];
    int err_abort = 0;
    for (;;) {
        ssize_t n = recv(b, buf, sizeof(buf), 0);
        if (n == 0) break;
        if (n < 0) {
            if (errno == EINTR) continue;
            err_abort = 1;
            break;
        }
        if (write_exact(a, buf, (size_t)n) != 0) {
            err_abort = 1;
            break;
        }
        if (count_stats) atomic_fetch_add(&g_rx_bytes, (uint64_t)n);
    }
    atomic_store(&peer_eof, 1);
    if (err_abort) {
        shutdown(a, SHUT_RDWR);
        shutdown(b, SHUT_RDWR);
    } else {
        shutdown(a, SHUT_WR);
    }
    pthread_join(th, NULL);
}

/* ------------------------------------------------------------------------- */
/* RFC 1928/1929 SOCKS5 Upstream Client + Pre-Warmed Authenticated Pool      */
/* ------------------------------------------------------------------------- */

#ifndef KESTREL_IOS_EMBEDDED
typedef struct {
    int      fd;
    uint64_t created_ms;
} s5_pooled_fd_t;

typedef struct {
    char           name[32];
    char           host[128];
    uint16_t       port;
    char           user[64];
    char           pass[64];
    domain_set_t   domains;

    pthread_mutex_t pool_mu;
    s5_pooled_fd_t  pool[KESTREL_S5_POOL_SIZE];
    int             pool_count;
} socks5_upstream_t;

/* Opens & authenticates a SOCKS5 connection (ready to immediately accept CONNECT) */
static int socks5_open_authed(const char *phost, uint16_t pport,
                              const char *user, const char *pass,
                              int timeout_ms) {
    int fd = dial_tcp(phost, pport, timeout_ms);
    if (fd < 0) return -1;
    set_sock_timeout_sec(fd, 8);

    int has_auth = (user && user[0] != '\0');
    if (has_auth) {
        uint8_t greet[4] = { 0x05, 0x02, 0x00, 0x02 };
        if (write_exact(fd, greet, 4) != 0) { close(fd); return -1; }
    } else {
        uint8_t greet[3] = { 0x05, 0x01, 0x00 };
        if (write_exact(fd, greet, 3) != 0) { close(fd); return -1; }
    }

    uint8_t method_rep[2];
    if (read_exact(fd, method_rep, 2) != 0 || method_rep[0] != 0x05) {
        close(fd); return -1;
    }

    if (method_rep[1] == 0x02) {
        size_t ulen = user ? strlen(user) : 0;
        size_t plen = pass ? strlen(pass) : 0;
        if (ulen == 0 || ulen > 255 || plen > 255) { close(fd); return -1; }
        uint8_t auth[515];
        auth[0] = 0x01;
        auth[1] = (uint8_t)ulen;
        memcpy(auth + 2, user, ulen);
        auth[2 + ulen] = (uint8_t)plen;
        memcpy(auth + 3 + ulen, pass, plen);
        if (write_exact(fd, auth, 3 + ulen + plen) != 0) { close(fd); return -1; }
        uint8_t arep[2];
        if (read_exact(fd, arep, 2) != 0 || arep[1] != 0x00) { close(fd); return -1; }
    } else if (method_rep[1] != 0x00) {
        close(fd); return -1;
    }

    return fd;
}

static int socks5_send_connect(int fd, const char *target_host, uint16_t target_port) {
    set_sock_timeout_sec(fd, 10);
    uint8_t req[300];
    size_t rlen = 0;
    req[0] = 0x05; req[1] = 0x01; req[2] = 0x00;

    struct in_addr in4;
    struct in6_addr in6;
    if (inet_pton(AF_INET, target_host, &in4) == 1) {
        req[3] = 0x01;
        memcpy(req + 4, &in4, 4);
        sable_store16_be(req + 8, target_port);
        rlen = 10;
    } else if (inet_pton(AF_INET6, target_host, &in6) == 1) {
        req[3] = 0x04;
        memcpy(req + 4, &in6, 16);
        sable_store16_be(req + 20, target_port);
        rlen = 22;
    } else {
        size_t hlen = strlen(target_host);
        if (hlen == 0 || hlen > 255) return -1;
        req[3] = 0x03;
        req[4] = (uint8_t)hlen;
        memcpy(req + 5, target_host, hlen);
        sable_store16_be(req + 5 + hlen, target_port);
        rlen = 7 + hlen;
    }

    if (write_exact(fd, req, rlen) != 0) return -1;

    uint8_t rep_hdr[4];
    if (read_exact(fd, rep_hdr, 4) != 0 || rep_hdr[0] != 0x05 || rep_hdr[1] != 0x00) {
        return -1;
    }

    uint8_t discard[260];
    if (rep_hdr[3] == 0x01) {
        if (read_exact(fd, discard, 4 + 2) != 0) return -1;
    } else if (rep_hdr[3] == 0x04) {
        if (read_exact(fd, discard, 16 + 2) != 0) return -1;
    } else if (rep_hdr[3] == 0x03) {
        uint8_t dlen = 0;
        if (read_exact(fd, &dlen, 1) != 0) return -1;
        if (read_exact(fd, discard, (size_t)dlen + 2) != 0) return -1;
    } else {
        return -1;
    }

    clear_sock_timeouts(fd);
    return 0;
}

static int s5_pool_pop(socks5_upstream_t *up) {
    uint64_t now = sable_now_ms();
    pthread_mutex_lock(&up->pool_mu);
    while (up->pool_count > 0) {
        s5_pooled_fd_t cand = up->pool[--up->pool_count];
        int stale = (now > cand.created_ms + KESTREL_S5_POOL_TTL_MS);
        struct pollfd pfd = { .fd = cand.fd, .events = POLLIN };
        int pr = poll(&pfd, 1, 0);
        if (!stale && pr == 0) {
            pthread_mutex_unlock(&up->pool_mu);
            return cand.fd;
        }
        close(cand.fd);
    }
    pthread_mutex_unlock(&up->pool_mu);
    return -1;
}

static int dial_via_socks5_pooled(socks5_upstream_t *up,
                                  const char *target_host, uint16_t target_port,
                                  int timeout_ms) {
    /* Try pre-warmed authenticated socket first (saves 3 RTTs!) */
    int fd = s5_pool_pop(up);
    if (fd >= 0) {
        if (socks5_send_connect(fd, target_host, target_port) == 0) return fd;
        close(fd);
    }

    /* Fresh connection + 1 quick retry */
    for (int attempt = 0; attempt < 2; attempt++) {
        fd = socks5_open_authed(up->host, up->port, up->user, up->pass, timeout_ms);
        if (fd >= 0) {
            if (socks5_send_connect(fd, target_host, target_port) == 0) return fd;
            close(fd);
        }
        if (attempt == 0) {
            struct timespec ts = { .tv_sec = 0, .tv_nsec = 35000000L };
            nanosleep(&ts, NULL);
        }
    }
    return -1;
}

/* ------------------------------------------------------------------------- */
/* Private IP / SSRF Protection & Domain Helpers                             */
/* ------------------------------------------------------------------------- */
#endif /* !KESTREL_IOS_EMBEDDED */

static int ends_with_ci(const char *str, const char *suffix) {
    size_t n = strlen(str), m = strlen(suffix);
    if (m > n) return 0;
    const char *p = str + (n - m);
    for (size_t i = 0; i < m; i++) {
        if (tolower((unsigned char)p[i]) != tolower((unsigned char)suffix[i])) return 0;
    }
    return (n == m) || (str[n - m - 1] == '.');
}

#ifndef KESTREL_IOS_EMBEDDED
static int is_private_or_loopback_host(const char *host) {
    if (!host || !host[0]) return 1;
    if (strcasecmp(host, "localhost") == 0 ||
        strcmp(host, "::1") == 0 ||
        strcmp(host, "[::1]") == 0 ||
        ends_with_ci(host, "local") ||
        ends_with_ci(host, "localhost")) {
        return 1;
    }
    struct in_addr in4;
    if (inet_pton(AF_INET, host, &in4) == 1) {
        uint32_t ip = ntohl(in4.s_addr);
        uint8_t a = (uint8_t)(ip >> 24);
        uint8_t b = (uint8_t)((ip >> 16) & 0xff);
        if (a == 0 || a == 10 || a == 127) return 1;
        if (a == 169 && b == 254) return 1;
        if (a == 172 && b >= 16 && b <= 31) return 1;
        if (a == 192 && b == 168) return 1;
        if (a == 100 && b >= 64 && b <= 127) return 1;
        if (a == 198 && (b == 18 || b == 19)) return 1;
    }
    struct in6_addr in6;
    if (inet_pton(AF_INET6, host, &in6) == 1) {
        if (IN6_IS_ADDR_LOOPBACK(&in6) || IN6_IS_ADDR_LINKLOCAL(&in6) ||
            IN6_IS_ADDR_UNSPECIFIED(&in6) || (in6.s6_addr[0] & 0xfe) == 0xfc) {
            return 1;
        }
    }
    return 0;
}
#endif

/*
 * Client-side LAN/loopback check (strictly excludes FakeIP / mapdns pools 100.64.0.0/10
 * and 198.18.0.0/15 so evicted mapdns IPs still undergo TLS SNI sniffing and route cleanly).
 */
static int is_client_local_direct_host(const char *host) {
    if (!host || !host[0]) return 1;
    if (strcasecmp(host, "localhost") == 0 ||
        strcmp(host, "::1") == 0 ||
        strcmp(host, "[::1]") == 0 ||
        ends_with_ci(host, "local") ||
        ends_with_ci(host, "localhost")) {
        return 1;
    }
    struct in_addr in4;
    if (inet_pton(AF_INET, host, &in4) == 1) {
        uint32_t ip = ntohl(in4.s_addr);
        uint8_t a = (uint8_t)(ip >> 24);
        uint8_t b = (uint8_t)((ip >> 16) & 0xff);
        if (a == 0 || a == 10 || a == 127) return 1;
        if (a == 169 && b == 254) return 1;
        if (a == 172 && b >= 16 && b <= 31) return 1;
        if (a == 192 && b == 168) return 1;
        return 0;
    }
    struct in6_addr in6;
    if (inet_pton(AF_INET6, host, &in6) == 1) {
        if (IN6_IS_ADDR_LOOPBACK(&in6) || IN6_IS_ADDR_LINKLOCAL(&in6) ||
            IN6_IS_ADDR_UNSPECIFIED(&in6) || (in6.s6_addr[0] & 0xfe) == 0xfc) {
            return 1;
        }
    }
    return 0;
}

/* ------------------------------------------------------------------------- */
/* SERVER MODE (Edge VPS TCP-443 TLS 1.3 + Routed SOCKS5 Upstreams)          */
/* ------------------------------------------------------------------------- */

#ifndef KESTREL_IOS_EMBEDDED
typedef struct {
    uint8_t  psk[32];
    uint8_t  srv_priv[32];
    uint8_t  srv_pub[32];
    uint8_t  client_pub[32];
    char     decoy_host[64];
    uint16_t decoy_port;

    pthread_mutex_t replay_mu;
    uint8_t  seen_tags[KESTREL_REPLAY_SLOTS][16];
    uint8_t  seen_used[KESTREL_REPLAY_SLOTS];
    uint32_t seen_order[KESTREL_REPLAY_SLOTS];
    int      seen_pos;

    domain_set_t      block_set;
    socks5_upstream_t upstreams[KESTREL_MAX_UPSTREAMS];
    int               upstream_count;

    /* Dynamic pre-warmed pool for client-specified residential SOCKS5 proxy (0xFC) */
    pthread_mutex_t   custom_mu;
    socks5_upstream_t custom_up;
    int               custom_active;
    uint64_t          custom_last_used_ms;
} srv_ctx_t;

static socks5_upstream_t *srv_find_upstream(srv_ctx_t *srv, const char *name) {
    for (int i = 0; i < srv->upstream_count; i++) {
        if (strcmp(srv->upstreams[i].name, name) == 0) return &srv->upstreams[i];
    }
    return NULL;
}

static void srv_load_routes(srv_ctx_t *srv, const char *path) {
    if (!path || !path[0]) return;
    FILE *f = fopen(path, "r");
    if (!f) {
        fprintf(stderr, "kestrel-proxy server: warning: cannot open routes file %s\n", path);
        return;
    }
    char line[1024];
    while (fgets(line, sizeof(line), f)) {
        char *p = line;
        while (*p && isspace((unsigned char)*p)) p++;
        if (*p == '\0' || *p == '#') continue;

        char cmd[32] = {0};
        if (sscanf(p, "%31s", cmd) != 1) continue;

        if (strcmp(cmd, "upstream") == 0) {
            char name[32] = {0}, proto[16] = {0}, host[128] = {0}, user[64] = {0}, pass[64] = {0};
            unsigned port = 0;
            int n = sscanf(p, "%*s %31s %15s %127s %u %63s %63s",
                           name, proto, host, &port, user, pass);
            if (n >= 4 && strcmp(proto, "socks5") == 0 && srv->upstream_count < KESTREL_MAX_UPSTREAMS) {
                socks5_upstream_t *u = &srv->upstreams[srv->upstream_count++];
                memset(u, 0, sizeof(*u));
                snprintf(u->name, sizeof(u->name), "%s", name);
                snprintf(u->host, sizeof(u->host), "%s", host);
                u->port = (uint16_t)port;
                if (n >= 5) snprintf(u->user, sizeof(u->user), "%s", user);
                if (n >= 6) snprintf(u->pass, sizeof(u->pass), "%s", pass);
                domain_set_init(&u->domains, 256);
                pthread_mutex_init(&u->pool_mu, NULL);
            }
        } else if (strcmp(cmd, "file") == 0) {
            char tag[32] = {0}, fpath[512] = {0};
            if (sscanf(p, "%*s %31s %511s", tag, fpath) == 2) {
                if (strcmp(tag, "block") == 0) {
                    int cnt = domain_set_load_file(&srv->block_set, fpath);
                    fprintf(stderr, "kestrel-proxy route: loaded %d block domains from %s\n", cnt, fpath);
                } else {
                    socks5_upstream_t *u = srv_find_upstream(srv, tag);
                    if (u) {
                        int cnt = domain_set_load_file(&u->domains, fpath);
                        fprintf(stderr, "kestrel-proxy route: loaded %d domains for upstream '%s' from %s\n",
                                cnt, tag, fpath);
                    }
                }
            }
        } else if (strcmp(cmd, "domain") == 0) {
            char tag[32] = {0}, dom[256] = {0};
            if (sscanf(p, "%*s %31s %255s", tag, dom) == 2) {
                if (strcmp(tag, "block") == 0) {
                    domain_set_add(&srv->block_set, dom);
                } else {
                    socks5_upstream_t *u = srv_find_upstream(srv, tag);
                    if (u) domain_set_add(&u->domains, dom);
                }
            }
        }
    }
    fclose(f);
}

static void s5_maintain_one(socks5_upstream_t *up) {
    uint64_t now = sable_now_ms();
    pthread_mutex_lock(&up->pool_mu);
    int w = 0;
    for (int i = 0; i < up->pool_count; i++) {
        s5_pooled_fd_t *c = &up->pool[i];
        struct pollfd pfd = { .fd = c->fd, .events = POLLIN };
        int dead = (now > c->created_ms + KESTREL_S5_POOL_TTL_MS) || (poll(&pfd, 1, 0) != 0);
        if (dead) close(c->fd);
        else {
            if (w != i) up->pool[w] = *c;
            w++;
        }
    }
    up->pool_count = w;
    int need = KESTREL_S5_POOL_SIZE - up->pool_count;
    char host[128], user[64], pass[64];
    uint16_t port = up->port;
    snprintf(host, sizeof(host), "%s", up->host);
    snprintf(user, sizeof(user), "%s", up->user);
    snprintf(pass, sizeof(pass), "%s", up->pass);
    pthread_mutex_unlock(&up->pool_mu);

    if (need > 0 && host[0] && port > 0) {
        int fd = socks5_open_authed(host, port, user, pass, 6000);
        if (fd >= 0) {
            pthread_mutex_lock(&up->pool_mu);
            if (!g_stop && up->pool_count < KESTREL_S5_POOL_SIZE &&
                strcmp(up->host, host) == 0 && up->port == port) {
                up->pool[up->pool_count].fd = fd;
                up->pool[up->pool_count].created_ms = sable_now_ms();
                up->pool_count++;
            } else {
                close(fd);
            }
            pthread_mutex_unlock(&up->pool_mu);
        }
    }
}

static void *srv_s5_pool_thread(void *arg) {
    srv_ctx_t *srv = (srv_ctx_t *)arg;
    while (!g_stop) {
        for (int i = 0; i < srv->upstream_count && !g_stop; i++) {
            s5_maintain_one(&srv->upstreams[i]);
        }
        /* Maintain dynamic custom proxy pool if used within last 3 minutes */
        uint64_t now = sable_now_ms();
        int keep_custom = 0;
        pthread_mutex_lock(&srv->custom_mu);
        if (srv->custom_active && now < srv->custom_last_used_ms + 180000ULL) {
            keep_custom = 1;
        }
        pthread_mutex_unlock(&srv->custom_mu);
        if (keep_custom && !g_stop) {
            s5_maintain_one(&srv->custom_up);
        }

        struct timespec ts = { .tv_sec = 0, .tv_nsec = 350000000L };
        nanosleep(&ts, NULL);
    }
    return NULL;
}

static int srv_dial_custom_proxy(srv_ctx_t *srv, const char *target_host, uint16_t target_port,
                                 const char *phost, uint16_t pport,
                                 const char *puser, const char *ppass) {
    if (is_private_or_loopback_host(target_host) || is_private_or_loopback_host(phost)) return -1;
    if (domain_set_match(&srv->block_set, target_host)) return -1;

    /* If custom proxy matches one of our configured upstreams, reuse its pre-warmed pool! */
    for (int i = 0; i < srv->upstream_count; i++) {
        socks5_upstream_t *u = &srv->upstreams[i];
        if (strcmp(u->host, phost) == 0 && u->port == pport &&
            strcmp(u->user, puser) == 0 && strcmp(u->pass, ppass) == 0) {
            return dial_via_socks5_pooled(u, target_host, target_port, 8000);
        }
    }

    /* Otherwise use & auto-warm the dynamic custom upstream pool */
    pthread_mutex_lock(&srv->custom_mu);
    int same = srv->custom_active &&
               strcmp(srv->custom_up.host, phost) == 0 &&
               srv->custom_up.port == pport &&
               strcmp(srv->custom_up.user, puser) == 0 &&
               strcmp(srv->custom_up.pass, ppass) == 0;
    if (!same) {
        pthread_mutex_lock(&srv->custom_up.pool_mu);
        for (int i = 0; i < srv->custom_up.pool_count; i++) close(srv->custom_up.pool[i].fd);
        srv->custom_up.pool_count = 0;
        snprintf(srv->custom_up.host, sizeof(srv->custom_up.host), "%s", phost);
        srv->custom_up.port = pport;
        snprintf(srv->custom_up.user, sizeof(srv->custom_up.user), "%s", puser);
        snprintf(srv->custom_up.pass, sizeof(srv->custom_up.pass), "%s", ppass);
        pthread_mutex_unlock(&srv->custom_up.pool_mu);
        srv->custom_active = 1;
    }
    srv->custom_last_used_ms = sable_now_ms();
    pthread_mutex_unlock(&srv->custom_mu);

    return dial_via_socks5_pooled(&srv->custom_up, target_host, target_port, 8000);
}

static int srv_dial_routed(srv_ctx_t *srv, const char *host, uint16_t port) {
    if (is_private_or_loopback_host(host)) return -1;
    if (domain_set_match(&srv->block_set, host)) return -1;

    for (int i = 0; i < srv->upstream_count; i++) {
        if (domain_set_match(&srv->upstreams[i].domains, host)) {
            return dial_via_socks5_pooled(&srv->upstreams[i], host, port, 8000);
        }
    }
    return dial_tcp(host, port, 8000);
}

typedef struct {
    srv_ctx_t *srv;
    int        cfd;
} srv_worker_arg_t;

static int srv_check_and_remember_tag(srv_ctx_t *srv, const uint8_t tag[16]) {
    /* O(1) open-addressed replay guard over 2048 recent handshake probe tags */
    uint32_t h = sable_load32_le(tag) ^ sable_load32_le(tag + 4);
    uint32_t mask = KESTREL_REPLAY_SLOTS - 1;
    pthread_mutex_lock(&srv->replay_mu);
    uint32_t idx = h & mask;
    for (uint32_t probe = 0; probe < 16; probe++) {
        uint32_t slot = (idx + probe) & mask;
        if (srv->seen_used[slot] && sable_ct_memcmp(srv->seen_tags[slot], tag, 16) == 0) {
            pthread_mutex_unlock(&srv->replay_mu);
            return -1;
        }
    }
    /* Evict oldest FIFO ring entry if table is cycling, then insert at hash slot */
    uint32_t target_slot = idx;
    for (uint32_t probe = 0; probe < 16; probe++) {
        uint32_t slot = (idx + probe) & mask;
        if (!srv->seen_used[slot]) { target_slot = slot; break; }
    }
    if (srv->seen_used[target_slot]) {
        uint32_t old_slot = srv->seen_order[srv->seen_pos];
        if (old_slot < KESTREL_REPLAY_SLOTS) srv->seen_used[old_slot] = 0;
    }
    memcpy(srv->seen_tags[target_slot], tag, 16);
    srv->seen_used[target_slot] = 1;
    srv->seen_order[srv->seen_pos] = target_slot;
    srv->seen_pos = (srv->seen_pos + 1) & (int)mask;
    pthread_mutex_unlock(&srv->replay_mu);
    return 0;
}

#include "kestrel_clients.h"

static void *serve_connection(void *arg, lease_t *slot) {
    srv_worker_arg_t *wa = (srv_worker_arg_t *)arg;
    srv_ctx_t *srv = wa->srv;
    int cfd = wa->cfd;
    free(wa);
    if (atomic_fetch_add(&g_active_conns, 1) >= KESTREL_MAX_CONNS) {
        atomic_fetch_sub(&g_active_conns, 1);
        close(cfd);
        return NULL;
    }

    tune_tcp(cfd, 0);
    set_sock_timeout_sec(cfd, 10);

    uint8_t buf[4096];
    size_t len = 0;
    uint8_t raw_init[SABLE_INIT_MAX_LEN];
    size_t raw_len = 0, consumed = 0;
    int dec = SABLE_TCP_NEED_MORE;

    while (len < sizeof(buf)) {
        ssize_t n = recv(cfd, buf + len, sizeof(buf) - len, 0);
        if (n <= 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        len += (size_t)n;
        dec = sable_tls_inspect_client_hello(srv->psk, buf, len,
                                             raw_init, sizeof(raw_init),
                                             &raw_len, &consumed);
        if (dec != SABLE_TCP_NEED_MORE) break;
    }

    if (dec != SABLE_TCP_IS_SABLE || srv_check_and_remember_tag(srv, raw_init + 4) != 0) {
        int dfd = dial_tcp(srv->decoy_host, srv->decoy_port, 3000);
        if (dfd >= 0) {
            if (write_exact(dfd, buf, len) == 0) {
                relay_raw_duplex(cfd, dfd, 0);
            }
            close(dfd);
        }
        close(cfd);
        atomic_fetch_sub(&g_active_conns, 1);
        return NULL;
    }

    sable_session_t sess;
    sable_session_init(&sess, srv->psk, srv->srv_priv, srv->client_pub, 1380, 0, 0);
    sable_session_t *matched = NULL;
    uint8_t resp_raw[SABLE_RESP_MAX_LEN], sh_buf[4608];

    slot->session = &sess;
    int rlen = sable_server_handle_init(srv->psk, srv->srv_priv, srv->srv_pub,
                                        raw_init, raw_len, sable_now_ms(),
                                        client_lookup, slot, &matched,
                                        resp_raw, sizeof(resp_raw));
    if (rlen <= 0 || matched == NULL) {
        sable_session_wipe(&sess);
        close(cfd);
        atomic_fetch_sub(&g_active_conns, 1);
        return NULL;
    }

    int sh_len = sable_tls_wrap_server_hello(resp_raw, (size_t)rlen, raw_init + 20,
                                             sh_buf, sizeof(sh_buf));
    if (sh_len <= 0 || write_exact(cfd, sh_buf, (size_t)sh_len) != 0) {
        sable_session_wipe(&sess);
        close(cfd);
        atomic_fetch_sub(&g_active_conns, 1);
        return NULL;
    }

    kestrel_stream_t ks;
    memset(&ks, 0, sizeof(ks));
    ks.fd = cfd;
    memcpy(ks.tx_key, sess.cur.tx_key, 32);
    memcpy(ks.rx_key, sess.cur.rx_key, 32);
    sable_session_wipe(&sess);

    if (len > consumed) {
        size_t rem = len - consumed;
        if (rem <= sizeof(ks.prebuf)) {
            memcpy(ks.prebuf, buf + consumed, rem);
            ks.pre_len = rem;
        }
    }

    set_sock_timeout_sec(cfd, 210);

    uint8_t *tgt_buf = (uint8_t *)malloc(KESTREL_CHUNK_MAX);
    if (!tgt_buf) { ks_close_and_wipe(&ks); atomic_fetch_sub(&g_active_conns, 1); return NULL; }

    ssize_t tn = 0;
    for (;;) {
        tn = kstream_recv(&ks, tgt_buf, KESTREL_CHUNK_MAX);
        if (tn == 0) continue;
        break;
    }
    if (tn < 4) {
        free(tgt_buf);
        ks_close_and_wipe(&ks);
        atomic_fetch_sub(&g_active_conns, 1);
        return NULL;
    }

    int fast_open = 0;
    int use_custom_proxy = 0;
    size_t pos = 0;
    if (tgt_buf[0] == KESTREL_FAST_CONNECT) {
        fast_open = 1;
        pos = 1;
    } else if (tgt_buf[0] == KESTREL_PROXY_CONNECT) {
        fast_open = 1;
        use_custom_proxy = 1;
        pos = 1;
    }

    if (pos + 1 > (size_t)tn) { free(tgt_buf); ks_close_and_wipe(&ks); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
    uint8_t hlen = tgt_buf[pos++];
    if (hlen == 0 || pos + hlen + 2 > (size_t)tn) {
        free(tgt_buf); ks_close_and_wipe(&ks); atomic_fetch_sub(&g_active_conns, 1); return NULL;
    }
    char host[256];
    memcpy(host, tgt_buf + pos, hlen);
    host[hlen] = '\0';
    pos += hlen;
    uint16_t port = sable_load16_be(tgt_buf + pos);
    pos += 2;

    char phost[128] = {0}, puser[64] = {0}, ppass[64] = {0};
    uint16_t pport = 0;
    if (use_custom_proxy) {
        if (pos + 1 > (size_t)tn) { free(tgt_buf); ks_close_and_wipe(&ks); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        uint8_t phlen = tgt_buf[pos++];
        if (phlen == 0 || phlen >= sizeof(phost) || pos + phlen + 2 + 1 > (size_t)tn) {
            free(tgt_buf); ks_close_and_wipe(&ks); atomic_fetch_sub(&g_active_conns, 1); return NULL;
        }
        memcpy(phost, tgt_buf + pos, phlen); phost[phlen] = '\0'; pos += phlen;
        pport = sable_load16_be(tgt_buf + pos); pos += 2;

        uint8_t ulen = tgt_buf[pos++];
        if (ulen >= sizeof(puser) || pos + ulen + 1 > (size_t)tn) {
            free(tgt_buf); ks_close_and_wipe(&ks); atomic_fetch_sub(&g_active_conns, 1); return NULL;
        }
        if (ulen > 0) memcpy(puser, tgt_buf + pos, ulen);
        puser[ulen] = '\0'; pos += ulen;

        uint8_t plen = tgt_buf[pos++];
        if (plen >= sizeof(ppass) || pos + plen > (size_t)tn) {
            free(tgt_buf); ks_close_and_wipe(&ks); atomic_fetch_sub(&g_active_conns, 1); return NULL;
        }
        if (plen > 0) memcpy(ppass, tgt_buf + pos, plen);
        ppass[plen] = '\0'; pos += plen;
    }

    size_t extra_off = pos;
    size_t extra_len = (size_t)tn - extra_off;

    int remote_fd = use_custom_proxy
        ? srv_dial_custom_proxy(srv, host, port, phost, pport, puser, ppass)
        : srv_dial_routed(srv, host, port);

    if (!fast_open) {
        uint8_t status = (remote_fd >= 0) ? 0x00 : 0x01;
        if (kstream_send(&ks, &status, 1) != 0 || remote_fd < 0) {
            if (remote_fd >= 0) close(remote_fd);
            free(tgt_buf);
            ks_close_and_wipe(&ks);
            atomic_fetch_sub(&g_active_conns, 1);
            return NULL;
        }
    } else if (remote_fd < 0) {
        free(tgt_buf);
        ks_close_and_wipe(&ks);
        atomic_fetch_sub(&g_active_conns, 1);
        return NULL;
    }

    if (extra_len > 0) {
        if (write_exact(remote_fd, tgt_buf + extra_off, extra_len) != 0) {
            close(remote_fd);
            free(tgt_buf);
            ks_close_and_wipe(&ks);
            atomic_fetch_sub(&g_active_conns, 1);
            return NULL;
        }
    }
    free(tgt_buf);

    relay_encrypted_duplex(&ks, remote_fd, 0, 1);
    close(remote_fd);
    ks_close_and_wipe(&ks);
    atomic_fetch_sub(&g_active_conns, 1);
    return NULL;
}

static void *srv_worker(void *arg) {
    lease_t slot = {0};
    serve_connection(arg, &slot);
    release_client(&slot);
    return NULL;
}

static int run_proxy_server(const char *listen_host, uint16_t port,
                            const char *psk_hex, const char *priv_hex, const char *cli_pub_hex,
                            const char *decoy_host, uint16_t decoy_port,
                            const char *routes_file) {
    srv_ctx_t srv;
    memset(&srv, 0, sizeof(srv));
    clients_file = getenv("KESTREL_CLIENTS_FILE");
    if (clients_file && !*clients_file) clients_file = NULL;
    if (clients_file) {
        struct sigaction reload_action = {0};
        reload_action.sa_handler = request_reload;
        sigemptyset(&reload_action.sa_mask);
        reload_action.sa_flags = SA_RESTART;
        if (sigaction(SIGHUP, &reload_action, NULL) || load_clients()) {
            fprintf(stderr, "Cannot load KESTREL_CLIENTS_FILE\n");
            return 1;
        }
    }
    if (getenv("KESTREL_PSK")) psk_hex = getenv("KESTREL_PSK");
    if (getenv("KESTREL_SRV_PRIV")) priv_hex = getenv("KESTREL_SRV_PRIV");
    if (getenv("KESTREL_CLI_PUB")) cli_pub_hex = getenv("KESTREL_CLI_PUB");
    if (sable_hex_decode(srv.psk, 32, psk_hex) != 0 ||
        sable_hex_decode(srv.srv_priv, 32, priv_hex) != 0 ||
        (!clients_file && sable_hex_decode(srv.client_pub, 32, cli_pub_hex) != 0)) {
        fprintf(stderr, "kestrel-proxy server: invalid hex keys\n");
        return 1;
    }
    sable_x25519_pubkey(srv.srv_pub, srv.srv_priv);
    snprintf(srv.decoy_host, sizeof(srv.decoy_host), "%s", decoy_host);
    srv.decoy_port = decoy_port;
    pthread_mutex_init(&srv.replay_mu, NULL);
    pthread_mutex_init(&srv.custom_mu, NULL);
    pthread_mutex_init(&srv.custom_up.pool_mu, NULL);
    domain_set_init(&srv.block_set, 1024);

    if (routes_file && routes_file[0]) {
        srv_load_routes(&srv, routes_file);
    }

    int lfd = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = htons(port);
    inet_pton(AF_INET, listen_host, &sa.sin_addr);
    if (bind(lfd, (struct sockaddr *)&sa, sizeof(sa)) < 0 || listen(lfd, 512) < 0) {
        perror("bind/listen");
        return 1;
    }

    pthread_t t_s5pool;
    pthread_create(&t_s5pool, NULL, srv_s5_pool_thread, &srv);

    fprintf(stderr, "kestrel-proxy server v6 listening %s:%u (decoy %s:%u, upstreams=%d, block_domains=%zu, s5_pool=%d, dns_cache=%d, max_conns=%d)\n",
            listen_host, (unsigned)port, decoy_host, (unsigned)decoy_port,
            srv.upstream_count, srv.block_set.count, KESTREL_S5_POOL_SIZE, KESTREL_DNS_CACHE_CAP, KESTREL_MAX_CONNS);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&attr, 256 * 1024);

    while (!g_stop) {
        if (reload_requested) {
            reload_requested = 0;
            if (load_clients()) fprintf(stderr, "Rejected clients reload, keeping previous rules\n");
        }
        struct pollfd pfd = { .fd = lfd, .events = POLLIN };
        if (poll(&pfd, 1, 300) <= 0) continue;
        int cfd = accept(lfd, NULL, NULL);
        if (cfd < 0) {
            if (errno == EINTR) continue;
            break;
        }
        srv_worker_arg_t *wa = (srv_worker_arg_t *)malloc(sizeof(*wa));
        if (!wa) { close(cfd); continue; }
        wa->srv = &srv;
        wa->cfd = cfd;
        pthread_t th;
        if (pthread_create(&th, &attr, srv_worker, wa) != 0) {
            free(wa);
            close(cfd);
        }
    }
    pthread_attr_destroy(&attr);
    close(lfd);
    pthread_join(t_s5pool, NULL);
    return 0;
}
#endif /* !KESTREL_IOS_EMBEDDED */

/* ------------------------------------------------------------------------- */
/* CLIENT MODE (macOS/iOS Local HTTP/SOCKS5 + Pool + Custom SOCKS5 Chain)    */
/* ------------------------------------------------------------------------- */

typedef struct {
    int      mode; /* CUSTOM_PROXY_OFF / ALL / AI */
    char     host[128];
    uint16_t port;
    char     user[64];
    char     pass[64];
} custom_proxy_cfg_t;

typedef struct {
    char     srv_host[128];
    uint16_t srv_port;
    char     sni[128];
    uint8_t  psk[32];
    uint8_t  cli_priv[32];
    uint8_t  srv_pub[32];
    atomic_int split_ru;
    atomic_int adblock;
    atomic_int mobile_bypass;
    int      fast_open;
    char     stats_file[256];

    pthread_mutex_t    cfg_mu;
    uint64_t           route_epoch;
    unsigned           route_index;
    int                route_ready;
    unsigned           foreground_dials;
    unsigned           dial_window;
    unsigned           clean_dials;
    char               active_sni[64];
    char               preferred_mobile_sni[64];
    custom_proxy_cfg_t custom_proxy;
    domain_set_t       ad_set;
    domain_set_t       ru_direct_set;
    domain_set_t       ai_set;

    pthread_mutex_t  pool_mu;
    pthread_cond_t   pool_cv;
    uint64_t         pool_gen;
    kestrel_stream_t pool[KESTREL_POOL_SIZE];
    int              pool_count;
    int              demand;
    int              pool_opening;
    uint64_t         started_ms;
    uint64_t         first_ready_ms;
    uint64_t         pool_hits, pool_misses;
    uint64_t         dial_ok, dial_fail, tcp_fail;
} cli_ctx_t;

/*
 * Fast zero-allocation TLS ClientHello SNI & HTTP Host sniffer.
 * Essential for L3 TUN (utun) traffic where connections arrive as raw IPs:
 * lets Verge apply AdBlock, Smart RU Direct, Custom Residential Proxy & US-ISP AI routing
 * to every app on macOS (including Go/gRPC apps like Antigravity!).
 */
static int sniff_tls_sni(const uint8_t *buf, size_t len, char *out, size_t out_cap) {
    if (len < 45 || buf[0] != 0x16 || buf[1] != 0x03) return 0;
    size_t rec_len = sable_load16_be(buf + 3);
    size_t end = (5 + rec_len < len) ? (5 + rec_len) : len;
    if (end < 44 || buf[5] != 0x01) return 0; /* Not ClientHello */

    size_t off = 5 + 4 + 2 + 32; /* rec(5) + hs(4) + ver(2) + random(32) */
    if (off + 1 > end) return 0;
    uint8_t sid_len = buf[off++];
    off += sid_len;
    if (off + 2 > end) return 0;
    uint16_t cs_len = sable_load16_be(buf + off);
    off += 2 + cs_len;
    if (off + 1 > end) return 0;
    uint8_t cm_len = buf[off++];
    off += cm_len;
    if (off + 2 > end) return 0;
    uint16_t exts_len = sable_load16_be(buf + off);
    off += 2;
    size_t exts_end = (off + exts_len < end) ? (off + exts_len) : end;

    while (off + 4 <= exts_end) {
        uint16_t etype = sable_load16_be(buf + off);
        uint16_t elen  = sable_load16_be(buf + off + 2);
        off += 4;
        if (off + elen > exts_end) break;
        if (etype == 0x0000 && elen >= 5) {
            /* server_name list: [list_len(2)][name_type=0(1)][name_len(2)][name] */
            uint8_t ntype = buf[off + 2];
            uint16_t nlen = sable_load16_be(buf + off + 3);
            if (ntype == 0x00 && nlen > 0 && (size_t)(5 + nlen) <= elen && nlen < out_cap) {
                memcpy(out, buf + off + 5, nlen);
                out[nlen] = '\0';
                return 1;
            }
        }
        off += elen;
    }
    return 0;
}

static int sniff_http_host(const uint8_t *buf, size_t len, char *out, size_t out_cap) {
    if (len < 16) return 0;
    /* Quick check for ASCII HTTP verb */
    if (!(buf[0] >= 'A' && buf[0] <= 'Z' && buf[1] >= 'A' && buf[1] <= 'Z')) return 0;
    for (size_t i = 0; i + 7 < len; i++) {
        if (buf[i] == '\r' && buf[i + 1] == '\n' &&
            tolower(buf[i + 2]) == 'h' && tolower(buf[i + 3]) == 'o' &&
            tolower(buf[i + 4]) == 's' && tolower(buf[i + 5]) == 't' &&
            buf[i + 6] == ':') {
            size_t s = i + 7;
            while (s < len && (buf[s] == ' ' || buf[s] == '\t')) s++;
            size_t e = s;
            while (e < len && buf[e] != '\r' && buf[e] != '\n' && buf[e] != ':' && buf[e] != ' ') e++;
            size_t n = e - s;
            if (n > 0 && n < out_cap) {
                memcpy(out, buf + s, n);
                out[n] = '\0';
                return 1;
            }
            return 0;
        }
    }
    return 0;
}

static int is_ip_literal(const char *host) {
    struct in_addr a4;
    struct in6_addr a6;
    return inet_pton(AF_INET, host, &a4) == 1 || inet_pton(AF_INET6, host, &a6) == 1;
}

static void cli_load_custom_proxy(cli_ctx_t *cli, const char *path) {
    if (!path || !path[0] || strcmp(path, "-") == 0) return;
    FILE *f = fopen(path, "r");
    if (!f) return;
    char line[512];
    while (fgets(line, sizeof(line), f)) {
        char *eq = strchr(line, '=');
        if (!eq) continue;
        *eq = '\0';
        char *k = line;
        char *v = eq + 1;
        while (*k && isspace((unsigned char)*k)) k++;
        while (*v && isspace((unsigned char)*v)) v++;
        size_t vl = strlen(v);
        while (vl > 0 && isspace((unsigned char)v[vl - 1])) v[--vl] = '\0';

        if (strcmp(k, "mode") == 0) {
            if (strcasecmp(v, "all") == 0) cli->custom_proxy.mode = CUSTOM_PROXY_ALL;
            else if (strcasecmp(v, "ai") == 0) cli->custom_proxy.mode = CUSTOM_PROXY_AI;
            else cli->custom_proxy.mode = CUSTOM_PROXY_OFF;
        } else if (strcmp(k, "host") == 0) {
            snprintf(cli->custom_proxy.host, sizeof(cli->custom_proxy.host), "%s", v);
        } else if (strcmp(k, "port") == 0) {
            cli->custom_proxy.port = (uint16_t)atoi(v);
        } else if (strcmp(k, "user") == 0) {
            snprintf(cli->custom_proxy.user, sizeof(cli->custom_proxy.user), "%s", v);
        } else if (strcmp(k, "pass") == 0) {
            snprintf(cli->custom_proxy.pass, sizeof(cli->custom_proxy.pass), "%s", v);
        }
    }
    fclose(f);
    if (cli->custom_proxy.host[0] == '\0' || cli->custom_proxy.port == 0) {
        cli->custom_proxy.mode = CUSTOM_PROXY_OFF;
    }
}

static void cli_init_builtin_domains(cli_ctx_t *cli, const char *adblock_file) {
    domain_set_init(&cli->ad_set, 2048);
    domain_set_init(&cli->ru_direct_set, 256);
    domain_set_init(&cli->ai_set, 256);

    static const char *builtin_ads[] = {
        "doubleclick.net", "ad.doubleclick.net", "static.doubleclick.net",
        "m.doubleclick.net", "mediavisor.doubleclick.net",
        "googlesyndication.com", "pagead2.googlesyndication.com", "tpc.googlesyndication.com",
        "googleadservices.com", "pagead2.googleadservices.com",
        "adservice.google.com", "afs.googlesyndication.com",
        "google-analytics.com", "ssl.google-analytics.com",
        "app-measurement.com", "admob.com", "crashlyticsreports-pa.googleapis.com",
        "adtago.s3.amazonaws.com", "analyticsengine.s3.amazonaws.com",
        "analytics.s3.amazonaws.com", "advice-ads.s3.amazonaws.com",
        "amazon-adsystem.com", "aax.amazon-adsystem.com",
        "ads.yahoo.com", "advertising.yahoo.com", "adserver.yahoo.com",
        "analytics.yahoo.com", "udc.yahoo.com", "udcm.yahoo.com",
        "gemini.yahoo.com", "adtech.yahooinc.com",
        "adnxs.com", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "pubmatic.com", "rubiconproject.com", "openx.net", "casalemedia.com",
        "media.net", "static.media.net", "adservetx.media.net",
        "adcolony.com", "unityads.unity3d.com", "vungle.com", "applovin.com",
        "ironsrc.com", "chartboost.com", "inmobi.com", "mopub.com", "smaato.net",
        "bidswitch.net", "sharethrough.com", "indexww.com", "3lift.com", "adform.net",
        "adsrvr.org", "advertising.com", "serving-sys.com", "smartadserver.com",
        "revcontent.com", "mgid.com", "propellerads.com",
        "scorecardresearch.com", "quantserve.com", "amplitude.com", "mixpanel.com",
        "hotjar.com", "hotjar.io", "mouseflow.com", "freshmarketer.com",
        "luckyorange.com", "luckyorange.net", "stats.wp.com", "pixel.wp.com",
        "notify.bugsnag.com", "sessions.bugsnag.com", "api.bugsnag.com", "app.bugsnag.com",
        "browser.sentry-cdn.com", "app.getsentry.com", "appsflyer.com", "appsflyersdk.com",
        "adjust.com", "branch.io", "segment.io", "segment.com", "fullstory.com",
        "heap.io", "heapanalytics.com", "newrelic.com", "bam.nr-data.net",
        "chartbeat.com", "chartbeat.net",
        "pixel.facebook.com", "an.facebook.com", "ads.linkedin.com", "ads.pinterest.com",
        "log.pinterest.com", "trk.pinterest.com", "events.reddit.com", "events.redditmedia.com",
        "ads.youtube.com", "ads-api.twitter.com", "advertising.twitter.com",
        "ads-api.tiktok.com", "analytics.tiktok.com", "ads-sg.tiktok.com",
        "analytics-sg.tiktok.com", "business-api.tiktok.com", "ads.tiktok.com",
        "log.byteoversea.com", "log-va.tiktokv.com",
        "data.mistat.xiaomi.com", "sdkconfig.ad.xiaomi.com", "metrics.data.hicloud.com",
        "samsungads.com", "smetrics.samsung.com", "nmetrics.samsung.com",
        "advertising.apple.com", "iadsdk.apple.com", "metrics.icloud.com",
        "metrics.mzstatic.com", "api-adservices.apple.com",
        "mc.yandex.ru", "an.yandex.ru", "yabs.yandex.ru", "bs.yandex.ru",
        "awaps.yandex.ru", "adfox.ru", "ads.vk.com", "r.vk.com",
        "top-fwz1.mail.ru", "ad.mail.ru", "r.mail.ru", "target.my.com",
        "tns-counter.ru", "counter.yadro.ru", "adriver.ru", "begun.ru"
    };
    for (size_t i = 0; i < sizeof(builtin_ads) / sizeof(builtin_ads[0]); i++) {
        domain_set_add(&cli->ad_set, builtin_ads[i]);
    }
    if (adblock_file && adblock_file[0] && strcmp(adblock_file, "-") != 0) {
        int loaded = domain_set_load_file(&cli->ad_set, adblock_file);
        if (loaded > 0) {
            fprintf(stderr, "kestrel-proxy client: loaded %d extra adblock domains (total %zu)\n",
                    loaded, cli->ad_set.count);
        }
    }

    static const char *ru_direct[] = {
        "vk.com", "vkvideo.ru", "userapi.com", "vk-cdn.net", "mycdn.me",
        "yandex.com", "yandex.net", "yastatic.net", "ya.ru",
        "ozon.com", "wildberries.org", "wbstatic.net", "wbbasket.ru",
        "tinkoff.com", "sberbank.com", "alfabank.com", "vtb.com",
        "gosuslugi.com", "2gis.com", "kinopoisk.com", "dzen.ru",
        "avito.st", "rambler.com", "kaspersky.com", "habr.com", "vc.ru"
    };
    for (size_t i = 0; i < sizeof(ru_direct) / sizeof(ru_direct[0]); i++) {
        domain_set_add(&cli->ru_direct_set, ru_direct[i]);
    }

    /* All Google AI/auth/voice/Flow hosts route via clean residential SOCKS5 in mode=ai;
     * YouTube (youtube.com / googlevideo.com / ytimg.com) remains on the fast VPS. */
    static const char *ai_domains[] = {
        "anthropic.com", "claude.ai", "claude.com", "claudeusercontent.com", "clau.de",
        "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com",
        "openaiapi-site.azureedge.net", "chatgpt.livekit.cloud",
        "google.com", "goog", "gstatic.com", "withgoogle.com",
        "googleapis.com", "clients6.google.com", "clients.google.com", "apis.google.com",
        "cloudcode-pa.googleapis.com", "daily-cloudcode-pa.googleapis.com",
        "antigravity-pa.googleapis.com", "aisandbox-pa.googleapis.com",
        "generativelanguage.googleapis.com", "alkalimakersuite-pa.clients6.google.com",
        "antigravity.google", "antigravity.google.com", "antigravity.goog",
        "antigravity.dev", "antigravity.ai",
        "antigravity-unleash.goog", "antigravity.static.usercontent.goog",
        "accounts.google.com", "ogs.google.com", "googleusercontent.com",
        "gemini.google.com", "gemini.google", "aistudio.google.com", "makersuite.google.com",
        "notebooklm.google.com", "notebooklm.google", "labs.google", "labs.google.com",
        "flow.google", "flow.google.com", "codeassist.google.com", "idx.google.com",
        "firebase.studio", "google.dev", "deepmind.google", "deepmind.com",
        "ai.google.dev", "jules.google.com", "jules.google",
        "ai.studio", "g.ai", "gemma.ai", "generativeai.google",
        "cursor.sh", "cursor.com", "api2.cursor.sh", "perplexity.ai",
        "x.ai", "grok.com", "midjourney.com",
        "copilot-proxy.githubusercontent.com", "api.githubcopilot.com", "githubcopilot.com",
        "ifconfig.me", "ipwho.is", "ipinfo.io", "whoer.net", "browserleaks.com"
    };
    for (size_t i = 0; i < sizeof(ai_domains) / sizeof(ai_domains[0]); i++) {
        domain_set_add(&cli->ai_set, ai_domains[i]);
    }
}

static int is_direct_domain(cli_ctx_t *cli, const char *host) {
    if (is_client_local_direct_host(host)) return 1;
    if (!atomic_load(&cli->split_ru)) return 0;
    pthread_mutex_lock(&cli->cfg_mu);
    int mode = cli->custom_proxy.mode;
    pthread_mutex_unlock(&cli->cfg_mu);
    /* Explicit proxy policy takes precedence over public split routes. */
    if (mode == CUSTOM_PROXY_ALL ||
        (mode == CUSTOM_PROXY_AI && domain_set_match(&cli->ai_set, host))) return 0;

    size_t n = strlen(host);
    while (n > 0 && host[n - 1] == '.') n--;
    int is_ru = 0;
    if ((n > 3 && strncasecmp(host + n - 3, ".ru", 3) == 0) ||
        (n > 3 && strncasecmp(host + n - 3, ".su", 3) == 0) ||
        (n > 10 && strncasecmp(host + n - 10, ".xn--p1ai", 10) == 0)) {
        is_ru = 1;
    } else if (domain_set_match(&cli->ru_direct_set, host)) {
        is_ru = 1;
    }
    if (!is_ru) return 0;

    /* If carrier blocks raw UDP/53 (strict cellular whitelist) and host isn't cached,
     * route straight through the encrypted tunnel with 0ms delay. */
    struct in_addr dummy;
    if (sable_now_ms() < atomic_load(&g_direct_dns_blocked_until_ms) &&
        !dns_cache_lookup(host, &dummy)) {
        return 0;
    }
    return 1;
}

static int snapshot_custom_proxy(cli_ctx_t *cli, const char *host, custom_proxy_cfg_t *out) {
    pthread_mutex_lock(&cli->cfg_mu);
    *out = cli->custom_proxy;
    pthread_mutex_unlock(&cli->cfg_mu);
    if (out->mode == CUSTOM_PROXY_OFF || out->host[0] == '\0' || out->port == 0) return 0;
    if (out->mode == CUSTOM_PROXY_ALL) return 1;
    if (out->mode == CUSTOM_PROXY_AI) return domain_set_match(&cli->ai_set, host);
    return 0;
}

/*
 * Sends TLS 1.3 ClientHello split across 3 TCP segments (record header / mid-SNI / tail)
 * with TCP_NODELAY + 1.5ms micro-pacing so shallow mobile TSPU/DPI SNI parsers fail to match
 * while nginx ssl_preread & kestrel-proxy reassemble cleanly.
 */
static int write_client_hello_fragmented(int sfd, const uint8_t *ch, size_t ch_len, const char *sni) {
    size_t split1 = 5;
    size_t split2 = (ch_len > 90) ? 76 : (ch_len / 2);
    if (sni && sni[0]) {
        size_t slen = strlen(sni);
        for (size_t i = 40; i + slen < ch_len; i++) {
            if (memcmp(ch + i, sni, slen) == 0) {
                split2 = i + (slen > 2 ? (slen / 2) : 1);
                break;
            }
        }
    }
    if (split1 >= ch_len || split2 <= split1 || split2 >= ch_len) {
        return write_exact(sfd, ch, ch_len);
    }

    struct timespec pace = { .tv_sec = 0, .tv_nsec = 1500000L }; /* 1.5 ms */
    if (write_exact(sfd, ch, split1) != 0) return -1;
    nanosleep(&pace, NULL);
    if (write_exact(sfd, ch + split1, split2 - split1) != 0) return -1;
    nanosleep(&pace, NULL);
    return write_exact(sfd, ch + split2, ch_len - split2);
}

static int open_verge_raw_tunnel_once(const cli_ctx_t *cli, const char *sni,
                                      int fragment_ch, int timeout_ms,
                                      kestrel_stream_t *ks_out) {
    uint64_t deadline = sable_now_ms() + (uint64_t)timeout_ms;
    int sfd = dial_tcp_profile(cli->srv_host, cli->srv_port, timeout_ms, 1);
    if (sfd < 0) return -2;
    set_sock_timeout_sec(sfd, 1);

    sable_session_t sess;
    sable_session_init(&sess, cli->psk, cli->cli_priv, cli->srv_pub, 1380, 0, 0);

    uint8_t j = 0;
    sable_random_bytes(&j, 1);
    uint64_t ts = (sable_now_ms() << 8) | (uint64_t)j;

    uint8_t init_raw[SABLE_INIT_MAX_LEN], ch_buf[1024];
    int ilen = sable_client_build_init(&sess, init_raw, sizeof(init_raw), ts, SABLE_FLAG_TCP);
    if (ilen <= 0) { close(sfd); sable_session_wipe(&sess); return -1; }

    int ch_len = sable_tls_wrap_client_hello(init_raw, (size_t)ilen, sni,
                                             ch_buf, sizeof(ch_buf));
    if (ch_len <= 0) { close(sfd); sable_session_wipe(&sess); return -1; }

    int wr = fragment_ch
        ? write_client_hello_fragmented(sfd, ch_buf, (size_t)ch_len, sni)
        : write_exact(sfd, ch_buf, (size_t)ch_len);
    if (wr != 0) {
        close(sfd); sable_session_wipe(&sess); return -1;
    }

    uint8_t sh_rx[4608], resp_raw[SABLE_RESP_MAX_LEN];
    size_t rx_len = 0, rlen = 0, consumed = 0;
    int res = SABLE_TCP_NEED_MORE;
    while (rx_len < sizeof(sh_rx)) {
        // An incomplete reply cannot reset the budget on every fragment.
        uint64_t now = sable_now_ms();
        if (g_stop || now >= deadline) break;
        int left = (int)(deadline - now);
        struct pollfd reply = { .fd = sfd, .events = POLLIN };
        int pr = poll(&reply, 1, left > 100 ? 100 : left);
        if (pr == 0 || (pr < 0 && errno == EINTR)) continue;
        if (pr < 0) break;
        ssize_t n = recv(sfd, sh_rx + rx_len, sizeof(sh_rx) - rx_len, MSG_DONTWAIT);
        if (n < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) continue;
        if (n <= 0) { close(sfd); sable_session_wipe(&sess); return -1; }
        rx_len += (size_t)n;
        res = sable_tls_unwrap_server_hello(sh_rx, rx_len,
                                            resp_raw, sizeof(resp_raw),
                                            &rlen, &consumed);
        if (res != SABLE_TCP_NEED_MORE) break;
    }
    if (res != SABLE_TCP_IS_SABLE ||
        sable_client_handle_resp(&sess, resp_raw, rlen, sable_now_ms()) != 0) {
        close(sfd); sable_session_wipe(&sess); return -1;
    }

    memset(ks_out, 0, sizeof(*ks_out));
    ks_out->fd = sfd;
    memcpy(ks_out->tx_key, sess.cur.tx_key, 32);
    memcpy(ks_out->rx_key, sess.cur.rx_key, 32);
    ks_out->created_ms = sable_now_ms();
    ks_out->next_ka_ms = ks_out->created_ms + keepalive_ms();
    if (rx_len > consumed) {
        size_t rem = rx_len - consumed;
        if (rem <= sizeof(ks_out->prebuf)) {
            memcpy(ks_out->prebuf, sh_rx + consumed, rem);
            ks_out->pre_len = rem;
        }
    }
    sable_session_wipe(&sess);
    clear_sock_timeouts(sfd);
    return 0;
}

/* Called under cfg_mu. Limit new dials without disturbing active streams. */
static void observe_dial(cli_ctx_t *cli, int success) {
    unsigned window = cli->dial_window ? cli->dial_window : 4;
    if (!success) {
        window = window > 2 ? window / 2 : 1;
        cli->clean_dials = 0;
    } else if (++cli->clean_dials >= 2) {
        if (window < 8) window++;
        cli->clean_dials = 0;
    }
    cli->dial_window = window;
}

/* Select the existing transport profile under cfg_mu. All network I/O is
 * outside the lock. A late timeout cannot invalidate a newer success. */
static int open_verge_raw_tunnel(cli_ctx_t *cli, kestrel_stream_t *ks_out, int background) {
    char host[128];
    pthread_mutex_lock(&cli->cfg_mu);
    if (g_stop || (!background && !cli->route_ready)) {
        pthread_mutex_unlock(&cli->cfg_mu);
        return -1;
    }
    uint64_t epoch = cli->route_epoch;
    int mobile = atomic_load(&cli->mobile_bypass);
    const char *pref = cli->preferred_mobile_sni;
    static const char *whitelist_snis[] = {
        "max.ru",
        "vk.com",
        "yandex.ru",
        "miranda-media.ru",
        "ozon.ru",
        "gosuslugi.ru"
    };
    const char *candidates[10];
    int ncand = 0;
    if (pref[0]) candidates[ncand++] = pref;
    for (size_t i = 0; i < sizeof(whitelist_snis) / sizeof(whitelist_snis[0]); i++) {
        if (!pref[0] || strcasecmp(pref, whitelist_snis[i]) != 0) {
            candidates[ncand++] = whitelist_snis[i];
        }
    }
    if (cli->sni[0]) {
        int dup = 0;
        for (int i = 0; i < ncand; i++) {
            if (strcasecmp(candidates[i], cli->sni) == 0) { dup = 1; break; }
        }
        if (!dup) candidates[ncand++] = cli->sni; /* Fragmented base SNI fallback */
    }

    unsigned count = mobile ? (unsigned)ncand + 1 : 1;
    unsigned index = cli->route_index % count;
    unsigned selected = index;
#if !defined(KESTREL_IOS_EMBEDDED) || defined(__APPLE__)
    // Apple clients prefer the configured endpoint unless explicitly overridden.
    if (mobile && !pref[0] && cli->sni[0])
        selected = index ? index - 1 : (unsigned)ncand;
#endif
    int fragment = mobile && selected < (unsigned)ncand;
    snprintf(host, sizeof(host), "%s", fragment ? candidates[selected] : cli->sni);
    int timeout = !mobile ? 6000 : (cli->route_ready ? 3500 : 2400);
    pthread_mutex_unlock(&cli->cfg_mu);

    int rc = open_verge_raw_tunnel_once(cli, host, fragment, timeout, ks_out);
    pthread_mutex_lock(&cli->cfg_mu);
    observe_dial(cli, rc == 0);
    if (rc == 0) cli->dial_ok++;
    else {
        cli->dial_fail++;
        if (rc == -2) cli->tcp_fail++;
    }
    if (epoch == cli->route_epoch) {
        if (rc == 0) {
            cli->route_ready = 1;
            snprintf(cli->active_sni, sizeof(cli->active_sni), "%.63s", host);
            cli->route_epoch++;
        } else if (background) {
            // Only the fixed-size pool can advance discovery during an outage.
            cli->route_index = (index + 1) % count;
            cli->route_ready = 0;
            cli->route_epoch++;
        }
    }
    pthread_mutex_unlock(&cli->cfg_mu);
    return rc;
}

static int pool_pop(cli_ctx_t *cli, kestrel_stream_t *out) {
    uint64_t now = sable_now_ms();
    pthread_mutex_lock(&cli->pool_mu);
    while (cli->pool_count > 0) {
        kestrel_stream_t cand = cli->pool[--cli->pool_count];
        int stale = (now > cand.created_ms + KESTREL_POOL_TTL_MS);
        struct pollfd pfd = { .fd = cand.fd, .events = POLLIN };
        int pr = poll(&pfd, 1, 0);
        if (!stale && pr == 0) {
            *out = cand;
            cli->pool_hits++;
            pthread_cond_broadcast(&cli->pool_cv);
            if (!cli->pool_count && cli->demand < KESTREL_POOL_SIZE - 4) cli->demand++;
            pthread_mutex_unlock(&cli->pool_mu);
            return 0;
        }
        ks_close_and_wipe(&cand);
    }
    pthread_mutex_unlock(&cli->pool_mu);
    return -1;
}

static struct timespec after_ms(long sleep_ms) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    long add_sec = sleep_ms / 1000;
    long add_ns  = (sleep_ms % 1000) * 1000000L;
    struct timespec abstime;
    abstime.tv_sec  = tv.tv_sec + add_sec;
    abstime.tv_nsec = (long)tv.tv_usec * 1000L + add_ns;
    if (abstime.tv_nsec >= 1000000000L) {
        abstime.tv_sec += abstime.tv_nsec / 1000000000L;
        abstime.tv_nsec %= 1000000000L;
    }

    return abstime;
}

static void pool_sleep_interruptible(cli_ctx_t *cli, uint64_t expected_gen, long sleep_ms) {
    struct timespec abstime = after_ms(sleep_ms);
    pthread_mutex_lock(&cli->pool_mu);
    if (!g_stop && cli->pool_gen == expected_gen) {
        pthread_cond_timedwait(&cli->pool_cv, &cli->pool_mu, &abstime);
    }
    pthread_mutex_unlock(&cli->pool_mu);
}

static void *pool_maintainer_thread(void *arg) {
    cli_ctx_t *cli = (cli_ctx_t *)arg;
    int fail_streak = 0;
    uint64_t seen_gen = 0;

    while (!g_stop) {
        uint64_t now = sable_now_ms();
        pthread_mutex_lock(&cli->pool_mu);
        if (cli->pool_gen != seen_gen) {
            seen_gen = cli->pool_gen;
            fail_streak = 0;
        }
        int write_idx = 0;
        for (int i = 0; i < cli->pool_count; i++) {
            kestrel_stream_t *c = &cli->pool[i];
            struct pollfd pfd = { .fd = c->fd, .events = POLLIN };
            int dead = (now > c->created_ms + KESTREL_POOL_TTL_MS) || (poll(&pfd, 1, 0) != 0);
            if (!dead && now >= c->next_ka_ms) {
                /* Do not let a wedged idle socket block all pool consumers. */
                int flags = fcntl(c->fd, F_GETFL, 0);
                if (flags < 0 || fcntl(c->fd, F_SETFL, flags | O_NONBLOCK) != 0 ||
                    kstream_send(c, NULL, 0) != 0 || fcntl(c->fd, F_SETFL, flags) != 0) dead = 1;
                else c->next_ka_ms = now + keepalive_ms();
            }
            if (dead) ks_close_and_wipe(c);
            else {
                if (write_idx != i) cli->pool[write_idx] = *c;
                write_idx++;
            }
        }
        cli->pool_count = write_idx;
        /* Count reservations as well as established sockets: all four
         * desktop workers can observe the same last free slot. */
        int need = 4 + cli->demand - cli->pool_count - cli->pool_opening;
        int stagger = !cli->first_ready_ms && !fail_streak ? 50 * cli->pool_opening : 0;
        if (need > 0) cli->pool_opening++;
        uint64_t cur_gen = cli->pool_gen;
        pthread_mutex_unlock(&cli->pool_mu);

        if (need > 0) {
            if (stagger) pool_sleep_interruptible(cli, cur_gen, stagger);
            kestrel_stream_t fresh;
            if (open_verge_raw_tunnel(cli, &fresh, 1) == 0) {
                fail_streak = 0;
                pthread_mutex_lock(&cli->pool_mu);
                cli->pool_opening--;
                if (!g_stop && cli->pool_gen == cur_gen && cli->pool_count < 4 + cli->demand) {
                    cli->pool[cli->pool_count++] = fresh;
                    if (!cli->first_ready_ms) {
                        uint64_t elapsed = sable_now_ms() - cli->started_ms;
                        cli->first_ready_ms = elapsed ? elapsed : 1;
                    }
                    pthread_cond_broadcast(&cli->pool_cv);
                } else {
                    ks_close_and_wipe(&fresh);
                }
                pthread_mutex_unlock(&cli->pool_mu);
                continue;
            } else {
                pthread_mutex_lock(&cli->pool_mu);
                cli->pool_opening--;
                pthread_mutex_unlock(&cli->pool_mu);
                if (fail_streak < 5) fail_streak++;
            }
        }

#ifdef KESTREL_IOS_EMBEDDED
        long sleep_ms = (fail_streak > 0) ? (300L * fail_streak) : 1000L;
#else
        long sleep_ms = (fail_streak > 0) ? (220L * fail_streak) : 150L;
#endif
        pool_sleep_interruptible(cli, cur_gen, sleep_ms);
    }
    return NULL;
}

/* During initial discovery, requests share the bounded warm-up instead of
 * queuing a separate sequence of handshakes per application connection. */
static int acquire_stream(cli_ctx_t *cli, kestrel_stream_t *ks) {
    if (pool_pop(cli, ks) == 0) return 1;
    pthread_mutex_lock(&cli->pool_mu);
    cli->pool_misses++;
    pthread_mutex_unlock(&cli->pool_mu);
    uint64_t deadline = sable_now_ms() + 4500;
    int attempted = 0;
    for (;;) {
        if (g_stop || sable_now_ms() >= deadline) return -1;
        pthread_mutex_lock(&cli->cfg_mu);
        unsigned window = cli->dial_window ? cli->dial_window : 4;
        int ready = !attempted && cli->route_ready && cli->foreground_dials < window;
        if (ready) cli->foreground_dials++;
        pthread_mutex_unlock(&cli->cfg_mu);
        if (ready) {
            attempted = 1;
            int result = open_verge_raw_tunnel(cli, ks, 0);
            pthread_mutex_lock(&cli->cfg_mu);
            cli->foreground_dials--;
            pthread_mutex_unlock(&cli->cfg_mu);
            pthread_mutex_lock(&cli->pool_mu);
            pthread_cond_broadcast(&cli->pool_cv);
            pthread_mutex_unlock(&cli->pool_mu);
            if (result == 0) return 0;
        }
        struct timespec limit = after_ms(100);
        pthread_mutex_lock(&cli->pool_mu);
        if (!cli->pool_count && !g_stop)
            pthread_cond_timedwait(&cli->pool_cv, &cli->pool_mu, &limit);
        pthread_mutex_unlock(&cli->pool_mu);
        if (pool_pop(cli, ks) == 0) return 1;
    }
}

static size_t build_connect_header(cli_ctx_t *cli, const char *target_host, uint16_t target_port,
                                   uint8_t *out, size_t cap, int *used_custom_proxy_out) {
    if (used_custom_proxy_out) *used_custom_proxy_out = 0;
    size_t hlen = strlen(target_host);
    if (hlen == 0 || hlen > 250) return 0;

    custom_proxy_cfg_t cp;
    if (snapshot_custom_proxy(cli, target_host, &cp)) {
        size_t phlen = strlen(cp.host);
        size_t ulen  = strlen(cp.user);
        size_t plen  = strlen(cp.pass);
        size_t need  = 1 + 1 + hlen + 2 + 1 + phlen + 2 + 1 + ulen + 1 + plen;
        if (need > cap) return 0;
        size_t p = 0;
        out[p++] = KESTREL_PROXY_CONNECT;
        out[p++] = (uint8_t)hlen;
        memcpy(out + p, target_host, hlen); p += hlen;
        sable_store16_be(out + p, target_port); p += 2;
        out[p++] = (uint8_t)phlen;
        memcpy(out + p, cp.host, phlen); p += phlen;
        sable_store16_be(out + p, cp.port); p += 2;
        out[p++] = (uint8_t)ulen;
        if (ulen > 0) { memcpy(out + p, cp.user, ulen); p += ulen; }
        out[p++] = (uint8_t)plen;
        if (plen > 0) { memcpy(out + p, cp.pass, plen); p += plen; }
        if (used_custom_proxy_out) *used_custom_proxy_out = 1;
        return p;
    }

    size_t need = 1 + 1 + hlen + 2;
    if (need > cap) return 0;
    size_t p = 0;
    out[p++] = KESTREL_FAST_CONNECT;
    out[p++] = (uint8_t)hlen;
    memcpy(out + p, target_host, hlen); p += hlen;
    sable_store16_be(out + p, target_port); p += 2;
    return p;
}

static int acquire_verge_tunnel(cli_ctx_t *cli, const char *target_host, uint16_t target_port,
                                const uint8_t *initial_data, size_t initial_len,
                                kestrel_stream_t *ks_out, int *used_custom_proxy_out) {
    uint8_t hdr[600];
    size_t hdr_len = build_connect_header(cli, target_host, target_port, hdr, sizeof(hdr), used_custom_proxy_out);
    if (hdr_len == 0) return -1;

    int from_pool = acquire_stream(cli, ks_out);
    if (from_pool < 0) return -1;

    size_t piggy = (initial_len > 0 && hdr_len + initial_len <= KESTREL_CHUNK_MAX) ? initial_len : 0;
    uint8_t *frame = (uint8_t *)malloc(hdr_len + piggy);
    if (!frame) { ks_close_and_wipe(ks_out); return -1; }
    memcpy(frame, hdr, hdr_len);
    if (piggy > 0) memcpy(frame + hdr_len, initial_data, piggy);

    int sr = kstream_send(ks_out, frame, hdr_len + piggy);
    if (sr != 0 && from_pool) {
        ks_close_and_wipe(ks_out);
        if (acquire_stream(cli, ks_out) >= 0) {
            sr = kstream_send(ks_out, frame, hdr_len + piggy);
        }
    }
    free(frame);

    if (sr != 0) {
        ks_close_and_wipe(ks_out);
        return -1;
    }
    if (initial_len > piggy) {
        if (kstream_send(ks_out, initial_data + piggy, initial_len - piggy) != 0) {
            ks_close_and_wipe(ks_out);
            return -1;
        }
    }
    return 0;
}

typedef struct {
    cli_ctx_t *cli;
    int        cfd;
    int        is_socks;
} cli_worker_arg_t;

static void send_proxy_error(int cfd, int is_socks, int is_forbidden) {
    if (is_socks) {
        uint8_t rep[10] = { 0x05, (uint8_t)(is_forbidden ? 0x02 : 0x01), 0x00, 0x01, 0,0,0,0, 0,0 };
        write_exact(cfd, rep, 10);
    } else {
        const char *resp = is_forbidden
            ? "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            : "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        write_exact(cfd, (const uint8_t *)resp, strlen(resp));
    }
}

static void route_and_relay(cli_ctx_t *cli, int cfd, const char *host, uint16_t port,
                            const uint8_t *initial_data, size_t initial_len,
                            const char *http_200_reply, int send_socks_ok) {
    int raw_ip = is_ip_literal(host);

    if (!raw_ip) {
        if (atomic_load(&cli->adblock) && domain_set_match(&cli->ad_set, host)) {
            atomic_fetch_add(&g_blocked_ads, 1);
            send_proxy_error(cfd, send_socks_ok, 1);
            close(cfd);
            return;
        }
        if (is_client_local_direct_host(host)) {
            int dfd = dial_tcp(host, port, 4000);
            if (dfd < 0) {
                send_proxy_error(cfd, send_socks_ok, 0);
                close(cfd);
                return;
            }
            atomic_fetch_add(&g_direct_conns, 1);
            if (http_200_reply) write_exact(cfd, (const uint8_t *)http_200_reply, strlen(http_200_reply));
            if (send_socks_ok) {
                uint8_t rep[10] = { 0x05, 0x00, 0x00, 0x01, 0,0,0,0, 0,0 };
                write_exact(cfd, rep, 10);
            }
            if (initial_len > 0) write_exact(dfd, initial_data, initial_len);
            relay_raw_duplex(cfd, dfd, 1);
            close(dfd);
            close(cfd);
            return;
        }
        if (is_direct_domain(cli, host)) {
            int dfd = dial_tcp(host, port, 3500);
            if (dfd >= 0) {
                atomic_fetch_add(&g_direct_conns, 1);
                if (http_200_reply) write_exact(cfd, (const uint8_t *)http_200_reply, strlen(http_200_reply));
                if (send_socks_ok) {
                    uint8_t rep[10] = { 0x05, 0x00, 0x00, 0x01, 0,0,0,0, 0,0 };
                    write_exact(cfd, rep, 10);
                }
                if (initial_len > 0) write_exact(dfd, initial_data, initial_len);
                relay_raw_duplex(cfd, dfd, 1);
                close(dfd);
                close(cfd);
                return;
            }
            /* Direct dial failed (e.g., strict mobile carrier whitelist) -> transparently fall back to VPN tunnel! */
        }
    } else if (is_client_local_direct_host(host)) {
        int dfd = dial_tcp(host, port, 4000);
        if (dfd < 0) {
            send_proxy_error(cfd, send_socks_ok, 0);
            close(cfd);
            return;
        }
        atomic_fetch_add(&g_direct_conns, 1);
        if (http_200_reply) write_exact(cfd, (const uint8_t *)http_200_reply, strlen(http_200_reply));
        if (send_socks_ok) {
            uint8_t rep[10] = { 0x05, 0x00, 0x00, 0x01, 0,0,0,0, 0,0 };
            write_exact(cfd, rep, 10);
        }
        if (initial_len > 0) write_exact(dfd, initial_data, initial_len);
        relay_raw_duplex(cfd, dfd, 1);
        close(dfd);
        close(cfd);
        return;
    }

    /*
     * 0-RTT Piggyback + SNI Sniffing:
     * Reply 200 / SOCKS5 OK immediately to the local app/utun, grab its TLS ClientHello
     * within ~0.1ms (up to 15ms wait), sniff real domain if arriving as raw IP from TUN,
     * and send [CONNECT + ClientHello] in a single encrypted packet!
     */
    uint8_t first_buf[14000];
    const uint8_t *first_ptr = initial_data;
    size_t first_len = initial_len;
    int replied_local = 0;

    if (http_200_reply || send_socks_ok) {
        if (http_200_reply) {
            if (write_exact(cfd, (const uint8_t *)http_200_reply, strlen(http_200_reply)) != 0) {
                close(cfd); return;
            }
        }
        if (send_socks_ok) {
            uint8_t rep[10] = { 0x05, 0x00, 0x00, 0x01, 0,0,0,0, 0,0 };
            if (write_exact(cfd, rep, 10) != 0) { close(cfd); return; }
        }
        replied_local = 1;

        if (first_len == 0) {
            struct pollfd pfd = { .fd = cfd, .events = POLLIN };
            int wait_ms = raw_ip ? 35 : 15;
            if (poll(&pfd, 1, wait_ms) > 0 && (pfd.revents & POLLIN)) {
                ssize_t n = recv(cfd, first_buf, sizeof(first_buf), 0);
                if (n > 0) {
                    first_ptr = first_buf;
                    first_len = (size_t)n;
                }
            }
        }
    }

    char sniffed[256] = {0};
    const char *eff_host = host;
    if (raw_ip && first_len > 0) {
        if (sniff_tls_sni(first_ptr, first_len, sniffed, sizeof(sniffed)) ||
            sniff_http_host(first_ptr, first_len, sniffed, sizeof(sniffed))) {
            eff_host = sniffed;
        }
    }

    /* Apply AdBlock & Smart RU Split on sniffed domain (from TUN raw IP traffic!) */
    if (raw_ip && eff_host != host) {
        if (atomic_load(&cli->adblock) && domain_set_match(&cli->ad_set, eff_host)) {
            atomic_fetch_add(&g_blocked_ads, 1);
            close(cfd);
            return;
        }
        if (is_direct_domain(cli, eff_host)) {
            int dfd = dial_tcp(eff_host, port, 3500);
            if (dfd < 0) dfd = dial_tcp(host, port, 3500);
            if (dfd >= 0) {
                atomic_fetch_add(&g_direct_conns, 1);
                if (first_len > 0 && write_exact(dfd, first_ptr, first_len) != 0) {
                    close(dfd); close(cfd); return;
                }
                relay_raw_duplex(cfd, dfd, 1);
                close(dfd);
                close(cfd);
                return;
            }
            /* Fall back to encrypted tunnel if direct RU dial fails */
        }
    }

    kestrel_stream_t ks;
    int used_custom_proxy = 0;
    if (acquire_verge_tunnel(cli, eff_host, port, first_ptr, first_len, &ks, &used_custom_proxy) != 0) {
        if (!replied_local) send_proxy_error(cfd, send_socks_ok, 0);
        close(cfd);
        return;
    }
    atomic_fetch_add(&g_vpn_conns, 1);
    if (first_len > 0) atomic_fetch_add(&g_tx_bytes, first_len);

    uint64_t rx_from_tunnel = relay_encrypted_duplex(&ks, cfd, 1, 1);
    if (used_custom_proxy && rx_from_tunnel == 0 && first_len > 0) {
        atomic_fetch_add(&g_custom_proxy_fail, 1);
    }
    ks_close_and_wipe(&ks);
    close(cfd);
}

static void parse_host_port(const char *src, char *host_out, size_t host_cap, uint16_t *port_out) {
    if (src[0] == '[') {
        const char *rb = strchr(src, ']');
        if (rb) {
            size_t hl = (size_t)(rb - (src + 1));
            if (hl >= host_cap) hl = host_cap - 1;
            memcpy(host_out, src + 1, hl);
            host_out[hl] = '\0';
            if (rb[1] == ':') *port_out = (uint16_t)atoi(rb + 2);
            return;
        }
    }
    const char *colon = strrchr(src, ':');
    if (colon) {
        size_t hl = (size_t)(colon - src);
        if (hl >= host_cap) hl = host_cap - 1;
        memcpy(host_out, src, hl);
        host_out[hl] = '\0';
        *port_out = (uint16_t)atoi(colon + 1);
    } else {
        snprintf(host_out, host_cap, "%s", src);
    }
}

static int hdr_starts_with_ci(const char *line, size_t line_len, const char *prefix) {
    size_t plen = strlen(prefix);
    if (line_len < plen) return 0;
    return strncasecmp(line, prefix, plen) == 0;
}

/*
 * Rewrites plain HTTP proxy requests into clean origin-form requests and strips
 * proxy fingerprinting headers (Proxy-Connection, Proxy-Authorization, Via, X-Forwarded-*)
 * so target servers cannot detect that traffic traversed a local HTTP proxy.
 */
static size_t sanitize_http_proxy_request(const uint8_t *req, size_t len,
                                          const char *hdr_end,
                                          uint8_t *out, size_t out_cap) {
    const char *src = (const char *)req;
    const char *first_crlf = strstr(src, "\r\n");
    if (!first_crlf || first_crlf > hdr_end) return 0;

    size_t pos = 0;
    /* 1. Rewrite request-line: METHOD http://host[:port]/path HTTP/1.1 -> METHOD /path HTTP/1.1 */
    const char *sp1 = memchr(src, ' ', (size_t)(first_crlf - src));
    const char *sp2 = sp1 ? memchr(sp1 + 1, ' ', (size_t)(first_crlf - (sp1 + 1))) : NULL;
    if (sp1 && sp2) {
        size_t mlen = (size_t)(sp1 - src);
        const char *uri = sp1 + 1;
        size_t ulen = (size_t)(sp2 - uri);
        const char *ver = sp2 + 1;
        size_t vlen = (size_t)(first_crlf - ver);

        const char *path = uri;
        size_t path_len = ulen;
        const char *scheme = strstr(uri, "://");
        if (scheme && scheme < sp2) {
            const char *after = scheme + 3;
            const char *slash = memchr(after, '/', (size_t)(sp2 - after));
            if (slash) {
                path = slash;
                path_len = (size_t)(sp2 - slash);
            } else {
                path = "/";
                path_len = 1;
            }
        }
        if (pos + mlen + 1 + path_len + 1 + vlen + 2 >= out_cap) return 0;
        memcpy(out + pos, src, mlen); pos += mlen;
        out[pos++] = ' ';
        memcpy(out + pos, path, path_len); pos += path_len;
        out[pos++] = ' ';
        memcpy(out + pos, ver, vlen); pos += vlen;
        out[pos++] = '\r'; out[pos++] = '\n';
    } else {
        size_t rlen = (size_t)(first_crlf - src) + 2;
        if (pos + rlen >= out_cap) return 0;
        memcpy(out + pos, src, rlen); pos += rlen;
    }

    /* 2. Copy headers while stripping proxy/forwarding fingerprint headers */
    const char *cur = first_crlf + 2;
    while (cur < hdr_end) {
        const char *eol = strstr(cur, "\r\n");
        if (!eol || eol > hdr_end) break;
        size_t llen = (size_t)(eol - cur);
        if (llen == 0) break;
        int drop = hdr_starts_with_ci(cur, llen, "proxy-") ||
                   hdr_starts_with_ci(cur, llen, "via:") ||
                   hdr_starts_with_ci(cur, llen, "x-forwarded-") ||
                   hdr_starts_with_ci(cur, llen, "x-real-ip:");
        if (!drop) {
            if (pos + llen + 2 >= out_cap) return 0;
            memcpy(out + pos, cur, llen); pos += llen;
            out[pos++] = '\r'; out[pos++] = '\n';
        }
        cur = eol + 2;
    }

    if (pos + 2 >= out_cap) return 0;
    out[pos++] = '\r'; out[pos++] = '\n';

    /* 3. Append any buffered body bytes after \r\n\r\n */
    size_t body_off = (size_t)((const uint8_t *)(hdr_end + 4) - req);
    if (body_off < len) {
        size_t blen = len - body_off;
        if (pos + blen > out_cap) return 0;
        memcpy(out + pos, req + body_off, blen);
        pos += blen;
    }
    return pos;
}

static void *cli_worker(void *arg) {
    cli_worker_arg_t *wa = (cli_worker_arg_t *)arg;
    cli_ctx_t *cli = wa->cli;
    int cfd = wa->cfd;
    int is_socks = wa->is_socks;
    free(wa);
    if (atomic_fetch_add(&g_active_conns, 1) >= KESTREL_MAX_CONNS) {
        atomic_fetch_sub(&g_active_conns, 1);
        close(cfd);
        return NULL;
    }
    tune_tcp(cfd, 0);
    set_sock_timeout_sec(cfd, 15);

    if (is_socks) {
        uint8_t hdr[2];
        if (read_exact(cfd, hdr, 2) != 0 || hdr[0] != 0x05) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        uint8_t methods[256];
        if (hdr[1] > 0 && read_exact(cfd, methods, hdr[1]) != 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        uint8_t sel[2] = { 0x05, 0x00 };
        if (write_exact(cfd, sel, 2) != 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }

        uint8_t req[4];
        if (read_exact(cfd, req, 4) != 0 || req[0] != 0x05) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        if (req[1] != 0x01) {
            uint8_t rep[10] = { 0x05, 0x07, 0x00, 0x01, 0,0,0,0, 0,0 };
            write_exact(cfd, rep, 10);
            close(cfd);
            atomic_fetch_sub(&g_active_conns, 1);
            return NULL;
        }

        char host[256] = {0};
        if (req[3] == 0x01) {
            uint8_t ip4[4];
            if (read_exact(cfd, ip4, 4) != 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
            inet_ntop(AF_INET, ip4, host, sizeof(host));
        } else if (req[3] == 0x03) {
            uint8_t dl = 0;
            if (read_exact(cfd, &dl, 1) != 0 || dl == 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
            if (read_exact(cfd, (uint8_t *)host, dl) != 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
            host[dl] = '\0';
        } else if (req[3] == 0x04) {
            uint8_t ip6[16];
            if (read_exact(cfd, ip6, 16) != 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
            inet_ntop(AF_INET6, ip6, host, sizeof(host));
        } else {
            uint8_t rep[10] = { 0x05, 0x08, 0x00, 0x01, 0,0,0,0, 0,0 };
            write_exact(cfd, rep, 10);
            close(cfd);
            atomic_fetch_sub(&g_active_conns, 1);
            return NULL;
        }
        uint8_t pb[2];
        if (read_exact(cfd, pb, 2) != 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        uint16_t port = sable_load16_be(pb);
        route_and_relay(cli, cfd, host, port, NULL, 0, NULL, 1);
        atomic_fetch_sub(&g_active_conns, 1);
        return NULL;
    }

    uint8_t req[8192];
    size_t len = 0;
    char *hdr_end = NULL;
    while (len + 1 < sizeof(req)) {
        ssize_t n = recv(cfd, req + len, sizeof(req) - 1 - len, 0);
        if (n <= 0) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        len += (size_t)n;
        req[len] = '\0';
        hdr_end = strstr((char *)req, "\r\n\r\n");
        if (hdr_end) break;
    }
    if (!hdr_end) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }

    char method[16] = {0}, target[512] = {0};
    if (sscanf((char *)req, "%15s %511s", method, target) != 2) { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }

    char host[256] = {0};
    uint16_t port = 80;
    if (strcmp(method, "CONNECT") == 0) {
        port = 443;
        parse_host_port(target, host, sizeof(host), &port);
        size_t consumed = (size_t)((uint8_t *)(hdr_end + 4) - req);
        route_and_relay(cli, cfd, host, port,
                        req + consumed, len - consumed,
                        "HTTP/1.1 200 Connection Established\r\n\r\n", 0);
    } else {
        const char *hp = strstr(target, "://");
        if (hp) {
            hp += 3;
            const char *slash = strchr(hp, '/');
            char hostport[256] = {0};
            size_t hl = slash ? (size_t)(slash - hp) : strlen(hp);
            if (hl >= sizeof(hostport)) hl = sizeof(hostport) - 1;
            memcpy(hostport, hp, hl);
            parse_host_port(hostport, host, sizeof(host), &port);
        } else {
            const char *hl = NULL;
            for (const char *s = (const char *)req; *s; s++) {
                if (s[0] == '\r' && s[1] == '\n' &&
                    tolower((unsigned char)s[2]) == 'h' &&
                    tolower((unsigned char)s[3]) == 'o' &&
                    tolower((unsigned char)s[4]) == 's' &&
                    tolower((unsigned char)s[5]) == 't' &&
                    s[6] == ':') {
                    hl = s + 7;
                    break;
                }
            }
            if (hl) {
                while (*hl == ' ' || *hl == '\t') hl++;
                const char *eol = strstr(hl, "\r\n");
                char hostport[256] = {0};
                size_t hlen = eol ? (size_t)(eol - hl) : strlen(hl);
                if (hlen >= sizeof(hostport)) hlen = sizeof(hostport) - 1;
                memcpy(hostport, hl, hlen);
                parse_host_port(hostport, host, sizeof(host), &port);
            }
        }
        if (host[0] == '\0') { close(cfd); atomic_fetch_sub(&g_active_conns, 1); return NULL; }
        uint8_t clean_req[8192];
        size_t clean_len = sanitize_http_proxy_request(req, len, hdr_end, clean_req, sizeof(clean_req));
        if (clean_len > 0) {
            route_and_relay(cli, cfd, host, port, clean_req, clean_len, NULL, 0);
        } else {
            route_and_relay(cli, cfd, host, port, req, len, NULL, 0);
        }
    }
    atomic_fetch_sub(&g_active_conns, 1);
    return NULL;
}

typedef struct {
    cli_ctx_t *cli;
    int        lfd;
    uint16_t   port;
    int        is_socks;
} listener_arg_t;

static int open_local_listener(uint16_t port) {
    int lfd = socket(AF_INET, SOCK_STREAM, 0);
    if (lfd < 0) return -1;
    int one = 1;
    setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = htons(port);
    inet_pton(AF_INET, "127.0.0.1", &sa.sin_addr);
    if (bind(lfd, (struct sockaddr *)&sa, sizeof(sa)) < 0 || listen(lfd, 512) < 0) {
        close(lfd);
        return -1;
    }
    return lfd;
}

static void *cli_listener_thread(void *arg) {
    listener_arg_t *la = (listener_arg_t *)arg;
    int lfd = la->lfd;
    int own_lfd = 0;
    if (lfd < 0) {
        lfd = open_local_listener(la->port);
        if (lfd < 0) {
            perror("client listener bind");
            return NULL;
        }
        own_lfd = 1;
    }

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&attr, KESTREL_STACK_WORKER);

    while (!g_stop) {
        struct pollfd pfd = { .fd = lfd, .events = POLLIN };
#ifdef KESTREL_IOS_EMBEDDED
        if (poll(&pfd, 1, 1000) <= 0) continue;
#else
        if (poll(&pfd, 1, 200) <= 0) continue;
#endif
        int cfd = accept(lfd, NULL, NULL);
        if (cfd < 0) {
            if (errno == EMFILE || errno == ENFILE) {
                // A pending accept stays readable until a descriptor is available.
                struct timespec pause = { .tv_nsec = 50000000L };
                nanosleep(&pause, NULL);
            }
            continue;
        }
        cli_worker_arg_t *wa = (cli_worker_arg_t *)malloc(sizeof(*wa));
        if (!wa) { close(cfd); continue; }
        wa->cli = la->cli;
        wa->cfd = cfd;
        wa->is_socks = la->is_socks;
        pthread_t th;
        if (pthread_create(&th, &attr, cli_worker, wa) != 0) {
            free(wa);
            close(cfd);
        }
    }
    pthread_attr_destroy(&attr);
    if (own_lfd) close(lfd);
    return NULL;
}

#ifdef KESTREL_IOS_EMBEDDED

static pthread_mutex_t g_ios_mu = PTHREAD_MUTEX_INITIALIZER;
static int             g_ios_running = 0;
static cli_ctx_t       g_ios_cli;
static int             g_ios_socks_lfd = -1;
static int             g_ios_http_lfd  = -1;
static listener_arg_t  g_ios_la_socks;
static listener_arg_t  g_ios_la_http;
static pthread_t       g_ios_t_socks;
static pthread_t       g_ios_t_http;
static int             g_ios_has_http = 0;
static pthread_t       g_ios_t_pools[KESTREL_POOL_WORKERS];

static void ios_stop_locked(void) {
    if (!g_ios_running) return;
    g_stop = 1;

    pthread_mutex_lock(&g_ios_cli.pool_mu);
    g_ios_cli.pool_gen++;
    pthread_cond_broadcast(&g_ios_cli.pool_cv);
    pthread_mutex_unlock(&g_ios_cli.pool_mu);

    if (g_ios_socks_lfd >= 0) {
        shutdown(g_ios_socks_lfd, SHUT_RDWR);
    }
    if (g_ios_http_lfd >= 0) {
        shutdown(g_ios_http_lfd, SHUT_RDWR);
    }

    pthread_join(g_ios_t_socks, NULL);
    if (g_ios_has_http) {
        pthread_join(g_ios_t_http, NULL);
        g_ios_has_http = 0;
    }
    for (int i = 0; i < KESTREL_POOL_WORKERS; i++) {
        pthread_join(g_ios_t_pools[i], NULL);
    }

    if (g_ios_socks_lfd >= 0) { close(g_ios_socks_lfd); g_ios_socks_lfd = -1; }
    if (g_ios_http_lfd >= 0)  { close(g_ios_http_lfd);  g_ios_http_lfd = -1; }

    pthread_mutex_lock(&g_ios_cli.pool_mu);
    for (int i = 0; i < g_ios_cli.pool_count; i++) {
        ks_close_and_wipe(&g_ios_cli.pool[i]);
    }
    g_ios_cli.pool_count = 0;
    pthread_mutex_unlock(&g_ios_cli.pool_mu);

    /* Wait briefly for detached workers to finish touching domain sets */
    for (int w = 0; w < 25 && atomic_load(&g_active_conns) > 0; w++) {
        struct timespec ts = { .tv_sec = 0, .tv_nsec = 20000000L };
        nanosleep(&ts, NULL);
    }

    dns_cache_clear();
    domain_set_free(&g_ios_cli.ad_set);
    domain_set_free(&g_ios_cli.ru_direct_set);
    domain_set_free(&g_ios_cli.ai_set);
    pthread_cond_destroy(&g_ios_cli.pool_cv);
    pthread_mutex_destroy(&g_ios_cli.pool_mu);
    pthread_mutex_destroy(&g_ios_cli.cfg_mu);
    sable_secure_zero(&g_ios_cli, sizeof(g_ios_cli));
    g_ios_running = 0;
}

int kestrel_ios_start(const char *srv_host, uint16_t srv_port, const char *sni,
                      const char *psk_hex, const char *srv_pub_hex, const char *cli_priv_hex,
                      uint16_t socks_port, uint16_t http_port,
                      int split_ru, int adblock,
                      const char *adblock_file, const char *custom_proxy_file) {
    if (!srv_host || !srv_host[0] || srv_port == 0 || socks_port == 0 ||
        !psk_hex || !srv_pub_hex || !cli_priv_hex) {
        return -1;
    }

    signal(SIGPIPE, SIG_IGN);

    pthread_mutex_lock(&g_ios_mu);
    if (g_ios_running) {
        ios_stop_locked();
    }

    g_stop = 0;
    atomic_store(&g_tx_bytes, 0);
    atomic_store(&g_rx_bytes, 0);
    atomic_store(&g_vpn_conns, 0);
    atomic_store(&g_direct_conns, 0);
    atomic_store(&g_blocked_ads, 0);
    atomic_store(&g_custom_proxy_fail, 0);
    atomic_store(&g_direct_dns_blocked_until_ms, 0);
    atomic_store(&g_active_conns, 0);

    memset(&g_ios_cli, 0, sizeof(g_ios_cli));
    snprintf(g_ios_cli.srv_host, sizeof(g_ios_cli.srv_host), "%s", srv_host);
    g_ios_cli.srv_port = srv_port;
    snprintf(g_ios_cli.sni, sizeof(g_ios_cli.sni), "%s", (sni && sni[0]) ? sni : "dl.google.com");
    if (sable_hex_decode(g_ios_cli.psk, 32, psk_hex) != 0 ||
        sable_hex_decode(g_ios_cli.srv_pub, 32, srv_pub_hex) != 0 ||
        sable_hex_decode(g_ios_cli.cli_priv, 32, cli_priv_hex) != 0) {
        sable_secure_zero(&g_ios_cli, sizeof(g_ios_cli));
        pthread_mutex_unlock(&g_ios_mu);
        return -2;
    }

    atomic_store(&g_ios_cli.split_ru, split_ru ? 1 : 0);
    atomic_store(&g_ios_cli.adblock, adblock ? 1 : 0);
    /* Unified Kestrel v6 Transport active by default across cellular & Wi-Fi */
    atomic_store(&g_ios_cli.mobile_bypass, 1);
    snprintf(g_ios_cli.active_sni, sizeof(g_ios_cli.active_sni), "%.63s", g_ios_cli.sni);
    g_ios_cli.started_ms = sable_now_ms();
    g_ios_cli.fast_open = 1;
    pthread_mutex_init(&g_ios_cli.cfg_mu, NULL);
    pthread_mutex_init(&g_ios_cli.pool_mu, NULL);
    pthread_cond_init(&g_ios_cli.pool_cv, NULL);
    cli_init_builtin_domains(&g_ios_cli, adblock_file);
    cli_load_custom_proxy(&g_ios_cli, custom_proxy_file);

    g_ios_socks_lfd = open_local_listener(socks_port);
    if (g_ios_socks_lfd < 0) {
        domain_set_free(&g_ios_cli.ad_set);
        domain_set_free(&g_ios_cli.ru_direct_set);
        domain_set_free(&g_ios_cli.ai_set);
        pthread_cond_destroy(&g_ios_cli.pool_cv);
        pthread_mutex_destroy(&g_ios_cli.pool_mu);
        pthread_mutex_destroy(&g_ios_cli.cfg_mu);
        sable_secure_zero(&g_ios_cli, sizeof(g_ios_cli));
        pthread_mutex_unlock(&g_ios_mu);
        return -3;
    }

    g_ios_http_lfd = -1;
    g_ios_has_http = 0;
    if (http_port > 0) {
        g_ios_http_lfd = open_local_listener(http_port);
        if (g_ios_http_lfd < 0) {
            close(g_ios_socks_lfd);
            g_ios_socks_lfd = -1;
            domain_set_free(&g_ios_cli.ad_set);
            domain_set_free(&g_ios_cli.ru_direct_set);
            domain_set_free(&g_ios_cli.ai_set);
            pthread_cond_destroy(&g_ios_cli.pool_cv);
            pthread_mutex_destroy(&g_ios_cli.pool_mu);
            pthread_mutex_destroy(&g_ios_cli.cfg_mu);
            sable_secure_zero(&g_ios_cli, sizeof(g_ios_cli));
            pthread_mutex_unlock(&g_ios_mu);
            return -4;
        }
        g_ios_has_http = 1;
    }

    g_ios_la_socks.cli = &g_ios_cli;
    g_ios_la_socks.lfd = g_ios_socks_lfd;
    g_ios_la_socks.port = socks_port;
    g_ios_la_socks.is_socks = 1;

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, KESTREL_STACK_WORKER);

    for (int i = 0; i < KESTREL_POOL_WORKERS; i++) {
        pthread_create(&g_ios_t_pools[i], &attr, pool_maintainer_thread, &g_ios_cli);
    }
    pthread_create(&g_ios_t_socks, &attr, cli_listener_thread, &g_ios_la_socks);
    if (g_ios_has_http) {
        g_ios_la_http.cli = &g_ios_cli;
        g_ios_la_http.lfd = g_ios_http_lfd;
        g_ios_la_http.port = http_port;
        g_ios_la_http.is_socks = 0;
        pthread_create(&g_ios_t_http, &attr, cli_listener_thread, &g_ios_la_http);
    }
    pthread_attr_destroy(&attr);

    g_ios_running = 1;
    pthread_mutex_unlock(&g_ios_mu);
    return 0;
}

void kestrel_ios_set_bind_if(const char *ifname) {
    pthread_mutex_lock(&g_bind_if_mu);
    if (ifname && ifname[0]) {
        snprintf(g_bind_if, sizeof(g_bind_if), "%s", ifname);
    } else {
        g_bind_if[0] = '\0';
    }
    pthread_mutex_unlock(&g_bind_if_mu);
}

void kestrel_ios_update_runtime(int split_ru, int adblock,
                                int proxy_mode,
                                const char *proxy_host, uint16_t proxy_port,
                                const char *proxy_user, const char *proxy_pass) {
    pthread_mutex_lock(&g_ios_mu);
    if (!g_ios_running) {
        pthread_mutex_unlock(&g_ios_mu);
        return;
    }
    atomic_store(&g_ios_cli.split_ru, split_ru ? 1 : 0);
    atomic_store(&g_ios_cli.adblock, adblock ? 1 : 0);
    atomic_store(&g_custom_proxy_fail, 0);

    pthread_mutex_lock(&g_ios_cli.cfg_mu);
    if ((proxy_mode == CUSTOM_PROXY_ALL || proxy_mode == CUSTOM_PROXY_AI) &&
        proxy_host && proxy_host[0] && proxy_port > 0) {
        g_ios_cli.custom_proxy.mode = proxy_mode;
        snprintf(g_ios_cli.custom_proxy.host, sizeof(g_ios_cli.custom_proxy.host), "%s", proxy_host);
        g_ios_cli.custom_proxy.port = proxy_port;
        snprintf(g_ios_cli.custom_proxy.user, sizeof(g_ios_cli.custom_proxy.user), "%s", proxy_user ? proxy_user : "");
        snprintf(g_ios_cli.custom_proxy.pass, sizeof(g_ios_cli.custom_proxy.pass), "%s", proxy_pass ? proxy_pass : "");
    } else {
        g_ios_cli.custom_proxy.mode = CUSTOM_PROXY_OFF;
        g_ios_cli.custom_proxy.host[0] = '\0';
        g_ios_cli.custom_proxy.port = 0;
        g_ios_cli.custom_proxy.user[0] = '\0';
        g_ios_cli.custom_proxy.pass[0] = '\0';
    }
    pthread_mutex_unlock(&g_ios_cli.cfg_mu);
    pthread_mutex_unlock(&g_ios_mu);
}

void kestrel_ios_reset_pool(void) {
    dns_cache_clear();
    atomic_store(&g_direct_dns_blocked_until_ms, 0);
    pthread_mutex_lock(&g_ios_mu);
    if (g_ios_running) {
        pthread_mutex_lock(&g_ios_cli.cfg_mu);
        g_ios_cli.route_epoch++;
        g_ios_cli.route_ready = 0;
        g_ios_cli.route_index = 0;
        pthread_mutex_unlock(&g_ios_cli.cfg_mu);
        pthread_mutex_lock(&g_ios_cli.pool_mu);
        for (int i = 0; i < g_ios_cli.pool_count; i++) {
            ks_close_and_wipe(&g_ios_cli.pool[i]);
        }
        g_ios_cli.pool_count = 0;
        g_ios_cli.pool_gen++;
        pthread_cond_broadcast(&g_ios_cli.pool_cv);
        pthread_mutex_unlock(&g_ios_cli.pool_mu);
    }
    pthread_mutex_unlock(&g_ios_mu);
}

void kestrel_ios_set_mobile_bypass(int enabled, const char *preferred_sni) {
    pthread_mutex_lock(&g_ios_mu);
    if (g_ios_running) {
        int en = enabled ? 1 : 0;
        pthread_mutex_lock(&g_ios_cli.cfg_mu);
        if (preferred_sni && preferred_sni[0]) {
            snprintf(g_ios_cli.preferred_mobile_sni, sizeof(g_ios_cli.preferred_mobile_sni), "%s", preferred_sni);
        } else {
            g_ios_cli.preferred_mobile_sni[0] = '\0';
        }
        g_ios_cli.route_epoch++;
        g_ios_cli.route_ready = 0;
        g_ios_cli.route_index = 0;
        if (!en) {
            snprintf(g_ios_cli.active_sni, sizeof(g_ios_cli.active_sni), "%.63s", g_ios_cli.sni);
        }
        pthread_mutex_unlock(&g_ios_cli.cfg_mu);
        atomic_store(&g_ios_cli.mobile_bypass, en);

        /* Flush warm pool & wake workers immediately so new TLS camouflage / SNI takes effect right away */
        pthread_mutex_lock(&g_ios_cli.pool_mu);
        for (int i = 0; i < g_ios_cli.pool_count; i++) {
            ks_close_and_wipe(&g_ios_cli.pool[i]);
        }
        g_ios_cli.pool_count = 0;
        g_ios_cli.pool_gen++;
        pthread_cond_broadcast(&g_ios_cli.pool_cv);
        pthread_mutex_unlock(&g_ios_cli.pool_mu);
    }
    pthread_mutex_unlock(&g_ios_mu);
}

void kestrel_ios_get_stats(kestrel_ios_stats_t *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    out->tx_bytes          = (uint64_t)atomic_load(&g_tx_bytes);
    out->rx_bytes          = (uint64_t)atomic_load(&g_rx_bytes);
    out->vpn_conns         = (uint64_t)atomic_load(&g_vpn_conns);
    out->direct_conns      = (uint64_t)atomic_load(&g_direct_conns);
    out->blocked_ads       = (uint64_t)atomic_load(&g_blocked_ads);
    out->custom_proxy_fail = (uint64_t)atomic_load(&g_custom_proxy_fail);
    out->active_conns      = (int32_t)atomic_load(&g_active_conns);

    pthread_mutex_lock(&g_ios_mu);
    if (g_ios_running) {
        out->mobile_bypass_active = atomic_load(&g_ios_cli.mobile_bypass);
        pthread_mutex_lock(&g_ios_cli.pool_mu);
        out->pool_ready = (int32_t)g_ios_cli.pool_count;
        pthread_mutex_unlock(&g_ios_cli.pool_mu);
        pthread_mutex_lock(&g_ios_cli.cfg_mu);
        snprintf(out->active_sni, sizeof(out->active_sni), "%.63s", g_ios_cli.active_sni);
        pthread_mutex_unlock(&g_ios_cli.cfg_mu);
    }
    pthread_mutex_unlock(&g_ios_mu);
}

void kestrel_ios_stop(void) {
    pthread_mutex_lock(&g_ios_mu);
    ios_stop_locked();
    pthread_mutex_unlock(&g_ios_mu);
}

#else /* !KESTREL_IOS_EMBEDDED */

static int cli_write_stats_json(cli_ctx_t *cli) {
    if (!cli->stats_file[0]) return 1;
    char tmp[300];
    char sni_snap[64];
    int pool_ready = 0;

    pthread_mutex_lock(&cli->cfg_mu);
    uint64_t ok = cli->dial_ok, failed = cli->dial_fail, tcp_failed = cli->tcp_fail;
    snprintf(sni_snap, sizeof(sni_snap), "%.63s", cli->active_sni[0] ? cli->active_sni : cli->sni);
    pthread_mutex_unlock(&cli->cfg_mu);

    pthread_mutex_lock(&cli->pool_mu);
    pool_ready = cli->pool_count;
    uint64_t first = cli->first_ready_ms, hits = cli->pool_hits, misses = cli->pool_misses;
    pthread_mutex_unlock(&cli->pool_mu);

    snprintf(tmp, sizeof(tmp), "%s.tmp", cli->stats_file);
    FILE *f = fopen(tmp, "w");
    if (f) {
        fprintf(f, "{\"tx\":%llu,\"rx\":%llu,\"vpn\":%llu,\"direct\":%llu,\"ads\":%llu,\"active\":%d,\"pool_ready\":%d,\"mobile_bypass\":%d,\"active_sni\":\"%s\",\"custom_proxy_fail\":%llu,"
                   "\"first_ready_ms\":%llu,\"handshakes_ok\":%llu,\"handshakes_failed\":%llu,"
                   "\"tcp_failed\":%llu,\"pool_hits\":%llu,\"pool_misses\":%llu}\n",
                (unsigned long long)atomic_load(&g_tx_bytes),
                (unsigned long long)atomic_load(&g_rx_bytes),
                (unsigned long long)atomic_load(&g_vpn_conns),
                (unsigned long long)atomic_load(&g_direct_conns),
                (unsigned long long)atomic_load(&g_blocked_ads),
                atomic_load(&g_active_conns),
                pool_ready,
                atomic_load(&cli->mobile_bypass),
                sni_snap,
                (unsigned long long)atomic_load(&g_custom_proxy_fail),
                (unsigned long long)first, (unsigned long long)ok, (unsigned long long)failed,
                (unsigned long long)tcp_failed, (unsigned long long)hits, (unsigned long long)misses);
        fclose(f);
        rename(tmp, cli->stats_file);
    }
    return pool_ready > 0;
}

#ifdef __APPLE__
/* launchd may start the standalone client with only 256 descriptors.
 * Each relay owns two sockets, plus idle tunnels, listeners and stats. */
static void reserve_client_descriptors(void) {
    struct rlimit limit;
    if (getrlimit(RLIMIT_NOFILE, &limit) != 0) return;
    rlim_t target = 2 * KESTREL_MAX_CONNS + KESTREL_POOL_SIZE + 64;
    if (target > limit.rlim_max) target = limit.rlim_max;
    if (limit.rlim_cur >= target) return;
    limit.rlim_cur = target;
    if (setrlimit(RLIMIT_NOFILE, &limit) != 0)
        fprintf(stderr, "kestrel: descriptor budget unchanged (%d)\n", errno);
}
#endif

static int run_proxy_client(cli_ctx_t *cli, uint16_t socks_port, uint16_t http_port) {
#ifdef __APPLE__
    reserve_client_descriptors();
#endif
    /* Fail-fast synchronous bind BEFORE spawning any worker/pool threads */
    int socks_lfd = open_local_listener(socks_port);
    if (socks_lfd < 0) {
        fprintf(stderr, "kestrel-proxy client: failed to bind SOCKS5 127.0.0.1:%u: %s\n",
                (unsigned)socks_port, strerror(errno));
        return 1;
    }

    int http_lfd = -1;
    if (http_port > 0) {
        http_lfd = open_local_listener(http_port);
        if (http_lfd < 0) {
            fprintf(stderr, "kestrel-proxy client: failed to bind HTTP 127.0.0.1:%u: %s\n",
                    (unsigned)http_port, strerror(errno));
            close(socks_lfd);
            return 1;
        }
    }

    cli->started_ms = sable_now_ms();
    pthread_mutex_init(&cli->cfg_mu, NULL);
    pthread_mutex_init(&cli->pool_mu, NULL);
    pthread_cond_init(&cli->pool_cv, NULL);

    pthread_t t_pools[KESTREL_POOL_WORKERS], t_socks, t_http;
    listener_arg_t la_socks = { .cli = cli, .lfd = socks_lfd, .port = socks_port, .is_socks = 1 };
    listener_arg_t la_http  = { .cli = cli, .lfd = http_lfd,  .port = http_port,  .is_socks = 0 };

    for (int i = 0; i < KESTREL_POOL_WORKERS; i++) {
        pthread_create(&t_pools[i], NULL, pool_maintainer_thread, cli);
    }
    pthread_create(&t_socks, NULL, cli_listener_thread, &la_socks);
    if (http_lfd >= 0) {
        pthread_create(&t_http, NULL, cli_listener_thread, &la_http);
    }

    const char *pmode = (cli->custom_proxy.mode == CUSTOM_PROXY_ALL) ? "all"
                      : (cli->custom_proxy.mode == CUSTOM_PROXY_AI)  ? "ai" : "off";
    fprintf(stderr, "kestrel-proxy client v6 ready: SOCKS5=127.0.0.1:%u HTTP=127.0.0.1:%u (split_ru=%d adblock=%d[%zu] mobile_bypass=%d pool=%d/%d custom_proxy=%s sni_sniff=1)\n",
            (unsigned)socks_port, (unsigned)http_port,
            atomic_load(&cli->split_ru), atomic_load(&cli->adblock), cli->ad_set.count,
            atomic_load(&cli->mobile_bypass),
            KESTREL_POOL_SIZE, KESTREL_POOL_WORKERS, pmode);

    // Publish the first authenticated socket immediately, even if the
    // handshake completes between the initial snapshot and the wait.
    int reported = 0;
    while (!g_stop) {
        reported |= cli_write_stats_json(cli);
        struct timespec limit = after_ms(500);
        pthread_mutex_lock(&cli->pool_mu);
        while (!g_stop && (reported || !cli->pool_count)) {
            if (pthread_cond_timedwait(&cli->pool_cv, &cli->pool_mu, &limit) != 0) break;
        }
        pthread_mutex_unlock(&cli->pool_mu);
    }

    pthread_mutex_lock(&cli->pool_mu);
    cli->pool_gen++;
    pthread_cond_broadcast(&cli->pool_cv);
    pthread_mutex_unlock(&cli->pool_mu);

    shutdown(socks_lfd, SHUT_RDWR);
    if (http_lfd >= 0) shutdown(http_lfd, SHUT_RDWR);

    pthread_join(t_socks, NULL);
    if (http_lfd >= 0) pthread_join(t_http, NULL);
    for (int i = 0; i < KESTREL_POOL_WORKERS; i++) {
        pthread_join(t_pools[i], NULL);
    }

    close(socks_lfd);
    if (http_lfd >= 0) close(http_lfd);

    pthread_mutex_lock(&cli->pool_mu);
    for (int i = 0; i < cli->pool_count; i++) ks_close_and_wipe(&cli->pool[i]);
    cli->pool_count = 0;
    pthread_mutex_unlock(&cli->pool_mu);

    for (int w = 0; w < 20 && atomic_load(&g_active_conns) > 0; w++) {
        struct timespec ts = { .tv_sec = 0, .tv_nsec = 20000000L };
        nanosleep(&ts, NULL);
    }

    /* Standalone CLI only. Detached relays can outlive the grace period.
     * Never destroy their mutexes or domain sets while still in use. */
    if (atomic_load(&g_active_conns) > 0) _Exit(0);
    dns_cache_clear();
    domain_set_free(&cli->ad_set);
    domain_set_free(&cli->ru_direct_set);
    domain_set_free(&cli->ai_set);
    pthread_cond_destroy(&cli->pool_cv);
    pthread_mutex_destroy(&cli->pool_mu);
    pthread_mutex_destroy(&cli->cfg_mu);
    return 0;
}

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);
    signal(SIGINT,  on_sig);
    signal(SIGTERM, on_sig);

    if (argc < 2) {
        fprintf(stderr, "Usage:\n"
                        "  %s keygen\n"
                        "  %s server <listen_ip> <port> <psk> <srv_priv> <cli_pub> <decoy_ip> <decoy_port> [routes_file]\n"
                        "  %s client <socks_port> <http_port> <srv_host> <srv_port> <sni> <psk> <srv_pub> <cli_priv> [split_ru] [adblock] [stats_file] [adblock_file] [custom_proxy_file]\n",
                argv[0], argv[0], argv[0]);
        return 1;
    }

    if (strcmp(argv[1], "keygen") == 0) {
        uint8_t priv[32], pub[32], psk[32];
        char hp[65], hu[65], hk[65];
        sable_random_bytes(priv, 32);
        sable_random_bytes(psk, 32);
        sable_x25519_pubkey(pub, priv);
        sable_hex_encode(hp, priv, 32);
        sable_hex_encode(hu, pub, 32);
        sable_hex_encode(hk, psk, 32);
        printf("private_key=%s\npublic_key=%s\npsk=%s\n", hp, hu, hk);
        return 0;
    }

    if (strcmp(argv[1], "server") == 0 && argc >= 9) {
        const char *routes_file = (argc >= 10) ? argv[9] : NULL;
        return run_proxy_server(argv[2], (uint16_t)atoi(argv[3]),
                                argv[4], argv[5], argv[6],
                                argv[7], (uint16_t)atoi(argv[8]),
                                routes_file);
    }

    if (strcmp(argv[1], "client") == 0 && argc >= 10) {
        cli_ctx_t cli;
        memset(&cli, 0, sizeof(cli));
        snprintf(cli.srv_host, sizeof(cli.srv_host), "%s", argv[4]);
        cli.srv_port = (uint16_t)atoi(argv[5]);
        snprintf(cli.sni, sizeof(cli.sni), "%s", argv[6]);
        if (sable_hex_decode(cli.psk, 32, argv[7]) != 0 ||
            sable_hex_decode(cli.srv_pub, 32, argv[8]) != 0 ||
            sable_hex_decode(cli.cli_priv, 32, argv[9]) != 0) {
            fprintf(stderr, "kestrel-proxy client: invalid hex keys\n");
            return 1;
        }
        atomic_store(&cli.split_ru, (argc >= 11) ? atoi(argv[10]) : 1);
        atomic_store(&cli.adblock,  (argc >= 12) ? atoi(argv[11]) : 1);
        /* Unified Kestrel v6 Transport (3-segment SNI fragmentation + whitelist cascade) ON by default */
        const char *env_bypass = getenv("KESTREL_MOBILE_BYPASS");
        atomic_store(&cli.mobile_bypass, (env_bypass && atoi(env_bypass) == 0) ? 0 : 1);
        const char *env_wsni = getenv("KESTREL_WHITELIST_SNI");
        if (env_wsni && env_wsni[0]) {
            snprintf(cli.preferred_mobile_sni, sizeof(cli.preferred_mobile_sni), "%s", env_wsni);
        }
        snprintf(cli.active_sni, sizeof(cli.active_sni), "%.63s", cli.sni);
        cli.fast_open = 1;
        if (argc >= 13 && argv[12][0] && strcmp(argv[12], "-") != 0) {
            snprintf(cli.stats_file, sizeof(cli.stats_file), "%s", argv[12]);
        }
        const char *adblock_file = (argc >= 14) ? argv[13] : NULL;
        cli_init_builtin_domains(&cli, adblock_file);
        if (argc >= 15) {
            cli_load_custom_proxy(&cli, argv[14]);
        }
        int rc = run_proxy_client(&cli, (uint16_t)atoi(argv[2]), (uint16_t)atoi(argv[3]));
        if (rc != 0) {
            domain_set_free(&cli.ad_set);
            domain_set_free(&cli.ru_direct_set);
            domain_set_free(&cli.ai_set);
        }
        return rc;
    }

    fprintf(stderr, "Invalid arguments\n");
    return 1;
}
#endif /* KESTREL_IOS_EMBEDDED */
