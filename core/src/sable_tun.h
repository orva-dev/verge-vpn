#ifndef SABLE_TUN_H
#define SABLE_TUN_H

#include <stdint.h>

/* Monotonic clock in milliseconds (safe across NTP jumps) */
uint64_t sable_now_ms(void);

/* Set fd O_NONBLOCK */
int sable_set_nonblock(int fd);

/* Open Linux TUN device (IFF_TUN | IFF_NO_PI), configure MTU & IPv4 if given */
int sable_tun_open(const char *dev_name, uint16_t mtu, const char *cidr_ip);

#endif /* SABLE_TUN_H */
