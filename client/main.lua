local MOUNT_KEY = 'redlineWinch'
local LINE_KEY  = 'redlineWinchLine'

local winchModel = GetHashKey(Config.Models.winch)
local hookModel  = GetHashKey(Config.Models.hook)

local rigs = {}          -- rigs[veh] = winch prop, hook, rope and cable state for one car
local holdingNet = nil   -- net id of the winch whose hook I'm carrying
local holdSince = 0      -- when I grabbed it (the server takes a moment to confirm)
local menuOpen, menuVeh, menuWanted = false, nil, false
local placing = false
local myId = GetPlayerServerId(PlayerId())

-- ---------------------------------------------------------------- helpers

local function notify(msg)
    local fw = Config.Framework
    local plain = msg:gsub('~%a~', '')
    if (fw == 'auto' or fw == 'qb') and GetResourceState('qb-core') == 'started' then
        TriggerEvent('QBCore:Notify', plain, msg:find('~r~') and 'error' or 'primary')
        return
    elseif (fw == 'auto' or fw == 'esx') and GetResourceState('es_extended') == 'started' then
        TriggerEvent('esx:showNotification', msg)
        return
    end
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, true)
end
RegisterNetEvent('redline_winch:notify', notify)

local function help(text)
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function loadModel(hash)
    if not IsModelInCdimage(hash) then return false end
    RequestModel(hash)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(hash) and GetGameTimer() < t do Wait(0) end
    return HasModelLoaded(hash)
end

local function loadDict(dict)
    RequestAnimDict(dict)
    local t = GetGameTimer() + 2000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
end

local function playAnim(dict, name, ms)
    loadDict(dict)
    TaskPlayAnim(PlayerPedId(), dict, name, 8.0, -8.0, ms, 48, 0.0, false, false, false)
end

local function plateOf(veh)
    return ((GetVehicleNumberPlateText(veh) or ''):gsub('^%s+', ''):gsub('%s+$', ''))
end

-- '~INPUT_...~' token that shows whatever key the player bound to a command
local function keyOf(cmd)
    return ('~INPUT_%X~'):format((GetHashKey(cmd) | 0x80000000) & 0xFFFFFFFF)
end

local massCache = {}
local function massOf(veh)
    local model = GetEntityModel(veh)
    if not massCache[model] then
        local m = GetVehicleHandlingFloat(veh, 'CHandlingData', 'fMass')
        massCache[model] = (m and m > 0) and m or 1500.0
    end
    return massCache[model]
end

local function closestVehicle(coords, maxDist, except)
    local best, bestDist = nil, maxDist
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if veh ~= except then
            local d = #(GetEntityCoords(veh) - coords)
            if d < bestDist then best, bestDist = veh, d end
        end
    end
    return best, bestDist
end

local function vehFromNet(net)
    if not net or not NetworkDoesNetworkIdExist(net) then return nil end
    local veh = NetToVeh(net)
    if veh == 0 or not DoesEntityExist(veh) then return nil end
    return veh
end

local function owns(ent)
    return ent and NetworkGetEntityOwner(ent) == PlayerId()
end

-- Point on a car's body closest to a world position (so the hook sits on the bumper, not inside the car)
local function surfaceOffset(veh, world)
    local minV, maxV = GetModelDimensions(GetEntityModel(veh))
    local o = GetOffsetFromEntityGivenWorldCoords(veh, world.x, world.y, world.z)
    local x = math.max(minV.x, math.min(maxV.x, o.x))
    local y = math.max(minV.y, math.min(maxV.y, o.y))
    local z = math.max(minV.z + 0.35, math.min(maxV.z * 0.5, o.z))
    return vector3(x, y, z)
end

-- ---------------------------------------------------------------- winch props & cables (everyone sees these)

local ropeReady = false
local function loadRope()
    if ropeReady then return true end
    RopeLoadTextures()
    local t = GetGameTimer() + 3000
    while not RopeAreTexturesLoaded() and GetGameTimer() < t do Wait(0) end
    ropeReady = RopeAreTexturesLoaded()
    return ropeReady
end

local function deleteRope(rig)
    if rig.rope then
        DeleteRope(rig.rope)
        rig.rope = nil
    end
end

local function deleteHook(rig)
    deleteRope(rig)
    if rig.hook and DoesEntityExist(rig.hook) then DeleteEntity(rig.hook) end
    rig.hook, rig.hookMode = nil, nil
end

local function destroyRig(veh)
    local rig = rigs[veh]
    if not rig then return end
    deleteHook(rig)
    if rig.prop and DoesEntityExist(rig.prop) then DeleteEntity(rig.prop) end
    rigs[veh] = nil
end

local function isScaled(m)
    return math.abs((m.s or 1.0) - 1.0) > 0.005
end

