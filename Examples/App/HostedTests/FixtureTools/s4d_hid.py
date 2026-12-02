"""UV3b-C2-S4e: performs the edge swipe that CustomerPopOutsideDismissalTests requests (idb HID).

Usage: s4d_hid.py <simulator udid> <idb_companion domain socket path>
Runs until killed by run.sh. Polls the simulator's app containers for `tmp/S4D-swipe` (0.35 s) or
`tmp/S4D-swipe-cancel` (1.5 s, the cancelled-swipe drag) ("x1 y1 x2 y2" in window points, written by
the test), deletes it, then runs `idb ui swipe`
through the companion started for that simulator. The idb client comes from $IDB, else PATH, else the
copy the DH3 fixture used (.local/uv3b/c3dh3/hid.py). Modeled on that hid.py; this one serves any
number of requests. Every action is logged with a timestamp.
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

FALLBACK_IDB = "/Users/wani/.cache/uv/archive-v0/mWo9Dz_3Kx7mtPduL2Lb9/bin/idb"
DURATION = "0.35"
# request file name (written by the test into its tmp) -> swipe duration in seconds.
# S4D-swipe-cancel is a short, slow drag the test sizes itself (60 pt); the test proves UIKit cancelled it.
REQUESTS = {"S4D-swipe": DURATION, "S4D-swipe-cancel": "1.5"}


def idb_binary():
    for candidate in (os.environ.get("IDB"), shutil.which("idb"), FALLBACK_IDB):
        if candidate and os.access(candidate, os.X_OK):
            return candidate
    sys.exit("no idb client (set IDB, put idb on PATH, or restore the DH3 copy)")


def log(*parts):
    print(time.strftime("%H:%M:%S"), *parts, flush=True)


def main():
    udid, sock = sys.argv[1], sys.argv[2]
    idb = idb_binary()
    base = Path.home() / "Library/Developer/CoreSimulator/Devices" / udid / "data/Containers/Data/Application"
    log("hid ready", idb, sock)
    while True:
        found = [(request, duration) for name, duration in REQUESTS.items() for request in base.glob(f"*/tmp/{name}")]
        if not found or not Path(sock).exists():
            time.sleep(0.1)
            continue
        request, duration = found[0]
        coordinates = request.read_text().split()
        request.unlink()
        command = [idb, "--companion", sock, "ui", "swipe", "--duration", duration,
                   "--reason", "UV3b-C2-S4e edge swipe back on a dedicated simulator", *coordinates]
        for attempt in range(1, 4):
            log("swipe", attempt, command)
            result = subprocess.run(command, capture_output=True, text=True)
            log("idb exit", result.returncode, (result.stderr or result.stdout).strip()[:300])
            if result.returncode == 0:
                break
            time.sleep(1)


if __name__ == "__main__":
    main()
