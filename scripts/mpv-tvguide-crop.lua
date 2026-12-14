-- 240-MWii TV Guide: cut the black side bars off bumpers that are 4:3
-- pictures saved in widescreen files, so they fill a 4:3 screen.
--
-- TvGuideBackend finds the bars (ffmpeg cropdetect) and loads this script
-- only when something in the run needs cutting, with
--   script-opt tvcrop=FROM:TO:WxH+X+Y;FROM:TO:WxH+X+Y;...
-- FROM / TO are seconds on the player's timeline (the EDL run of a program
-- and its bumpers). Outside every range nothing is cropped, so shows and
-- other bumpers play as before (the player's own CROP still applies).
--
-- Uses mpv's video-crop (mpv 0.38+); on an older mpv, a crop video filter.

local ranges = {}
for from, to, crop in (mp.get_opt("tvcrop") or ""):gmatch("([%d%.]+):([%d%.]+):(%d+x%d+%+%d+%+%d+)") do
    ranges[#ranges + 1] = { tonumber(from), tonumber(to), crop }
end
if #ranges == 0 then return end

local applied = ""        -- crop in effect ("" = none)
local use_vf = false      -- video-crop missing: fall back to a crop filter

local function set_video_crop(crop)
    if crop ~= "" then return mp.set_property("video-crop", crop) end
    return mp.set_property("video-crop", "") or mp.set_property("video-crop", "0x0")
end

local function apply(crop)
    if crop == applied then return end
    if not use_vf then
        if set_video_crop(crop) then applied = crop; return end
        use_vf = true
        mp.msg.info("video-crop not available, using a crop filter")
    end
    if applied ~= "" then
        mp.command_native({ "vf", "remove", "@tvcrop" })
    end
    if crop ~= "" then
        local w, h, x, y = crop:match("(%d+)x(%d+)%+(%d+)%+(%d+)")
        mp.command_native({ "vf", "add", string.format("@tvcrop:crop=%s:%s:%s:%s", w, h, x, y) })
    end
    applied = crop
end

mp.observe_property("time-pos", "number", function(_, t)
    if not t then return end
    local want = ""
    for _, r in ipairs(ranges) do
        if t >= r[1] and t < r[2] then want = r[3]; break end
    end
    apply(want)
end)
