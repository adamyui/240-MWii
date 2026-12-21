-- Screen saver for 240-MP: bounces the 240-MP logo across a solid black
-- background when the video has been paused longer than the configured timeout.
--
-- Loaded by --script= only when screensaver_timeout != "OFF".
-- Uses the same ASS-overlay technique as mpv-media-keys.lua's volume bar.
-- Dismiss keys are consumed, matching the app-shell overlay: the first press
-- only wakes the screen saver, the next press acts normally.

local assdraw = require("mp.assdraw")

-- Raw script-opts key (same convention as mpv-osc.lua's transcode-offset);
-- mp.options.read_options would instead expect a "screensaver-" prefix.
local timeout_sec = tonumber(mp.get_opt("screensaver_timeout") or "60") or 60
local SPEED = 2          -- pixels per 1/60 s (moves by elapsed time, not per tick)
local MAX_STEP = 0.1     -- longest gap (s) one frame catches up, so a stall doesn't jump
-- Logo sizes as a share of the screen width, the same as the menu's screen
-- saver (Main.qml): the tape 5%, the TV twice that.
local TAPE_WIDTH, TV_WIDTH = 0.05, 0.10

-- Screen Saver Style COLOR: '/'-separated RRGGBB list (every theme's text
-- color, from MpvController::screensaverColors). Empty = classic white logo.
-- Like Main.qml: the first logo is randomly the tape or the TV Guide TV, and
-- after SPLIT_SEC the other one splits off it (one of each); each jumps to the
-- next color whenever it hits an edge.
local SPLIT_SEC = 20.0
local MAX_LOGOS = 2
local COLORS = {}
for hex in string.gmatch(mp.get_opt("screensaver_colors") or "", "[^/]+") do
    if hex:match("^%x%x%x%x%x%x$") then
        COLORS[#COLORS + 1] = {
            tonumber(hex:sub(1, 2), 16),
            tonumber(hex:sub(3, 4), 16),
            tonumber(hex:sub(5, 6), 16),
        }
    end
end
local start_t = 0   -- activation time, for the splits

-- A logo's color (its palette index ci) as an ASS &HBBGGRR& value.
local function logo_color(l)
    if #COLORS == 0 then return "FFFFFF" end
    local c = COLORS[l.ci]
    return string.format("%02X%02X%02X", c[3], c[2], c[1])
end

-- ─── logo ─────────────────────────────────────────────────────────────────────
-- Vector copy of assets/images/logo.svg (44x24 units, straight segments only,
-- filled white) so the mpv screen saver bounces the same mark as the QML one.
-- Subpath windings alternate, so the mask cutout and the shape inside it render
-- as hole / fill under both the even-odd and nonzero fill rules.
local LOGO_UNITS_W, LOGO_UNITS_H = 44, 24
local LOGO_SUBPATHS = {
    { 44,0, 44,24, 0,24, 0,0 },
    { 8,15.5, 8,17.5, 10,17.5, 10,19.5, 34,19.5, 34,17.5, 36,17.5, 36,15.5,
      38,15.5, 38,8.5, 36,8.5, 36,6.5, 34,6.5, 34,4.5, 28,4.5, 28,6.5,
      26,6.5, 26,8.5, 24,8.5, 24,15.5, 26,15.5, 26,17.5, 18,17.5, 18,15.5,
      20,15.5, 20,8.5, 18,8.5, 18,6.5, 16,6.5, 16,4.5, 10,4.5, 10,6.5,
      8,6.5, 8,8.5, 6,8.5, 6,15.5 },
    { 27,13.535, 26,13.535, 26,10.035, 27,10.035, 27,9.035, 28,9.035,
      28,8.035, 29,8.035, 29,7.035, 33,7.035, 33,8.035, 34,8.035,
      34,9.035, 35,9.035, 35,10.035, 36,10.035, 36,13.535, 35,13.535,
      35,14.536, 34,14.536, 34,15.535, 33,15.535, 33,16.535, 29,16.535,
      29,15.535, 28,15.535, 28,14.536, 27,14.536 },
}

-- Vector copy of modules/tv_guide/assets/images/logo.svg (22x20 units): body
-- and solid parts wind one way, the holes (screen, knobs, grille) the other.
local TV_UNITS_W, TV_UNITS_H = 22, 20
local TV_SUBPATHS = {
    { 1,4, 21,4, 21,5, 22,5, 22,17, 21,17, 21,18, 1,18, 1,17, 0,17, 0,5, 1,5 },
    { 3,7, 2,7, 2,15, 3,15, 3,16, 15,16, 15,15, 16,15, 16,7, 15,7, 15,6, 3,6 },
    { 18,9, 20,9, 20,7, 18,7 },
    { 18,12, 20,12, 20,10, 18,10 },
    { 17,15, 21,15, 21,14, 17,14 },
    { 17,17, 21,17, 21,16, 17,16 },
    { 7,0, 8,0, 8,1, 7,1 },
    { 8,1, 9,1, 9,2, 8,2 },
    { 9,2, 10,2, 10,3, 9,3 },
    { 10,3, 12,3, 12,4, 10,4 },
    { 14,0, 15,0, 15,1, 14,1 },
    { 13,1, 14,1, 14,2, 13,2 },
    { 12,2, 13,2, 13,3, 12,3 },
    { 3,18, 6,18, 6,20, 3,20 },
    { 16,18, 19,18, 19,20, 16,20 },
}

-- Build the ASS drawing string at a pixel scale, origin 0,0 (\pos moves it)
local function logo_drawing(subpaths, scale)
    local parts = {}
    for _, sp in ipairs(subpaths) do
        for i = 1, #sp, 2 do
            parts[#parts + 1] = string.format("%s%.1f %.1f",
                i == 1 and "m " or "l ", sp[i] * scale, sp[i + 1] * scale)
        end
    end
    return table.concat(parts, " ")
end

-- ─── state ───────────────────────────────────────────────────────────────────
local ss_active   = false
local paused_sec  = 0
-- Bouncing logos: { x, y, vx, vy, kind, ci }. COLOR style grows this to
-- MAX_LOGOS; kind is "tape" or "tv", ci the palette index.
local logos = {}
-- Set at activation, per kind: { w, h, path }, the drawing pre-scaled to
-- pixels (TAPE_WIDTH / TV_WIDTH of the OSD width).
local shapes = {}
local last_t = 0    -- time of the last animation frame
local bg_w, bg_h = 0, 0   -- size the black background was drawn at

local function random_kind()
    if #COLORS > 0 and math.random() < 0.5 then return "tv" end
    return "tape"
end

-- ─── forward declarations ─────────────────────────────────────────────────────
local activate, dismiss, anim_timer

-- ─── ASS overlays ─────────────────────────────────────────────────────────────
-- The black background is its own overlay, drawn once per activation (and
-- again only if the screen size changes); each frame redraws just the logos.
local background = mp.create_osd_overlay("ass-events")
background.z = 0
local overlay = mp.create_osd_overlay("ass-events")
overlay.z = 1

local function draw_background(w, h)
    if w == bg_w and h == bg_h then return end
    bg_w, bg_h = w, h
    background.res_x = w
    background.res_y = h
    background.data = string.format(
        "{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H000000&\\1a&H00&\\p1}m 0 0 l %d 0 l %d %d l 0 %d{\\p0}",
        w, w, h, h)
    background:update()
end

-- ─── draw full frame ─────────────────────────────────────────────────────────
local function draw_frame(w, h)
    draw_background(w, h)
    local a = assdraw.ass_new()
    -- Bouncing logos
    for _, l in ipairs(logos) do
        a:new_event()
        a:append(string.format(
            "{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c&H%s&\\p1}%s{\\p0}",
            math.floor(l.x), math.floor(l.y), logo_color(l), shapes[l.kind].path
        ))
    end
    overlay.res_x = w
    overlay.res_y = h
    overlay.data  = a.text
    overlay:update()
end

-- ─── key bindings ─────────────────────────────────────────────────────────────
-- Any key a user would press while interacting with mpv playback should wake
-- the screen saver, matching the menu-side overlay's "any key dismisses"
-- behavior (Main.qml). Includes both navigation keys and the HID media-key
-- names mpv-media-keys.lua binds (PLAYPAUSE etc.) — otherwise e.g. a hardware
-- Play press falls straight through to mpv-media-keys.lua and resumes playback
-- behind the still-active screen saver.
local DISMISS_KEYS = {
    "SPACE", "ENTER", "KP_ENTER", "ESC",
    "LEFT", "RIGHT", "UP", "DOWN", "PGUP", "PGDWN",
    "HOME", "END",
    "MBTN_LEFT", "MBTN_RIGHT",
    "PLAYPAUSE", "STOP", "FORWARD", "REWIND", "NEXT", "PREV",
    "VOLUME_UP", "VOLUME_DOWN", "MUTE",
}

activate = function()
    if ss_active then return end
    ss_active = true

    local ww, wh = mp.get_osd_size()
    if ww == 0 then ww = 640 end
    if wh == 0 then wh = 480 end

    local ts = (ww * TAPE_WIDTH) / LOGO_UNITS_W
    shapes.tape = { w = LOGO_UNITS_W * ts, h = LOGO_UNITS_H * ts,
                    path = logo_drawing(LOGO_SUBPATHS, ts) }
    local vs = (ww * TV_WIDTH) / TV_UNITS_W
    shapes.tv = { w = TV_UNITS_W * vs, h = TV_UNITS_H * vs,
                  path = logo_drawing(TV_SUBPATHS, vs) }

    local kind = random_kind()
    logos = { {
        x = math.floor(math.random() * math.max(1, ww - shapes[kind].w)),
        y = math.floor(math.random() * math.max(1, wh - shapes[kind].h)),
        vx = SPEED, vy = SPEED, kind = kind,
        ci = #COLORS > 0 and math.random(#COLORS) or 1,
    } }
    start_t = mp.get_time()
    last_t = start_t

    for _, k in ipairs(DISMISS_KEYS) do
        mp.add_forced_key_binding(k, "ss-dismiss-" .. k, dismiss)
    end

    draw_frame(ww, wh)
    anim_timer:resume()
end

dismiss = function()
    if not ss_active then return end
    ss_active = false
    paused_sec = 0

    overlay:remove()
    background:remove()
    bg_w, bg_h = 0, 0      -- drawn again on the next activation
    anim_timer:kill()

    for _, k in ipairs(DISMISS_KEYS) do
        pcall(mp.remove_key_binding, "ss-dismiss-" .. k)
    end
end

-- ─── 1-second tick: count up while paused ────────────────────────────────────
local pause_monitor = mp.add_periodic_timer(1.0, function()
    if ss_active then return end
    local is_paused = mp.get_property_native("pause")
    if is_paused then
        paused_sec = paused_sec + 1
        if paused_sec >= timeout_sec then
            activate()
        end
    else
        paused_sec = 0
    end
end)

-- ─── ~60 fps animation ───────────────────────────────────────────────────────
anim_timer = mp.add_periodic_timer(0.016, function()
    if not ss_active then return end

    local ww, wh = mp.get_osd_size()
    if ww == 0 or wh == 0 then return end

    -- Move by the time since the last frame (in 1/60 s steps), so a late
    -- timer tick doesn't make the logos stall and then crawl.
    local now = mp.get_time()
    local step = math.min(math.max(now - last_t, 0), MAX_STEP) * 60
    last_t = now

    -- COLOR: the newest logo splits every SPLIT_SEC — the new one starts on
    -- top of it heading the other way horizontally (as in Main.qml).
    if #COLORS > 0 and #logos < MAX_LOGOS
            and mp.get_time() - start_t >= SPLIT_SEC * #logos then
        local p = logos[#logos]
        logos[#logos + 1] = {
            x = p.x, y = p.y, vx = -p.vx,
            vy = p.vy * (0.8 + math.random() * 0.4),
            kind = (p.kind == "tv") and "tape" or "tv", ci = p.ci % #COLORS + 1,
            -- Starts on top of its parent: passes through other logos until
            -- it's clear of them all.
            ghost = true,
        }
    end

    for _, l in ipairs(logos) do
        local lw, lh = shapes[l.kind].w, shapes[l.kind].h
        l.w, l.h = lw, lh
        local hit = false
        l.x = l.x + l.vx * step
        l.y = l.y + l.vy * step

        if l.x + lw > ww then
            l.x = ww - lw
            l.vx = -math.abs(l.vx)
            hit = true
        elseif l.x < 0 then
            l.x = 0
            l.vx = math.abs(l.vx)
            hit = true
        end

        if l.y + lh > wh then
            l.y = wh - lh
            l.vy = -math.abs(l.vy)
            hit = true
        elseif l.y < 0 then
            l.y = 0
            l.vy = math.abs(l.vy)
            hit = true
        end

        l.hit = hit
    end

    -- Logos bounce off each other: an overlapping pair is pushed apart along
    -- the axis they overlap least on, and swap speeds on that axis if they
    -- were closing (equal-weight elastic bounce), as in Main.qml.
    for a = 1, #logos do
        for b = a + 1, #logos do
            local p, q = logos[a], logos[b]
            if not p.ghost and not q.ghost then
                local ox = math.min(p.x + p.w, q.x + q.w) - math.max(p.x, q.x)
                local oy = math.min(p.y + p.h, q.y + q.h) - math.max(p.y, q.y)
                if ox > 0 and oy > 0 then
                    if ox < oy then
                        local s = (p.x + p.w / 2 < q.x + q.w / 2) and 1 or -1
                        p.x = p.x - s * ox / 2
                        q.x = q.x + s * ox / 2
                        if (p.vx - q.vx) * s > 0 then p.vx, q.vx = q.vx, p.vx end
                    else
                        local s = (p.y + p.h / 2 < q.y + q.h / 2) and 1 or -1
                        p.y = p.y - s * oy / 2
                        q.y = q.y + s * oy / 2
                        if (p.vy - q.vy) * s > 0 then p.vy, q.vy = q.vy, p.vy end
                    end
                    p.hit, q.hit = true, true
                end
            end
        end
    end

    for _, m in ipairs(logos) do
        -- Pushed apart near an edge: keep it on screen.
        m.x = math.max(0, math.min(ww - m.w, m.x))
        m.y = math.max(0, math.min(wh - m.h, m.y))
        if m.ghost then
            local clear = true
            for _, o in ipairs(logos) do
                if o ~= m and m.x < o.x + o.w and o.x < m.x + m.w
                        and m.y < o.y + o.h and o.y < m.y + m.h then
                    clear = false
                end
            end
            if clear then m.ghost = false end
        end
        -- COLOR: next color on every bounce, off an edge or another logo
        -- (several at once count once).
        if m.hit and #COLORS > 0 then m.ci = m.ci % #COLORS + 1 end
    end

    draw_frame(ww, wh)
end)
anim_timer:kill()
