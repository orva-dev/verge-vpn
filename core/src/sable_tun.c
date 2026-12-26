#define _POSIX_C_SOURCE 200809L
#include "sable_tun.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#if defined(__linux__)
#include <linux/if.h>
#include <linux/if_tun.h>
#endif

uint64_t sable_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
}

int sable_set_nonblock(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0) return -1;
    return fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

#if defined(__linux__)
int sable_tun_open(const char *dev_name, uint16_t mtu, const char *cidr_ip) {
    int fd = open("/dev/net/tun", O_RDWR);
    if (fd < 0) {
        perror("open(/dev/net/tun)");
        return -1;
    }

    struct ifreq ifr;
    memset(&ifr, 0, sizeof(ifr));
    ifr.ifr_flags = IFF_TUN | IFF_NO_PI;
    if (dev_name && dev_name[0]) {
        snprintf(ifr.ifr_name, IFNAMSIZ, "%s", dev_name);
    }
    if (ioctl(fd, TUNSETIFF, &ifr) < 0) {
        perror("ioctl(TUNSETIFF)");
        close(fd);
        return -1;
    }

    int ctl = socket(AF_INET, SOCK_DGRAM, 0);
    if (ctl >= 0) {
        struct ifreq mreq;
        memset(&mreq, 0, sizeof(mreq));
        snprintf(mreq.ifr_name, IFNAMSIZ, "%s", ifr.ifr_name);
        mreq.ifr_mtu = mtu;
        if (ioctl(ctl, SIOCSIFMTU, &mreq) < 0) {
            perror("ioctl(SIOCSIFMTU)");
        }

        if (cidr_ip && cidr_ip[0]) {
            char ip_buf[32];
            snprintf(ip_buf, sizeof(ip_buf), "%s", cidr_ip);
            int prefix = 24;
            char *slash = strchr(ip_buf, '/');
            if (slash) {
                *slash = '\0';
                prefix = atoi(slash + 1);
                if (prefix < 0 || prefix > 32) prefix = 24;
            }
            struct sockaddr_in *sin = (struct sockaddr_in *)&mreq.ifr_addr;
            sin->sin_family = AF_INET;
            if (inet_pton(AF_INET, ip_buf, &sin->sin_addr) == 1) {
                if (ioctl(ctl, SIOCSIFADDR, &mreq) < 0) {
                    perror("ioctl(SIOCSIFADDR)");
                }
                uint32_t mask = prefix == 0 ? 0u : (~0u << (32 - prefix));
                sin->sin_addr.s_addr = htonl(mask);
                if (ioctl(ctl, SIOCSIFNETMASK, &mreq) < 0) {
                    perror("ioctl(SIOCSIFNETMASK)");
                }
            }
        }

        /* Bring interface UP */
        if (ioctl(ctl, SIOCGIFFLAGS, &mreq) == 0) {
            mreq.ifr_flags |= (IFF_UP | IFF_RUNNING);
            if (ioctl(ctl, SIOCSIFFLAGS, &mreq) < 0) {
                perror("ioctl(SIOCSIFFLAGS)");
            }
        }
        close(ctl);
    }

    sable_set_nonblock(fd);
    return fd;
}
#else
int sable_tun_open(const char *dev_name, uint16_t mtu, const char *cidr_ip) {
    (void)dev_name; (void)mtu; (void)cidr_ip;
    fprintf(stderr, "sable: Linux TUN (/dev/net/tun) is required to run tunnel daemon.\n");
    return -1;
}
#endif
