import os
import subprocess
import sys
import tempfile
import time
import unittest
from datetime import datetime, timezone
from pathlib import Path

LOGGER = Path(__file__).resolve().parents[1] / "scripts" / "logger.py"
sys.path.insert(0, str(LOGGER.parent))
from logger import HourlyFiles, UbxStream

FIRST = bytes.fromhex("b5 62 01 02 00 00 03 0a")
SECOND = bytes.fromhex("b5 62 02 13 00 00 15 41")


class LoggerTests(unittest.TestCase):
    def test_split_packet_at_midnight_is_written_whole_in_new_hour(self):
        midnight = datetime(2026, 12, 2, tzinfo=timezone.utc).timestamp()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stream = UbxStream()
            files = HourlyFiles(root)
            for frame in stream.feed(b"noise" + FIRST + SECOND[:5]):
                files.write(frame, midnight - 1)
            files.rotate(midnight)
            self.assertEqual(
                (root / "20261201/navpod_20261201_235959.ubx").read_bytes(), FIRST
            )
            for frame in stream.feed(SECOND[5:]):
                files.write(frame, midnight)
            files.close(publish=True)
            self.assertEqual(
                (root / "20261202/navpod_20261202_000000.ubx").read_bytes(), SECOND
            )

    def test_bad_checksum_is_skipped_and_failed_recording_stays_temporary(self):
        damaged = FIRST[:-1] + b"\x00"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            files = HourlyFiles(root)
            for frame in UbxStream().feed(damaged + FIRST):
                files.write(frame, 3600)
            files.close(publish=False)
            self.assertEqual(len(list(root.rglob("*.ubx"))), 0)
            self.assertEqual(next(root.rglob("*.ubx.tmp")).read_bytes(), FIRST)
            files.write(SECOND, 3600)
            files.close(publish=True)
            self.assertEqual(next(root.rglob("*.ubx")).read_bytes(), SECOND)

    @unittest.skipUnless(sys.platform.startswith("linux"), "requires a Linux pseudo terminal")
    def test_service_process_reads_serial_until_it_is_stopped(self):
        import pty
        import select

        with tempfile.TemporaryDirectory() as tmp:
            master, slave = pty.openpty()
            env = dict(os.environ, F9P_DEV=os.ttyname(slave), BAUD="460800", DATA_DIR=tmp)
            try:
                with subprocess.Popen(
                    [sys.executable, str(LOGGER)],
                    env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                ) as process:
                    try:
                        ready, _, _ = select.select([process.stdout], [], [], 5)
                        self.assertTrue(ready, "logger did not report startup")
                        self.assertIn(b"Recording", process.stdout.readline())
                        os.write(master, FIRST + SECOND)
                        deadline = time.monotonic() + 5
                        while not list(Path(tmp).rglob("*.ubx.tmp")) and time.monotonic() < deadline:
                            time.sleep(0.02)
                        self.assertTrue(list(Path(tmp).rglob("*.ubx.tmp")))
                    finally:
                        process.terminate()
                        output, _ = process.communicate(timeout=5)
                    self.assertEqual(process.returncode, 0, output)
                self.assertEqual(next(Path(tmp).rglob("*.ubx")).read_bytes(), FIRST + SECOND)
            finally:
                os.close(master)
                os.close(slave)


if __name__ == "__main__":
    unittest.main()