-- World position + (scaled) axes of a winch mounted on a car. GTA can't scale props,
-- so resized winches are drawn with a scaled matrix every frame instead of being attached.
local function mountFrame(veh, m)
    local o = GetOffsetFromEntityInWorldCoords(veh, 0.0, 0.0, 0.0)
    local X = GetOffsetFromEntityInWorldCoords(veh, 1.0, 0.0, 0.0) - o
    local Y = GetOffsetFromEntityInWorldCoords(veh, 0.0, 1.0, 0.0) - o
    local Z = GetOffsetFromEntityInWorldCoords(veh, 0.0, 0.0, 1.0) - o
    local p, r, h = math.rad(m.rx or 0.0), math.rad(m.ry or 0.0), math.rad(m.h or 0.0)
    local cp, sp, cr, sr, ch, sh = math.cos(p), math.sin(p), math.cos(r), math.sin(r), math.cos(h), math.sin(h)
    local s = m.s or 1.0
    local function w(x, y, z) return (X * x + Y * y + Z * z) * s end
    return {
        pos   = o + X * m.x + Y * m.y + Z * m.z,
        right = w(ch * cr - sh * sp * sr, sh * cr + ch * sp * sr, -cp * sr),
        fwd   = w(-sh * cp, ch * cp, sp),
        up    = w(ch * sr + sh * sp * cr, sh * sr - ch * sp * cr, cp * cr),
    }
end

local function poseProp(prop, veh, m)
    if isScaled(m) then
        if IsEntityAttached(prop) then DetachEntity(prop, false, false) end
        FreezeEntityPosition(prop, true)
        local f = mountFrame(veh, m)
        SetEntityMatrix(prop, f.fwd.x, f.fwd.y, f.fwd.z, f.right.x, f.right.y, f.right.z, f.up.x, f.up.y, f.up.z, f.pos.x, f.pos.y, f.pos.z)
    else
        FreezeEntityPosition(prop, false)
        AttachEntityToEntity(prop, veh, 0, m.x, m.y, m.z, m.rx or 0.0, m.ry or 0.0, m.h, false, false, false, false, 2, true)
    end
end

local function attachProp(rig)
    poseProp(rig.prop, rig.veh, rig.mount)
end

local function ensureRig(veh, mount)
    local rig = rigs[veh]
    if rig and DoesEntityExist(rig.prop) then
        local m = rig.mount
        if m.x ~= mount.x or m.y ~= mount.y or m.z ~= mount.z or m.h ~= mount.h
            or m.rx ~= mount.rx or m.ry ~= mount.ry or m.s ~= mount.s then
            rig.mount = mount
            attachProp(rig)
        else
            rig.mount = mount
        end
        return rig
    end
    if not loadModel(winchModel) then return nil end
    local c = GetEntityCoords(veh)
    local prop = CreateObjectNoOffset(winchModel, c.x, c.y, c.z, false, false, false)
    SetEntityCollision(prop, false, false)
    SetEntityAsMissionEntity(prop, true, true)
    local minP, maxP = GetModelDimensions(winchModel)
    rig = {
        veh = veh, prop = prop, mount = mount,
        drum = vector3(0.0, maxP.y, (minP.z + maxP.z) * 0.5), -- where the cable leaves the winch
    }
    rigs[veh] = rig
    attachProp(rig)
    return rig
end

local function drumPoint(rig)
    if isScaled(rig.mount) then
        local f, d = mountFrame(rig.veh, rig.mount), rig.drum
        return f.pos + f.right * d.x + f.fwd * d.y + f.up * d.z
    end
    if rig.prop and DoesEntityExist(rig.prop) then
        return GetOffsetFromEntityInWorldCoords(rig.prop, rig.drum.x, rig.drum.y, rig.drum.z)
    end
    local m = rig.mount
    return GetOffsetFromEntityInWorldCoords(rig.veh, m.x, m.y, m.z)
end

