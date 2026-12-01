local RES = GetCurrentResourceName()
local DATA_FILE = 'data/winches.json'
local MOUNT_KEY = 'redlineWinch'      -- where the winch sits on the car (+ its speed / cable settings)
local LINE_KEY  = 'redlineWinchLine'  -- what the cable is doing right now

-- mounts[plate] = { x, y, z, h, speed, cable }
local mounts = {}
-- lines[winchNetId] = { veh, h = holder server id, a = anchor, l = length, m = 'hold'|'in'|'out' }
local lines = {}
local holding = {}   -- holding[src] = winchNetId

local function load()
    local raw = LoadResourceFile(RES, DATA_FILE)
    if raw and raw ~= '' then
        local ok, data = pcall(json.decode, raw)
        if ok and type(data) == 'table' then mounts = data end
    end
end

local function save()
    SaveResourceFile(RES, DATA_FILE, json.encode(mounts), -1)
end

local function cleanPlate(plate)
    if type(plate) ~= 'string' then return nil end
    plate = plate:gsub('^%s+', ''):gsub('%s+$', '')
    if #plate == 0 or #plate > 8 then return nil end
    return plate
end

local function clamp(v, lo, hi)
    v = tonumber(v) or lo
    if v ~= v then v = lo end -- NaN
    return math.max(lo, math.min(hi, v))
end

local function snap(v, lim)
    v = clamp(v, lim.min, lim.max)
    return math.floor(v / lim.step + 0.5) * lim.step
end

local function vehFromNet(netId)
    netId = tonumber(netId)
    if not netId or netId == 0 then return nil end
    local veh = NetworkGetEntityFromNetworkId(netId)
    if veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return nil end
    return veh
end

local function near(src, coords, dist)
    local ped = GetPlayerPed(src)
    if ped == 0 then return false end
    return #(GetEntityCoords(ped) - coords) <= dist
end

local function stampMount(veh, mount)
    Entity(veh).state:set(MOUNT_KEY, mount, true)
end

local function mountOf(veh)
    local m = Entity(veh).state[MOUNT_KEY]
    if type(m) == 'table' then return m end
    local plate = cleanPlate(GetVehicleNumberPlateText(veh))
    return plate and mounts[plate] or nil
end

