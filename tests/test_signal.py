"""Exercise the actual sampler and signal helper against disposable children."""

import signal
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ProcessSignalTest(unittest.TestCase):
    def test_signal_requires_matching_start_time(self):
        for kind in ("TERM", "KILL"):
            with self.subTest(kind=kind), subprocess.Popen(["sleep", "30"]) as child:
                try:
                    sample = subprocess.check_output(["bash", ROOT / "proc-sample.sh"], text=True)
                    row = next(line for line in sample.splitlines() if line.startswith(f"{child.pid}\t"))
                    start = int(row.split("\t")[1])
                    command = ["/usr/bin/python3", "-I", ROOT / "signal-process.py"]
                    stale = subprocess.run(command + [f"{child.pid}:{start + 1}", kind], capture_output=True)
                    self.assertNotEqual(stale.returncode, 0)
                    self.assertIsNone(child.poll())

                    subprocess.run(command + [f"{child.pid}:{start}", kind], check=True)
                    self.assertEqual(child.wait(timeout=2), -getattr(signal, "SIG" + kind))
                finally:
                    child.kill()


if __name__ == "__main__":
    unittest.main()
