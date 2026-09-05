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

local success, error = pcall(test)
if success then mp.msg.info('TESTS PASSED') else mp.msg.error('TESTS FAILED: ' .. tostring(error)) end
mp.commandv('quit', success and 0 or 1)
