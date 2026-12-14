-- Docked layout: ultrawide on top, laptop below it, centered
--   G34w 3440x1440 @1.0  -> 0x0
--   T34w-30 3440x1440 @1.0 -> 0x0 (same layout)
--   eDP-1 1920x1200 @1.0, x = (3440-1920)/2
local laptop = "eDP-1"

local function lid_closed()
    local f = io.open("/proc/acpi/button/lid/LID/state")
    if not f then
        return false
    end
    local state = f:read("*a")
    f:close()
    return state:find("closed") ~= nil
end

local function has_external()
    for _, m in ipairs(hl.get_monitors() or {}) do
        if m.name ~= laptop then
            return true
        end
    end
    return false
end

hl.monitor({
    output   = "desc:Lenovo Group Limited LEN G34w-10 UGW05H2N",
    mode     = "3440x1440@60",
    position = "0x0",
    scale    = 1,
})

hl.monitor({
    output   = "desc:Lenovo Group Limited T34w-30 V30BXNWK",
    mode     = "3440x1440@60",
    position = "0x0",
    scale    = 1,
})

if lid_closed() and has_external() then
    hl.monitor({ output = laptop, disabled = true })
else
    hl.monitor({ output = laptop, mode = "preferred", position = "760x1440", scale = 1.0 })
end

hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })

-- Put every screen on the current desktop (see workspaces.lua)
local function fix_workspaces()
    require("modules.workspaces").sync()
end

local function later(fn, ms)
    hl.timer(fn, { timeout = ms or 300, type = "oneshot" })
end

local function reload()
    hl.dispatch(hl.dsp.reload_config())
end

-- Lid: reload so the rules above re-evaluate (logind suspends when undocked)
hl.bind("switch:on:Lid Switch",  function() later(reload) end, { locked = true, submap_universal = true })
hl.bind("switch:off:Lid Switch", function() later(reload) end, { locked = true, submap_universal = true })

-- Set by hypridle while screens are off (see hypridle.conf)
local function screen_off()
    local f = io.open((os.getenv("XDG_RUNTIME_DIR") or "") .. "/hypr-screen-off")
    if f then
        f:close()
        return true
    end
    return false
end

hl.on("monitor.added", function(m)
    later(fix_workspaces)
    -- A wide screen may need the wallpaper's ultrawide (-uw) version
    later(function()
        hl.dispatch(hl.dsp.exec_cmd("~/.config/hypr/scripts/theme.sh wallpaper apply"))
    end, 1500)
    if screen_off() then
        -- Monitor reconnected in standby: keep it off
        later(function()
            hl.dispatch(hl.dsp.dpms({ action = "off" }))
        end, 500)
    elseif lid_closed() and m and m.name ~= laptop then
        later(reload)
    end
end)

hl.on("monitor.removed", function(m)
    -- Standby disconnect while screens are off: leave windows alone, hypridle syncs on wake
    if screen_off() then
        return
    end
    -- Wait out short dropouts before moving windows to the remaining screen
    later(fix_workspaces, 3000)
    if lid_closed() and m and m.name ~= laptop then
        later(reload)
    end
end)

-- Monitor check: hl.timer segfaults `Hyprland --verify-config` (0.57.2), which has no monitors
hl.on("config.reloaded", function()
    if #(hl.get_monitors() or {}) > 0 then
        later(fix_workspaces)
    end
end)
