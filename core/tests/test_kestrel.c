#define main kestrel_program_main
#include "../src/kestrel_proxy.c"
#undef main
#include <assert.h>

int main(void) {
    static cli_ctx_t policy;
    pthread_mutex_init(&policy.cfg_mu, NULL);
    atomic_store(&policy.split_ru, 1);
    policy.custom_proxy.mode = CUSTOM_PROXY_ALL;
    assert(!is_direct_domain(&policy, "example.ru"));
    assert(is_direct_domain(&policy, "127.0.0.1"));
    policy.custom_proxy.mode = CUSTOM_PROXY_OFF;
    assert(is_direct_domain(&policy, "example.ru"));
    for (int i = 0; i < 20; i++) observe_dial(&policy, 1);
    assert(policy.dial_window == 8);
    for (int i = 0; i < 20; i++) observe_dial(&policy, 0);
    assert(policy.dial_window == 1);
    observe_dial(&policy, 1);
    observe_dial(&policy, 1);
    assert(policy.dial_window == 2);
    pthread_mutex_destroy(&policy.cfg_mu);
    puts("[PASS] Proxy precedence, dial window bounds and recovery");
#if defined(__APPLE__) && !defined(KESTREL_IOS_EMBEDDED)
    struct rlimit before, after;
    assert(getrlimit(RLIMIT_NOFILE, &before) == 0);
    if (before.rlim_max >= 2 * KESTREL_MAX_CONNS + KESTREL_POOL_SIZE + 64) {
        struct rlimit restricted = before;
        restricted.rlim_cur = 256;
        assert(setrlimit(RLIMIT_NOFILE, &restricted) == 0);
        reserve_client_descriptors();
        assert(getrlimit(RLIMIT_NOFILE, &after) == 0);
        assert(after.rlim_cur >= 2 * KESTREL_MAX_CONNS + KESTREL_POOL_SIZE);
        assert(after.rlim_max == before.rlim_max);
        assert(setrlimit(RLIMIT_NOFILE, &before) == 0);
    }
    int transport = socket(AF_INET, SOCK_STREAM, 0);
    assert(transport >= 0);
    tune_tcp(transport, 1);
    int actual = 0;
    socklen_t len = sizeof(actual);
    assert(getsockopt(transport, SOL_SOCKET, SO_RCVBUF, &actual, &len) == 0);
    assert(actual > 1024 * 1024);
    assert(getsockopt(transport, SOL_SOCKET, SO_SNDBUF, &actual, &len) == 0);
    assert(actual > 1024 * 1024);
    close(transport);
#endif
    int pair[2];
    assert(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
    int size = 65536;
    assert(!setsockopt(pair[0], SOL_SOCKET, SO_SNDBUF, &size, sizeof size));
    assert(!setsockopt(pair[1], SOL_SOCKET, SO_RCVBUF, &size, sizeof size));
    kestrel_stream_t tx = {.fd=pair[0]}, rx = {.fd=pair[1]};
    uint8_t out[KESTREL_CHUNK_MAX], in[KESTREL_CHUNK_MAX] = {1,2,3}, hdr[5];
    for (int i = 0; i < 8; i++) {
        unsigned wait = keepalive_ms();
        assert(wait >= 18000 && wait <= 45000);
        size_t n = i % 2 ? sizeof in : 0;
        assert(!kstream_send(&tx, n ? in : NULL, n));
        assert(recv(rx.fd, hdr, 5, MSG_PEEK) == 5);
        int pad = sable_load16_be(hdr+3) - (int)n - 18;
        if (!n) assert(pad >= 32 && pad <= 256);
        else if (i < 7) assert(pad > 0 && pad <= 96);
        else assert(pad == 0);
        assert(kstream_recv(&rx, out, sizeof out) == (ssize_t)n);
        assert(!memcmp(in, out, n));
    }
    close(pair[0]); close(pair[1]);

    char path[] = "/tmp/verge-test-XXXXXX";
    int fd = mkstemp(path);
    assert(fd >= 0);
    clients_file = path;
    FILE *f = fdopen(fd, "w");
    assert(f);
    fprintf(f, "# users\nA %064d 0 1\nB %064d 1 2\n", 1, 2);
    fclose(f);
    assert(!load_clients());
    sable_session_t sess = {0};
    lease_t first = {.session=&sess}, second = {.session=&sess};
    uint8_t key[32] = {0};
    key[31] = 2;
    assert(!client_lookup(key, &first));
    key[31] = 1;
    assert(client_lookup(key, &first));
    assert(!load_clients() && !client_lookup(key, &second));
    f = fopen(path, "w"); assert(f); fputs("bad\n", f); fclose(f);
    assert(load_clients());
    release_client(&first);
    assert(client_lookup(key, &second));
    f = fopen(path, "w"); assert(f); fclose(f);
    assert(signal(SIGHUP, request_reload) != SIG_ERR);
    raise(SIGHUP);
    assert(reload_requested && !load_clients() && leases == &second);
    release_client(&second);
    assert(!client_lookup(key, &first));
    unlink(path);
    puts("[PASS] Kestrel socket records, keepalive, limits, expiry, reload");
    return 0;
}