-- Where the hook end of the cable is right now (nil if it can't be seen)
local function hookPoint(line)
    if line.h then
        local p = GetPlayerFromServerId(line.h)
        if p == -1 then return nil end
        local ped = GetPlayerPed(p)
        return GetPedBoneCoords(ped, 57005, 0.1, 0.0, 0.0), nil
    end
    local a = line.a
    if not a then return nil end
    if a.kind == 'world' then return vector3(a.pos.x, a.pos.y, a.pos.z), nil end
    local target = vehFromNet(a.net)
    if not target then return nil end
    return GetOffsetFromEntityInWorldCoords(target, a.off.x, a.off.y, a.off.z), target
end

-- Cable length right now: the server sends it ~4x a second, we fill the gaps
local function lengthNow(rig, line)
    if line.l ~= rig.lastL or line.m ~= rig.lastM then
        rig.lastL, rig.lastM, rig.lastAt = line.l, line.m, GetGameTimer()
    end
    local t = math.min(0.4, (GetGameTimer() - (rig.lastAt or 0)) / 1000)
    local l = line.l
    if line.m == 'in' then l = l - (line.s or 1.0) * t
    elseif line.m == 'out' then l = l + (line.s or 1.0) * t end
    return math.max(Config.MinLength, l)
end

-- Make the hook prop match what the cable is doing
local function placeHook(rig, line)
    local mode
    if line.h then mode = 'hand:' .. line.h
    elseif line.a and line.a.kind == 'veh' then mode = ('veh:%d:%.2f:%.2f:%.2f'):format(line.a.net, line.a.off.x, line.a.off.y, line.a.off.z)
    elseif line.a then mode = ('world:%.2f:%.2f:%.2f'):format(line.a.pos.x, line.a.pos.y, line.a.pos.z) end
    if mode == rig.hookMode and rig.hook and DoesEntityExist(rig.hook) then return true end

    if not rig.hook or not DoesEntityExist(rig.hook) then
        if not loadModel(hookModel) then return false end
        local c = GetEntityCoords(rig.veh)
        rig.hook = CreateObjectNoOffset(hookModel, c.x, c.y, c.z, false, false, false)
        SetEntityCollision(rig.hook, false, false)
        SetEntityAsMissionEntity(rig.hook, true, true)
        local _, maxH = GetModelDimensions(hookModel)
        rig.hookTop = vector3(0.0, 0.0, maxH.z * 0.9)
    end
    DetachEntity(rig.hook, false, false)
    FreezeEntityPosition(rig.hook, false)

    if line.h then
        local p = GetPlayerFromServerId(line.h)
        if p == -1 then return false end
        local ped = GetPlayerPed(p)
        AttachEntityToEntity(rig.hook, ped, GetPedBoneIndex(ped, 57005), 0.12, 0.02, -0.02, -90.0, 0.0, 0.0, false, false, false, false, 2, true)
    elseif line.a.kind == 'veh' then
        local target = vehFromNet(line.a.net)
        if not target then return false end
        local o = line.a.off
        AttachEntityToEntity(rig.hook, target, 0, o.x, o.y, o.z, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
    else
        local p = line.a.pos
        SetEntityCoordsNoOffset(rig.hook, p.x, p.y, p.z, false, false, false)
        FreezeEntityPosition(rig.hook, true)
    end
    rig.hookMode = mode
    return true
end

local function drawCable(rig, line)
    if not placeHook(rig, line) then deleteHook(rig) return end
    local a = drumPoint(rig)
    local b = GetOffsetFromEntityInWorldCoords(rig.hook, rig.hookTop.x, rig.hookTop.y, rig.hookTop.z)
    local dist = #(b - a)
    local len = line.h and (dist + 0.25) or math.max(lengthNow(rig, line), dist)

    if not rig.rope then
        if not loadRope() then return end
        rig.rope = AddRope(a.x, a.y, a.z, 0.0, 0.0, 0.0, len, Config.RopeType, Config.Cable.max + 5.0, 0.5, 1.0, false, false, false, 1.0, false, 0)
        ActivatePhysics(rig.rope)
        rig.ropeLen = len
    end
    if math.abs(len - (rig.ropeLen or 0)) > 0.03 then
        RopeForceLength(rig.rope, len)
        rig.ropeLen = len
    end
    local last = GetRopeVertexCount(rig.rope) - 1
    PinRopeVertex(rig.rope, 0, a.x, a.y, a.z)
    PinRopeVertex(rig.rope, last, b.x, b.y, b.z)
end

-- Find winches near us and keep their props alive
CreateThread(function()
    while true do
        local me = GetEntityCoords(PlayerPedId())
        local seen = {}
        for _, veh in ipairs(GetGamePool('CVehicle')) do
            local mount = Entity(veh).state[MOUNT_KEY]
            if type(mount) == 'table' and #(GetEntityCoords(veh) - me) < Config.DrawDistance then
                if ensureRig(veh, mount) then seen[veh] = true end
            end
        end
        for veh in pairs(rigs) do
            if not seen[veh] then destroyRig(veh) end
        end
        Wait(500)
    end
end)

-- Resized winches aren't attached, so keep them glued to their car every frame
CreateThread(function()
    while true do
        local any = false
        for veh, rig in pairs(rigs) do
            if isScaled(rig.mount) and DoesEntityExist(veh) and DoesEntityExist(rig.prop) then
                any = true
                poseProp(rig.prop, veh, rig.mount)
            end
        end
        Wait(any and 0 or 500)
    end
end)

-- Cables: draw every frame, and pull the cars we're the network owner of
CreateThread(function()
    while true do
        local busy = false
        local dt = GetFrameTime()
        for veh, rig in pairs(rigs) do
            if not DoesEntityExist(veh) then
                destroyRig(veh)
            else
                local line = Entity(veh).state[LINE_KEY]
                if type(line) ~= 'table' then
                    if rig.hook then deleteHook(rig) end
                else
                    busy = true
                    drawCable(rig, line)

                    if line.a then
                        local target
                        local hp
                        hp, target = hookPoint(line)
                        local mineW, mineT = owns(veh), owns(target)
                        if hp and (mineW or mineT) then
                            local wp = drumPoint(rig)
                            local diff = hp - wp
                            local d = #diff
                            local L = lengthNow(rig, line)
                            if d > L and d > 0.01 then
                                local dir = diff / d
                                local v1 = GetEntityVelocity(veh)
                                local v2 = target and GetEntityVelocity(target) or vector3(0.0, 0.0, 0.0)
                                local apart = math.max(0.0, (v2.x - v1.x) * dir.x + (v2.y - v1.y) * dir.y + (v2.z - v1.z) * dir.z)
                                -- stop them moving apart, then close the slack up to what the winch can pull
                                local dv = apart + math.min(math.min((d - L) * 3.0, 4.0), Config.PullStrength * dt)
                                local shareW, shareT = 1.0, 0.0
                                if target then
                                    local mW, mT = massOf(veh), massOf(target)
                                    shareW, shareT = mT / (mW + mT), mW / (mW + mT)
                                end
                                if mineW and shareW > 0 then
                                    local nv = v1 + dir * (dv * shareW)
                                    SetEntityVelocity(veh, nv.x, nv.y, nv.z)
                                end
                                if mineT and target then
                                    if GetPedInVehicleSeat(target, -1) == 0 then SetVehicleHandbrake(target, false) end
                                    local nv = v2 - dir * (dv * shareT)
                                    SetEntityVelocity(target, nv.x, nv.y, nv.z)
                                end
                            end
                        end
                    end
                end
            end
        end
        Wait(busy and 0 or 250)
    end
end)

-- ---------------------------------------------------------------- walking the hook out

local function hookTarget(ped, winchVeh)
    local hand = GetPedBoneCoords(ped, 57005, 0.0, 0.0, 0.0)
    local veh, d = closestVehicle(hand, Config.HookDistance + 2.5, winchVeh)
    if veh then
        local off = surfaceOffset(veh, hand)
        local world = GetOffsetFromEntityInWorldCoords(veh, off.x, off.y, off.z)
        if #(world - hand) <= Config.HookDistance then
            return { kind = 'veh', veh = veh, off = off, world = world }
        end
    end
    -- trees, poles, rocks, walls: whatever you're looking at
    local cam = GetGameplayCamCoord()
    local rot = GetGameplayCamRot(2)
    local rx, rz = math.rad(rot.x), math.rad(rot.z)
    local fwd = vector3(-math.sin(rz) * math.abs(math.cos(rx)), math.cos(rz) * math.abs(math.cos(rx)), math.sin(rx))
    local to = cam + fwd * 12.0
    local ray = StartExpensiveSynchronousShapeTestLosProbe(cam.x, cam.y, cam.z, to.x, to.y, to.z, 1 | 16, ped, 4)
    local _, hit, pos, _, ent = GetShapeTestResult(ray)
    if hit == 1 and #(pos - GetEntityCoords(ped)) <= Config.HookDistance and ent ~= winchVeh then
        return { kind = 'world', world = pos }
    end
end

local function dropHook()
    if holdingNet then TriggerServerEvent('redline_winch:drop', holdingNet) end
    holdingNet = nil
end

local function rigByNet(net)
    local veh = vehFromNet(net)
    return veh and rigs[veh], veh
end

CreateThread(function()
    while true do
        local wait = 300
        local ped = PlayerPedId()
        local me = GetEntityCoords(ped)

        if holdingNet and not placing then
            wait = 0
            local rig, veh = rigByNet(holdingNet)
            local line = veh and Entity(veh).state[LINE_KEY]
            local confirmed = type(line) == 'table' and line.h == myId
            if not rig or (not confirmed and GetGameTimer() - holdSince > 2000) then
                holdingNet = nil
            elseif not confirmed then
                -- waiting for the server to hand us the hook
            elseif IsPedInAnyVehicle(ped, true) or IsPedDeadOrDying(ped, true) or IsPedRagdoll(ped) then
                dropHook()
            else
                local drum = drumPoint(rig)
                local maxLen = rig.mount.cable or Config.Cable.default
                local diff = me - drum
                local d = #diff
                if d > maxLen then
                    -- out of cable: you can't walk any further
                    local dir = diff / d
                    local v = GetEntityVelocity(ped)
                    local out = v.x * dir.x + v.y * dir.y
                    if out > 0 then SetEntityVelocity(ped, v.x - dir.x * out, v.y - dir.y * out, v.z) end
                    if d > maxLen + 1.5 then
                        local p = drum + vector3(dir.x, dir.y, 0.0) * maxLen
                        SetEntityCoordsNoOffset(ped, p.x, p.y, me.z, false, false, false)
                    end
                end
                DisableControlAction(0, 24, true)  -- no punching with the hook in your hand
                DisableControlAction(0, 140, true)
                DisableControlAction(0, 22, true)  -- or jumping

                local t = hookTarget(ped, veh)
                local text = ('Cable out: ~b~%.0f / %d m~s~'):format(math.min(d, maxLen), maxLen)
                if t then
                    DrawMarker(28, t.world.x, t.world.y, t.world.z, 0, 0, 0, 0, 0, 0, 0.12, 0.12, 0.12, 255, 45, 61, 200, false, false, 2, false, nil, nil, false)
                    text = text .. ('~n~~INPUT_CONTEXT~ Hook to %s'):format(t.kind == 'veh' and 'car' or 'anchor')
                end
                help(text .. '~n~~INPUT_DETONATE~ Drop hook')

                if t and IsControlJustPressed(0, 38) then
                    playAnim('pickup_object', 'pickup_low', 900)
                    Wait(450)
                    local anchor
                    if t.kind == 'veh' then
                        anchor = { kind = 'veh', net = VehToNet(t.veh), off = { x = t.off.x, y = t.off.y, z = t.off.z } }
                    else
                        anchor = { kind = 'world', pos = { x = t.world.x, y = t.world.y, z = t.world.z } }
                    end
                    TriggerServerEvent('redline_winch:attach', holdingNet, anchor, #(t.world - drumPoint(rig)) + 0.2)
                    holdingNet = nil
                elseif IsControlJustPressed(0, 47) then
                    dropHook()
                end
            end

        elseif not placing and not menuOpen then
            local onFoot = not IsPedInAnyVehicle(ped, true)
            local myVeh = GetVehiclePedIsIn(ped, false)
            for veh, rig in pairs(rigs) do
                local vd = #(GetEntityCoords(veh) - me)
                if vd < Config.RemoteRange + 10.0 then
                    wait = 0
                    local line = Entity(veh).state[LINE_KEY]
                    local drum = drumPoint(rig)
                    local dd = #(drum - me)
                    if type(line) ~= 'table' then
                        if onFoot and dd < Config.GrabDistance then
                            help('~INPUT_CONTEXT~ Pull out the winch cable')
                            if IsControlJustPressed(0, 38) then
                                playAnim('pickup_object', 'pickup_low', 900)
                                holdingNet = VehToNet(veh)
                                holdSince = GetGameTimer()
                                TriggerServerEvent('redline_winch:grab', holdingNet)
                                Wait(300)
                            end
                            break
                        end
                    elseif line.a then
                        local hp = hookPoint(line)
                        if onFoot and (dd < Config.GrabDistance or (hp and #(hp - me) < 2.0)) then
                            help(('~INPUT_CONTEXT~ Unhook cable~n~%s Reel in  %s Reel out'):format(keyOf('+redline_winch_in'), keyOf('+redline_winch_out')))
                            if IsControlJustPressed(0, 38) then
                                playAnim('pickup_object', 'pickup_low', 900)
                                TriggerServerEvent('redline_winch:drop', VehToNet(veh))
                            end
                            break
                        elseif myVeh == veh or vd < 15.0 then
                            local state = line.m == 'in' and '~g~Reeling in~s~' or line.m == 'out' and '~y~Reeling out~s~' or 'Winch'
                            help(('%s ~b~%.1f m~s~~n~%s Reel in  %s Reel out'):format(state, lengthNow(rig, line), keyOf('+redline_winch_in'), keyOf('+redline_winch_out')))
                            break
                        end
                    end
                end
            end
        end
        Wait(wait)
    end
end)

-- Wireless remote: hold to reel. Works from the driver's seat too (self-recovery).
local function remoteTarget()
    local me = GetEntityCoords(PlayerPedId())
    local best, bestD = nil, Config.RemoteRange
    for veh in pairs(rigs) do
        local line = Entity(veh).state[LINE_KEY]
        if type(line) == 'table' and line.a then
            local d = #(GetEntityCoords(veh) - me)
            if d < bestD then best, bestD = veh, d end
        end
    end
    return best
end

local reeling = nil
local function reel(mode)
    if mode == 'stop' then
        if reeling then TriggerServerEvent('redline_winch:control', reeling, 'stop') end
        reeling = nil
        return
    end
    local veh = (menuOpen and menuVeh) or remoteTarget()
    if not veh then return end
    reeling = VehToNet(veh)
    TriggerServerEvent('redline_winch:control', reeling, mode)
end

RegisterCommand('+redline_winch_in', function() reel('in') end, false)
RegisterCommand('-redline_winch_in', function() reel('stop') end, false)
RegisterCommand('+redline_winch_out', function() reel('out') end, false)
RegisterCommand('-redline_winch_out', function() reel('stop') end, false)
RegisterKeyMapping('+redline_winch_in', 'Winch: reel in (hold)', 'keyboard', 'PAGEUP')
RegisterKeyMapping('+redline_winch_out', 'Winch: reel out (hold)', 'keyboard', 'PAGEDOWN')

-- ---------------------------------------------------------------- placement mode

local scaleform
local function instructions(list)
    scaleform = RequestScaleformMovie('instructional_buttons')
    local t = GetGameTimer() + 2000
    while not HasScaleformMovieLoaded(scaleform) and GetGameTimer() < t do Wait(0) end
    BeginScaleformMovieMethod(scaleform, 'CLEAR_ALL')
    EndScaleformMovieMethod()
    for i, b in ipairs(list) do
        BeginScaleformMovieMethod(scaleform, 'SET_DATA_SLOT')
        ScaleformMovieMethodAddParamInt(i - 1)
        for k = #b.keys, 1, -1 do
            ScaleformMovieMethodAddParamPlayerNameString(GetControlInstructionalButton(0, b.keys[k], true))
        end
        BeginTextCommandScaleformString('STRING')
        AddTextComponentScaleform(b.label)
        EndTextCommandScaleformString()
        EndScaleformMovieMethod()
    end
    BeginScaleformMovieMethod(scaleform, 'DRAW_INSTRUCTIONAL_BUTTONS')
    EndScaleformMovieMethod()
end

local function presetsFor(veh)
    local minV, maxV = GetModelDimensions(GetEntityModel(veh))
    local bumper = minV.z + 0.55
    return {
        { label = 'Front bumper', x = 0.0, y = maxV.y - 0.2, z = bumper, h = 0.0 },
        { label = 'Rear bumper',  x = 0.0, y = minV.y + 0.2, z = bumper, h = 180.0 },
        { label = 'Roof',         x = 0.0, y = 0.0,          z = maxV.z, h = 0.0 },
        { label = 'Bed / boot',   x = 0.0, y = minV.y * 0.55, z = (minV.z + maxV.z) * 0.5 + 0.2, h = 180.0 },
    }, minV, maxV
end

local function placement(veh)
    if placing or not loadModel(winchModel) then return end
    placing = true
    local presets, minV, maxV = presetsFor(veh)
    local cur = Entity(veh).state[MOUNT_KEY]
    local pos = type(cur) == 'table' and { x = cur.x, y = cur.y, z = cur.z, h = cur.h, rx = cur.rx or 0.0, ry = cur.ry or 0.0, s = cur.s or 1.0 } or {
        x = presets[1].x, y = presets[1].y, z = presets[1].z, h = presets[1].h, rx = 0.0, ry = 0.0, s = 1.0,
    }
    local label = type(cur) == 'table' and 'Current spot' or presets[1].label

    -- hide our real winch while we move the ghost one
    local rig = rigs[veh]
    if rig and rig.prop then SetEntityVisible(rig.prop, false, false) end

    local c = GetEntityCoords(veh)
    local ghost = CreateObjectNoOffset(winchModel, c.x, c.y, c.z, false, false, false)
    SetEntityCollision(ghost, false, false)
    SetEntityAlpha(ghost, 190, false)

    local size = #(maxV - minV)
    local radius = math.max(3.5, size * 0.75)
    local yaw = GetEntityHeading(veh) + 160.0
    local pitch = -18.0
    local cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    SetCamFov(cam, 50.0)
    RenderScriptCams(true, true, 400, true, true)

    instructions({
        { keys = { 191 }, label = 'Save' },
        { keys = { 194 }, label = 'Cancel' },
        { keys = { 157, 158, 160, 164 }, label = 'Preset spots' },
        { keys = { 15, 14 }, label = 'Size' },
        { keys = { 45, 23 }, label = 'Turn 180° / Flip over' },
        { keys = { 172, 173, 20, 73 }, label = 'Tilt / Roll' },
        { keys = { 174, 175 }, label = 'Rotate' },
        { keys = { 44, 38 }, label = 'Down / Up' },
        { keys = { 32, 33, 34, 35 }, label = 'Move' },
        { keys = { 26 }, label = 'Reset' },
        { keys = { 21 }, label = 'Fine' },
    })

    local result = nil
    local presetKeys = { 157, 158, 160, 164 }
    while result == nil do
        Wait(0)
        DisableAllControlActions(0)
        DisableAllControlActions(1)
        DisableAllControlActions(2)
        EnableControlAction(0, 249, true) -- push to talk

        if not DoesEntityExist(veh) then result = false break end
        local dt = GetFrameTime()
        local speed = (IsDisabledControlPressed(0, 21) and 0.12 or 0.6) * dt

        if IsDisabledControlPressed(0, 32) then pos.y = pos.y + speed end
        if IsDisabledControlPressed(0, 33) then pos.y = pos.y - speed end
        if IsDisabledControlPressed(0, 34) then pos.x = pos.x - speed end
        if IsDisabledControlPressed(0, 35) then pos.x = pos.x + speed end
        if IsDisabledControlPressed(0, 44) then pos.z = pos.z - speed end
        if IsDisabledControlPressed(0, 38) then pos.z = pos.z + speed end
        local turn = IsDisabledControlPressed(0, 21) and 25.0 or 90.0
        if IsDisabledControlPressed(0, 174) then pos.h = pos.h + turn * dt end
        if IsDisabledControlPressed(0, 175) then pos.h = pos.h - turn * dt end
        if IsDisabledControlJustPressed(0, 45) then pos.h = pos.h + 180.0 end
        pos.h = pos.h % 360
        -- tilt (pitch) and roll, F flips it upside down
        if IsDisabledControlPressed(0, 172) then pos.rx = pos.rx + turn * dt end
        if IsDisabledControlPressed(0, 173) then pos.rx = pos.rx - turn * dt end
        if IsDisabledControlPressed(0, 20) then pos.ry = pos.ry - turn * dt end
        if IsDisabledControlPressed(0, 73) then pos.ry = pos.ry + turn * dt end
        if IsDisabledControlJustPressed(0, 23) then pos.ry = pos.ry + 180.0 end
        pos.rx = ((pos.rx + 180.0) % 360) - 180.0
        pos.ry = ((pos.ry + 180.0) % 360) - 180.0
        -- size with the mouse wheel
        local sizeStep = IsDisabledControlPressed(0, 21) and 0.01 or 0.05
        if IsDisabledControlJustPressed(0, 15) then pos.s = pos.s + sizeStep end
        if IsDisabledControlJustPressed(0, 14) then pos.s = pos.s - sizeStep end
        pos.s = math.max(Config.Scale.min, math.min(Config.Scale.max, math.floor(pos.s * 100 + 0.5) / 100))
        if IsDisabledControlJustPressed(0, 26) then pos.rx, pos.ry, pos.s = 0.0, 0.0, 1.0 end
        for i, key in ipairs(presetKeys) do
            if IsDisabledControlJustPressed(0, key) then
                local p = presets[i]
                pos.x, pos.y, pos.z, pos.h, label = p.x, p.y, p.z, p.h, p.label
                pos.rx, pos.ry = 0.0, 0.0
            end
        end
        pos.x = math.max(minV.x - 0.6, math.min(maxV.x + 0.6, pos.x))
        pos.y = math.max(minV.y - 0.6, math.min(maxV.y + 0.6, pos.y))
        pos.z = math.max(minV.z, math.min(maxV.z + 0.8, pos.z))

        poseProp(ghost, veh, pos)

        -- orbit camera with the mouse
        yaw = yaw - GetDisabledControlNormal(0, 1) * 6.0
        pitch = math.max(-70.0, math.min(10.0, pitch - GetDisabledControlNormal(0, 2) * 4.0))
        local focus = GetOffsetFromEntityInWorldCoords(veh, pos.x, pos.y, pos.z)
        local ry, rp = math.rad(yaw), math.rad(pitch)
        local camPos = focus + vector3(-math.sin(ry) * math.cos(rp), math.cos(ry) * math.cos(rp), -math.sin(rp)) * radius
        SetCamCoord(cam, camPos.x, camPos.y, camPos.z)
        PointCamAtCoord(cam, focus.x, focus.y, focus.z)

        DrawScaleformMovieFullscreen(scaleform, 255, 255, 255, 255, 0)
        SetTextFont(4) SetTextScale(0.0, 0.5) SetTextColour(255, 255, 255, 230) SetTextOutline() SetTextCentre(true)
        BeginTextCommandDisplayText('STRING')
        AddTextComponentSubstringPlayerName(('~r~REDLINE~s~ WINCH  ·  %s'):format(label))
        EndTextCommandDisplayText(0.5, 0.06)
        SetTextFont(4) SetTextScale(0.0, 0.38) SetTextColour(200, 205, 215, 220) SetTextOutline() SetTextCentre(true)
        BeginTextCommandDisplayText('STRING')
        AddTextComponentSubstringPlayerName(('Size ~y~%d%%~s~   Tilt ~y~%d°~s~   Roll ~y~%d°~s~   Turn ~y~%d°~s~'):format(
            math.floor(pos.s * 100 + 0.5), math.floor(pos.rx + 0.5), math.floor(pos.ry + 0.5), math.floor(pos.h + 0.5)))
        EndTextCommandDisplayText(0.5, 0.105)

        if IsDisabledControlJustPressed(0, 191) or IsDisabledControlJustPressed(0, 201) then result = true end
        if IsDisabledControlJustPressed(0, 194) or IsDisabledControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 200) then result = false end
    end

    DeleteEntity(ghost)
    RenderScriptCams(false, true, 400, true, true)
    DestroyCam(cam, false)
    SetScaleformMovieAsNoLongerNeeded(scaleform)
    if rig and rig.prop and DoesEntityExist(rig.prop) then SetEntityVisible(rig.prop, true, false) end
    placing = false

    if result then
        menuWanted = true
        TriggerServerEvent('redline_winch:install', VehToNet(veh), pos)
    else
        menuWanted = true
        TriggerServerEvent('redline_winch:open', VehToNet(veh))
    end
end

-- ---------------------------------------------------------------- menu

local function lineInfo(veh)
    local line = Entity(veh).state[LINE_KEY]
    if type(line) ~= 'table' then return { state = 'stowed' } end
    if line.h then return { state = 'out', mine = line.h == myId } end
    local rig = rigs[veh]
    return {
        state = 'hooked',
        target = line.a.kind == 'veh' and 'car' or 'anchor',
        mode = line.m,
        length = rig and lengthNow(rig, line) or line.l,
    }
end

local function menuState(veh, canInstall, why)
    local mount = Entity(veh).state[MOUNT_KEY]
    return {
        plate = plateOf(veh),
        installed = type(mount) == 'table',
        speed = type(mount) == 'table' and mount.speed or Config.Speed.default,
        cable = type(mount) == 'table' and mount.cable or Config.Cable.default,
        line = lineInfo(veh),
        canInstall = canInstall, why = why,
        limits = { speed = Config.Speed, cable = Config.Cable },
        keys = { reelIn = 'PAGE UP', reelOut = 'PAGE DOWN' },
    }
end

local function closeMenu()
    if not menuOpen then return end
    menuOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
    if reeling then reel('stop') end
end

local function openMenu()
    if placing or holdingNet then return end
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then veh = closestVehicle(GetEntityCoords(ped), 5.0) end
    if not veh then notify('Stand next to (or sit in) a car to use the winch menu.') return end
    if not NetworkGetEntityIsNetworked(veh) then notify('~r~This car can\'t have a winch.') return end
    menuVeh = veh
    menuWanted = true
    TriggerServerEvent('redline_winch:open', VehToNet(veh))
end

RegisterNetEvent('redline_winch:menu', function(netId, canInstall, why)
    if not menuWanted then return end
    local veh = vehFromNet(netId)
    if not veh then return end
    menuWanted = false
    menuVeh = veh
    menuOpen = true
    -- give the state bag a moment to arrive after an install
    Wait(150)
    SendNUIMessage({ action = 'open', data = menuState(veh, canInstall, why) })
    SetNuiFocus(true, true)
    CreateThread(function()
        while menuOpen and DoesEntityExist(veh) do
            SendNUIMessage({ action = 'update', data = menuState(veh, canInstall, why) })
            Wait(200)
        end
    end)
end)

RegisterNetEvent('redline_winch:useKit', openMenu)
exports('useKit', openMenu)
RegisterCommand(Config.Command, openMenu, false)
if Config.MenuKey and Config.MenuKey ~= '' then
    RegisterKeyMapping(Config.Command, 'Open winch menu', 'keyboard', Config.MenuKey)
end

RegisterNUICallback('close', function(_, cb) closeMenu() cb(1) end)

RegisterNUICallback('place', function(_, cb)
    cb(1)
    local veh = menuVeh
    closeMenu()
    if veh and DoesEntityExist(veh) then placement(veh) end
end)

RegisterNUICallback('remove', function(_, cb)
    cb(1)
    if menuVeh then
        menuWanted = true
        menuOpen = false
        SetNuiFocus(false, false)
        TriggerServerEvent('redline_winch:remove', VehToNet(menuVeh))
    end
end)

RegisterNUICallback('settings', function(d, cb)
    cb(1)
    if menuVeh then TriggerServerEvent('redline_winch:settings', VehToNet(menuVeh), tonumber(d.speed), tonumber(d.cable)) end
end)

RegisterNUICallback('control', function(d, cb)
    cb(1)
    if d.mode == 'in' or d.mode == 'out' then reel(d.mode) else reel('stop') end
end)

RegisterNUICallback('release', function(_, cb)
    cb(1)
    if menuVeh then TriggerServerEvent('redline_winch:drop', VehToNet(menuVeh)) end
end)

-- ---------------------------------------------------------------- misc

-- Ask for the saved winch of cars we drive that don't have it yet
CreateThread(function()
    local asked = {}
    while true do
        Wait(1000)
        local veh = GetVehiclePedIsIn(PlayerPedId(), false)
        if veh ~= 0 and not asked[veh] and NetworkGetEntityIsNetworked(veh) and type(Entity(veh).state[MOUNT_KEY]) ~= 'table' then
            asked[veh] = true
            TriggerServerEvent('redline_winch:get', VehToNet(veh))
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for veh in pairs(rigs) do destroyRig(veh) end
    if menuOpen then SetNuiFocus(false, false) end
    if placing then RenderScriptCams(false, false, 0, true, true) end
    RopeUnloadTextures()
end)
