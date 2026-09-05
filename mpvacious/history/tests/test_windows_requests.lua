local mp = require('mp')

local function test()
    package.path = assert(os.getenv('MPVACIOUS_ROOT')) .. '/?.lua;' .. package.path
    local h = require('helpers')
    local windows = require('platform.win')
    local path = os.tmpname()
    windows.gen_unique_tmp_file_path = function() return path end
    local request
    windows.curl_request = function(o) request = o; return { status = 0 } end
    local completed = false
    windows.json_curl_request {
        url = 'http://localhost', request_json = '{"sentence":"文"}', http_status = true,
        completion_fn = function() completed = true end,
    }
    assert(not completed and h.file_exists(path))
    assert(h.contains(request.args, '--max-time') and h.contains(request.args, '--write-out'))
    request.completion_fn(true, { status = 0 })
    assert(completed and not h.file_exists(path))
    windows.json_curl_request { url = 'http://localhost', request_json = '{}' }
    assert(not h.file_exists(path))
end

local success, error = pcall(test)
if success then mp.msg.info('TESTS PASSED') else mp.msg.error('TESTS FAILED: ' .. tostring(error)) end
mp.commandv('quit', success and 0 or 1)
