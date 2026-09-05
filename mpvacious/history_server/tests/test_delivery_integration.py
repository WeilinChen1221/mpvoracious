import json
import os
from pathlib import Path
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import shutil

import pytest

source = Path(__file__).resolve().parents[2]
from history_server.store import HistoryStore
from history_server.web import make_server
from history_server.tests.test_store import make_record

@pytest.mark.skipif(not shutil.which('mpv') or not shutil.which('ffmpeg'), reason='mpv and FFmpeg are required')
def test_worker_delivers_media_and_preserves_source_on_resend(tmp_path):
    root = tmp_path
    media = root / 'media'
    media.mkdir()
    video = root / 'video.mp4'
    subprocess.run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=c=blue:s=160x90:r=24:d=2',
                    '-f', 'lavfi', '-i', 'sine=frequency=500:duration=2', '-c:v', 'mpeg4', '-c:a', 'aac', '-shortest', str(video)], check=True)
    fields = {'Sentence': '文', 'SentAudio': '', 'Image': '', 'MiscInfo': 'Dictionary note'}
    updates = []
    class Anki(BaseHTTPRequestHandler):
        def do_POST(self):
            request = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            action = request['action']
            if action == 'getMediaDirPath':
                result = str(media)
            elif action == 'notesInfo':
                result = [{'noteId': 1001, 'fields': {key: {'value': value} for key, value in fields.items()}}]
            elif action == 'updateNoteFields':
                replacement = request['params']['note']['fields']
                updates.append(replacement.copy())
                fields.update(replacement)
                result = None
            else:
                raise AssertionError(action)
            data = json.dumps({'result': result, 'error': None}).encode()
            self.send_response(200)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        def log_message(self, *_):
            pass
    anki = ThreadingHTTPServer(('127.0.0.1', 0), Anki)
    store = HistoryStore(root / 'history.sqlite3')
    history = make_server('127.0.0.1', 0, store)
    servers = [anki, history]
    threads = [threading.Thread(target=server.serve_forever, daemon=True) for server in servers]
    for thread in threads:
        thread.start()
    try:
        record = make_record(sentence='文')
        record.update(video_path=str(video), filename='video.mp4', start_time=0.1, end_time=1.5, snapshot_time=0.5,
                      audio_external_path='', video_ff_index='0', audio_ff_index='1', source_duration=2, source_info='Captured source')
        store.add_record(record)
        store.claim_note(1001, '文', 120, 'subs2srs', 'SentAudio', 'Image')
        script = root / 'worker.lua'
        script.write_text('''local mp = require('mp')
package.path = os.getenv('MPVACIOUS_ROOT') .. '/?.lua;' .. package.path
local h = require('helpers')
local config = h.deep_copy(require('config.defaults').defaults)
config.use_ffmpeg = true
config.snapshot_format = 'jpg'
config.audio_format = 'mp3'
config.loudnorm = false
config.miscinfo_field = 'MiscInfo'
config.ankiconnect_url = os.getenv('ANKI_TEST_URL')
config.mining_history_url = os.getenv('HISTORY_TEST_URL')
require('config.utils').validate_config(config)
local cfg = {
    config = function() return config end,
    query = function(key) return config[key] end,
    fail_if_not_ready = function() end,
    resolve_profile = function() return config end,
}
local exporter = require('anki.note_exporter').new()
exporter.init({}, {}, {}, require('encoder.encoder'), {}, cfg)
local controller = require('history.controller').new()
controller.cfg_mgr = cfg
controller.client = require('history.client').new(cfg)
controller.server_process = { ensure_running = function(done) done(true) end }
controller.resend_fn = exporter.resend_history_media
controller.handle_resend_request()
mp.add_periodic_timer(0.1, function()
    if not controller.resend_busy then mp.commandv('quit', 0) end
end)
mp.add_timeout(25, function() mp.msg.error('worker timeout'); mp.commandv('quit', 1) end)
''')
        environment = dict(os.environ, MPVACIOUS_ROOT=str(source), ANKI_TEST_URL=f'http://127.0.0.1:{anki.server_port}',
                           HISTORY_TEST_URL=f'http://127.0.0.1:{history.server_port}')
        def work():
            run = subprocess.run(['mpv', '--no-config', '--idle=yes', '--vo=null', '--ao=null', '--load-scripts=no', '--script=' + str(script)],
                                 env=environment, capture_output=True, text=True, timeout=30)
            assert run.returncode == 0, run.stdout + run.stderr
            result = store.get_record('rec-1')
            assert result['status'] == 'media_done', (result, run.stdout, run.stderr)
        work()
        assert fields['MiscInfo'] == 'Dictionary note<br>Captured source', fields
        assert fields['SentAudio'].startswith('[sound:') and '<img' in fields['Image']
        assert any(media.glob('*.mp3')) and any(media.glob('*.jpg'))
        assert all(path.stat().st_size > 0 for path in media.iterdir())
        fields['MiscInfo'] = 'User edited source'
        store.queue_resend('rec-1')
        work()
        assert fields['MiscInfo'] == 'User edited source'
        assert set(updates[-1]) == {'SentAudio', 'Image'}
    finally:
        for server in servers:
            server.shutdown()
            server.server_close()
        for thread in threads:
            thread.join()
