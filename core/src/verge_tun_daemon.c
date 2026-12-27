#define _DARWIN_C_SOURCE

/*
 * verge-tun-daemon: Minimal privileged LaunchDaemon for Verge macOS L3 TUN mode.
 *
 * Installed once by the user into /Library/Application Support/Verge/ (root:wheel 0755)
 * and managed by launchd (/Library/LaunchDaemons/io.verge.kestrel.tun.plist).
 * Accepts strictly validated local commands over /var/run/verge_tun.sock so Verge can
 * start/stop L3 TUN instantaneously with zero repeated macOS password dialogs.
 *
 * Security invariants:
 *   - No shell interpolation (uses fork + execv with fixed root-owned helper path)
 *   - Rejects any non-numeric port, non-IPv4 address, or unsafe characters in service name
 *   - Uses getpeereid() to verify local caller
 */

#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

#define DEFAULT_SOCK_PATH   "/var/run/verge_tun.sock"
#define FIXED_HELPER_PATH   "/Library/Application Support/Verge/verge_tun_helper.sh"
#define FIXED_TUN_BIN_PATH  "/Library/Application Support/Verge/hev-socks5-tunnel"

static volatile sig_atomic_t g_stop = 0;

static void on_sig(int sig) {
    (void)sig;
    g_stop = 1;
}

static int is_valid_port_str(const char *s) {
    if (!s || !s[0] || strlen(s) > 5) return 0;
    for (const char *p = s; *p; p++) {
        if (!isdigit((unsigned char)*p)) return 0;
    }
    int v = atoi(s);
    return (v >= 1024 && v <= 65535);
}

static int is_valid_ipv4(const char *s) {
    if (!s || !s[0] || strlen(s) > 15) return 0;
    struct in_addr a;
    return inet_pton(AF_INET, s, &a) == 1;
}

static int is_valid_gw(const char *s) {
    if (!s || !s[0]) return 0;
    if (strcmp(s, "-") == 0) return 1;
    return is_valid_ipv4(s);
}

static int is_valid_dns_flag(const char *s) {
    return (s && (strcmp(s, "0") == 0 || strcmp(s, "1") == 0));
}

static int is_valid_service_name(const char *s) {
    if (!s || !s[0] || strlen(s) > 96) return 0;
    for (const char *p = s; *p; p++) {
        unsigned char c = (unsigned char)*p;
        if (isalnum(c) || c == ' ' || c == '-' || c == '_' || c == '.' || c == '/' || c == '(' || c == ')') {
            continue;
        }
        return 0;
    }
    return 1;
}

static int run_helper_exec(char *const argv[]) {
    pid_t pid = fork();
    if (pid < 0) return -1;
    if (pid == 0) {
        setenv("PATH", "/usr/sbin:/sbin:/usr/bin:/bin", 1);
        execv(argv[0], argv);
        _exit(127);
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    return (WIFEXITED(status) && WEXITSTATUS(status) == 0) ? 0 : -1;
}

static void send_reply(int fd, const char *msg) {
    size_t len = strlen(msg);
    (void)write(fd, msg, len);
}

static void handle_client(int cfd, const char *helper_path, const char *tun_bin_path) {
    uid_t euid = (uid_t)-1;
    gid_t egid = (gid_t)-1;
    if (getpeereid(cfd, &euid, &egid) != 0) {
        send_reply(cfd, "ERR auth\n");
        return;
    }

    struct timeval tv = { .tv_sec = 3, .tv_usec = 0 };
    setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    char buf[512];
    ssize_t n = read(cfd, buf, sizeof(buf) - 1);
    if (n <= 0) return;
    buf[n] = '\0';

    /* Strip trailing newline/CR */
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) {
        buf[--n] = '\0';
    }

    if (strcmp(buf, "PING") == 0) {
        send_reply(cfd, "PONG\n");
        return;
    }

    if (strcmp(buf, "STOP") == 0) {
        char *argv[] = { (char *)helper_path, (char *)"stop", NULL };
        int rc = run_helper_exec(argv);
        send_reply(cfd, rc == 0 ? "OK\n" : "ERR stop\n");
        return;
    }

    /* Protocol: START\t<socks_port>\t<server_ip>\t<clean_dns>\t<phys_gw_or_dash>\t<net_svc> */
    if (strncmp(buf, "START\t", 6) == 0) {
        char *p = buf + 6;
        char *f_port = strsep(&p, "\t");
        char *f_ip   = strsep(&p, "\t");
        char *f_dns  = strsep(&p, "\t");
        char *f_gw   = strsep(&p, "\t");
        char *f_svc  = p; /* remainder may contain spaces */

        if (!is_valid_port_str(f_port) ||
            !is_valid_ipv4(f_ip) ||
            !is_valid_dns_flag(f_dns) ||
            !is_valid_gw(f_gw) ||
            !is_valid_service_name(f_svc)) {
            send_reply(cfd, "ERR args\n");
            return;
        }

        const char *gw_arg = (strcmp(f_gw, "-") == 0) ? "" : f_gw;
        char *argv[] = {
            (char *)helper_path,
            (char *)"start",
            f_port,
            f_ip,
            f_svc,
            (char *)gw_arg,
            (char *)tun_bin_path,
            f_dns,
            NULL
        };
        int rc = run_helper_exec(argv);
        send_reply(cfd, rc == 0 ? "OK\n" : "ERR start\n");
        return;
    }

    send_reply(cfd, "ERR unknown\n");
}

int main(int argc, char **argv) {
    const char *sock_path   = DEFAULT_SOCK_PATH;
    const char *helper_path = FIXED_HELPER_PATH;
    const char *tun_path    = FIXED_TUN_BIN_PATH;

    /* Optional --test-socket <path> ONLY when running non-root for local unit tests */
    if (argc == 3 && strcmp(argv[1], "--test-socket") == 0 && geteuid() != 0) {
        sock_path = argv[2];
    }

    signal(SIGPIPE, SIG_IGN);
    signal(SIGINT,  on_sig);
    signal(SIGTERM, on_sig);

    unlink(sock_path);

    int lfd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (lfd < 0) {
        perror("verge-tun-daemon: socket");
        return 1;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(sock_path) >= sizeof(addr.sun_path)) {
        close(lfd);
        return 1;
    }
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", sock_path);

    umask(0);
    if (bind(lfd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        perror("verge-tun-daemon: bind");
        close(lfd);
        return 1;
    }
    chmod(sock_path, 0666);

    if (listen(lfd, 8) != 0) {
        perror("verge-tun-daemon: listen");
        close(lfd);
        unlink(sock_path);
        return 1;
    }

    while (!g_stop) {
        int cfd = accept(lfd, NULL, NULL);
        if (cfd < 0) {
            if (errno == EINTR) continue;
            break;
        }
        handle_client(cfd, helper_path, tun_path);
        close(cfd);
    }

    /* Cleanly stop TUN on daemon shutdown if running as root */
    if (geteuid() == 0 && access(helper_path, X_OK) == 0) {
        char *stop_argv[] = { (char *)helper_path, (char *)"stop", NULL };
        (void)run_helper_exec(stop_argv);
    }

    close(lfd);
    unlink(sock_path);
    return 0;
}
