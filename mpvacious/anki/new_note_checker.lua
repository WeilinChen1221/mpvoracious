--[[
Copyright: Ajatt-Tools and contributors; https://github.com/Ajatt-Tools
License: GNU GPL, version 3 or later; http://www.gnu.org/licenses/gpl.html

The new note timer feature allows mpvacious to automatically detect and update new Anki notes.
When enabled, mpvacious will periodically check for new notes
and automatically add media (audio and images) to them if they match your configured note type.
]]

local mp = require('mp')
local msg = require('mp.msg')
local h = require('helpers')
local normalizer = require('history.normalizer')

local function classify_claim(claim, error)
    if not h.is_empty(error) or type(claim) ~= "table" then
        return "retry"
    elseif claim.status == "claimed" and not h.is_empty(claim.record) then
        return "claimed"
    elseif claim.status == "already_claimed" then
        return "handled"
    elseif claim.status == "unmatched" then
        return "fallback"
    end
    return "retry"
end

local function sentences_match(first, second, config)
    if h.is_empty(first) or h.is_empty(second) then
        return false
    end
    return normalizer.normalize(first, config) == normalizer.normalize(second, config)
end

local function make_anki_new_note_checker()
    -- Once every X seconds, check if there's a new note.
    -- If a new note has been added, check if it matches the configured note type (see the config file):
    -- * deck_name
    -- * model_name
    -- * sentence_field
    -- If it matches, update the note and add its note_id to a local ignore list because we don't want to update it again.

    local ignore_note_ids = {}
    local accept_notes_made_within_last_minutes = 2
    local self = {}

    local function is_note_ignored(note_id)
        return ignore_note_ids[note_id] == true
    end

    local function add_to_ignore_list(note_id)
        ignore_note_ids[note_id] = true
    end

    local function is_note_recent(note_id)
        return note_id >= h.minutes_ago(accept_notes_made_within_last_minutes)
    end

    --- on_completed = fn(note_ids, error)
    local function find_notes_added_today(on_completed)
        return self.ankiconnect.find_notes {
            query = string.format("added:1 \"note:%s\" \"deck:%s\"", self.config.model_name, self.config.deck_name),
            suppress_log = true,
            completion_fn = on_completed,
        }
    end

    local function ignore_all_cards_added_today()
        -- initially, ignore all existing cards.
        local function on_completed(note_ids, error)
            if not h.is_empty(error) then
                mp.msg.error(error)
            end
            if not h.is_empty(note_ids) then
                for _, note_id in ipairs(note_ids) do
                    add_to_ignore_list(note_id)
                end
            end
        end
        return find_notes_added_today(on_completed)
    end

    local function has_no_media(note_fields)
        -- Mpvacious will try to update every new note, including the ones added by Mpvacious itself.
        -- To avoid updating notes added by mpvacious, check if the note already has media.
        return h.is_empty(note_fields[self.config.audio_field]) and h.is_empty(note_fields[self.config.image_field])
    end

    local function try_update_from_history(note_id, note_fields)
        if h.is_empty(self.history_controller) or not self.history_controller.enabled() then
            return "fallback"
        end
        local sentence = note_fields[self.config.sentence_field]
        if h.is_empty(sentence) then
            return "fallback"
        end
        local normalized = normalizer.normalize(sentence, self.config)
        local claim, claim_error = self.history_controller.claim_note(note_id, normalized)
        local action = classify_claim(claim, claim_error)
        if action ~= "claimed" then
            if action == "retry" then
                mp.msg.warn("Mining history claim failed: " .. tostring(claim_error or "invalid response"))
            end
            return action
        end
        local record = claim.record
        self.update_history_note_fn(note_id, record, claim.link, function(success, error, state)
            if state == 'missing' then
                self.history_controller.remove_missing_note(record.id, note_id)
            elseif success then
                self.history_controller.update_status(record.id, "media_done", note_id, "")
            else
                self.history_controller.update_status(record.id, "media_failed", note_id, error or "media backfill failed")
            end
        end)
        return "handled"
    end

    local function note_matches_current_sentence(note_fields)
        if type(self.current_sentence_fn) ~= 'function' then
            return false
        end
        local success, current_sentence = pcall(self.current_sentence_fn)
        return success and sentences_match(
                note_fields[self.config.sentence_field],
                current_sentence,
                self.config
        )
    end

    local function process_new_notes(note_ids, error)
        if not h.is_empty(error) and not h.is_substr(error, "isn't running") then
            mp.msg.error("failed to check new notes: " .. error)
        end
        if h.is_empty(note_ids) then
            -- no new notes added today yet.
            return
        end
        local to_update = {}
        for _, note_id in ipairs(note_ids) do
            if not is_note_ignored(note_id) then
                -- Get note info to check if it matches the user's config
                local note_fields = self.ankiconnect.get_note_fields(note_id)
                local should_ignore = true
                -- Check if the note has the configured sentence field.
                if not h.is_empty(note_fields) and note_fields[self.config.sentence_field] ~= nil and is_note_recent(note_id) and has_no_media(note_fields) then
                    local action = try_update_from_history(note_id, note_fields)
                    if action == "fallback" then
                        -- The legacy updater reads media and text from the current
                        -- player. Never let a correlation miss append unrelated
                        -- content to a note created from Mining History.
                        if note_matches_current_sentence(note_fields) then
                            table.insert(to_update, note_id)
                        else
                            should_ignore = false
                        end
                    elseif action == "retry" then
                        should_ignore = false
                    end
                end
                -- Claim errors stay eligible for the next polling cycle.
                if should_ignore then
                    add_to_ignore_list(note_id)
                end
            end
        end
        if not h.is_empty(to_update) then
            self.update_notes_fn(to_update, false)
        end
    end

    local function check_for_new_notes()
        return find_notes_added_today(process_new_notes)
    end

    local function start_timer()
        if h.is_empty(self.config) then
            msg.error("attempt to start new note checker before init.")
            return
        end
        if not self.config.enable_new_note_timer then
            msg.info("new note checker disabled.")
            return
        end
        ignore_all_cards_added_today()
        -- docs: https://github.com/mpv-player/mpv/blob/master/DOCS/man/lua.rst#mp-functions
        if self.timer == nil then
            self.timer = mp.add_periodic_timer(self.config.new_note_timer_interval_seconds, check_for_new_notes)
        end
        msg.info("new note checker started.")
    end

    local function stop_timer()
        if self.timer ~= nil then
            self.timer:kill()
            self.timer = nil
        end
        msg.info("new note checker stopped.")
    end

    local function init(ankiconnect, update_notes_fn, update_history_note_fn, history_controller, cfg_mgr, current_sentence_fn)
        cfg_mgr.fail_if_not_ready()
        self.ankiconnect = ankiconnect
        self.update_notes_fn = update_notes_fn
        self.update_history_note_fn = update_history_note_fn
        self.history_controller = history_controller
        self.config = cfg_mgr.config()
        self.current_sentence_fn = current_sentence_fn
    end

    return {
        start_timer = start_timer,
        stop_timer = stop_timer,
        init = init,
    }
end

return {
    new = make_anki_new_note_checker,
    classify_claim = classify_claim,
    sentences_match = sentences_match,
}
