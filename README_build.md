# TWD_SaintsAndSinners_bhaptics: events and building

Information for developers. To install the mod, see [README.md](README.md).

## Events in the developer portal

| Event | Plays when | Intensity | Direction |
|---|---|---|---|
| `heartbeat` | Mod connected; every second below 25 % health | 1.0 | – |
| `impact` | Health drops | 0.5 – 1.0 by damage, half while grabbed | angle if known |
| `bullethit` | Same, if the damage type sounds like a gun | 0.5 – 1.0 by damage | angle if known |
| `explosionface` (vest) | Same, if the game reports radial damage | 0.5 – 1.0 by damage | angle if known |
| `shotvisor` | Any damage; death; grabbed at head or neck | 1.0 | – |
| `death` | Player dies | 1.0 | – |
| `healing` | Health rises | 1.0 | – |
| `lungcontraction2` | Every 1.5 s while exhausted | 1.0 | – |
| `zombiegrabarm_l/r` | Grabbed by that arm | 1.0 | – |
| `zombiegrabvest_l/r` | Grabbed anywhere | 1.0 | 180 if grabbed from the back |
| `zombieholdarm_l/r` | Every second while that arm is held | 1.0 | – |
| `recoilarm_l/r`, `recoilvest_l/r` | Gun fired, melee hit, stab, weapon pulled out | 1.0, supporting hand 0.6 | – |
| | Winding a bandage | 0.75 | – |
| `eating`, `drinking`, `smoking` | Consuming something, chosen by the item's name | 1.0 | – |
| `backpackretrieve_l`, `backpackstore_l` | Backpack taken out, put away | 1.0 | – |
| `backpackretrieve_r`, `backpackstore_r` | Weapon drawn from the back, put there | 1.0 | – |
| `hipholster_l/r` | Weapon put into or drawn from the hip holster on that side | 1.0 | – |
| `lampout` | Flashlight taken out, put away | 1.0 | – |
| `bookout` | Journal taken out, put away | 1.0 | – |
| `landafterjump` | Landing | 1.0 | – |

In the portal but not used yet: `attachknife_l/r`, `backpackretrieve`, `backpackstore`, `bladehit`, `heal`, `lungcontraction1`, `onjump`, `storeshotgun_l/r`.

## How it works

Health, grabs, exhaustion, holsters and consumed items are read from the player every 100 ms, using functions and properties of the game's C++ classes. Weapons, bandages and landing use hooks on blueprint functions.

## Building

Open `TWD_SaintsAndSinners_bhaptics.sln` in Visual Studio and build the `Deploy|x64` configuration. This runs `build\deploy.ps1`, which
- copies `scripts\main.lua` and the DLLs into the game's `Mods\TWD_SaintsAndSinners_bhaptics\Scripts\` folder (path set in `GameWin64` in the `.vcxproj`)
- copies `StaticConstructObject.lua` into the game's `UE4SS_Signatures\` folder
- adds the mod to `mods.txt` if needed
- creates `release\TWD_SaintsAndSinners_bhaptics.zip`

For a release:
- `MOD_VERSION` at the top of `scripts\main.lua` has to match the release tag
- `DEBUG` has to be `false`

## Debugging

UE4SS 3.0.1 can't find the function `StaticConstructObject_Internal` in this game by itself and stops with `PS scan timed out`. The file in `ue4ss\UE4SS_Signatures\` fixes that. If the error returns after a game update, the signature in that file has to be updated.

With `DEBUG = true`, every hook registration and every effect is written to `Win64\UE4SS.log`.

Hooks are registered only once per game start. UE4SS finds them by the function's name, so they keep working after a level change; registering them again would play every effect twice.

## Credits

- **McFredward**: [twd_bhaptics](https://github.com/McFredward/twd_bhaptics), the original mod for this game (no code used)
- **Astienth**: [mod for Chapter 2](https://github.com/Astienth/TWDSS_Retribution_bhaptics_protube), weapon hooks and patterns
- **substatica**: [TWD-CH1-SDK](https://github.com/substatica/TWD-CH1-SDK), used to look up the game's classes
- Built with [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) and the [bHaptics SDK](https://www.bhaptics.com/develop)
