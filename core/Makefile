CC      ?= cc
STRIP   ?= strip
CFLAGS  ?= -std=c99 -Wall -Wextra -Werror -O3 -fomit-frame-pointer
LDFLAGS ?=

SRCS_CORE    = src/sable_crypto.c src/sable_proto.c src/sable_cfg.c src/sable_tun.c
HDRS_CORE    = src/sable_crypto.h src/sable_proto.h src/sable_cfg.h src/sable_tun.h
SRCS_SABLED  = $(SRCS_CORE) src/main.c
SRCS_KESTREL = $(SRCS_CORE) src/kestrel_proxy.c
SRCS_TEST    = tests/test_sable.c src/sable_crypto.c src/sable_proto.c src/sable_cfg.c

.PHONY: all host clean test test-san test-transport ubuntu-x86_64 kestrel-proxy-linux-x86_64 openwrt-mips

all: host

host: sabled kestrel-proxy

sabled: $(SRCS_SABLED) $(HDRS_CORE)
	$(CC) $(CFLAGS) -Isrc -o $@ $(SRCS_SABLED) $(LDFLAGS)

kestrel-proxy: src/kestrel_clients.h $(SRCS_KESTREL) $(HDRS_CORE)
	$(CC) $(CFLAGS) -pthread -Isrc -o $@ $(SRCS_KESTREL) $(LDFLAGS)

verge-tun-daemon: src/verge_tun_daemon.c
	$(CC) $(CFLAGS) -o $@ src/verge_tun_daemon.c $(LDFLAGS)

test: $(SRCS_TEST) $(HDRS_CORE)
	$(CC) -std=c99 -Wall -Wextra -Werror -O2 -Isrc -o test_sable $(SRCS_TEST)
	./test_sable
	$(CC) -std=c99 -Wall -Wextra -Werror -O2 -pthread -Isrc -o test_kestrel tests/test_kestrel.c $(SRCS_CORE)
	./test_kestrel
	rm -f test_kestrel

test-transport: kestrel-proxy
	python3 tests/test_transport.py

test-san: $(SRCS_TEST) $(SRCS_KESTREL)
	$(CC) -std=c99 -Wall -Wextra -Werror -O1 -g -fno-omit-frame-pointer \
		-fsanitize=address,undefined -Isrc -o test_sable_san $(SRCS_TEST)
	./test_sable_san
	$(CC) -std=c99 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -pthread -Isrc -o test_kestrel_san tests/test_kestrel.c $(SRCS_CORE)
	./test_kestrel_san
	rm -f test_kestrel_san
	$(CC) -std=c99 -Wall -Wextra -Werror -O1 -g -fno-omit-frame-pointer \
		-fsanitize=address,undefined -pthread -Isrc -o kestrel-proxy-san $(SRCS_KESTREL)
	./kestrel-proxy-san keygen >/dev/null
	rm -f test_sable_san kestrel-proxy-san
	rm -rf test_sable_san.dSYM test_kestrel_san.dSYM kestrel-proxy-san.dSYM

ubuntu-x86_64: $(SRCS_SABLED)
	$(CC) -std=c99 -Wall -Wextra -Werror -O3 -flto \
		-ffunction-sections -fdata-sections -Wl,--gc-sections \
		-Isrc -o sabled-linux-x86_64 $(SRCS_SABLED)
	$(STRIP) -s sabled-linux-x86_64
	ls -lh sabled-linux-x86_64

kestrel-proxy-linux-x86_64: $(SRCS_KESTREL)
	$(CC) -std=c99 -Wall -Wextra -Werror -O3 -flto -pthread \
		-ffunction-sections -fdata-sections -Wl,--gc-sections \
		-Isrc -o kestrel-proxy-linux-x86_64 $(SRCS_KESTREL)
	$(STRIP) -s kestrel-proxy-linux-x86_64
	ls -lh kestrel-proxy-linux-x86_64

# Cross-compile minimal client-only binary for OpenWrt routers (e.g. TP-Link Archer C6 v2)
# CPU: Qualcomm Atheros QCA9563 (mips_24kc, big-endian, soft-float, musl)
# Usage:
#   make openwrt-mips OPENWRT_SDK=/path/to/openwrt-sdk-ath79-generic
OPENWRT_SDK ?= /opt/openwrt-sdk
MIPS_CC     ?= $(shell find $(OPENWRT_SDK)/staging_dir -name 'mips-openwrt-linux-musl-gcc' 2>/dev/null | head -n1)
MIPS_STRIP  ?= $(shell find $(OPENWRT_SDK)/staging_dir -name 'mips-openwrt-linux-musl-strip' 2>/dev/null | head -n1)
STAGING_DIR ?= $(shell find $(OPENWRT_SDK)/staging_dir -maxdepth 1 -type d -name 'toolchain-mips_24kc*' 2>/dev/null | head -n1)

openwrt-mips: $(SRCS_SABLED)
	STAGING_DIR=$(STAGING_DIR) $(MIPS_CC) -std=c99 -Wall -Wextra \
		-Os -march=24kc -mtune=24kc -msoft-float -EB \
		-DSABLE_CLIENT_ONLY \
		-ffunction-sections -fdata-sections -fno-asynchronous-unwind-tables -flto \
		-Wl,--gc-sections -Wl,--strip-all \
		-Isrc -o sabled-mips $(SRCS_SABLED)
	$(MIPS_STRIP) --strip-all --remove-section=.comment --remove-section=.note sabled-mips
	ls -lh sabled-mips

clean:
	rm -f sabled sabled-linux-x86_64 sabled-x86_64 sabled-mips \
		kestrel-proxy kestrel-proxy-linux-x86_64 kestrel-proxy-san \
		test_sable test_sable_san
	rm -rf *.dSYM
