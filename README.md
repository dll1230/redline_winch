# Redline Winch: free FiveM winch system

Bolt a winch anywhere on your car, walk the cable out by hand, hook it to another car or a tree, and reel in with a wireless remote. Hook a tree and the winch drags **your own car** out of the ditch.

**Free and open source (MIT).** Works **standalone**, on **QBCore** or on **ESX**. The framework is detected automatically. No database and no streamed files: it uses GTA's own winch and hook models.

![Pulling the cable out](docs/cable.webp)

## Features

- **Place it anywhere on the car.** A placement camera with a see-through winch you move with WASD (Q/E for height), plus preset spots: front bumper, rear bumper, roof, bed/boot.
- **Size and rotation editor.** Mouse wheel resizes it (50%–250%). Rotate, tilt and roll it freely, turn it 180° with **R** or flip it upside down with **F**. **C** resets.
- **Pull the cable out by hand.** Walk up to the winch, press **E**, and the cable pays out from the drum as you walk, until it runs out.
- **Hook anything.** Hook other cars (the hook snaps to the nearest point on the body), or trees, poles, rocks and walls, wherever you're looking.
- **Wireless remote.** Hold **Page Up** to reel in and **Page Down** to reel out, on foot or from the driver's seat.
- **Self-recovery.** Hooked to a tree or pole, the winch pulls your own car in.

![Hooked to a tree](docs/hooked.webp)

- **Weight-based pulling.** Car to car, the lighter one moves more. A heavy truck drags a hatchback, not the other way round.
- **Synced to everyone.** Every player sees the winch, the cable, the hook and the pull.
- **Saved per car.** Placement, speed and cable length are saved by plate and come back when the car is spawned again.
- **Menu.** Shows winch status, a live cable length readout, hold-to-reel buttons, speed and cable length sliders, and move or remove.

![Winch menu](docs/menu.webp)

## Install

1. Put the `redline_winch` folder in your server's `resources` folder.
2. Add this to `server.cfg` (after `qb-core` / `es_extended` if you use one):
   ```
   ensure redline_winch
   ```
3. Restart the server. Needs OneSync (on by default on current servers).

## Usage

| Do this | How |
|---|---|
| Open the menu | Sit in or stand next to a car and type **`/winch`** |
| Place / move the winch | **Place winch** in the menu, then WASD + Q/E to move, 1-4 for presets, **Enter** to save |
| Resize / rotate | Mouse wheel = size, ←/→ rotate, ↑/↓ tilt, Z/X roll, **R** turn 180°, **F** flip over, **C** reset, hold **Shift** for fine steps |
| Pull the cable out | Walk up to the winch and press **E** |
| Hook a car / tree | Walk the hook up to it and press **E** (a red dot shows where it'll go) |
| Drop the hook | **G** while holding it |
| Reel in / out | Hold **Page Up** / **Page Down** (rebind in Settings > Key Bindings > FiveM) |
| Unhook | Press **E** at the hook or the winch, or **Release hook** in the menu |

## Framework setup (QBCore / ESX)

Using an installed winch is open to everyone. These options only limit who can **install, move or remove** one:

| Option | What it does |
|---|---|
| `Config.Jobs = { mechanic = 0 }` | Only these jobs (at or above that grade) can install winches |
| `Config.RequireOnDuty = true` | QBCore: must be on duty |
| `Config.RequireItem = true` | Must have the `winch_kit` item. Using the item opens the menu. |
| `Config.InstallPrice = 500` | Takes this from the bank when a winch is installed |

### Adding the winch kit item

**QBCore** (`qb-core/shared/items.lua`):
```lua
winch_kit = { name = 'winch_kit', label = 'Winch Kit', weight = 8000, type = 'item', image = 'winch_kit.png', unique = false, useable = true, shouldClose = true, description = 'Bolt a winch onto a car' },
```

**ESX** (run in your database):
```sql
INSERT INTO items (name, label, weight) VALUES ('winch_kit', 'Winch Kit', 8);
```

**ox_inventory** (`ox_inventory/data/items.lua`):
```lua
['winch_kit'] = {
    label = 'Winch Kit', weight = 8000, close = true,
    client = { export = 'redline_winch.useKit' },
},
```

## Config

Everything is in [`config.lua`](config.lua) and every setting is commented. The main ones:

| Setting | What it does | Default |
|---|---|---|
| `Config.Command` | Command that opens the menu | `winch` |
| `Config.Cable` | Cable length range players can pick | 10–50 m |
| `Config.Speed` | Winch speed range players can pick | 0.5–3 m/s |
| `Config.PullStrength` | How hard the winch can pull | `9.0` |
| `Config.Scale` | Smallest / biggest winch size | 0.5–2.5 |
| `Config.RopeType` | Cable look (1 = thick rope, 4 = steel cable) | `4` |
| `Config.RemoteRange` | Wireless remote range | `40` m |
| `Config.Models` | Winch and hook models | GTA's `prop_bison_winch` / `prop_rope_hook_01` |

## Need custom work?

This script is free. If you want something built for your server, like a custom script, a framework conversion (ESX ⇄ QBCore), a fix, or a full server build, I take commissions:

**Fiverr: [Redline Dev](https://www.fiverr.com/YOUR_FIVERR_USERNAME)**

## License

[MIT](LICENSE). Use it, edit it and ship it on your server. Credit is appreciated, not required.
