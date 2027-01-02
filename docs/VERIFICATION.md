# Transport verification

Run from the repository root on Linux or macOS with Make, a C99 compiler and Python 3.11+. No account or production profile is required.

```sh
set -e
make -C core host test
make -C core test-transport
make -C core test-san
```

The default transport run injects 150 ms of delay. To reproduce the wider matrix, run the following after building the core.

```sh
for delay in 0 50 150 300
do
  python3 core/tests/test_transport.py --delay "$delay" || exit 1
done
```

Each run stalls the first 0, 1, 2 and 3 connection attempts in turn. A successful matrix prints 16 recovery lines and exits with status zero. Keep Python assertions enabled.

| Output | Meaning |
| --- | --- |
| ready | Elapsed time until the client reports readiness |
| first_echo | Elapsed time until the first payload returns, including startup |
| burst12 | Time to finish the next 12 concurrent requests |
| dials | Connection attempts observed by the local relay, including pool activity |
| recovered | Time for a fresh request after the relay drops the tunnels |

A failed readiness assertion with three stalls can indicate that all workers were waiting on slow connections. Save the full matrix with the commit SHA, OS and compiler version. Repeat on an idle host before comparing revisions.

This loopback test excludes system VPN permissions, DNS routing, Wi-Fi quality and remote server load. It cannot establish public network throughput or anonymity.
