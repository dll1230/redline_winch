Config = {}

-- 'auto' picks up qb-core or es_extended by itself. Or force 'qb', 'esx' or 'standalone'.
Config.Framework = 'auto'

-- Command that opens the winch menu (sit in or stand next to the car)
Config.Command = 'winch'
-- Optional key for the menu (players can change it in Settings > Key Bindings > FiveM). '' = none
Config.MenuKey = ''

-- Models (both ship with GTA, nothing to stream)
Config.Models = {
    winch = 'prop_bison_winch',
    hook  = 'prop_rope_hook_01',
}

-- How small / big players can make the winch in placement mode (1.0 = normal size)
Config.Scale = { min = 0.5, max = 2.5 }

-- Cable look. GTA rope types: 1 = thick rope, 4 = thin steel cable (try 1-6)
Config.RopeType = 4

-- Cable length (metres) players can choose in the menu
Config.Cable = { min = 10, max = 50, step = 5, default = 30 }
-- Winch speed (metres per second) players can choose in the menu
Config.Speed = { min = 0.5, max = 3.0, step = 0.25, default = 1.25 }
-- Shortest the cable can be reeled in to
Config.MinLength = 1.5

-- How hard the winch can pull (m/s² of acceleration it can give the lighter car).
-- Higher = pulls heavier cars out of worse places.
Config.PullStrength = 9.0

-- Distances (metres)
Config.GrabDistance   = 2.0   -- how close you must be to the winch to grab the hook
Config.HookDistance   = 3.5   -- how close the hook must be to a car / anchor to attach it
Config.RemoteRange    = 40.0  -- wireless remote range (reel in / out)
Config.DrawDistance   = 150.0 -- other players see winches and cables within this range

-- Who can INSTALL / MOVE / REMOVE a winch. Using an installed winch is open to everyone.
Config.RequireAce    = false        -- needs ace "redline_winch.install"
Config.Jobs          = {}           -- e.g. { mechanic = 0 }. Empty = everyone (QBCore / ESX only)
Config.RequireOnDuty = false        -- QBCore: must be on duty
Config.RequireItem   = false        -- needs the item below (QBCore / ESX / ox_inventory)
Config.ItemName      = 'winch_kit'  -- using this item opens the winch menu
Config.InstallPrice  = 0            -- taken from the bank on install (QBCore / ESX)
