"""Signal only the process identified by the selected snapshot row."""

import os
import signal
import sys

signals = {"TERM": signal.SIGTERM, "KILL": signal.SIGKILL}

try:
    identity, kind = sys.argv[1:]
    pid_text, start = identity.split(":")
    pid = int(pid_text)
    if not 2 <= pid <= 4194304 or kind not in signals:
        sys.exit("Invalid signal target")

    # Pin the target before checking /proc. If it exits, the descriptor
    # cannot deliver the signal to a replacement with the same PID.
    fd = os.pidfd_open(pid)
    with open(f"/proc/{pid}/stat", "rb") as stat:
        if os.fstat(stat.fileno()).st_uid != os.getuid():
            sys.exit("Process owner mismatch")
        # Field 22 follows the parenthesized comm, which may contain ')'.
        fields = stat.read().rsplit(b")", 1)[1].split()
        if fields[19] != start.encode():
            sys.exit("Process start time mismatch")
    signal.pidfd_send_signal(fd, signals[kind])
except (AttributeError, IndexError, OSError, ValueError) as error:
    sys.exit(str(error))
