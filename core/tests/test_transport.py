"""Loopback only. Real Kestrel client/server, temporary keys and a SOCKS5 echo peer."""
import argparse
import asyncio
import contextlib
import json
import os
import tempfile
import time
from pathlib import Path

HOST = "127.0.0.1"
ENV = {k: v for k, v in os.environ.items() if not k.startswith(("VERGE_", "KESTREL_"))}


async def echo(reader, writer):
    try:
        assert await reader.readexactly(3) == b"\x05\x01\x00"
        writer.write(b"\x05\x00")
        assert await reader.readexactly(4) == b"\x05\x01\x00\x03"
        size = (await reader.readexactly(1))[0]
        assert await reader.readexactly(size + 2) == b"target.invalid\x01\xbb"
        writer.write(b"\x05\x00\x00\x01" + bytes(6))
        while chunk := await reader.read(4096):
            writer.write(chunk)
            await writer.drain()
    except (ConnectionError, asyncio.IncompleteReadError):
        pass
    finally:
        writer.close()


async def pipe(reader, writer):
    try:
        while chunk := await reader.read(32768):
            writer.write(chunk)
            await writer.drain()
    finally:
        writer.close()


async def stop(proc):
    if proc.returncode is None:
        proc.terminate()
        try:
            await asyncio.wait_for(proc.wait(), 1)
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()


async def run(args, folder, stalled):
    started = 0
    sockets = set()
    attempts = 0
    gate = asyncio.Event()

    async def link(reader, writer):
        nonlocal attempts
        attempts += 1
        sockets.add(writer)
        try:
            if attempts <= stalled:
                await gate.wait()
                return
            await asyncio.sleep(args.delay / 1000)
            if gate.is_set() or writer.is_closing():
                return
            other, out = await asyncio.open_connection(HOST, server_port)
            await asyncio.gather(pipe(reader, out), pipe(other, writer), return_exceptions=True)
        finally:
            writer.close()
            sockets.discard(writer)

    async def launch(bin_path, *argv, **kw):
        return await asyncio.create_subprocess_exec(
            bin_path, *map(str, argv), env=ENV, stderr=asyncio.subprocess.DEVNULL, **kw)

    async def keys():
        proc = await launch(args.server, "keygen", stdout=asyncio.subprocess.PIPE)
        data, _ = await proc.communicate()
        assert proc.returncode == 0
        return dict(line.split("=", 1) for line in data.decode().splitlines())

    async def request(i):
        reader, writer = await asyncio.open_connection(HOST, http_port)
        marker = f"message-{i}".encode()
        try:
            writer.write(b"CONNECT target.invalid:443 HTTP/1.1\r\n\r\n" + marker)
            assert (await reader.readuntil(b"\r\n\r\n")).startswith(b"HTTP/1.1 200")
            assert await reader.readexactly(len(marker)) == marker
        finally:
            writer.close()

    def ms():
        return round(1000 * (time.monotonic() - started))

    async with contextlib.AsyncExitStack() as stack:
        async def listener(fn):
            srv = await stack.enter_async_context(await asyncio.start_server(fn, HOST, 0))
            return srv.sockets[0].getsockname()[1]

        upstream = await listener(echo)
        front = await listener(link)
        # Reserve distinct dynamic ports until just before starting the two processes.
        temp = [await asyncio.start_server(echo, HOST, 0) for _ in range(3)]
        server_port, socks_port, http_port = [s.sockets[0].getsockname()[1] for s in temp]
        server, client = await keys(), await keys()
        route = folder / "route"
        route.write_text(f"upstream test socks5 {HOST} {upstream}\ndomain test target.invalid\n")
        stats = folder / f"stats-{stalled}"
        for srv in temp:
            srv.close()
            await srv.wait_closed()
        remote = await launch(args.server, "server", HOST, server_port, server["psk"],
                              server["private_key"], client["public_key"], HOST, 1, route)
        stack.push_async_callback(stop, remote)
        await asyncio.sleep(0.08)
        assert remote.returncode is None
        started = time.monotonic()
        local = await launch(args.client, "client", socks_port, http_port, HOST, front,
                             "example.invalid", server["psk"], server["public_key"],
                             client["private_key"], 0, 0, stats)
        stack.push_async_callback(stop, local)
        try:
            while ms() < 9000:
                assert local.returncode is None
                if stats.exists() and json.loads(stats.read_text())["pool_ready"]:
                    break
                await asyncio.sleep(.003)
            else:
                raise TimeoutError("no ready tunnel")
            ready = ms()
            assert attempts > stalled
            await asyncio.wait_for(request(0), 3)
            response = ms()
            await asyncio.wait_for(asyncio.gather(*(request(i) for i in range(1, 13))), 4)
            print(f"stalled={stalled} ready={ready}ms first_echo={response}ms "
                  f"burst12={ms()-response}ms dials={attempts}", flush=True)
            if not args.baseline:
                snapshot = json.loads(stats.read_text())
                assert 0 < snapshot["first_ready_ms"] <= ready + 10
                assert snapshot["handshakes_ok"] >= 1
                bound = 1400  # A fourth worker must make progress even with three stalled dials.
                # OS first-launch inspection can delay exec before main().
                assert snapshot["first_ready_ms"] < bound + args.delay, "head-of-line blocking"
                assert response - ready < 1000, "ready pool did not serve the request"
                # Drop every outstanding tunnel and force a new request immediately.
                await asyncio.sleep(.25)
                for sock in list(sockets):
                    sock.transport.abort()
                await asyncio.sleep(.04)
                dropped = ms()
                await asyncio.wait_for(request(13), 3)
                print(f"recovered after disconnect in {ms()-dropped}ms", flush=True)
        finally:
            gate.set()
            for sock in list(sockets):
                sock.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    binary = Path(__file__).resolve().parents[1] / "kestrel-proxy"
    parser.add_argument("--client", default=binary)
    parser.add_argument("--server", default=binary)
    parser.add_argument("--delay", type=int, default=150)
    parser.add_argument("--baseline", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        for stalls in ((0, 1, 2) if args.baseline else (0, 1, 2, 3)):
            asyncio.run(run(args, Path(directory), stalls))
