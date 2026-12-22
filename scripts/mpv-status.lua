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

-- TV Guide (script-opt tvguide=1): live TV, so no LOADING, play or pause
-- icons (it never pauses); a program just cuts in. BUFFERING still shows
-- for a stall mid-program. A channel change shows the channel number over
-- black until the picture arrives.
local tvguide = mp.get_opt("tvguide") == "1"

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
    if tvguide then
        busy = not state.loading and (state.cache or state.slow_seek)
        state.show_play = false
    end
    local paused = state.pause and not tvguide
    if not state.channel and not busy and not paused and not state.show_play then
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
            "{\\an6\\pos(%d,%d)\\q2\\fnVCR OSD Mono\\fs%d\\bord%d\\shad0\\1c%s\\3c%s}%s",
            w - mx, yc, fs, math.max(2, math.floor(fs * 0.06)), WHITE, BLACK, channel)
        if channel_name then
            local nfs = math.floor(h * 0.065)
            -- Room up to the number (monospace glyphs ≈ 0.6 em wide).
            local room = w - 2 * mx - #channel * fs * 0.62 - nfs
            local maxc = math.max(4, math.floor(room / (nfs * 0.62)))
            local name = channel_name:upper()
            if #name > maxc then name = name:sub(1, maxc) end
            ev[#ev + 1] = string.format(
                "{\\an4\\pos(%d,%d)\\q2\\fnVCR OSD Mono\\fs%d\\bord%d\\shad0\\1c%s\\3c%s}%s",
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
    elseif paused then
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
    if tvguide then return end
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
-- json: { slots: [3 column times], hint,
--         colors: { bg, acc, text, sec, dim },
--         rows: [ { num, name, sel, watching,
--                   cells: [ { l, r, title, subtitle, airing } ] } ] }
--   (l / r: where a program starts / ends across the 90 minutes, 0..1)
-- Drawn like three rows of the guide's own grid: a clock cell and three
-- half-hour columns on top, then a channel cell and program cells per row.
-- Show titles stay still (cut to fit); an episode title too long for its
-- cell scrolls in a loop (four spaces, then the start again).

local utils = require "mp.utils"
local mini = mp.create_osd_overlay("ass-events")
mini.z = 10
local mini_data = nil
local mini_t0 = 0         -- when the marquees started (new rows)
local mini_timer = nil
local mini_timer_iv = 0
local render_mini

local function hex_color(s, fallback)
    s = tostring(s or ""):gsub("#", "")
    if #s == 8 then s = s:sub(3) end          -- "#AARRGGBB" from Qt
    if #s ~= 6 then s = fallback end
    return ass_color(s)
end

local function set_timer(iv)
    if iv == mini_timer_iv then return end
    if mini_timer then mini_timer:kill(); mini_timer = nil end
    mini_timer_iv = iv
    if iv > 0 then mini_timer = mp.add_periodic_timer(iv, render_mini) end
end

render_mini = function()
    if not mini_data then mini:remove(); set_timer(0); return end
    local w, h = mp.get_osd_size()
    if not w or w <= 0 or h <= 0 then return end
    mini.res_x, mini.res_y = w, h

    local F = math.floor
    local d = mini_data
    local c = d.colors or {}
    local BG  = hex_color(c.bg, "0A0094")
    local ACC = hex_color(c.acc, "AECFFF")
    local TXT = hex_color(c.text, "FFFFFF")
    local SEC = hex_color(c.sec, "C2BFE4")
    local DIM = hex_color(c.dim, "8480C9")
    local rows = d.rows or {}
    local slots = d.slots or {}

    -- The guide's proportions (Guide.qml), with shorter rows.
    local x0    = w * 0.08
    local gridW = w * 0.84
    local chW   = gridW * 0.2
    local progW = gridW - chW
    local hh    = h * 0.06
    local rh    = h * 0.095
    local fh    = h * 0.05
    local line  = math.max(1, F(h * 0.003))
    local thick = math.max(2, F(h * 0.007))
    local y0    = h * 0.93 - (hh + rh * #rows + fh)
    local now   = mp.get_time()
    local speed = h * 0.08                    -- pixels per second
    local scrolling = false
    local ev = {}

    local function rect(x, y, rw, rhh, col, alpha)
        if rw < 1 or rhh < 1 then return end
        ev[#ev + 1] = string.format(
            "{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c%s\\1a&H%s&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}",
            F(x), F(y), col, alpha or "00", F(rw), F(rw), F(rhh), F(rhh))
    end
    local function outline(x, y, rw, rhh, col, b)       -- a border, drawn inside
        rect(x, y, rw, b, col); rect(x, y + rhh - b, rw, b, col)
        rect(x, y, b, rhh, col); rect(x + rw - b, y, b, rhh, col)
    end
    local function text(an, x, y, size, col, body, clip)
        local cl = ""
        if clip then
            cl = string.format("\\clip(%d,%d,%d,%d)", F(clip[1]), F(clip[2]), F(clip[3]), F(clip[4]))
        end
        ev[#ev + 1] = string.format(
            "{\\an%d\\pos(%d,%d)\\q2\\fnVCR OSD Mono\\fs%d\\bord0\\shad0\\1c%s%s}%s",
            an, F(x), F(y), F(size), col, cl, body)
    end
    -- One line in a box of `width` from x (top at y): still if it fits
    -- (left or centred), else looping. VCR OSD Mono glyphs are ~0.6 em.
    local function line_in(x, y, width, size, col, str, centre, cy0, cy1, still)
        str = string.upper(str or "")
        if str == "" or width < 4 then return end
        local cw = size * 0.6
        local tw = #str * cw
        local clip = { x, cy0, x + width, cy1 }
        if still and tw > width then                -- whole characters that fit
            str = str:sub(1, math.max(1, F(width / cw)))
            tw = width
        end
        if tw <= width then
            if centre then x = x + (width - tw) / 2 end
            text(7, x, y, size, col, ass_escape(str), clip)
            return
        end
        scrolling = true
        local lap = (#str + 4) * cw
        local t = (now - mini_t0) % (1.5 + lap / speed)
        local shift = t < 1.5 and 0 or (t - 1.5) * speed
        local body = ass_escape(str) .. "\\h\\h\\h\\h" .. ass_escape(str)
        text(7, x - shift, y, size, col, body, clip)
    end

    -- Backing (the guide's own background), then the header row.
    rect(x0, y0, gridW, hh + rh * #rows + fh, BG, "08")
    rect(x0, y0, chW, hh, ACC)
    text(5, x0 + chW / 2, y0 + hh / 2, h * 0.032, BG, (os.date("%I:%M:%S"):gsub("^0", "")))
    for k = 0, 2 do
        local sx = x0 + chW + k * progW / 3
        outline(sx, y0, progW / 3, hh, DIM, line)
        text(5, sx + progW / 6, y0 + hh / 2, h * 0.032, TXT, ass_escape(slots[k + 1] or ""))
    end

    for i, r in ipairs(rows) do
        local ry = y0 + hh + (i - 1) * rh
        local lit = r.sel

        -- Channel cell: number, name under it.
        if lit then rect(x0, ry, chW, rh, ACC) else outline(x0, ry, chW, rh, DIM, line) end
        local nfs, cfs = h * 0.035, h * 0.024
        local top = ry + (rh - nfs - cfs * 1.1) / 2
        text(8, x0 + chW / 2, top, nfs, lit and BG or (r.watching and ACC or TXT), ass_escape(r.num))
        line_in(x0 + chW * 0.05, top + nfs, chW * 0.9, cfs, lit and BG or SEC, r.name, true, ry, ry + rh)

        -- Program cells.
        for _, p in ipairs(r.cells or {}) do
            local px = x0 + chW + (p.l or 0) * progW
            local pw = ((p.r or 0) - (p.l or 0)) * progW
            if pw >= 2 then
                if lit and p.airing then
                    outline(px, ry, pw, rh, ACC, thick)
                else
                    outline(px, ry, pw, rh, DIM, line)
                end
                local m = h * 0.01
                local tfs, sfs = h * 0.03, h * 0.022
                line_in(px + m, ry + m, pw - 2 * m, tfs, TXT, p.title, false, ry, ry + rh, true)
                line_in(px + m, ry + m + tfs * 1.15, pw - 2 * m, sfs, SEC, p.subtitle, false, ry, ry + rh)
            end
        end
    end

    text(4, x0, y0 + hh + rh * #rows + fh / 2, h * 0.0333, DIM, ass_escape(d.hint or ""))

    mini.data = table.concat(ev, "\n")
    mini:update()

    -- Redraw ~20 times a second while something scrolls, else for the clock.
    set_timer(scrolling and 0.05 or 0.5)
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
    set_timer(0)
    mini:remove()
end)

mp.observe_property("osd-dimensions", "native", function() render_mini() end)

-- ── TV Guide program info card ──────────────────────────────────────────────
-- Up while watching (Watch.qml) opens it; it replaces the player controls,
-- since live TV can't be paused, seeked or stopped. Driven by Watch.qml:
--   script-message tvguide-info <json>   show / redraw
--   script-message tvguide-info-hide     close
--   script-message tvguide-info-key left|right|enter   move along / press
--                                        the buttons (wrapping round)
--   script-message tvguide-info-key knob-left|knob-right   the knob: the
--                                        same, but a turn past either end
--                                        closes the card and tells the app
--                                        (script-message tvguide-info-closed)
-- While the QUALITY menu is open the keys move in it instead (up / down / back
-- too); "tvguide-info-menu 1|0" tells the app when that is. A pick is sent as
-- "set-quality <id>".
-- json: { num, name, title, subtitle, start, end (epoch ms), next, nextTime,
--         crop (bool: CROP available), quality (Jellyfin stream quality, e.g.
--         "480P", or "" for none), qualities ([{ id, label }], the pop-up menu
--         QUALITY opens), hint, colors: { bg, acc, text, sec, dim } }
-- A panel at the bottom: channel, then the program's title and episode,
-- its time slot with a bar for how far into it we are, what's on next, the
-- current audio / subtitle tracks, and the buttons: AUDIO, SUBTITLE (when
-- there are subtitles), CROP (where it works) and SLEEP. SLEEP asks the app
-- to step its sleep timer (OFF, 20, 40, 60 min), as the player's own does.
local info = mp.create_osd_overlay("ass-events")
info.z = 9
local info_data = nil
local info_timer = nil
local info_focus = 1
local info_menu = nil      -- QUALITY menu: the selected row, or nil when closed
local sleep_at = tonumber(mp.get_opt("sleep-at") or "0") or 0

local function track_str(kind)
    local id = mp.get_property_number("current-tracks/" .. kind .. "/id", 0)
    if not id or id == 0 then return "(NONE)" end
    local parts = {}
    for _, p in ipairs({ "title", "lang", "codec" }) do
        local v = mp.get_property("current-tracks/" .. kind .. "/" .. p, "") or ""
        if v ~= "" then parts[#parts + 1] = v:upper() end
    end
    if kind == "audio" then
        local ch = mp.get_property_number("current-tracks/audio/audio-channels", 0) or 0
        if ch > 0 then parts[#parts + 1] = ch .. "CH" end
    end
    return #parts > 0 and table.concat(parts, " ") or ("#" .. id)
end

local function has_subs()
    for _, t in ipairs(mp.get_property_native("track-list", {}) or {}) do
        if t.type == "sub" then return true end
    end
    return false
end

local function sleep_label()
    local left = sleep_at - os.time()
    if sleep_at <= 0 or left <= 0 then return "SLEEP" end
    return "SLEEP " .. math.ceil(left / 60)
end

local function set_info_menu(sel)
    if (sel ~= nil) ~= (info_menu ~= nil) then
        mp.commandv("script-message", "tvguide-info-menu", sel and "1" or "0")
    end
    info_menu = sel
end

local function open_quality_menu()
    local sel = 1
    for i, q in ipairs(info_data.qualities or {}) do
        if q.label == info_data.quality then sel = i end
    end
    if #(info_data.qualities or {}) > 0 then set_info_menu(sel) end
end

-- The card's buttons, in order: { label, action }.
local function info_buttons()
    local b = {
        { label = "AUDIO", action = function() mp.command("no-osd cycle audio") end },
    }
    if has_subs() then
        b[#b + 1] = { label = "SUBTITLE", action = function() mp.command("no-osd cycle sub") end }
    end
    if info_data and info_data.crop then
        b[#b + 1] = { label = "CROP", action = function() mp.command("no-osd cycle-values panscan 0 1") end }
    end
    -- 240-MWii: a Jellyfin program's stream quality. Picking another in its
    -- menu makes the app retune (the card closes with the old player).
    if info_data and (info_data.quality or "") ~= "" then
        b[#b + 1] = { label = info_data.quality, menu = true, action = open_quality_menu }
    end
    b[#b + 1] = { label = sleep_label(), action = function() mp.commandv("script-message", "sleep-cycle") end }
    return b
end

local function render_info()
    if not info_data then info:remove(); return end
    local w, h = mp.get_osd_size()
    if not w or w <= 0 or h <= 0 then return end
    info.res_x, info.res_y = w, h
    local F = math.floor
    local d = info_data
    local c = d.colors or {}
    local BG  = hex_color(c.bg, "0A0094")
    local ACC = hex_color(c.acc, "AECFFF")
    local TXT = hex_color(c.text, "FFFFFF")
    local SEC = hex_color(c.sec, "C2BFE4")
    local DIM = hex_color(c.dim, "8480C9")
    local ev = {}
    local function rect(x, y, rw, rhh, col, alpha)
        if rw < 1 or rhh < 1 then return end
        ev[#ev + 1] = string.format(
            "{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c%s\\1a&H%s&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}",
            F(x), F(y), col, alpha or "00", F(rw), F(rw), F(rhh), F(rhh))
    end
    local function outline(x, y, rw, rhh, col, b)
        rect(x, y, rw, b, col); rect(x, y + rhh - b, rw, b, col)
        rect(x, y, b, rhh, col); rect(x + rw - b, y, b, rhh, col)
    end
    local function text(an, x, y, size, col, body)
        ev[#ev + 1] = string.format(
            "{\\an%d\\pos(%d,%d)\\q2\\fnVCR OSD Mono\\fs%d\\bord0\\shad0\\1c%s}%s",
            an, F(x), F(y), F(size), col, body)
    end
    -- Cut to the width (VCR OSD Mono glyphs ≈ 0.6 em).
    local function fit(str, width, size)
        str = string.upper(str or "")
        local maxc = math.max(1, F(width / (size * 0.6)))
        if #str > maxc then str = str:sub(1, math.max(1, maxc - 3)) .. "..." end
        return ass_escape(str)
    end

    local x0, pw = w * 0.08, w * 0.84
    local pad = h * 0.025
    local line = math.max(1, F(h * 0.003))
    local thick = math.max(2, F(h * 0.006))
    local hfs, tfs, sfs, nfs = h * 0.034, h * 0.05, h * 0.034, h * 0.03
    local barH = h * 0.03
    local btnH = h * 0.065
    local ph = pad * 2 + hfs * 1.6 + tfs * 1.3 + sfs * 1.4 + barH + nfs * 3.8 + btnH + h * 0.05
    local y0 = h * 0.93 - ph
    local inner = pw - 2 * pad

    rect(x0, y0, pw, ph, BG, "08")
    outline(x0, y0, pw, ph, DIM, line)
    local y = y0 + pad

    -- Header: channel number + name, clock on the right.
    text(7, x0 + pad, y, hfs, ACC, fit((d.num or "") .. "  " .. (d.name or ""), inner * 0.7, hfs))
    text(9, x0 + pw - pad, y, hfs, TXT, (os.date("%I:%M %p"):gsub("^0", "")))
    y = y + hfs * 1.6

    text(7, x0 + pad, y, tfs, TXT, fit(d.title, inner, tfs))
    y = y + tfs * 1.3
    if (d.subtitle or "") ~= "" then
        text(7, x0 + pad, y, sfs, SEC, fit(d.subtitle, inner, sfs))
    end
    y = y + sfs * 1.4

    -- Time slot and progress through it.
    local now = os.time() * 1000
    local s0, s1 = tonumber(d.start) or 0, tonumber(d["end"]) or 0
    local frac = (s1 > s0) and math.max(0, math.min(1, (now - s0) / (s1 - s0))) or 0
    local function hm(ms) return (os.date("%I:%M %p", F(ms / 1000)):gsub("^0", "")) end
    local slot = (s1 > s0) and (hm(s0) .. " - " .. hm(s1)) or ""
    local slotW = (#slot + 1) * nfs * 0.6
    text(4, x0 + pad, y + barH / 2, nfs, SEC, ass_escape(slot))
    local bx, bw = x0 + pad + slotW + pad, inner - slotW - pad
    if s1 > s0 and bw > 10 then
        outline(bx, y, bw, barH, DIM, line)
        rect(bx + line * 2, y + line * 2, (bw - line * 4) * frac, barH - line * 4, ACC)
        local left = math.max(0, math.ceil((s1 - now) / 60000))
        text(6, bx + bw, y + barH + nfs * 0.9, nfs, DIM, left .. " MIN LEFT")
    end
    y = y + barH + nfs * 2.2 - nfs

    if (d.next or "") ~= "" then
        text(7, x0 + pad, y, nfs, SEC,
             fit("NEXT  " .. (d.nextTime or "") .. "  " .. d.next, inner * 0.7, nfs))
    end
    y = y + nfs * 1.6

    -- Current tracks, then the buttons (the focused one filled).
    local tracks = "AUDIO: " .. track_str("audio")
    if has_subs() then tracks = tracks .. "   SUB: " .. track_str("sub") end
    if (d.quality or "") ~= "" then tracks = tracks .. "   QUALITY: " .. d.quality end
    text(7, x0 + pad, y, nfs, DIM, fit(tracks, inner, nfs))
    y = y + nfs * 1.6

    local btns = info_buttons()
    if info_focus > #btns then info_focus = #btns end
    if info_focus < 1 then info_focus = 1 end
    local bx = x0 + pad
    local menuX = bx
    for i, b in ipairs(btns) do
        local bw = nfs * 0.6 * (#b.label + 2)
        if i == info_focus then
            rect(bx, y, bw, btnH, TXT)
        else
            outline(bx, y, bw, btnH, TXT, thick)
        end
        text(5, bx + bw / 2, y + btnH / 2, nfs, i == info_focus and BG or TXT, ass_escape(b.label))
        if b.menu then menuX = bx end
        bx = bx + bw + pad
    end
    text(6, x0 + pw - pad, y + btnH / 2, nfs, DIM, fit(d.hint or "", math.max(10, x0 + pw - pad - bx), nfs))

    -- The QUALITY menu, above its button: the selected row filled, the
    -- quality in effect marked.
    if info_menu then
        local rows, longest = d.qualities or {}, 0
        for _, q in ipairs(rows) do longest = math.max(longest, #q.label) end
        local rowH, mp_ = nfs * 1.6, nfs * 0.4
        local mw = nfs * 0.6 * (longest + 3) + mp_ * 2
        local mh = #rows * rowH + mp_ * 2
        local my = y - mp_ - mh
        rect(menuX, my, mw, mh, BG)
        outline(menuX, my, mw, mh, TXT, thick)
        for i, q in ipairs(rows) do
            local ry = my + mp_ + (i - 1) * rowH
            local col = i == info_menu and BG or TXT
            if i == info_menu then rect(menuX + mp_, ry, mw - mp_ * 2, rowH, TXT) end
            text(4, menuX + mp_ * 2, ry + rowH / 2, nfs, col,
                 (q.label == d.quality and "> " or "\\h\\h") .. ass_escape(q.label))
        end
    end

    info.data = table.concat(ev, "\n")
    info:update()
end

mp.register_script_message("tvguide-info", function(json)
    local d = utils.parse_json(json or "")
    if type(d) ~= "table" then return end
    if not info_data then info_focus = 1 end   -- a fresh card starts on AUDIO
    info_data = d
    render_info()
    if not info_timer then info_timer = mp.add_periodic_timer(1, render_info) end
end)

mp.register_script_message("tvguide-info-hide", function()
    info_data = nil
    set_info_menu(nil)
    if info_timer then info_timer:kill(); info_timer = nil end
    info:remove()
end)

mp.register_script_message("tvguide-info-key", function(key)
    if not info_data then return end
    if info_menu then
        local rows = info_data.qualities or {}
        if key == "enter" then
            local q = rows[info_menu]
            set_info_menu(nil)
            if q and q.label ~= info_data.quality then
                mp.commandv("script-message", "set-quality", q.id)
            end
        elseif key == "back" then
            set_info_menu(nil)
        elseif #rows > 0 then
            local back = key == "up" or key == "left" or key == "knob-left"
            set_info_menu((info_menu - 1 + (back and -1 or 1)) % #rows + 1)
        end
        render_info()
        return
    end
    local btns = info_buttons()
    if key == "knob-left" or key == "knob-right" then
        local to = info_focus + (key == "knob-right" and 1 or -1)
        if to < 1 or to > #btns then
            info_data = nil
            if info_timer then info_timer:kill(); info_timer = nil end
            info:remove()
            mp.commandv("script-message", "tvguide-info-closed")
            return
        end
        info_focus = to
    elseif key == "left" then
        info_focus = info_focus > 1 and info_focus - 1 or #btns
    elseif key == "right" then
        info_focus = info_focus < #btns and info_focus + 1 or 1
    elseif key == "enter" then
        local b = btns[math.min(math.max(info_focus, 1), #btns)]
        if b then b.action() end
        -- Track and sleep labels change a moment later.
        mp.add_timeout(0.15, render_info)
    end
    render_info()
end)

-- The app's answer to sleep-cycle (epoch seconds it runs out, 0 = off).
mp.register_script_message("sleep-at", function(at)
    sleep_at = tonumber(at) or 0
    render_info()
end)

mp.observe_property("osd-dimensions", "native", function() render_info() end)
