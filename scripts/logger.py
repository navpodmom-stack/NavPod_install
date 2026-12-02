#!/usr/bin/env python3
"""Record validated UBX messages in hourly UTC files."""

import os
import select
import signal
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

SYNC = b"\xb5\x62"


class UbxStream:
    def __init__(self):
        self.buffer = bytearray()

    def feed(self, data):
        self.buffer.extend(data)
        while True:
            start = self.buffer.find(SYNC)
            if start < 0:
                self.buffer[:] = self.buffer[-1:] if self.buffer.endswith(SYNC[:1]) else b""
                return
            if start:
                del self.buffer[:start]
            if len(self.buffer) < 6:
                return

            length = int.from_bytes(self.buffer[4:6], "little") + 8
            if len(self.buffer) < length:
                return
            packet = bytes(self.buffer[:length])
            a = b = 0
            for byte in packet[2:-2]:
                a = (a + byte) & 255
                b = (b + a) & 255
            if (a, b) != tuple(packet[-2:]):
                del self.buffer[0]
                continue
            del self.buffer[:length]
            yield packet


class HourlyFiles:
    def __init__(self, root):
        self.root = root
        self.hour = None
        self.stream = None
        self.temporary = None

    def rotate(self, epoch):
        if self.hour is not None and int(epoch) // 3600 != self.hour:
            self.close(publish=True)

    def write(self, packet, epoch):
        self.rotate(epoch)
        if self.stream is None:
            utc = datetime.fromtimestamp(epoch, timezone.utc)
            folder = self.root / utc.strftime("%Y%m%d")
            folder.mkdir(parents=True, exist_ok=True)
            stem = utc.strftime("navpod_%Y%m%d_%H%M%S")
            for suffix in range(10000):
                name = stem if suffix == 0 else f"{stem}_{suffix}"
                target = folder / f"{name}.ubx.tmp"
                if target.with_suffix("").exists():
                    continue
                try:
                    stream = target.open("xb")
                except FileExistsError:
                    continue
                self.stream, self.temporary = stream, target
                self.hour = int(epoch) // 3600
                break
            else:
                raise OSError(f"Could not reserve a file for {stem}")
        self.stream.write(packet)

    def close(self, publish):
        if self.stream is None:
            return
        stream, self.stream = self.stream, None
        stream.close()
        if publish:
            final = self.temporary.with_suffix("")
            self.temporary.rename(final)
            print(f"Saved {final}", flush=True)
        self.hour = None


def record(device, baud, root):
    stopped = False

    def request_stop(_signum, _frame):
        nonlocal stopped
        stopped = True

    signal.signal(signal.SIGTERM, request_stop)
    signal.signal(signal.SIGINT, request_stop)
    files = HourlyFiles(root)
    parser = UbxStream()
    fd = os.open(device, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    try:
        subprocess.run(
            ["stty", baud, "raw", "-echo", "-ixon", "-ixoff", "-crtscts", "clocal"],
            stdin=fd, check=True,
        )
        print(f"Recording {device} at {baud}; file names use UTC", flush=True)
        while not stopped:
            ready, _, _ = select.select([fd], [], [], 1)
            if not ready:
                files.rotate(time.time())
                continue
            try:
                data = os.read(fd, 8192)
            except BlockingIOError:
                continue
            if not data:
                raise OSError(f"Serial connection closed: {device}")
            received = time.time()
            files.rotate(received)
            for packet in parser.feed(data):
                files.write(packet, received)
        files.close(publish=True)
    finally:
        os.close(fd)
        files.close(publish=False)


if __name__ == "__main__":
    try:
        record(os.environ["F9P_DEV"], os.environ["BAUD"], Path(os.environ["DATA_DIR"]))
    except (KeyError, OSError, subprocess.CalledProcessError) as error:
        print(f"NavPod logger: {error}", file=sys.stderr, flush=True)
        sys.exit(1)
