local mp = require('mp')
local utils = require('mp.utils')

local function test()
    package.path = assert(os.getenv('MPVACIOUS_ROOT')) .. '/?.lua;' .. package.path
    local request
    package.loaded['platform.init'] = {
        json_curl_request = function(o) request = o end,
        curl_request = function(o) request = o end,
    }
    local config = {
        mining_history_url = 'http://127.0.0.1:44765', mining_history_match_window_minutes = 120,
        audio_field = 'Audio', image_field = 'Image',
    }
    local client = require('history.client').new({
        query = function(key) return config[key] end,
        profiles = function() return { active = 'test' } end,
    })
    local called = false
    client.create_record({ sentence = '文\n語' }, function(parsed, error)
        called = true
        assert(not parsed and error == 'HTTP 409: conflict')
    end)
    assert(not called and request.completion_fn and request.http_status)
    request.completion_fn(true, { status = 0, stdout = '{"error":"conflict"}\n409' })
    assert(called)
    client.list_records(function(parsed, error)
        assert(not error and type(parsed.records) == 'table')
    end)
    assert(table.concat(request.args, ' '):find('--max%-time'))
    request.completion_fn(true, { status = 0, stdout = '{"records":[]}\n200' })
    client.list_records(function(parsed, error) assert(not parsed and error:find('invalid JSON')) end)
    request.completion_fn(true, { status = 0, stdout = 'garbage\n200' })
    client.list_records(function(parsed, error) assert(not parsed and error:find('timed out')) end)
    request.completion_fn(true, { status = 28, stderr = 'timed out' })
    client.health(function(ok, error, incompatible) assert(not ok and error and incompatible) end)
    request.completion_fn(true, { status = 0, stdout = '{"ok":true}\n200' })
    client.health(function(ok, error, incompatible) assert(ok and not error and not incompatible) end)
    request.completion_fn(true, { status = 0, stdout = '{"ok":true,"service":"mpvoracious-history","protocol_version":2}\n200' })
    client.claim_note(1000000, '文', function() end)
    local payload = utils.parse_json(request.request_json)
    assert(payload.note_created_at == 1000 and payload.normalized_sentence == '文')
end

local success, error = pcall(test)
if success then mp.msg.info('TESTS PASSED') else mp.msg.error('TESTS FAILED: ' .. tostring(error)) end
mp.commandv('quit', success and 0 or 1)
