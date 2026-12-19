# TWD_SaintsAndSinners_bhaptics
bhaptics support for The Walking Dead: Saints & Sinners

This is for the first game. It works on its own: you don't need an old version of the game or a separate program. If you used [McFredward's mod](https://github.com/McFredward/twd_bhaptics) before, don't start its `bhaptics_twd.exe` any more.

## Installation
1. Download [UE4SS v3.0.1](https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v3.0.1/UE4SS_v3.0.1.zip) and unzip the contents into the folder `TWD\Binaries\Win64` in your game folder (in Steam, right-click the game and go to "Manage" → "Browse local files"). You should then have `dwmapi.dll`, `UE4SS.dll` and a folder `Mods` next to `TWD-Win64-Shipping.exe`.
2. Download the [latest release](https://github.com/floh-bhaptics/TWD_SaintsAndSinners_bhaptics/releases/latest/download/TWD_SaintsAndSinners_bhaptics.zip) of the mod, unzip it anywhere and run `Install.bat`. It finds the game (or asks you for the folder) and copies the mod into it.
3. Start the bHaptics Player, then the game. There should be a heartbeat on startup to show you that the mod is working.

## Supported effects
- **Damage:** hits, bullets and explosions with direction, death
- **Health:** heartbeat at low health, healing, bandaging
- **Exhaustion:** heavy breathing
- **Walkers:** being grabbed and held, on the arm they hold
- **Guns:** recoil on the hands that hold the gun
- **Melee:** hitting, stabbing, pulling the weapon out
- **Eating, drinking, smoking**
- **Carrying:** backpack, back and hip holsters, flashlight and journal
- **Landing** after a jump or fall

## Credits
- **McFredward**: the [original mod](https://github.com/McFredward/twd_bhaptics) for this game
- **Astienth**: weapon hooks and several patterns from his [mod for Chapter 2](https://github.com/Astienth/TWDSS_Retribution_bhaptics_protube)
