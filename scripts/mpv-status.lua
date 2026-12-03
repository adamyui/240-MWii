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
local channel_name = mp.get_opt("channel-osd-name")
if channel_name == "" then channel_name = nil end

-- Text into an ASS event as-is (no override blocks, no \N escapes).
local function ass_escape(s)
    s = tostring(s or "")
    s = s:gsub("\\", "\\\239\187\191")   -- a zero-width no-break space after "\"
    s = s:gsub("{", "\\{")
    s = s:gsub("}", "\\}")
    s = s:gsub("\n", " ")
    return s
end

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
        -- Big channel number top-right and the channel's name top-left,
        -- outlined so they read on any picture. Kept well inside the edges:
        -- a CRT's overscan hides more than the margins other icons use.
        local fs = math.floor(h * 0.12)
        local mx, my = math.floor(w * 0.10), math.floor(h * 0.09)
        local yc = my + math.floor(fs / 2)
        ev[#ev + 1] = string.format(
            "{\\an6\\pos(%d,%d)\\fnVCR OSD Mono\\fs%d\\bord%d\\shad0\\1c%s\\3c%s}%s",
            w - mx, yc, fs, math.max(2, math.floor(fs * 0.06)), WHITE, BLACK, channel)
        if channel_name then
            local nfs = math.floor(h * 0.065)
            -- Room up to the number (monospace glyphs ≈ 0.6 em wide).
            local room = w - 2 * mx - #channel * fs * 0.62 - nfs
            local maxc = math.max(4, math.floor(room / (nfs * 0.62)))
            local name = channel_name:upper()
            if #name > maxc then name = name:sub(1, maxc) end
            ev[#ev + 1] = string.format(
                "{\\an4\\pos(%d,%d)\\fnVCR OSD Mono\\fs%d\\bord%d\\shad0\\1c%s\\3c%s}%s",
                mx, yc, nfs, math.max(2, math.floor(nfs * 0.07)), WHITE, BLACK, ass_escape(name))
        end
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


-- ── TV Guide mini guide ─────────────────────────────────────────────────────
-- The TV Guide's Watch screen opens it with Down and drives it entirely:
--   script-message tvguide-mini <json>   show / redraw
--   script-message tvguide-mini-hide     close
-- json: { header, clock, hint, colors: { bg, acc, text, dim },
--         rows: [ { num, name, title, time, sel, watching } ] }
-- A strip at the bottom of the screen, one row per channel, the selected
-- channel highlighted the way the app highlights list rows.

local utils = require "mp.utils"
local mini = mp.create_osd_overlay("ass-events")
mini.z = 10
local mini_data = nil
local mini_t0 = 0        -- when the marquees started (new rows)
local mini_timer = nil
local render_mini

local function hex_color(s, fallback)
    s = tostring(s or ""):gsub("#", "")
    if #s == 8 then s = s:sub(3) end          -- "#AARRGGBB" from Qt
    if #s ~= 6 then s = fallback end
    return ass_color(s)
end

