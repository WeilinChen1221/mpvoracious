local mp = require('mp')

local function test()
    package.path = assert(os.getenv('MPVACIOUS_ROOT')) .. '/?.lua;' .. package.path
    local h = require('helpers')
    h.notify = function() end
    mp.add_periodic_timer = function() return {} end
    local controller = require('history.controller').new()
    controller.cfg_mgr = { query = function() return true end }
    local subtitle = 'captured sentence'
    controller.capture = { current_record = function() return { sentence = subtitle } end }
    local ready
    local sent
    local opened = false
    controller.server_process = {
        ensure_running = function(callback) ready = callback end,
        open_page = function() opened = true end,
    }
    controller.client = {
        create_record = function(record, callback)
            sent = record
            callback({}, nil)
        end,
    }
    controller.capture_current()
    subtitle = 'a later subtitle'
    assert(not sent and not opened)
    ready(true)
    assert(sent.sentence == 'captured sentence' and opened)
    controller.capture_current()
    sent = nil
    ready(false, 'startup failed')
    assert(sent == nil)
end

local function test_subtitle_capture()
    local codec = 'subrip'
    local subtitle
    local cue_start
    local cue_end
    local prepared
    mp.get_property = function(name)
        if name == 'current-tracks/sub/codec' then return codec end
        if name == 'sub-text' then return subtitle end
    end
    mp.get_property_number = function(name, default)
        if name == 'sub-start' then return cue_start end
        if name == 'sub-end' then return cue_end end
        return default
    end
    mp.get_property_native = function(name)
        if name == 'track-list' then return {} end
        return 0
    end

    local h = require('helpers')
    local prompt
    h.notify = function(message) prompt = message end
    local cfg_mgr = {
        query = function(key) return key == 'mining_history_enabled' end,
        profiles = function() return { active = 'test' } end,
        config = function() return {} end,
    }
    local controller = require('history.controller').new()
    controller.cfg_mgr = cfg_mgr
    controller.capture = require('history.capture').new(cfg_mgr, {
        clipboard_prepare = function(text) return prepared or text end,
    })
    local sent
    local startup_count = 0
    controller.server_process = {
        ensure_running = function(callback)
            startup_count = startup_count + 1
            callback(true)
        end,
    }
    controller.client = {
        create_record = function(record, callback)
            sent = record
            callback({}, nil)
        end,
    }

    local function assert_blocked(expected_prompt)
        prompt = nil
        controller.capture_current()
        assert(not sent and startup_count == 0, 'Invalid subtitle reached the history server')
        assert(prompt and prompt:find(expected_prompt, 1, true), 'Unexpected prompt: ' .. tostring(prompt))
    end

    assert_blocked("There's no visible subtitle.")
    cue_start, cue_end = 1, 2
    subtitle = ''
    assert_blocked('no text')
    subtitle = 'A subtitle'
    prepared = ''
    assert_blocked('no text')
    prepared = ' \t　'
    assert_blocked('no text')
    codec, subtitle, prepared = 'hdmv_pgs_subtitle', nil, nil
    cue_start, cue_end = nil, nil
    assert_blocked('PGS')

    codec, subtitle = 'subrip', 'A subtitle'
    cue_start, cue_end = 1, 2
    controller.capture_current()
    assert(startup_count == 1 and sent.sentence == subtitle and sent.normalized_sentence == subtitle)
end

local success, error = pcall(function()
    test()
    test_subtitle_capture()
end)
if success then mp.msg.info('TESTS PASSED') else mp.msg.error('TESTS FAILED: ' .. tostring(error)) end
mp.commandv('quit', success and 0 or 1)
