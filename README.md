# First Person Enhanced for VODKA/LMB/Tequila

Improvements and fixes for the first-person view of VODKA, Larp More Better (LMB / LARP) and Tequila in GTA VI. Needs VISE. Single player only.

**Version 2.3.3.** Tequila 2.0 needs this version or newer. All features, settings, install steps, known limitations and the changelog are in [README.txt](README.txt).

**Mainly tested on Tequila.** The other launchers are still supported, but new versions get less testing there. Please report problems.

## What it does

- Remembers first person separately for on foot, cars, bikes, boats, planes and helicopters
- Steady first person in planes and helicopters: the view no longer jumps up and down in the cockpit
- Keeps your third-person camera distance (near or far) when you get into a vehicle in first person
- Shows the gun in your left hand in first person (experimental, on by default)
- Clean parachute landings in first person: no shaking, no getting stuck
- Steady view when you jump into water in first person (little tested)
- Steady first-person camera while getting in and out of cars
- Your body turns as fast as your mouse in first person, and no longer gets stuck at car trunks
- Throwing works in first person, and your aiming mode is remembered
- One key to change the camera, smooth fades, no underwater splash
- Third person for the kiss between Jason and Lucia, and back afterwards
- Switching between Jason and Lucia no longer hangs in first person when they are far apart
- Works together with VISF-VISE-Port: both get the mouse, scenes keep their own camera
- Tequila native before 0.8.2: view changes without the on-screen message, and your own first-person FOV (newer versions have their own settings for both)

## Install

1. Install VISE for your launcher (VODKA and LMB have it on their Mods page, Tequila does not include it).
2. Copy the `mods` and `scripts` folders into your VODKA folder (`%LOCALAPPDATA%\VODKA`), your Tequila folder, or the `bin` folder of LMB.
3. Turn on "First-person view" in the launcher's settings, then restart the game.

Settings: F4 > Extensions > First Person Enhanced for VODKA/LMB/Tequila.

## Files

| Path | What it is |
| --- | --- |
| `mods/ViewMemory.dll` | View memory, key presses, Tequila support |
| `scripts/viewmemory.luau` | View changes, fades, cameras, menu |
| `scripts/firstperson_turn.luau` | Fast body turn, also works alone |
| `source/viewmemory.c` | Source code of the DLL |
| `source/viewmemory.rc` | Name and version shown in the DLL's properties |
| `source/build.sh` | How to build the DLL (Zig 0.17.1) |

No Rockstar Games files are included. The code was written almost entirely by an AI assistant.
