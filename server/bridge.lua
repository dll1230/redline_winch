-- Framework bridge: standalone, QBCore (incl. qbx via its qb-core bridge) or ESX.
-- Everything framework-specific lives here so main.lua stays the same for all of them.

Bridge = { name = 'standalone' }

local QBCore, ESX

local function detect()
    local want = Config.Framework
    if (want == 'auto' or want == 'qb') and GetResourceState('qb-core') == 'started' then
        QBCore = exports['qb-core']:GetCoreObject()
        return 'qb'
    end
    if (want == 'auto' or want == 'esx') and GetResourceState('es_extended') == 'started' then
        ESX = exports['es_extended']:getSharedObject()
        return 'esx'
    end
    if want == 'qb' or want == 'esx' then
        print(('^3[redline_winch] Config.Framework is "%s" but that framework is not started. Running standalone.^0'):format(want))
    end
    return 'standalone'
end

local function hasOx()
    return GetResourceState('ox_inventory') == 'started'
end

-- Job name and grade for a player (nil when standalone / unknown)
local function jobOf(src)
    if Bridge.name == 'qb' then
        local p = QBCore.Functions.GetPlayer(src)
        if not p then return nil end
        local job = p.PlayerData.job
        return job.name, (job.grade and job.grade.level) or 0, job.onduty ~= false
    elseif Bridge.name == 'esx' then
        local p = ESX.GetPlayerFromId(src)
        if not p then return nil end
        return p.job.name, p.job.grade or 0, true
    end
end

function Bridge.hasItem(src)
    if not Config.RequireItem or Bridge.name == 'standalone' then return true end
    local item = Config.ItemName
    if hasOx() then
        return (exports.ox_inventory:Search(src, 'count', item) or 0) > 0
    end
    if Bridge.name == 'qb' then
        local p = QBCore.Functions.GetPlayer(src)
        return p ~= nil and p.Functions.GetItemByName(item) ~= nil
    elseif Bridge.name == 'esx' then
        local p = ESX.GetPlayerFromId(src)
        local it = p and p.getInventoryItem(item)
        return it ~= nil and (it.count or 0) > 0
    end
    return true
end

-- Returns true, or false + a reason to show the player
function Bridge.canUse(src)
    if Config.RequireAce and not IsPlayerAceAllowed(src, 'redline_winch.install') then
        return false, "You can't install winches."
    end
    if next(Config.Jobs) ~= nil and Bridge.name ~= 'standalone' then
        local job, grade, onDuty = jobOf(src)
        local minGrade = job and Config.Jobs[job]
        if not minGrade or grade < minGrade then
            return false, 'Only mechanics can install winches.'
        end
        if Config.RequireOnDuty and not onDuty then
            return false, 'You need to be on duty.'
        end
    end
    if not Bridge.hasItem(src) then
        return false, 'You need a winch kit.'
    end
    return true
end

-- Take the install price from the player's bank. Returns true if paid (or free).
function Bridge.charge(src, amount)
    if amount <= 0 or Bridge.name == 'standalone' then return true end
    if Bridge.name == 'qb' then
        local p = QBCore.Functions.GetPlayer(src)
        return p ~= nil and p.Functions.RemoveMoney('bank', amount, 'redline-winch-install') == true
    elseif Bridge.name == 'esx' then
        local p = ESX.GetPlayerFromId(src)
        if not p or p.getAccount('bank').money < amount then return false end
        p.removeAccountMoney('bank', amount)
        return true
    end
    return true
end

function Bridge.notify(src, msg, kind)
    if Bridge.name == 'qb' then
        TriggerClientEvent('QBCore:Notify', src, msg, kind == 'error' and 'error' or 'primary')
    elseif Bridge.name == 'esx' then
        TriggerClientEvent('esx:showNotification', src, msg)
    else
        TriggerClientEvent('redline_winch:notify', src, msg)
    end
end

-- Usable winch kit item (opens the winch menu from the inventory)
local function registerItem(onUse)
    if Bridge.name == 'standalone' or not Config.ItemName then return end
    if hasOx() then
        -- ox_inventory: set  client = { export = 'redline_winch.useKit' }  on the item (see README)
        return
    end
    if Bridge.name == 'qb' then
        QBCore.Functions.CreateUseableItem(Config.ItemName, function(source) onUse(source) end)
    elseif Bridge.name == 'esx' then
        ESX.RegisterUsableItem(Config.ItemName, function(source) onUse(source) end)
    end
end

function Bridge.init(onUse)
    Bridge.name = detect()
    registerItem(onUse)
    print(('[redline_winch] framework: %s'):format(Bridge.name))
end
