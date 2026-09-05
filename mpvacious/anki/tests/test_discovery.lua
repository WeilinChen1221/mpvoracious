local mp = require('mp')

local function test()
    package.path = assert(os.getenv('MPVACIOUS_ROOT')) .. '/?.lua;' .. package.path
    local now = os.time() * 1000
    local old_note, new_note = now - 600000, now + 10
    local cursor = now - 3600000
    local saved = 0
    local callbacks = {}
    local timer_fn
    mp.add_periodic_timer = function(_, callback)
        timer_fn = callback
        return { kill = function() end }
    end
    local active_profile = 'test'
    local config = {
        enable_new_note_timer = true, new_note_timer_interval_seconds = 2,
        mining_history_match_window_minutes = 120, ankiconnect_url = 'http://localhost:8765',
        model_name = 'model', deck_name = 'deck', sentence_field = 'Sentence',
        audio_field = 'Audio', image_field = 'Image', nuke_spaces = false,
    }
    local legacy = 0
    local claims = {}
    local should_fail = false
    local anki = {
        find_notes = function(o)
            table.insert(callbacks, function() o.completion_fn({old_note, new_note}) end)
        end,
        get_notes_fields_async = function(ids, done)
            local fields = {}
            for _, id in ipairs(ids) do fields[id] = {Sentence = '文', Audio = '', Image = ''} end
            done(fields)
        end,
    }
    local history = {
        enabled = function() return true end,
        discovery = function(_, through, done)
            if through then cursor = through; saved = saved + 1 end
            done({ scanned_through = cursor })
        end,
        claim_note = function(id, _, done)
            table.insert(claims, id)
            if should_fail and id == old_note then return done(nil, 'connection lost') end
            done({ status = 'claimed', record = { id = 'record' } })
        end,
    }
    local factory = require('anki.new_note_checker')
    local function instance()
        local checker = factory.new()
        checker.init(anki, function() legacy = legacy + 1 end, history, {
            fail_if_not_ready = function() end,
            config = function() return config end,
            profiles = function() return { active = active_profile } end,
        }, function() return '文' end)
        return checker
    end
    local checker = instance()
    checker.start_timer()
    timer_fn() -- Slow requests cannot overlap the next polling cycle.
    assert(#callbacks == 1 and saved == 0)
    table.remove(callbacks, 1)()
    assert(#claims == 2 and claims[1] == old_note and saved == 1)
    assert(legacy == 0) -- Discovery only enqueues work, never delivers media inline.

    -- A new process rechecks overlapping notes and relies on durable claims.
    claims = {}
    checker.stop_timer()
    checker = instance()
    should_fail = true
    checker.start_timer()
    table.remove(callbacks, 1)()
    assert(#claims == 2) -- One transient failure does not starve unrelated notes.
    assert(saved == 1) -- Failed scans do not advance the persisted cursor.
    should_fail = false
    timer_fn()
    table.remove(callbacks, 1)()
    assert(claims[3] == old_note and saved == 2)

    -- Switching profile invalidates the in-memory matching cache.
    active_profile = 'other'
    timer_fn()
    table.remove(callbacks, 1)()
    assert(#claims == 5)

    -- An old unmatched history note must not use the currently displayed subtitle.
    checker.stop_timer()
    history.claim_note = function(_, _, done) done({ status = 'unmatched' }) end
    checker = instance()
    checker.start_timer()
    table.remove(callbacks, 1)()
    assert(legacy == 1) -- Only the note created after this process started is eligible.
end

local success, error = pcall(test)
if success then mp.msg.info('TESTS PASSED') else mp.msg.error('TESTS FAILED: ' .. tostring(error)) end
mp.commandv('quit', success and 0 or 1)
