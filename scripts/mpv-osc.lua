local assdraw = require 'mp.assdraw'
local mp_utils = require 'mp.utils'

-- Optional map of external sub-file URL -> friendly track name, written by the app
-- so the OSC can show a real subtitle name instead of mpv's URL-derived title
-- (Jellyfin sidecars are served as "Stream.srt?api_key=..."). Absent for most plays.
local subinfo = {}
do
    local path = mp.get_opt("subinfo-file")
    if path then
        local f = io.open(path, "r")
        if f then
            local parsed = mp_utils.parse_json(f:read("*a") or "")
            f:close()
            if type(parsed) == "table" then subinfo = parsed end
        end
    end
end

local menu_visible = false
local focus_row = 0  -- 0: Seek Bar, 1: Buttons
local focus_btn = 1  -- index into visible left buttons + STOP; varies with track availability
local update_timer = nil
local idle_timer = nil
local skip_active = false

local SEEK_SECONDS = 10
local MENU_TIMEOUT = 5
local POPUP_TIMEOUT = 15   -- longer while a pop-up menu is open

-- Colors (ABGR format for ASS)
local C_WHITE = "&HFFFFFF&"
local C_BLACK = "&H000000&"
local A_OPAQUE = "&H00&"
local A_TRANS  = "&HFF&"
local A_DIM    = "&H99&"  -- 40% opacity for unfocused seek fill

