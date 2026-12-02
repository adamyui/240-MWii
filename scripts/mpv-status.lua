-- 240-MWii: play / pause / buffering indicator, top-right, for every player
-- (Plex, Jellyfin, YouTube, Local Files). Loaded by MpvController.
--
--   LOADING         from start until the first frame (e.g. yt-dlp resolving)
--   BUFFERING  nn%  while mpv waits for data, or a seek takes more than ~0.5 s
--   pause bars      while paused (stays up)
--   play triangle   for 1.5 s after playback starts or resumes
--   channel number  TV Guide (script-opt channel-osd=N): from start until
--                   1 s after the first frame, in place of LOADING / play,
--                   like a cable box after changing channel
--
-- Drawn on its own OSD overlay, so it never fights mpv-osc.lua's menu, and
-- with vector shapes rather than font glyphs so it shows up in any font.

local ov = mp.create_osd_overlay("ass-events")

local state = {
    loading   = true,
    pause     = false,
    cache     = false,   -- paused-for-cache
    buf_pct   = nil,     -- cache-buffering-state, 0..100
    slow_seek = false,
    show_play = false,
}

local channel = mp.get_opt("channel-osd")
if channel == "" then channel = nil end
state.channel = channel ~= nil       -- channel number showing

local play_timer = nil
local seek_timer = nil

local function ass_color(hex)   -- "RRGGBB" → ASS "&HBBGGRR&"
    return "&H" .. hex:sub(5, 6) .. hex:sub(3, 4) .. hex:sub(1, 2) .. "&"
end

local WHITE = ass_color("FFFFFF")
local BLACK = ass_color("000000")

local function render()
    local w, h = mp.get_osd_size()
    if not w or w <= 0 or h <= 0 then return end

    local busy = state.loading or state.cache or state.slow_seek
    if not state.channel and not busy and not state.pause and not state.show_play then
        ov:remove()
        return
    end

    ov.res_x, ov.res_y = w, h
    local s      = math.floor(h * 0.065)   -- icon size
    local m      = math.floor(h * 0.07)    -- screen margin (CRT overscan)
    local pad    = math.floor(s * 0.35)
    local bord   = math.max(1, math.floor(h * 0.004))
    local ev     = {}

    -- Dark backing box (right-aligned), then content on top.
    local function backing(box_w)
        local x = w - m - box_w - pad * 2
        ev[#ev + 1] = string.format(
            "{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c%s\\1a&H70&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}",
            x, m - pad, BLACK, box_w + pad * 2, box_w + pad * 2, s + pad * 2, s + pad * 2)
        return x + pad, m
    end

    local function shape(x, y, path)
        ev[#ev + 1] = string.format(
            "{\\an7\\pos(%d,%d)\\bord%d\\shad0\\1c%s\\3c%s\\1a&H00&\\p1}%s{\\p0}",
            x, y, bord, WHITE, BLACK, path)
    end

    if state.channel then
        -- Big channel number, top-right, outlined so it reads on any picture.
        local fs = math.floor(h * 0.12)
        ev[#ev + 1] = string.format(
            "{\\an9\\pos(%d,%d)\\fnVCR OSD Mono\\fs%d\\bord%d\\shad0\\1c%s\\3c%s}%s",
            w - m, m, fs, math.max(2, math.floor(fs * 0.06)), WHITE, BLACK, channel)
    elseif busy then
        local label = state.loading and "LOADING" or "BUFFERING"
        if not state.loading and state.buf_pct and state.buf_pct > 0 and state.buf_pct < 100 then
            label = string.format("BUFFERING %d%%", state.buf_pct)
        end
        local fs = math.floor(s * 0.8)
        local text_w = math.floor(#label * fs * 0.62)
        local x, y = backing(text_w)
        ev[#ev + 1] = string.format(
            "{\\an7\\pos(%d,%d)\\fs%d\\bord%d\\shad0\\1c%s\\3c%s}%s",
            x, y + math.floor((s - fs) / 2), fs, bord, WHITE, BLACK, label)
    elseif state.pause then
        local x, y = backing(s)
        local bar = math.floor(s * 0.34)
        shape(x, y, string.format("m 0 0 l %d 0 %d %d 0 %d", bar, bar, s, s))
        shape(x + s - bar, y, string.format("m 0 0 l %d 0 %d %d 0 %d", bar, bar, s, s))
    else -- show_play
        local x, y = backing(s)
        shape(x + math.floor(s * 0.1), y,
              string.format("m 0 0 l %d %d 0 %d", math.floor(s * 0.85), math.floor(s / 2), s))
    end

    ov.data = table.concat(ev, "\n")
    ov:update()
end

local function flash_play()
    state.show_play = true
    if play_timer then play_timer:kill() end
    play_timer = mp.add_timeout(1.5, function()
        state.show_play = false
        render()
    end)
end

mp.register_event("start-file", function()
    state.loading = true
    state.show_play = false
    render()
end)

mp.register_event("playback-restart", function()
    -- First frame after loading (or after a seek): playing for real.
    if state.loading then
        state.loading = false
        if state.channel then
            mp.add_timeout(1.0, function()
                state.channel = false
                render()
            end)
        elseif not state.pause then
            flash_play()
        end
    end
    render()
end)

mp.observe_property("pause", "bool", function(_, paused)
    local was = state.pause
    state.pause = paused or false
    if was and not state.pause and not state.loading then flash_play() end
    if state.pause then
        state.show_play = false
        if play_timer then play_timer:kill() end
    end
    render()
end)

mp.observe_property("paused-for-cache", "bool", function(_, v)
    state.cache = v or false
    render()
end)

mp.observe_property("cache-buffering-state", "number", function(_, v)
    state.buf_pct = v and math.floor(v) or nil
    if state.cache then render() end
end)

-- A seek that hasn't finished after half a second is buffering, as far as
-- the viewer is concerned. Quick local seeks never show anything.
mp.observe_property("seeking", "bool", function(_, seeking)
    if seek_timer then seek_timer:kill(); seek_timer = nil end
    if seeking then
        seek_timer = mp.add_timeout(0.5, function()
            state.slow_seek = true
            render()
        end)
    elseif state.slow_seek then
        state.slow_seek = false
        render()
    end
end)

mp.observe_property("osd-dimensions", "native", function() render() end)