-- Push the cable state to everyone (via the winch car's state bag)
local function publish(netId)
    local line = lines[netId]
    local veh = (line and line.veh) or vehFromNet(netId)
    if not veh or not DoesEntityExist(veh) then return end
    if not line then
        Entity(veh).state:set(LINE_KEY, nil, true)
        return
    end
    local m = mountOf(veh)
    line.sent = GetGameTimer()
    line.dirty = false
    Entity(veh).state:set(LINE_KEY, {
        h = line.h, a = line.a, m = line.m,
        l = math.floor(line.l * 100 + 0.5) / 100,
        s = m and m.speed or Config.Speed.default,
    }, true)
end

local function clearLine(netId)
    local line = lines[netId]
    if not line then return end
    if line.h then holding[line.h] = nil end
    lines[netId] = nil
    publish(netId)
end

-- ---------------------------------------------------------------- menu / install

local function menuInfo(src, netId)
    local ok, why = Bridge.canUse(src)
    TriggerClientEvent('redline_winch:menu', src, netId, ok, why)
end

RegisterNetEvent('redline_winch:open', function(netId)
    local src = source
    local veh = vehFromNet(netId)
    if not veh or not near(src, GetEntityCoords(veh), 10.0) then return end
    local plate = cleanPlate(GetVehicleNumberPlateText(veh))
    if plate and mounts[plate] and type(Entity(veh).state[MOUNT_KEY]) ~= 'table' then
        stampMount(veh, mounts[plate])
    end
    menuInfo(src, netId)
end)

-- A driver asks for their car's saved winch (cars spawned before the resource started, etc.)
RegisterNetEvent('redline_winch:get', function(netId)
    local veh = vehFromNet(netId)
    if not veh or type(Entity(veh).state[MOUNT_KEY]) == 'table' then return end
    local plate = cleanPlate(GetVehicleNumberPlateText(veh))
    if plate and mounts[plate] then stampMount(veh, mounts[plate]) end
end)

RegisterNetEvent('redline_winch:install', function(netId, pos)
    local src = source
    local ok, why = Bridge.canUse(src)
    if not ok then Bridge.notify(src, why, 'error') return end
    local veh = vehFromNet(netId)
    if not veh or not near(src, GetEntityCoords(veh), 12.0) or type(pos) ~= 'table' then return end
    local plate = cleanPlate(GetVehicleNumberPlateText(veh))
    if not plate then return end

    local old = mountOf(veh)
    if not old and not Bridge.charge(src, Config.InstallPrice) then
        Bridge.notify(src, ('Not enough money in the bank ($%d)'):format(Config.InstallPrice), 'error')
        return
    end

    local mount = {
        x = clamp(pos.x, -4.0, 4.0), y = clamp(pos.y, -9.0, 9.0), z = clamp(pos.z, -3.0, 4.0),
        h = clamp(pos.h, -360.0, 360.0) % 360,
        rx = clamp(pos.rx, -180.0, 180.0),
        ry = clamp(pos.ry, -180.0, 180.0),
        s = math.floor(clamp(pos.s, Config.Scale.min, Config.Scale.max) * 100 + 0.5) / 100,
        speed = old and old.speed or Config.Speed.default,
        cable = old and old.cable or Config.Cable.default,
    }
    mounts[plate] = mount
    save()
    stampMount(veh, mount)
    clearLine(tonumber(netId))
    Bridge.notify(src, old and 'Winch moved.' or (Config.InstallPrice > 0 and ('Winch installed ($%d).'):format(Config.InstallPrice) or 'Winch installed.'), 'success')
    menuInfo(src, tonumber(netId))
end)

RegisterNetEvent('redline_winch:remove', function(netId)
    local src = source
    local ok, why = Bridge.canUse(src)
    if not ok then Bridge.notify(src, why, 'error') return end
    local veh = vehFromNet(netId)
    if not veh or not near(src, GetEntityCoords(veh), 12.0) then return end
    local plate = cleanPlate(GetVehicleNumberPlateText(veh))
    clearLine(tonumber(netId))
    if plate then mounts[plate] = nil save() end
    Entity(veh).state:set(MOUNT_KEY, nil, true)
    Bridge.notify(src, 'Winch removed.', 'success')
    menuInfo(src, tonumber(netId))
end)

RegisterNetEvent('redline_winch:settings', function(netId, speed, cable)
    local src = source
    local veh = vehFromNet(netId)
    if not veh or not near(src, GetEntityCoords(veh), 12.0) then return end
    local mount = mountOf(veh)
    local plate = cleanPlate(GetVehicleNumberPlateText(veh))
    if not mount or not plate then return end
    mount.speed = snap(speed, Config.Speed)
    mount.cable = snap(cable, Config.Cable)
    mounts[plate] = mount
    save()
    stampMount(veh, mount)
    local line = lines[tonumber(netId)]
    if line then
        line.l = math.min(line.l, mount.cable)
        publish(tonumber(netId))
    end
end)

-- ---------------------------------------------------------------- the cable

RegisterNetEvent('redline_winch:grab', function(netId)
    local src = source
    netId = tonumber(netId)
    local veh = vehFromNet(netId)
    if not veh or holding[src] or lines[netId] then return end
    local mount = mountOf(veh)
    if not mount or not near(src, GetEntityCoords(veh), Config.GrabDistance + 8.0) then return end
    lines[netId] = { veh = veh, h = src, l = mount.cable, m = 'hold' }
    holding[src] = netId
    publish(netId)
end)

RegisterNetEvent('redline_winch:attach', function(netId, anchor, dist)
    local src = source
    netId = tonumber(netId)
    local line = lines[netId]
    if not line or line.h ~= src or type(anchor) ~= 'table' then return end
    local mount = mountOf(line.veh)
    if not mount then return end

    local a
    if anchor.kind == 'veh' then
        local target = vehFromNet(anchor.net)
        if not target or target == line.veh or not near(src, GetEntityCoords(target), Config.HookDistance + 8.0) then return end
        local off = type(anchor.off) == 'table' and anchor.off or {}
        a = { kind = 'veh', net = tonumber(anchor.net),
              off = { x = clamp(off.x, -5.0, 5.0), y = clamp(off.y, -10.0, 10.0), z = clamp(off.z, -3.0, 4.0) } }
    elseif anchor.kind == 'world' and type(anchor.pos) == 'table' then
        local pos = vector3(tonumber(anchor.pos.x) or 0.0, tonumber(anchor.pos.y) or 0.0, tonumber(anchor.pos.z) or 0.0)
        if not near(src, pos, Config.HookDistance + 6.0) then return end
        a = { kind = 'world', pos = { x = pos.x, y = pos.y, z = pos.z } }
    else
        return
    end

    holding[src] = nil
    line.h = nil
    line.a = a
    line.l = clamp(dist, Config.MinLength, mount.cable)
    line.m = 'hold'
    publish(netId)
end)

RegisterNetEvent('redline_winch:drop', function(netId)
    local src = source
    netId = tonumber(netId)
    local line = lines[netId]
    if not line then return end
    if line.h == src or near(src, GetEntityCoords(line.veh), Config.RemoteRange) then clearLine(netId) end
end)

RegisterNetEvent('redline_winch:control', function(netId, mode)
    local src = source
    netId = tonumber(netId)
    local line = lines[netId]
    if not line or not line.a then return end
    if mode ~= 'in' and mode ~= 'out' and mode ~= 'stop' then return end
    if not near(src, GetEntityCoords(line.veh), Config.RemoteRange + 5.0) then return end
    line.m = mode == 'stop' and 'hold' or mode
    publish(netId)
end)

-- Reel the cable in / out on the server so every client agrees on its length
CreateThread(function()
    local last = GetGameTimer()
    while true do
        Wait(100)
        local now = GetGameTimer()
        local dt = (now - last) / 1000
        last = now
        for netId, line in pairs(lines) do
            if not DoesEntityExist(line.veh) then
                if line.h then holding[line.h] = nil end
                lines[netId] = nil
            elseif line.h and GetPlayerPed(line.h) == 0 then
                clearLine(netId)
            elseif line.a and line.a.kind == 'veh' and not vehFromNet(line.a.net) then
                clearLine(netId)
            elseif line.m ~= 'hold' then
                local mount = mountOf(line.veh)
                local speed = mount and mount.speed or Config.Speed.default
                local maxLen = mount and mount.cable or Config.Cable.default
                if line.m == 'in' then
                    line.l = line.l - speed * dt
                    if line.l <= Config.MinLength then line.l = Config.MinLength line.m = 'hold' line.dirty = true end
                else
                    line.l = line.l + speed * dt
                    if line.l >= maxLen then line.l = maxLen line.m = 'hold' line.dirty = true end
                end
                if line.dirty or now - (line.sent or 0) >= 250 then publish(netId) end
            end
        end
    end
end)

-- ---------------------------------------------------------------- housekeeping

-- Cars spawned later (garages, /car) get their saved winch back
AddEventHandler('entityCreated', function(ent)
    if not DoesEntityExist(ent) or GetEntityType(ent) ~= 2 then return end
    SetTimeout(1500, function()
        if not DoesEntityExist(ent) then return end
        local plate = cleanPlate(GetVehicleNumberPlateText(ent))
        if plate and mounts[plate] then stampMount(ent, mounts[plate]) end
    end)
end)

AddEventHandler('entityRemoved', function(ent)
    if GetEntityType(ent) ~= 2 then return end
    for netId, line in pairs(lines) do
        if line.veh == ent then
            if line.h then holding[line.h] = nil end
            lines[netId] = nil
        end
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    local netId = holding[src]
    if netId then clearLine(netId) end
end)

local function tryOpen(src)
    TriggerClientEvent('redline_winch:useKit', src)
end

load()
print(('[redline_winch] loaded %d winch(es)'):format((function() local n = 0 for _ in pairs(mounts) do n = n + 1 end return n end)()))

CreateThread(function()
    Wait(0)
    Bridge.init(tryOpen)
end)