local function get_audio_str()
    -- Transcoded stream: read track info passed explicitly from QML
    local transcode_audio = mp.get_opt("transcode-audio")
    if transcode_audio and transcode_audio ~= "" then
        if transcode_audio == "Off" then return "(NONE)" end
        return (transcode_audio:gsub("_", " ")):upper()
    end

    local id = mp.get_property_number("current-tracks/audio/id", 0)
    if id == 0 then return "(NONE)" end
    local title    = (mp.get_property("current-tracks/audio/title", "") or ""):upper()
    local lang     = (mp.get_property("current-tracks/audio/lang",  "") or ""):upper()
    local codec    = (mp.get_property("current-tracks/audio/codec", "") or ""):upper()
    local channels = mp.get_property_number("current-tracks/audio/audio-channels", 0)
    local rate     = mp.get_property_number("current-tracks/audio/demux-samplerate", 0)
    local parts = {}
    if title    ~= "" then parts[#parts+1] = title end
    if lang     ~= "" then parts[#parts+1] = lang  end
    if codec    ~= "" then parts[#parts+1] = codec end
    if channels  > 0  then parts[#parts+1] = channels .. "CH" end
    if rate      > 0  then parts[#parts+1] = rate .. " HZ" end
    return table.concat(parts, " ")
end

local function get_sub_str()
    -- Burned-in transcode sub: there is no mpv track to read, so the app passes
    -- the selected track's name (spaces as underscores) for display.
    local transcode_sub = mp.get_opt("transcode-sub")
    if transcode_sub and transcode_sub ~= "" then
        if transcode_sub == "Off" then return "(NONE)" end
        return (transcode_sub:gsub("_", " ")):upper()
    end

    local id = mp.get_property_number("current-tracks/sub/id", 0)
    if id == 0 then return "(NONE)" end
    -- External sidecar with an app-provided friendly name (e.g. Jellyfin): use it
    -- instead of mpv's URL-derived title.
    local ext = mp.get_property("current-tracks/sub/external-filename", "") or ""
    if ext ~= "" and subinfo[ext] and subinfo[ext] ~= "" then
        return tostring(subinfo[ext]):upper()
    end
    local title = (mp.get_property("current-tracks/sub/title", "") or ""):upper()
    local lang  = (mp.get_property("current-tracks/sub/lang",  "") or ""):upper()
    local codec = (mp.get_property("current-tracks/sub/codec", "") or ""):upper()
    local parts = {}
    if title ~= "" then parts[#parts+1] = title end
    if lang  ~= "" then parts[#parts+1] = lang  end
    if codec ~= "" then parts[#parts+1] = codec end
    return table.concat(parts, " ")
end

-- Set by the app when the subtitle is burned into the stream and only the module
-- can change it (Jellyfin transcode): mpv has no sub track to cycle, so the
-- SUBTITLE button asks the module to re-request the stream instead.
local sub_cycle   = mp.get_opt("sub-cycle") == "1"
-- Same for audio when the track is baked into the stream (Jellyfin transcode):
-- the AUDIO button asks the module to re-request rather than cycling locally.
local audio_cycle = mp.get_opt("audio-cycle") == "1"
-- 240-MWii: the stream quality (480P, 720P, 1080P, DIRECT...), set by the
-- Jellyfin, Plex and YouTube players. When present a QUALITY button shows it;
-- pressing it opens a pop-up menu of quality-options ("id:LABEL/id:LABEL..."),
-- and picking one asks the module to restart the stream at it ("set-quality").
local quality_label = (mp.get_opt("quality") or ""):gsub("_", " ")
local quality_options = {}
for id, label in (mp.get_opt("quality-options") or ""):gmatch("([^:/]+):([^:/]+)") do
    quality_options[#quality_options + 1] = { id = id, label = label }
end
-- YouTube: SUBTITLE opens a menu of the tracks too (there can be many), and is
-- there even without any, to say so.
local sub_menu = mp.get_opt("sub-menu") == "1"

-- The open pop-up menu, drawn above its button, or nil:
-- { kind (the button's), items = {{ label, current, action }}, sel, top }
local popup = nil

local function open_popup(kind, items)
    local sel = 1
    for i, it in ipairs(items) do
        if it.current then sel = i end
    end
    popup = { kind = kind, items = items, sel = sel, top = 1 }
end

local function open_quality_menu()
    local items = {}
    for _, q in ipairs(quality_options) do
        items[#items + 1] = { label = q.label, current = q.label == quality_label, action = function()
            if q.label ~= quality_label then mp.commandv("script-message", "set-quality", q.id) end
        end }
    end
    if #items > 0 then open_popup("quality", items) end
end

-- "sub-picked" lets the app keep the choice when it restarts the stream.
local function open_sub_menu()
    local cur = mp.get_property_number("sid", 0) or 0
    local items = { { label = "OFF", current = cur == 0, action = function()
        mp.set_property("sid", "no")
        mp.commandv("script-message", "sub-picked", "")
    end } }
    for _, t in ipairs(mp.get_property_native("track-list", {}) or {}) do
        if t.type == "sub" then
            local label = t.title or ""
            if label == "" then label = t.lang or "" end
            if label == "" then label = "TRACK " .. t.id end
            -- yt-dlp's name for captions YouTube made from the audio.
            label = label:gsub("%(Original%)", "(auto)"):gsub("[{}\\]", ""):upper()
            items[#items + 1] = { label = label, current = t.id == cur, action = function()
                mp.set_property_number("sid", t.id)
                mp.commandv("script-message", "sub-picked", t.lang or "")
            end }
        end
    end
    if #items == 1 then items[1].label = "NONE FOR THIS VIDEO" end
    open_popup("sub", items)
end

local btn_actions = {
    function()
        if audio_cycle then
            mp.commandv("script-message", "cycle-audio")
        else
            mp.command("no-osd cycle audio")
        end
    end,
    function()
        if sub_cycle then
            mp.commandv("script-message", "cycle-sub")
        elseif sub_menu then
            open_sub_menu()
        else
            mp.command("no-osd cycle sub")
        end
    end,
    function() mp.command("no-osd cycle-values panscan 0 1") end,
    function() mp.command("quit") end,
    function() mp.command("playlist-prev") end,
    function() mp.command("playlist-next") end,
}

local function has_subtitle_tracks()
    -- Burned-in transcode subs never appear in the track list.
    if sub_cycle then return true end
    local tracks = mp.get_property_native("track-list", {})
    for _, t in ipairs(tracks) do
        if t.type == "sub" then return true end
    end
    return false
end

-- 240-MWii sleep timer. The app owns the timer (MpvController): SLEEP sends
-- "sleep-cycle" (OFF -> 20 -> 40 -> 60 min -> OFF) and the app answers with
-- "sleep-at" (epoch seconds it runs out, 0 = off). A new mpv gets the same value
-- as the sleep-at script-opt, so the countdown carries across episodes.
local sleep_at = tonumber(mp.get_opt("sleep-at") or "0") or 0

local function sleep_label()
    local left = sleep_at - os.time()
    if sleep_at <= 0 or left <= 0 then return "SLEEP" end
    return "SLEEP " .. math.ceil(left / 60)
end

local function has_playlist()
    return (mp.get_property_number("playlist-count", 1) or 1) > 1
end

-- Set by MpvController on decode paths where --panscan blanks the video
-- (Pi 3 overlay path with 1080p Playback ON) — the CROP button would be a no-op.
local hide_crop = mp.get_opt("hide-crop") == "1"

local function build_left_btns(has_sub, has_pl, bar_w)
    local btns = {}
    if skip_active then
        btns[#btns + 1] = {label="SKIP", width=math.floor(bar_w * 0.090625), action=function()
            mp.commandv("script-message", "skip-segment")
        end}
    end
    btns[#btns + 1] = {label="AUDIO", width=math.floor(bar_w * 0.109375), action=btn_actions[1]}
    if has_sub or sub_menu then
        table.insert(btns, {label="SUBTITLE", kind="sub", width=math.floor(bar_w * 0.15625), action=btn_actions[2]})
    end
    if not hide_crop then
        table.insert(btns, {label="CROP", width=math.floor(bar_w * 0.090625), action=btn_actions[3]})
    end
    if quality_label ~= "" then
        table.insert(btns, {label=quality_label, kind="quality", width=math.floor(bar_w * 0.11),
                            action=open_quality_menu})
    end
    if has_pl then
        table.insert(btns, {label="<", width=math.floor(bar_w * 0.055), action=btn_actions[5]})
        table.insert(btns, {label=">", width=math.floor(bar_w * 0.055), action=btn_actions[6]})
    end
    return btns
end

local transcode_offset = tonumber(mp.get_opt("transcode-offset") or "0") or 0

-- Latch duration on the first valid read of each file: when Plex restarts an HLS
-- transcode after rapid seeking, `duration` can spike mid-stream and corrupt the
-- end-time display. Cleared per file so each playlist item latches its own duration.
local stable_duration = nil
mp.observe_property("duration", "number", function(_, value)
    if value and value > 0 and not stable_duration then
        stable_duration = value
    end
end)
mp.register_event("start-file", function() stable_duration = nil end)

local function format_time(seconds)
    if not seconds or seconds < 0 then seconds = 0 end
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    local s = math.floor(seconds % 60)
    if h > 0 then
        return string.format("%d:%02d:%02d", h, m, s)
    else
        return string.format("%d:%02d", m, s)
    end
end

-- Draw a filled rectangle with an optional border.
-- Uses ass:pos() (no \an tag) to match mpv's expected drawing coordinate origin.
local function draw_rect(ass, x, y, w, h, fc, fa, bs, bc)
    ass:new_event()
    ass:pos(x, y)
    ass:append(string.format(
        "{\\bord%d\\3c%s\\3a&H00&\\1c%s\\1a%s\\shad0}",
        bs, bc, fc, fa))
    ass:draw_start()
    ass:rect_cw(0, 0, w, h)
    ass:draw_stop()
end

-- Draw a text label using VCR OSD Mono.
local function draw_text(ass, x, y, anchor, text, fs, fc, fa)
    ass:new_event()
    ass:append(string.format(
        "{\\an%d\\pos(%d,%d)\\fnVCR OSD Mono\\fs%d\\1c%s\\1a%s\\shad0\\bord0}%s",
        anchor, x, y, fs, fc, fa, text))
end

-- Cut text to roughly max_w pixels at font size fs, ending in "...". Cuts on
-- a UTF-8 character boundary so accented/CJK titles don't end in garbage.
local function fit_text(text, max_w, fs)
    local max_chars = math.floor(max_w / (fs * 0.62))
    if max_chars < 4 or #text <= max_chars then return text end
    local cut = max_chars - 3
    while cut > 0 do
        local b = text:byte(cut + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end   -- not a continuation byte
        cut = cut - 1
    end
    return text:sub(1, cut) .. "..."
end

-- The pop-up menu: a box above its button, the selected row filled and the
-- choice in effect marked. Scrolls when there are more rows than fit.
local function draw_popup(ass, x, bottom, min_top, max_right, fs)
    local row_h = math.floor(fs * 1.5)
    local pad   = math.floor(fs * 0.4)
    local rows  = math.max(1, math.min(#popup.items, math.floor((bottom - min_top - pad * 2) / row_h)))
    if popup.sel < popup.top then popup.top = popup.sel end
    if popup.sel > popup.top + rows - 1 then popup.top = popup.sel - rows + 1 end

    local longest = 0
    for _, it in ipairs(popup.items) do longest = math.max(longest, #it.label) end
    local w = math.floor(math.min(max_right * 0.5, fs * 0.62 * (longest + 2) + pad * 4))
    local h = rows * row_h + pad * 2
    x = math.min(x, max_right - w)
    local y = bottom - h
    draw_rect(ass, x, y, w, h, C_BLACK, A_OPAQUE, 2, C_WHITE)
    for r = 0, rows - 1 do
        local i   = popup.top + r
        local it  = popup.items[i]
        local ry  = y + pad + r * row_h
        local sel = i == popup.sel
        if sel then
            draw_rect(ass, x + pad, ry, w - pad * 2, row_h, C_WHITE, A_OPAQUE, 0, C_WHITE)
        end
        local tc = sel and C_BLACK or C_WHITE
        local cy = ry + math.floor(row_h / 2)
        if it.current then draw_text(ass, x + pad * 2, cy, 4, ">", fs, tc, A_OPAQUE) end
        draw_text(ass, x + pad * 2 + math.floor(fs * 1.24), cy, 4,
                  fit_text(it.label, w - pad * 4 - fs * 1.24 + 1, fs), fs, tc, A_OPAQUE)
    end
end

local function draw_menu()
    local ass = assdraw.ass_new()
    local ww, wh = mp.get_osd_size()
    if ww == 0 or wh == 0 then return end

    -- Layout constants
    local fs      = math.floor(wh * 0.0333333)   -- font size
    local lm      = math.floor(ww * 0.12)    -- left margin
    local rm      = math.floor(ww * 0.88)    -- right margin
    local bar_w   = rm - lm
    local border  = 2

    -- Heights derived from fs so they scale consistently with the font
    local bar_h   = math.floor(fs * 2)
    local btn_h   = math.floor(fs * 1.5)
    local btn_gap = math.floor(bar_w * 0.025)

    -- Row y-positions
    local row1_y  = math.floor(wh * 0.7083333)
    local bar_y   = math.floor(wh * 0.74375)
    local btn_y   = math.floor(wh * 0.8333333)

    local has_sub    = has_subtitle_tracks()
    local stop_w     = math.floor(bar_w * 0.090625)
    local sleep_w    = math.floor(bar_w * 0.15625)
    local left_btns  = build_left_btns(has_sub, has_playlist(), bar_w)

    -- ── Track info (top-left) ─────────────────────────────────────
    local info_fs  = math.floor(fs * 1)
    local info_lh  = math.floor(info_fs * 1.5)
    local info_y   = math.floor(wh * 0.125)

    -- 240-MWii: YouTube passes osc-show-title=yes, so the first line names the
    -- video (media-title, forced by the app) instead of the audio track.
    local first_line
    if mp.get_opt("osc-show-title") == "yes" then
        first_line = "TITLE: " .. fit_text((mp.get_property("media-title", "") or ""):upper(),
                                           bar_w - info_fs * 4, info_fs)
    else
        first_line = "AUDIO: " .. get_audio_str()
    end
    draw_text(ass, lm, info_y, 4, first_line, info_fs, C_WHITE, A_OPAQUE)
    local info_line = 1
    if has_sub then
        draw_text(ass, lm, info_y + info_lh, 4, "SUBTITLE: " .. get_sub_str(),  info_fs, C_WHITE, A_OPAQUE)
        info_line = 2
    end
    if quality_label ~= "" then
        draw_text(ass, lm, info_y + info_lh * info_line, 4, "QUALITY: " .. quality_label, info_fs, C_WHITE, A_OPAQUE)
    end

    -- ── Row 1: Time text ──────────────────────────────────────────
    local total    = stable_duration or (mp.get_property_number("duration", 0) or 0)
    local time_pos = math.min(math.max(0, (mp.get_property_number("time-pos", 0) or 0) + transcode_offset), total)
    local percent  = (total > 0) and math.min(100, math.max(0, time_pos / total * 100)) or 0

    draw_text(ass, lm, row1_y, 4, format_time(time_pos), fs, C_WHITE, A_OPAQUE)
    draw_text(ass, rm, row1_y, 6, format_time(total),    fs, C_WHITE, A_OPAQUE)

    -- ── Row 2: Seek bar ───────────────────────────────────────────
    local pad   = 2
    local inset = border + pad

    -- Transparent box with white border
    draw_rect(ass, lm, bar_y, bar_w, bar_h, C_BLACK, A_TRANS, border, C_WHITE)

    -- Progress fill (full opacity when focused, 40% when not)
    local inner_w    = bar_w - 2 * inset
    local fill_w     = math.max(0, math.floor(inner_w * (percent / 100)))
    local fill_alpha = (focus_row == 0) and A_OPAQUE or A_DIM
    if fill_w > 0 then
        draw_rect(ass, lm + inset, bar_y + inset, fill_w, bar_h - 2 * inset,
                  C_WHITE, fill_alpha, 0, C_WHITE)
    end

    -- ── Row 3: Buttons ────────────────────────────────────────────
    -- Left group: [SKIP], AUDIO, [SUBTITLE], [CROP], [< >]
    local sleep_idx = #left_btns + 1
    local stop_idx  = #left_btns + 2
    local bx = lm
    local popup_x = lm
    for i, btn in ipairs(left_btns) do
        local sel    = (focus_row == 1 and focus_btn == i)
        local fill_c = sel and C_WHITE or C_BLACK
        local fill_a = sel and A_OPAQUE or A_TRANS
        local text_c = sel and C_BLACK  or C_WHITE

        draw_rect(ass, bx, btn_y, btn.width, btn_h, fill_c, fill_a, border, C_WHITE)
        draw_text(ass, bx + btn.width / 2, btn_y + btn_h / 2, 5,
                  btn.label, fs, text_c, A_OPAQUE)
        if popup and popup.kind == btn.kind then popup_x = bx end
        bx = bx + btn.width + btn_gap
    end

    -- Right: SLEEP, STOP
    local stop_x  = rm - stop_w
    local sleep_x = stop_x - btn_gap - sleep_w
    local sel    = (focus_row == 1 and focus_btn == stop_idx)
    local fill_c = sel and C_WHITE or C_BLACK
    local fill_a = sel and A_OPAQUE or A_TRANS
    local text_c = sel and C_BLACK  or C_WHITE
    local sleep_sel = (focus_row == 1 and focus_btn == sleep_idx)
    draw_rect(ass, sleep_x, btn_y, sleep_w, btn_h,
              sleep_sel and C_WHITE or C_BLACK, sleep_sel and A_OPAQUE or A_TRANS, border, C_WHITE)
    draw_text(ass, sleep_x + sleep_w / 2, btn_y + btn_h / 2, 5,
              sleep_label(), fs, sleep_sel and C_BLACK or C_WHITE, A_OPAQUE)

    draw_rect(ass, stop_x, btn_y, stop_w, btn_h, fill_c, fill_a, border, C_WHITE)
    draw_text(ass, stop_x + stop_w / 2, btn_y + btn_h / 2, 5,
              "STOP", fs, text_c, A_OPAQUE)

    if popup then
        draw_popup(ass, popup_x, btn_y - math.floor(fs * 0.4), math.floor(wh * 0.28), rm, fs)
    end

    mp.set_osd_ass(ww, wh, ass.text)
end

local function reset_idle_timer()
    if idle_timer then idle_timer:kill() end
    idle_timer = mp.add_timeout(popup and POPUP_TIMEOUT or MENU_TIMEOUT, function()
        if menu_visible then
            menu_visible = false
            popup = nil
            mp.set_osd_ass(0, 0, "")
            if update_timer then update_timer:stop() end
            mp.remove_key_binding("menu-up")
            mp.remove_key_binding("menu-down")
            mp.remove_key_binding("menu-left")
            mp.remove_key_binding("menu-right")
            mp.remove_key_binding("menu-enter")
            mp.remove_key_binding("menu-esc")
            mp.remove_key_binding("menu-bs")
        end
    end)
end

local function update_nav(action)
    reset_idle_timer()

    if popup then
        -- Left / Right move too, so the knob (which sends those) can pick.
        if action == "enter" then
            local it = popup.items[popup.sel]
            popup = nil
            it.action()
        else
            local step = (action == "up" or action == "left") and -1 or 1
            popup.sel = (popup.sel - 1 + step) % #popup.items + 1
        end
        reset_idle_timer()
        draw_menu()
        return
    end

    if action == "up" then
        focus_row = 0
    elseif action == "down" then
        focus_row = 1
    elseif action == "left" then
        if focus_row == 0 then
            mp.command("seek -" .. SEEK_SECONDS)
        else
            local has_sub = has_subtitle_tracks()
            local has_pl  = has_playlist()
            local ww, _   = mp.get_osd_size()
            local bar_w   = math.floor(ww * 0.88) - math.floor(ww * 0.12)
            local total   = #build_left_btns(has_sub, has_pl, bar_w) + 2
            focus_btn = focus_btn > 1 and focus_btn - 1 or total
        end
    elseif action == "right" then
        if focus_row == 0 then
            mp.command("seek " .. SEEK_SECONDS)
        else
            local has_sub = has_subtitle_tracks()
            local has_pl  = has_playlist()
            local ww, _   = mp.get_osd_size()
            local bar_w   = math.floor(ww * 0.88) - math.floor(ww * 0.12)
            local total   = #build_left_btns(has_sub, has_pl, bar_w) + 2
            focus_btn = focus_btn < total and focus_btn + 1 or 1
        end
    elseif action == "enter" and focus_row == 1 then
        local has_sub   = has_subtitle_tracks()
        local has_pl    = has_playlist()
        local ww, wh    = mp.get_osd_size()
        local bar_w     = math.floor(ww * 0.88) - math.floor(ww * 0.12)
        local btns      = build_left_btns(has_sub, has_pl, bar_w)
        local total     = #btns + 2
        local clamped   = math.min(focus_btn, total)
        if clamped <= #btns then
            btns[clamped].action()
        elseif clamped == #btns + 1 then
            mp.commandv("script-message", "sleep-cycle")
        else
            btn_actions[4]()
        end
        if popup then reset_idle_timer() end
    end

    draw_menu()
end

local toggle_menu

-- Back: out of the pop-up menu first, then the controls.
local function menu_back()
    if popup then
        popup = nil
        reset_idle_timer()
        draw_menu()
    else
        toggle_menu()
    end
end

toggle_menu = function()
    if menu_visible then
        menu_visible = false
        popup = nil
        mp.set_osd_ass(0, 0, "")
        if update_timer then update_timer:stop() end
        if idle_timer   then idle_timer:kill()   end
        mp.remove_key_binding("menu-up")
        mp.remove_key_binding("menu-down")
        mp.remove_key_binding("menu-left")
        mp.remove_key_binding("menu-right")
        mp.remove_key_binding("menu-enter")
        mp.remove_key_binding("menu-esc")
        mp.remove_key_binding("menu-bs")
    else
        -- Tell the volume bar (mpv-media-keys.lua) to stand down — the two OSDs
        -- share the same spot and are mutually exclusive.
        mp.commandv("script-message", "240mp-osd-volume-hide")
        menu_visible = true
        focus_row    = 1
        draw_menu()
        update_timer = mp.add_periodic_timer(0.5, draw_menu)
        reset_idle_timer()

        mp.add_forced_key_binding("UP",    "menu-up",    function() update_nav("up")    end, {repeatable = true})
        mp.add_forced_key_binding("DOWN",  "menu-down",  function() update_nav("down")  end, {repeatable = true})
        mp.add_forced_key_binding("LEFT",  "menu-left",  function() update_nav("left")  end, {repeatable = true})
        mp.add_forced_key_binding("RIGHT", "menu-right", function() update_nav("right") end, {repeatable = true})
        mp.add_forced_key_binding("ENTER", "menu-enter", function() update_nav("enter") end)
        mp.add_forced_key_binding("ESC",   "menu-esc",   menu_back)
        mp.add_forced_key_binding("BS",    "menu-bs",    menu_back)
    end
end

-- ── 240-MWii episode list ────────────────────────────────────────────────
-- Down while nothing is on screen opens a list of every episode of the show,
-- sent by the Plex / Jellyfin players as "episode-list" (JSON: current id,
-- show name, items [{id, s, e, t, w}]). Up/Down move, Left/Right jump a
-- season, ENTER plays the chosen episode ("play-episode" <id> back to the
-- app, which quits mpv and plays it like autoplay would), ESC/BS close.
-- Without a list (movies, other modules) Down opens the controls as before.
local ep_items   = {}
local ep_current = ""
local ep_show    = ""
local ep_visible = false
local ep_sel     = 1
local ep_top     = 1
local ep_idle    = nil
local ep_loading = false
local EP_TIMEOUT = 15

local function ep_index_of(id)
    for i, it in ipairs(ep_items) do
        if it.id == id then return i end
    end
    return nil
end

local function ep_label(it)
    local num
    if (it.s or 0) == 0 then
        num = string.format("SP E%02d", it.e or 0)
    else
        num = string.format("S%d E%02d", it.s or 0, it.e or 0)
    end
    return num, ((it.t or ""):upper())
end

local function draw_episodes()
    local ww, wh = mp.get_osd_size()
    if ww == 0 or wh == 0 then return end
    local ass = assdraw.ass_new()

    local fs     = math.floor(wh * 0.0333333)
    local lm     = math.floor(ww * 0.12)
    local rm     = math.floor(ww * 0.88)
    local w      = rm - lm
    local top    = math.floor(wh * 0.10)
    local bottom = math.floor(wh * 0.90)
    local border = 2
    local row_h  = math.floor(fs * 1.6)
    local pad    = math.floor(fs * 0.6)

    -- Backing panel so the list reads over any picture.
    draw_rect(ass, lm, top, w, bottom - top, C_BLACK, "&H30&", border, C_WHITE)

    -- Header: the show's name, and where in the list the selection is.
    local head_y = top + pad + math.floor(row_h / 2)
    local count  = string.format("%d/%d", ep_sel, #ep_items)
    draw_text(ass, rm - pad, head_y, 6, count, fs, C_WHITE, A_OPAQUE)
    local title = ep_show ~= "" and ep_show:upper() or "EPISODES"
    draw_text(ass, lm + pad, head_y, 4,
              fit_text(title, w - pad * 3 - fs * #count, fs), fs, C_WHITE, A_OPAQUE)

    local list_y = top + pad + row_h + math.floor(pad / 2)
    local rows   = math.max(1, math.floor((bottom - pad - list_y) / row_h))

    -- Scroll so the selection stays in view with a row of context.
    if ep_sel < ep_top + 1 then ep_top = ep_sel - 1 end
    if ep_sel > ep_top + rows - 2 then ep_top = ep_sel - rows + 2 end
    ep_top = math.max(1, math.min(ep_top, #ep_items - rows + 1))

    local num_w  = math.floor(fs * 0.62 * 8)
    local tag_w  = math.floor(fs * 0.62 * 8)
    for r = 0, rows - 1 do
        local i  = ep_top + r
        local it = ep_items[i]
        if not it then break end
        local y   = list_y + r * row_h
        local sel = (i == ep_sel)
        if sel then
            draw_rect(ass, lm + pad, y, w - pad * 2, row_h - 2, C_WHITE, A_OPAQUE, 0, C_WHITE)
        end
        local tc  = sel and C_BLACK or C_WHITE
        -- Watched episodes are dimmed (except the highlighted row).
        local ta  = (it.w and not sel) and A_DIM or A_OPAQUE
        local cy  = y + math.floor(row_h / 2)
        local num, name = ep_label(it)
        draw_text(ass, lm + pad * 2, cy, 4, num, fs, tc, ta)
        local tag = ""
        if it.id == ep_current then
            tag = "PLAYING"
        elseif sel and ep_loading then
            tag = "LOADING"
        end
        local name_w = w - pad * 4 - num_w - (tag ~= "" and tag_w or 0)
        draw_text(ass, lm + pad * 2 + num_w, cy, 4, fit_text(name, name_w, fs), fs, tc, ta)
        if tag ~= "" then
            draw_text(ass, rm - pad * 2, cy, 6, tag, fs, tc, A_OPAQUE)
        end
    end

    mp.set_osd_ass(ww, wh, ass.text)
end

local close_episodes

local function ep_reset_idle()
    if ep_idle then ep_idle:kill() end
    ep_idle = mp.add_timeout(EP_TIMEOUT, function()
        if ep_visible and not ep_loading then close_episodes() end
    end)
end

local function ep_move(delta)
    if #ep_items == 0 or ep_loading then return end
    ep_sel = math.max(1, math.min(#ep_items, ep_sel + delta))
    ep_reset_idle()
    draw_episodes()
end

-- Left/Right: first episode of the previous / next season.
local function ep_season(dir)
    if #ep_items == 0 or ep_loading then return end
    local cur = ep_items[ep_sel].s
    local i = ep_sel
    if dir > 0 then
        while i < #ep_items and ep_items[i].s == cur do i = i + 1 end
    else
        -- Back to the start of this season, or of the one before it when
        -- already there.
        while i > 1 and ep_items[i - 1].s == cur do i = i - 1 end
        if i == ep_sel and i > 1 then
            local prev = ep_items[i - 1].s
            i = i - 1
            while i > 1 and ep_items[i - 1].s == prev do i = i - 1 end
        end
    end
    ep_sel = i
    ep_reset_idle()
    draw_episodes()
end

local function ep_choose()
    local it = ep_items[ep_sel]
    if not it or ep_loading then return end
    if it.id == ep_current then close_episodes() return end
    ep_loading = true
    if ep_idle then ep_idle:kill() end
    draw_episodes()
    mp.commandv("script-message", "play-episode", it.id)
end

close_episodes = function()
    if not ep_visible then return end
    ep_visible = false
    ep_loading = false
    if ep_idle then ep_idle:kill() end
    mp.set_osd_ass(0, 0, "")
    for _, n in ipairs({"ep-up", "ep-down", "ep-left", "ep-right", "ep-enter", "ep-esc", "ep-bs"}) do
        mp.remove_key_binding(n)
    end
end

local function open_episodes()
    if menu_visible then toggle_menu() end
    mp.commandv("script-message", "240mp-osd-volume-hide")
    ep_visible = true
    ep_loading = false
    ep_sel = ep_index_of(ep_current) or 1
    ep_top = 1
    mp.add_forced_key_binding("UP",    "ep-up",    function() ep_move(-1) end, {repeatable = true})
    mp.add_forced_key_binding("DOWN",  "ep-down",  function() ep_move(1)  end, {repeatable = true})
    mp.add_forced_key_binding("LEFT",  "ep-left",  function() ep_season(-1) end)
    mp.add_forced_key_binding("RIGHT", "ep-right", function() ep_season(1)  end)
    mp.add_forced_key_binding("ENTER", "ep-enter", ep_choose)
    mp.add_forced_key_binding("ESC",   "ep-esc",   close_episodes)
    mp.add_forced_key_binding("BS",    "ep-bs",    close_episodes)
    ep_reset_idle()
    draw_episodes()
end

mp.register_script_message("episode-list", function(json)
    local parsed = mp_utils.parse_json(json or "")
    if type(parsed) ~= "table" or type(parsed.items) ~= "table" then return end
    ep_items   = parsed.items
    ep_current = tostring(parsed.current or "")
    ep_show    = tostring(parsed.show or "")
    if ep_visible then draw_episodes() end
end)

-- Down with nothing on screen: the episode list when there is one, else the
-- controls (the old behaviour). Up always opens the controls.
local function open_down()
    if #ep_items > 0 then open_episodes() else toggle_menu() end
end

-- The volume bar (mpv-media-keys.lua) broadcasts this when it appears; close the
-- menu so the two OSDs never overlap. toggle_menu() runs the full teardown.
mp.register_script_message("240mp-osd-menu-hide", function()
    if menu_visible then toggle_menu() end
    if ep_visible and not ep_loading then close_episodes() end
end)

-- mpv-media-keys.lua broadcasts this on seek / chapter changes so the nav menu
-- pops up to show the new position. Open it if closed; otherwise just redraw
-- and restart the auto-hide timer.
mp.register_script_message("240mp-osd-menu-show", function()
    -- A seek while the episode list is open leaves the list up.
    if ep_visible then return end
    if menu_visible then
        reset_idle_timer()
        draw_menu()
    else
        toggle_menu()
    end
end)

-- Forced bindings so UP/DOWN take priority over mpv's default seek bindings
-- on desktop (macOS/Linux with native keyboard input).
mp.add_forced_key_binding("UP",   "open_menu_up",   toggle_menu)
mp.add_forced_key_binding("DOWN", "open_menu_down", open_down)

-- ESC / BS quit when the menu is not visible. When the menu opens it adds
-- forced bindings for these keys that take priority automatically; when it
-- closes those forced bindings are removed and these become active again.
mp.add_key_binding("ESC", "bg-esc", function() mp.command("quit") end)
mp.add_key_binding("BS",  "bg-bs",  function() mp.command("quit") end)

mp.register_script_message("sleep-at", function(at)
    sleep_at = tonumber(at) or 0
    if menu_visible then draw_menu() end
end)

mp.register_script_message("skip-overlay-state", function(state)
    skip_active = (state == "1")
    -- Land focus on SKIP (first button) so ENTER skips immediately —
    -- focus_btn otherwise persists from the last menu interaction.
    if skip_active then focus_btn = 1; focus_row = 1 end
end)
