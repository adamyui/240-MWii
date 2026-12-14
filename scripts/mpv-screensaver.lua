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
local SPEED = 2

-- Screen Saver Style COLOR: '/'-separated RRGGBB list (every theme's text
-- color, from MpvController::screensaverColors). Empty = classic white logo.
-- Like Main.qml: each logo fades from one color to the next over FADE_SEC,
-- and another logo splits off every SPLIT_SEC, up to MAX_LOGOS.
local FADE_SEC = 4.0
local SPLIT_SEC = 20.0
local MAX_LOGOS = 4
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
-- Colors run on one clock from activation; logo k (0-based) sits k palette
-- steps ahead of the first, so the logos never share a color (palette
-- permitting) and each new one starts a step ahead of the one it split from.
local color_base, start_t = 0, 0

-- Logo k's current color as an ASS &HBBGGRR& value.
local function logo_color(k)
    if #COLORS == 0 then return "FFFFFF" end
    local step = (mp.get_time() - start_t) / FADE_SEC
    local n = math.floor(step)
    local f = #COLORS > 1 and (step - n) or 0
    local a = COLORS[(color_base + k + n) % #COLORS + 1]
    local b = COLORS[(color_base + k + n + 1) % #COLORS + 1]
    local function mix(i) return math.floor(a[i] + (b[i] - a[i]) * f + 0.5) end
    return string.format("%02X%02X%02X", mix(3), mix(2), mix(1))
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

-- Build the ASS drawing string at a pixel scale, origin 0,0 (\pos moves it)
local function logo_drawing(scale)
    local parts = {}
    for _, sp in ipairs(LOGO_SUBPATHS) do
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
-- Bouncing logos: { x, y, vx, vy }. COLOR style grows this to MAX_LOGOS.
local logos = {}
-- Set at activation: logo sized to 5% of OSD width (matching the QML overlay's
-- sourceSize of root.sw * 0.05), drawing pre-scaled to pixels.
local logo_w, logo_h = 0, 0
local logo_path = ""

-- ─── forward declarations ─────────────────────────────────────────────────────
local activate, dismiss, anim_timer

-- ─── ASS overlay ──────────────────────────────────────────────────────────────
local overlay = mp.create_osd_overlay("ass-events")

-- ─── draw full frame ─────────────────────────────────────────────────────────
local function draw_frame(w, h)
    local a = assdraw.ass_new()
    -- Solid black background covering the entire OSD area
    a:new_event()
    a:pos(0, 0)
    a:append(string.format(
        "{\\bord0\\shad0\\1c&H000000&\\1a&H00&\\p1}m 0 0 l %d 0 l %d %d l 0 %d{\\p0}",
        w, w, h, h
    ))
    -- Bouncing logos on top
    for k, l in ipairs(logos) do
        a:new_event()
        a:append(string.format(
            "{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c&H%s&\\p1}%s{\\p0}",
            math.floor(l.x), math.floor(l.y), logo_color(k - 1), logo_path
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

    local scale = (ww * 0.1) / LOGO_UNITS_W
    logo_w = LOGO_UNITS_W * scale
    logo_h = LOGO_UNITS_H * scale
    logo_path = logo_drawing(scale)

    logos = { {
        x = math.floor(math.random() * math.max(1, ww - logo_w)),
        y = math.floor(math.random() * math.max(1, wh - logo_h)),
        vx = SPEED, vy = SPEED,
    } }
    start_t = mp.get_time()
    if #COLORS > 0 then color_base = math.random(#COLORS) - 1 end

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

    -- COLOR: the newest logo splits every SPLIT_SEC — the new one starts on
    -- top of it heading the other way horizontally (as in Main.qml).
    if #COLORS > 0 and #logos < MAX_LOGOS
            and mp.get_time() - start_t >= SPLIT_SEC * #logos then
        local p = logos[#logos]
        logos[#logos + 1] = {
            x = p.x, y = p.y, vx = -p.vx,
            vy = p.vy * (0.8 + math.random() * 0.4),
        }
    end

    for _, l in ipairs(logos) do
        l.x = l.x + l.vx
        l.y = l.y + l.vy

        if l.x + logo_w > ww then
            l.x = ww - logo_w
            l.vx = -math.abs(l.vx)
        elseif l.x < 0 then
            l.x = 0
            l.vx = math.abs(l.vx)
        end

        if l.y + logo_h > wh then
            l.y = wh - logo_h
            l.vy = -math.abs(l.vy)
        elseif l.y < 0 then
            l.y = 0
            l.vy = math.abs(l.vy)
        end
    end

    draw_frame(ww, wh)
end)
anim_timer:kill()