render_mini = function()
    if not mini_data then mini:remove(); return end
    local w, h = mp.get_osd_size()
    if not w or w <= 0 or h <= 0 then return end
    mini.res_x, mini.res_y = w, h

    local F = math.floor
    local d = mini_data
    local c = d.colors or {}
    local BG  = hex_color(c.bg, "0A0094")
    local ACC = hex_color(c.acc, "AECFFF")
    local TXT = hex_color(c.text, "FFFFFF")
    local DIM = hex_color(c.dim, "8480C9")
    local rows = d.rows or {}

    local x0, x1 = F(w * 0.08), F(w * 0.92)
    local fs  = F(h * 0.042)
    local rh  = F(h * 0.072)
    local hh  = F(h * 0.064)
    local fh  = F(h * 0.056)
    local pad = F(w * 0.016)
    local bh  = hh + rh * #rows + fh
    local y0  = F(h * 0.93) - bh
    local ev  = {}

    local function rect(x, y, rw, rhh, col, alpha)
        ev[#ev + 1] = string.format(
            "{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c%s\\1a&H%s&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}",
            F(x), F(y), col, alpha, F(rw), F(rw), F(rhh), F(rhh))
    end
    local function text(an, x, y, size, col, s, clip)
        local cl = ""
        if clip then
            cl = string.format("\\clip(%d,%d,%d,%d)", F(clip[1]), F(clip[2]), F(clip[3]), F(clip[4]))
        end
        ev[#ev + 1] = string.format(
            "{\\an%d\\pos(%d,%d)\\fnVCR OSD Mono\\fs%d\\bord0\\shad0\\1c%s%s}%s",
            an, F(x), F(y), F(size), col, cl, ass_escape(s))
    end

    -- Box, header (title + clock) and a rule under it.
    rect(x0, y0, x1 - x0, bh, BG, "10")
    text(4, x0 + pad, y0 + hh / 2, fs, ACC, d.header or "TV GUIDE")
    text(6, x1 - pad, y0 + hh / 2, fs, TXT, d.clock or "")
    rect(x0 + pad, y0 + hh - 2, x1 - x0 - 2 * pad, 2, DIM, "00")

    -- Columns: number | channel name | what's on | time (right-aligned).
    local colNum   = x0 + pad
    local colName  = colNum + fs * 2.4
    local colTitle = colName + (x1 - x0) * 0.31
    local colTime  = x1 - pad
    local timeW    = fs * 0.6 * 9.5          -- "12:30-1:00"
    -- Text wider than its column scrolls, like the app's marquees: a pause,
    -- scroll to the end, a pause, back to the start. VCR OSD Mono glyphs
    -- are ~0.6 em wide, so the width is known from the length.
    local now = mp.get_time()
    local speed = h * 0.08                   -- pixels per second
    local scrolling = false
    local function cell(x, y, width, col, str)
        str = string.upper(str or "")
        local over = F(#str * fs * 0.6 - width)
        local shift = 0
        if over > 0 then
            scrolling = true
            local run = over / speed
            local t = (now - mini_t0) % (1.5 + run + 1.5 + 0.35)
            if t < 1.5 then shift = 0
            elseif t < 1.5 + run then shift = (t - 1.5) * speed
            elseif t < 3 + run then shift = over
            else shift = over * (1 - (t - 3 - run) / 0.35) end
        end
        text(4, x - shift, y, fs, col, str, { x, y - rh / 2, x + width, y + rh / 2 })
    end

    for i, r in ipairs(rows) do
        local ry = y0 + hh + (i - 1) * rh
        local yc = ry + rh / 2
        local fg, fg2, numc = TXT, DIM, (r.watching and ACC or TXT)
        if r.sel then
            rect(x0 + pad / 2, ry + 2, x1 - x0 - pad, rh - 4, ACC, "00")
            fg, fg2, numc = BG, BG, BG
        end
        text(4, colNum, yc, fs, numc, r.num)
        cell(colName, yc, colTitle - pad - colName, fg, r.name)
        cell(colTitle, yc, colTime - timeW - pad - colTitle, fg2, r.title)
        text(6, colTime, yc, fs, fg2, r.time or "")
    end

    text(4, x0 + pad, y0 + hh + rh * #rows + fh / 2, fs * 0.8, DIM, d.hint or "")

    mini.data = table.concat(ev, "\n")
    mini:update()

    -- Redraw ~20 times a second only while something is scrolling.
    if scrolling and not mini_timer then
        mini_timer = mp.add_periodic_timer(0.05, render_mini)
    elseif not scrolling and mini_timer then
        mini_timer:kill()
        mini_timer = nil
    end
end

mp.register_script_message("tvguide-mini", function(json)
    local d = utils.parse_json(json or "")
    if type(d) ~= "table" then return end
    mini_data = d
    mini_t0 = mp.get_time()
    render_mini()
end)

mp.register_script_message("tvguide-mini-hide", function()
    mini_data = nil
    if mini_timer then mini_timer:kill(); mini_timer = nil end
    mini:remove()
end)

mp.observe_property("osd-dimensions", "native", function() render_mini() end)
