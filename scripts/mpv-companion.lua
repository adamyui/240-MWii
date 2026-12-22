-- 240-MWii phone app: the mpv side (src/companion/CompanionServer.cpp).
-- Loaded for every player.
--
--   "companion-state" <json>   sent to the app when any of it changes: the
--                              audio / subtitle track, crop, mute, quality
--   "companion-press" <name>   from the app: audio, sub or crop, the same as
--                              pressing that button in the on-screen controls
--   "companion-code" <code>    a pairing code to show over the video ("" = hide)

local utils = require 'mp.utils'

-- Baked into the stream (a Jellyfin transcode): the app has to restart it.
local audio_cycle = mp.get_opt("audio-cycle") == "1"
local sub_cycle   = mp.get_opt("sub-cycle") == "1"

local function opt_label(name)
    local v = mp.get_opt(name) or ""
    return (v:gsub("_", " "))
end

local function track_label(kind)
    local baked = opt_label("transcode-" .. kind)
    if baked ~= "" then return baked:upper() end
    local base = "current-tracks/" .. kind .. "/"
    if (mp.get_property_number(base .. "id", 0) or 0) == 0 then return "OFF" end
    local lang  = mp.get_property(base .. "lang", "") or ""
    local title = mp.get_property(base .. "title", "") or ""
    -- A sidecar subtitle's title can be its URL: never pass that on.
    if title:find("[/?=]") then title = "" end
    local label = title ~= "" and title or lang
    return label ~= "" and label:upper() or "ON"
end

local function has_subs()
    if sub_cycle then return true end
    for _, t in ipairs(mp.get_property_native("track-list", {}) or {}) do
        if t.type == "sub" then return true end
    end
    return false
end

local last = ""
local function send_state()
    -- Same for the video's own title.
    local title = mp.get_property("media-title", "") or ""
    if title:find("://", 1, true) or title:find("[?&][%w_%-]+=") then title = "" end
    local json = utils.format_json({
        title   = title,
        audio   = track_label("audio"),
        sub     = track_label("sub"),
        hasSub  = has_subs(),
        cropped = (mp.get_property_number("panscan", 0) or 0) > 0,
        muted   = mp.get_property_bool("mute", false),
        quality = opt_label("quality"),
    })
    if not json or json == last then return end
    last = json
    mp.commandv("script-message", "companion-state", json)
end

-- Several of these change together when a file loads: report once.
local pending = nil
local function changed()
    if pending then return end
    pending = mp.add_timeout(0.1, function()
        pending = nil
        send_state()
    end)
end
for _, p in ipairs({ "track-list", "aid", "sid", "panscan", "mute", "media-title" }) do
    mp.observe_property(p, "native", changed)
end
-- The app may connect after the first report: say it again once playing.
mp.register_event("playback-restart", function()
    last = ""
    changed()
end)

mp.register_script_message("companion-press", function(name)
    if name == "audio" then
        if audio_cycle then mp.commandv("script-message", "cycle-audio")
        else mp.command("no-osd cycle audio") end
    elseif name == "sub" then
        if sub_cycle then mp.commandv("script-message", "cycle-sub")
        else
            mp.command("no-osd cycle sub")
            -- As picking it in the on-screen menu does (mpv-osc.lua).
            mp.add_timeout(0.1, function()
                mp.commandv("script-message", "sub-picked",
                            mp.get_property("current-tracks/sub/lang", "") or "")
            end)
        end
    elseif name == "crop" then
        mp.command("no-osd cycle-values panscan 0 1")
    end
end)

local code_ov = mp.create_osd_overlay("ass-events")
mp.register_script_message("companion-code", function(code)
    if not code or not code:match("^%d+$") then
        code_ov:remove()
        return
    end
    code_ov.res_x = 720
    code_ov.res_y = 480
    code_ov.z = 100
    code_ov.data = "{\\an5\\pos(360,240)\\p1\\bord2\\shad0\\1c&H000000&\\3c&HFFFFFF&}"
        .. "m 0 0 l 440 0 440 150 0 150{\\p0}\n"
        .. "{\\an5\\pos(360,205)\\fnVCR OSD Mono\\fs22\\bord0\\shad0\\1c&HFFFFFF&}PHONE APP CODE\n"
        .. "{\\an5\\pos(360,255)\\fnVCR OSD Mono\\fs56\\bord0\\shad0\\1c&HFFFFFF&}" .. code
    code_ov:update()
end)
