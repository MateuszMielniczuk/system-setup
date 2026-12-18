-- Layout for any set of monitors, nothing to configure per screen:
--   * layout saved by nwg-displays (~/.config/hypr/monitors.conf) wins for the screens it lists
--   * every other external screen goes side by side on the top row, left to right
--   * the laptop screen is centered below that row (alone: at 0x0)
-- Arrange screens with the `nwg-displays` GUI (Super+Shift+M); the layout is re-read on reload.
local laptop = "eDP-1"
local saved_file = os.getenv("HOME") .. "/.config/hypr/monitors.conf"

-- Modes that "preferred" gets wrong (e.g. unstable refresh rate), matched on the description
local mode_overrides = {
    ["LEN G34w-10"] = "3440x1440@60",
    ["T34w-30"]     = "3440x1440@60",
}

local function lid_closed()
    local f = io.open("/proc/acpi/button/lid/LID/state")
    if not f then
        return false
    end
    local state = f:read("*a")
    f:close()
    return state:find("closed") ~= nil
end

-- `monitor=NAME,MODE,XxY,SCALE[,mirror,OTHER]` and `monitor=NAME,disable` lines
local function read_saved()
    local saved = {}
    local f = io.open(saved_file)
    if not f then
        return saved
    end
    for line in f:lines() do
        local body = line:match("^%s*monitor%s*=%s*(.-)%s*$")
        if body then
            local p = {}
            for field in (body .. ","):gmatch("([^,]*),") do
                p[#p + 1] = field
            end
            if p[1] and p[1] ~= "" then
                if p[2] == "disable" or p[2] == "disabled" then
                    saved[p[1]] = { disabled = true }
                else
                    local x, y = (p[3] or ""):match("^(-?%d+)x(-?%d+)$")
                    saved[p[1]] = {
                        mode     = p[2] ~= "" and p[2] or "preferred",
                        x        = x and tonumber(x),
                        y        = y and tonumber(y),
                        scale    = p[4] ~= "" and p[4] or nil,
                        mirror   = p[5] == "mirror" and p[6] or nil,
                    }
                end
            end
        end
    end
    f:close()
    return saved
end

local function logical_size(m)
    local s = tonumber(m.scale) or 1
    return math.floor(m.width / s + 0.5), math.floor(m.height / s + 0.5)
end

local function override_mode(m)
    for key, mode in pairs(mode_overrides) do
        if (m.description or ""):find(key, 1, true) then
            return mode
        end
    end
    return "preferred"
end

local function apply_layout()
    local saved = read_saved()
    local all = hl.get_monitors() or {}
    local externals, laptop_mon = {}, nil
    for _, m in ipairs(all) do
        if m.name == laptop then
            laptop_mon = m
        else
            externals[#externals + 1] = m
        end
    end

    local left, right, bottom = nil, nil, 0
    local next_x = 0
    local function grow(x, y, w, h)
        left   = math.min(left or x, x)
        right  = math.max(right or (x + w), x + w)
        bottom = math.max(bottom, y + h)
    end

    for _, m in ipairs(externals) do
        local w, h = logical_size(m)
        local s = saved[m.name]
        if s and s.disabled then
            hl.monitor({ output = m.name, disabled = true })
        elseif s and s.x then
            hl.monitor({ output = m.name, mode = s.mode, position = s.x .. "x" .. s.y,
                         scale = s.scale or m.scale, mirror = s.mirror })
            if not s.mirror then grow(s.x, s.y, w, h) end
        else
            hl.monitor({ output = m.name, mode = override_mode(m), position = next_x .. "x0", scale = 1 })
            grow(next_x, 0, w, h)
            next_x = next_x + w
        end
    end

    local s = saved[laptop]
    if lid_closed() and #externals > 0 then
        hl.monitor({ output = laptop, disabled = true })
    elseif s and s.disabled then
        hl.monitor({ output = laptop, disabled = true })
    elseif s and s.x then
        hl.monitor({ output = laptop, mode = s.mode, position = s.x .. "x" .. s.y,
                     scale = s.scale or 1, mirror = s.mirror })
    else
        local x, y = 0, 0
        if laptop_mon and left then
            local lw = logical_size(laptop_mon)
            x = math.floor(left + ((right - left) - lw) / 2)
            y = bottom
        end
        hl.monitor({ output = laptop, mode = "preferred", position = x .. "x" .. y, scale = 1 })
    end
end

apply_layout()

-- Anything that shows up before the layout is computed (hot-plug race)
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
    else
        -- Recompute the layout with the new screen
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
    -- Re-center the laptop under what is left (also re-enables it after undocking)
    later(reload, 3000)
end)

-- Monitor check: hl.timer segfaults `Hyprland --verify-config` (0.57.2), which has no monitors
hl.on("config.reloaded", function()
    if #(hl.get_monitors() or {}) > 0 then
        later(fix_workspaces)
    end
end)
