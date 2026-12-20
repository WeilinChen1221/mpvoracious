import os
from pathlib import Path
import shutil
import subprocess
import venv

import pytest


@pytest.mark.skipif(not shutil.which("mpv"), reason="mpv is required")
def test_autostart_does_not_forward_video_handles(tmp_path):
    source = Path(__file__).resolve().parents[2]
    plugin = tmp_path / "test plugin"
    env = plugin / ".venv"
    venv.EnvBuilder(symlinks=os.name != "nt").create(env)
    packages = next(env.rglob("site-packages"))
    (packages / "plugin.pth").write_text(str(plugin))
    metadata = b'[project]\nname = "test-helper"\nversion = "0"\n'
    (plugin / "pyproject.toml").write_bytes(metadata)
    (env / "mpvoracious-ready").write_bytes(metadata)
    server = plugin / "history_server"
    shutil.copytree(
        source / "history_server", server, ignore=shutil.ignore_patterns("tests", "__pycache__")
    )

    # Stand in for the HTTP loop so the test never leaves a background server.
    (server / "__main__.py").write_text("""
import os
from pathlib import Path
import sys

video = Path(os.environ["VIDEO"]).stat()
held = [fd for fd in (1, 2) if os.path.samestat(video, os.fstat(fd))]
result = Path(sys.argv[sys.argv.index("--db") + 1])
result.write_text(f"{held}\\n{Path.cwd()}", encoding="utf-8")
""")
    script = tmp_path / "startup.lua"
    script.write_text("""
local mp = require('mp')
package.path = os.getenv('SOURCE') .. '/?.lua;' .. package.path
require('helpers').find_mpvacious_dir = function() return os.getenv('PLUGIN') end
local config = {
    mining_history_url = 'http://127.0.0.1:44765',
    mining_history_db = 'result.txt',
    mining_history_autostart = true,
}
local cfg = { query = function(key) return config[key] end }
local client = { health = function(done) done(require('mp.utils').file_info('result.txt') ~= nil) end }
require('history.server_process').new(cfg, client).ensure_running(function(ok)
    mp.commandv('quit', ok and 0 or 1)
end)
""")
    # Model mpv's output handles pointing at the first file on a GUI launch.
    video = tmp_path / "first.mp4"
    with video.open("wb") as handle:
        subprocess.run(
            ["mpv", "--no-config", "--idle=yes", "--load-scripts=no", f"--script={script}"],
            cwd=tmp_path,
            env=dict(os.environ, SOURCE=str(source), PLUGIN=str(plugin), VIDEO=str(video)),
            stdout=handle, stderr=handle, timeout=20, check=True,
        )
    held, cwd = (tmp_path / "result.txt").read_text(encoding="utf-8").splitlines()
    assert held == "[]"
    assert Path(cwd).samefile(plugin)
    video.rename(tmp_path / "moved.mp4").unlink()
