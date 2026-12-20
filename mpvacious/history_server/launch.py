"""Start the persistent helper without retaining mpv's files or working directory."""

import argparse
from pathlib import Path
import subprocess
import sys


if __name__ == "__main__":
    # Resolve paths before moving the server out of the media directory.
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument("--db", type=Path)
    parser.add_argument("--log-file", type=Path)
    paths, args = parser.parse_known_args()
    if paths.db:
        args.extend(["--db", str(paths.db.absolute())])
    if paths.log_file:
        args.extend(["--log-file", str(paths.log_file.absolute())])

    # close_fds alone still passes the standard streams, which can point at media.
    subprocess.Popen(
        [sys.executable, "-I", "-m", "history_server", *args],
        cwd=Path(__file__).resolve().parents[1],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        close_fds=True,
        start_new_session=sys.platform != "win32",
        creationflags=subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0,
    )
