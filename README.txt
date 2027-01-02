First Person Enhanced for VODKA/LMB/Tequila 2.3.3
=================================================

Improvements and fixes for VODKA's first-person view (F7) in GTA VI. You can
also choose your own camera key, and the settings are in the VISE menu (F4).
It also works with Larp More Better (LMB, also called LARP) and, since 1.8.0, with
Tequila. The same files work in all three, also when several are installed. What
this text says about VODKA's first person goes for LMB and Tequila, too, unless it
says otherwise.
VODKA's "First-person view" must be ON (see INSTALL).

1. View Memory (separate first person for on foot and each type of vehicle)
   VODKA remembers only one first-person state. This pack remembers it separately
   for on foot and in vehicles and restores it whenever you get in or out.
   Press F7 (or your camera key): what you choose on foot stays for on foot, what
   you choose in a vehicle stays for that type of vehicle. Your choice is kept
   between sessions.
   Types (new in 2.1): cars, bikes (with bicycles and quad bikes), boats (with jet
   skis), planes, helicopters. Example: choose third person once in a plane, and
   planes stay in third person while cars stay in first person. Anything else
   counts as a car. After the update every type starts with your old vehicle view.
   Defaults until you change them: on foot = first person, vehicle = third person.
   VODKA's own first-person camera is used, so the F10 first-person FOV slider
   keeps working.

2. First Person Turn (the body turns as fast as the camera)
   In first person the game turns the character slowly (about 300 deg/s, even
   slower at home), and the view can only turn so far from the body, so fast
   mouse turns feel clamped and sluggish. While you turn the view in first person
   on foot, the body now turns with the camera (up to 1800 deg/s).
   It stays out of the way in third person, in vehicles (also while getting in
   or out), in cutscenes, during
   interactions (door keypads, painting...), while holding or picking up items,
   and while sitting, ragdolling, swimming, diving, climbing, vaulting, jumping,
   falling, parachuting or in melee. It only joins a turn the game itself has
   started. It also waits during melee swings, and for 2.5 seconds after the
   interact key (E, Right arrow or D-pad right), so the character can line up
   with an item you pick up. Since 2.3 it also waits while the game takes something
   for you, for example out of a car trunk. While your body is thrown around (crash, fall, jump,
   dive, getting up, in water) it keeps off, too, and for 1 second after that.
   Switch it off in the VISE menu: Fast body turn in first person.

3. Fixes for two VODKA first-person bugs (part of View Memory)
   - No more underwater sound and splash effect when you leave first person.
     VODKA's F7 exit shows the camera at the map origin (in the sea) for two
     frames. The pack switches the game's own view to third person the moment
     you press F7, so that never happens.
   - Stuck in first person and F7 only changes the FOV (VODKA issue #2782):
     if F7 fails to leave first person, the pack switches the game's view to
     third person a moment later.
   Both only react to an F7 press and leave cutscenes and interactions alone.

4. Throwing in first person (part of View Memory)
   In VODKA's first person the game greys out the throw for throwable items:
   you see the arc and the "Throw (LMB)" prompt, but nothing happens.
   Now, when you aim (right mouse) with a throwable item in first person on
   foot, the view switches to third person, so the game's own throw works.
   Throw with the left mouse button as usual. About a second after the throw,
   or after you stop aiming, the view goes back to first person by itself.
   Works with both hold-to-aim and toggle-to-aim.
   - Not affected: guns, empty hands (fists), vehicles, swimming/diving
     (the harpoon).
   - Cutscenes and death: it waits until you have control again before
     switching back.
   - Tested with the knife and the hammer. Any held item that is not a gun
     counts as throwable while you aim with it.
   - In a melee fight a short right click stays in first person; hold it for
     0.3 seconds to aim a throw.

5. Remember aiming mode (VISE menu, default ON)
   With a gun in first person on foot, the next aim comes back the way you
   last aimed: down the sights (fitted scope or iron sights) or from the
   shoulder. Press your sights key (Xbox RS, default C) while aiming to change
   it, exactly like before; the choice is kept between sessions.
   Works with hold-to-aim and toggle-to-aim, and follows your RS binding,
   also when you rebind it while playing. With RS unbound, or bound only to the
   mouse wheel, nothing is pressed and aims start from the shoulder; a wheel
   notch is not noticed as a change.
   Switch it off in the VISE menu: First Person Enhanced for VODKA/LMB/Tequila ->
   Remember aiming mode. When off, aiming behaves exactly as without the mod.

6. Smooth view switches
   Getting in or out of a vehicle and your own F7 fade to black and back when
   the view changes. The screen stays black until the camera has really
   arrived, so you don't see it jump. Throws are plain, quick cuts.
   Your own F7 switches at once (VODKA reads the key itself), so it goes
   straight to black and fades back. In a vehicle that takes only about a quarter
   of a second, so that you can see the road.

7. Remove camera-cut blink (VISE menu, EXPERIMENTAL, default OFF)
   The game plays a short "blink" on some camera cuts, for example when you
   take out the phone. Through VODKA it shows as a black flash. This removes it,
   in first and third person. Switch it on or off at any time in the VISE menu:
   First Person Enhanced for VODKA/LMB/Tequila -> Remove camera-cut blink
   (EXPERIMENTAL).
   Experimental means: it removes the blink everywhere, not only for the phone,
   and has had little testing. If a camera change looks wrong, switch it off.
   It only works on game build 1.0.2.1; on any other build it does nothing.

8. Phone calls with a weapon out
   When the game starts a call (someone calls you) and you have a weapon in
   hand in first person, the phone ends up right in front of the camera. The
   view switches to third person for such a call and back once the phone is
   away. Calls you make yourself, calls with empty hands and calls in a vehicle
   stay in your view. Switch it off in the VISE menu: Third person when someone
   calls you.

9. Cover
   In first person the game turns you back toward the camera and so out of
   cover. Taking cover in first person now switches to third person until about
   half a second after you leave it. The screen goes black for a moment both ways
   to hide the camera jump, with a shorter fade than elsewhere so it does not
   cost you time in a gunfight. Press F7 in cover if you want first person anyway.
   Aiming close to a wall, railing or car does not count as cover, nor does
   shooting from the hip there. While you shoot, cover counts at once with the
   cover button (Q, Mouse5 or RB in the stock layout), else after 0.6 seconds.
   Switch it off in the VISE menu: Third person in cover. You then stay in first
   person, but the game often drops you out of cover.

10. Change camera key (V if it is free)
   One key switches between first and third person, on foot and in vehicles. It
   does the same as F7, and the choice is remembered in the same way. F7 keeps
   working.
   The key is V, like in GTA V, but only if your key layout does not use V.
   VODKA'S DEFAULT LAYOUT USES V FOR THE MAP. Then V stays the map key, and you
   have two choices:
   - choose another camera key in the VISE menu: click "Change camera key", then
     press the new key (Esc cancels, Delete switches the key off), or
   - move "Map / View" to another key, for example M, in VODKA under
     F10 -> Key bindings. V then changes the camera.
   Keys that the game or VODKA use are refused.

11. First person in the camera menu (VISE menu, EXPERIMENTAL, default OFF)
   The game's own camera menu (hold D-pad down, or your key for it) has a hidden
   first-person entry. This option shows it: choose it with Y (or your key for
   Y). Choosing it works like F7, with the same fades and view memory.
   Experimental means: it changes game code in memory and has had little
   testing. If the camera menu misbehaves, switch it off.
   It only works on game build 1.0.2.1; on any other build it does nothing.

12. Getting in and out of vehicles in first person
   VODKA's camera kept its direction while the character swung into the seat, so
   you looked into his own body, and when getting out it whipped around. In first
   person a steady camera at the character's eyes now shows both animations.
   You cannot look around with the mouse while it is on: about 3 seconds
   getting in, 1.5 seconds getting out.
   If your vehicle view is third person, it changes once you are seated.
   Prefer to see the character getting in? Switch on "Third person while getting
   into vehicles" in the VISE menu (this was always on before 1.6.0).
   Since 2.3.1 you also look straight ahead when you change to first person in a
   vehicle with your camera key, or after getting in in third person.

13. First person as a passenger (VISE menu, default OFF, new and little tested)
   For players who use third person in vehicles: while somebody else drives and
   there is no fight, you ride along in first person. When you aim, are wanted, or
   you or the driver get attacked, your vehicle view comes back at once. First
   person returns after 5 quiet seconds.
   Press F7 (or your camera key) during the ride to change the view; that counts
   until you get out. Your remembered vehicle view stays as it is.

14. Tequila's native version: no message, own FOV (VISE menu, new and little tested)
   Tequila's native version writes "First person" or "Third person" on the screen
   at every F7, also when this pack presses it. Two settings, shown in the menu
   only there:
   - Switch view without the F7 message (default OFF): the pack changes the view
     inside Tequila instead of pressing F7, with the same fades and view memory.
     When you press F7 yourself, the message still shows; use your camera key.
   - First-person FOV: Tequila's own setting, or your own from 70 to 120 in steps
     of 5 (wider / narrower). Click the FOV line to go back to Tequila's setting.
   If a Tequila update moves these values, the pack goes back to F7 by itself and
   the entries are not shown. That is the case since Tequila 0.8.2, which has its own
   switch for the message: turn off "Camera switch notice" (F10). It also hides the
   message when this pack changes the view. For the FOV use Tequila's own setting.

15. Works together with VISF-VISE-Port, short VISF (new in 2.0, nothing to set up)
   - Mouse: when VISF runs in Tequila's native version, both wanted the mouse for
     themselves. The view twitched, and VISF's scene camera got no mouse. Now
     Tequila keeps it and VISF gets a copy of every movement.
   - View: during a VISF scene the game is in third person and this pack keeps
     off: no body turn, no view changes, and the change-camera key is left to VISF,
     which uses V, too, in some of its key presets. For first person in a scene use
     VISF's own POV cameras. Your view comes back when the scene ends.
   Without VISF nothing of this is active. Tested with VISF-VISE-Port 1.2.6 on
   Tequila 0.8.1 only. This pack does not contain or start VISF.

16. Kissing in third person (new in 2.1)
   When Jason and Lucia kiss, first person ended up inside the other one's head. Now
   the view goes to third person while they walk up to each other, and back to first
   person after the kiss. In third person nothing changes. Tested as Jason so far.
   Switch it off in the VISE menu: Third person when kissing.

17. Switching between Jason and Lucia (new in 2.1.1)
   In first person, switching to the other character could hang when they were far
   away: the game gave up after about 16 seconds and you were still the same
   character. Now the view goes to third person for the switch and back to your own
   view afterwards. There is no menu switch, because the game does not finish the
   switch in first person. Tested on Tequila only, from Jason to Lucia.

18. Steady first person in planes and helicopters (new in 2.2)
   In first person the view jumped up and down in the cockpit, most of all when you
   climb or dive. The game shakes its cockpit camera all the time. This takes the
   shake out: from about 7 or 8 cm up and down to 1 or 2 mm. It is still the game's
   own camera, so sound, zoom and looking around stay as they are.
   It removes every camera shake in first person in planes and helicopters, probably
   also the one from explosions. Third person, cars, bikes and boats are not changed.
   Tested on Tequila with a plane and a helicopter. It only works on game build
   1.0.2.1; on any other build it does nothing.
   Switch it off in the VISE menu: Steady first person in planes and helicopters.

19. Gun in your left hand (new in 2.3, VISE menu, EXPERIMENTAL,
    default ON since 2.3.2)
   In first person the game does not draw a second gun that you hold in your left
   hand: the hand looks empty, while third person shows the gun. This option draws
   it. A long gun on your back is meant to stay hidden, as before.
   It is only for guns, not for other things you carry in the left hand.
   Experimental means: it changes game code in memory and has had little testing, so
   far on Tequila only. If you see a gun where it should not be, switch it off.
   It only works on game build 1.0.2.1; on any other build it does nothing.
   The switch is in the VISE menu: Show the gun in your left hand (EXPERIMENTAL).

20. Third-person camera distance (new in 2.3.1, VISE menu, default ON)
   The game saves near or far separately for on foot, cars, bikes, boats and so on.
   But when you get in in first person and the view then goes to third person, it
   forgets to use the saved distance, and the camera stays close. Now your distance
   comes back by itself. To choose it, use the game's own way: hold D-pad down, then
   press Y. Set it once for each kind of vehicle.
   It only works on game build 1.0.2.1; on any other build it does nothing.

21. Jumping into water (new in 2.3.2, VISE menu, default ON)
    In first person the view could spin when you landed in water, because the camera
    hangs on your head and the game throws the head around there. Now you stay in first
    person and the view is held steady from the moment you land until you swim. For
    about two seconds you cannot look around. The jump itself is not changed, nor is
    walking into water or jumping in in third person. Built from two recorded jumps and
    tested with them outside the game, not yet confirmed in the game.
    Switch it off in the VISE menu: Steady first person when you jump into water.

22. Landing with a parachute (new in 2.3.2, VISE menu, default ON)
    In first person the landing shook, and you could be stuck in place until you
    jumped, because the landing and the first-person view both turn your body. Now
    the mod's own first-person camera takes over near the ground, and the game lands in
    third person behind it. You can look around all the time. About a second after the
    landing is over, the normal first person is back. Played on Tequila. For a moment
    the camera can end up inside his head while he lands.
    Switch it off in the VISE menu: Clean parachute landing in first person.

SETTINGS (F4 -> Extensions -> First Person Enhanced for VODKA/LMB/Tequila)
- Remember aiming mode                               default ON   (see 5)
- Remove camera-cut blink (EXPERIMENTAL)             default OFF  (see 7)
- Change camera key                                  V if free    (see 10)
- First person in the camera menu (EXPERIMENTAL)     default OFF  (see 11)
- Third person while getting into vehicles           default OFF  (see 12)
- Third person in cover                              default ON   (see 9)
- Third person when someone calls you (weapon out)   default ON   (see 8)
- Third person when kissing                          default ON   (see 16)
- Steady first person when you jump into water       default ON   (see 21)
- Clean parachute landing in first person            default ON   (see 22)
- Steady first person in planes and helicopters      default ON   (see 18)
- Keep your third-person camera distance             default ON   (see 20)
- Show the gun in your left hand (EXPERIMENTAL)      default ON   (see 19)
- Fast body turn in first person                     default ON   (see 2)
- First person as a passenger                        default OFF  (see 13)
Only in Tequila's native version:
- Switch view without the F7 message                 default OFF  (see 14)
- First-person FOV, wider, narrower                  Tequila's    (see 14)
Changes apply at once and are kept between sessions.

REQUIREMENTS
- VODKA, Larp More Better or Tequila, with VISE. Tested on VODKA 0.9.2 with VISE
  0.9.9, Larp More Better 0.8.1 and Tequila 0.7.2 to 2.0.0 with VISE 0.9.10, GTA VI
  build 1.0.2.1. The fix for Tequila 2.0 was played on Tequila 2.0.0 on foot, in a
  car, in a helicopter and while throwing.
  Tequila 2.0 needs version 2.3.3 or newer of this pack.
  New versions are now mainly tested on Tequila. The other launchers are still
  supported, but get less testing, so please report problems there.
- For the settings: VISE's menu (vise-menu, part of VISE). Without it all
  settings keep their defaults.
- VODKA "First-person view" ON (see INSTALL, step 2)
- VODKA "First-person key" not set to Off (F7 is the default;
   LMB always uses F7; Tequila's key can be changed since 1.0.1, but do not turn it off)
- VODKA "Native mods" enabled (it is by default)
- Single player only

INSTALL
1. Copy the "mods" and "scripts" folders into your VODKA folder
(usually %LOCALAPPDATA%\VODKA), so you end up with:
  VODKA\mods\ViewMemory.dll
  VODKA\scripts\viewmemory.luau
  VODKA\scripts\firstperson_turn.luau
2. Turn ON "First-person view" in VODKA: in the launcher under Settings -> Game
   -> Camera, or in the game under F10 -> Display -> Camera. F7 and this pack
   turn the same switch off and on whenever the view changes, so it is normal
   that it shows Off while you are in third person.
3. Start (or restart) the game.
4. Optional: choose your camera key in the VISE menu (F4, see 10).

INSTALL IN LARP MORE BETTER (LMB)
1. Install VISE: larp-launcher.exe -> Mods -> Install VISE.
2. Copy the "mods" and "scripts" folders into the "bin" folder of LMB (the one
   with larp.exe), so you end up with:
  bin\mods\ViewMemory.dll
  bin\scripts\viewmemory.luau
  bin\scripts\firstperson_turn.luau
3. Start the game and turn ON "First-person view": F10 -> Controls, or press F7.

INSTALL IN TEQUILA (classic and native version)
1. Tequila does not include VISE. Put the VISE files into your Tequila folder (the
   one with tequila-launcher.exe) first.
2. Copy the "mods" and "scripts" folders into the same folder, so you end up with:
  Tequila\mods\ViewMemory.dll
  Tequila\scripts\viewmemory.luau
  Tequila\scripts\firstperson_turn.luau
   Copy them by hand: Tequila's Mods page only fills the "mods" folder.
3. Start the game and turn ON "First-person view" in the settings, or press F7.

Several launchers installed? Copy the files into each. Each copy uses only its own
launcher's settings and remembers its own views.

You only need First Person Turn? Copy just scripts\firstperson_turn.luau.
It does not need the DLL or anything else from VODKA except VISE. Its menu
switch is part of viewmemory.luau; without that file it is always on.

UNINSTALL
Delete these files from your VODKA folder (LMB: from its bin folder):
  mods\ViewMemory.dll, mods\ViewMemory.ini, mods\ViewMemory.log,
  scripts\viewmemory.luau, scripts\firstperson_turn.luau

HOW IT WORKS (for the curious)
- viewmemory.luau (VISE script) detects on foot / in vehicle and writes it to
  scripts\.data\viewmemory.json when it changes.
- ViewMemory.dll is loaded by VODKA into the game and closes with it. It reads
  that file and VODKA's settings.ini (first_person = on/off), keeps your choices in
  mods\ViewMemory.ini, and presses the first-person key once when the view has
  to change, or when you press the change-camera key or choose first person in
  the camera menu, ONLY while the game window is focused. Apart from the sights key
  below it sends no other input. It makes no network connections and writes
  only its own ViewMemory.ini and ViewMemory.log.
- For "Remember aiming mode" the DLL presses your RS (sights) binding once at
  the start of an aim, when you last aimed down the sights, ONLY while the
  game window is focused. It never shoots, clicks or throws for you (unless
  you bound RS to a mouse button: then that button is what it presses).
  It also tells viewmemory.luau which keys are bound to RS and which keys
  VODKA's bindings.ini uses, through a small memory page inside the game, so
  your own presses are recognised and used keys are refused.
- "Remove camera-cut blink": while it is on, ViewMemory.dll redirects one call
  in the game's memory (the lookup of an effect before it plays) through a small
  filter that hides only the blink, and only if the code there is exactly what
  it expects. Switching it off puts the original call back. No game file is
  changed. ViewMemory.log notes each skipped blink.
- "First person in the camera menu": while it is on, ViewMemory.dll changes three
  places in the game's memory: the hidden entry is registered, reported as
  available, and choosing it presses the first-person key instead of the game's
  own switch. Again only if the code there is exactly what it expects;
  switching it off puts the original code back. No game file is changed.
- "Steady first person in planes and helicopters": the game keeps the still camera
  position and a second, shaken copy that it draws. While the option is on,
  ViewMemory.dll replaces one function address in the game's memory with its own
  function, which copies the still position over the shaken one, only in first person
  in planes and helicopters. Again only if the code there is exactly what it expects;
  switching it off puts the original address back. No game file is changed.
- "Keep your third-person camera distance": right after the view goes from first to
  third person, ViewMemory.dll sets the distance in the game's memory to the one the
  game has saved, if it is another. One number; no game code and no game file is changed.
- "Show the gun in your left hand": while it is on, ViewMemory.dll redirects one call in
  the game's memory (the check whether a gun is hidden in first person) through its own
  function. A gun attached to the left hand is drawn, for every other gun the game's own
  answer counts. Again only if the code there is exactly what it expects; switching it
  off puts the original call back. No game file is changed.
- VODKA's settings.ini is found automatically: the data folder the launcher
  gives the game (LARP_DATA_DIR), a portable install's launcher-config.json or
  data folder beside vodka.exe, %LOCALAPPDATA%\larp\data, or
  %APPDATA%\app.skuza.vodka\data. ViewMemory.log lists the folders it checked.
- In Larp More Better the DLL reads the first-person setting and the keys from
  lmb.toml instead (it never writes to it) and ignores VODKA's files.
- In Tequila the DLL reads Tequila's own settings.ini and ignores VODKA's files. It
  presses F7 there, or the first-person key you set in Tequila 1.0.1 or newer.
- In Tequila's native version, "Switch view without the F7 message" and your own
  first-person FOV change two values in Tequila's memory: first person on/off and
  its FOV. Only if the code that uses them is exactly what the DLL expects. No
  file of Tequila is changed, and after a restart Tequila starts with its own.
- With VISF in Tequila's native version, the DLL redirects three Windows calls in
  memory (how VISF asks for the mouse, how VISF and Tequila read it), so that both
  get it. It also reads VISF's own log, logs\visf.log, to know when a scene runs.
  Mouse movements are only passed on inside the game, never stored.
- The first-person key is found automatically: VODKA's own first-person key
  setting (VODKA 0.9.1 and newer), otherwise a binding in bindings.ini, otherwise
  F7. If you switched that key off in VODKA, the views cannot be switched.
- For throws, viewmemory.luau reports a short "throw" state while you aim
  with a throwable item; ViewMemory.dll then switches to third person and back
  to your remembered on-foot view afterwards (the same single F7 press). It
  never clicks or throws for you.
- viewmemory.luau also handles the two F7 fixes with the game's own
  CAMERA::_SET_VIEW_MODE_FIRST_PERSON(false), only right after an F7 press or
  while a phone call keeps the game in first person (see 8).
- While you get in or out of a vehicle in first person, viewmemory.luau shows a
  script camera at the character's face and hands back to the game's camera
  afterwards (after 8 seconds at the latest).
- firstperson_turn.luau turns the player toward the camera with the game's own
  ENTITY::SET_ENTITY_HEADING while the view is being turned.
- The fades are a full-screen rectangle drawn with the game's own sprites
  (VISE's library scripts\lib\ui_kit_draw.luau). VISE's HUD overlay is only the
  backup: with frame generation it is missing or flashes, depending on the
  VISE version.
- Logs: mods\ViewMemory.log and VODKA\vise.log (prefixes "viewmemory:" and "fpturn:").
- Full source code is in the "source" folder. Build: source\build.sh (Zig 0.17.1).

KNOWN LIMITATIONS
- Switching between Jason and Lucia: played on Tequila native 0.8.3-rc2 only. VODKA,
  Vodka Continued and LMB have the same fix, but it has not been played there yet.
- A view for each type of vehicle: played with cars, bikes, planes and helicopters so
  far. Boats work the same way, but are only tested in a simulation yet.
- The steady view in planes and helicopters, the gun in the left hand, the fix for
  car trunks and the camera distance have only been played on Tequila yet, the
  distance with boats and cars only.
- Holding a knife in first person, the arm looks bent a second or two after
  you draw it. That is the game's normal knife stance seen through VODKA's
  head camera (the same pose shows in third person); this pack can't change it.
- With frame generation on, the fades need VISE's ui_kit library. Without it
  the view changes with a plain cut or the fade flashes, depending on the VISE
  version.
- Getting in and out in first person: the zoom changes, because the game's
  vehicle view is closer than the view on foot. This can still look like a
  small jump.
- Getting in and out in first person is tested with cars only, not with
  motorbikes, boats or aircraft.
- Looking ahead (2.3.1): your camera key was played on Tequila, the option "Third
  person while getting into vehicles" only in a simulation. Pressing F7 itself in a
  vehicle is not covered: the launcher switches at once, and you keep looking where
  the third-person camera looked. Use your camera key instead.
- First person as a passenger has had little testing, above all in fights. If the
  view does not change when it should, switch it off and post vise.log.
- Larp More Better and Tequila: use F7 or your camera key to change the view, not
  their controller "First-person shortcut". They do not save that change, so the
  pack cannot see it.
- If you moved "interact" to another key, the body turn does not know it and does
  not wait after a pickup.

TROUBLESHOOTING
- No first person at all: turn on "First-person view" in VODKA (see INSTALL,
  step 2) and check that "First-person key" is not Off.
- V opens the map instead of changing the camera: your key layout uses V for
  the map (the default in VODKA and LMB). See 10.
- Tequila 2.0 and the view does not switch by itself: update to 2.3.3 or newer.
- ViewMemory.log says "no data from viewmemory.luau yet": the DLL works, but
  the scripts don't run. Check that VISE is installed (VODKA\vise.log must
  exist), that no other loader such as ViceHook.dll in mods\ replaces VISE
  (both need xinput1_4.dll), and that the file is really named
  viewmemory.luau (turn on file extensions in Explorer; .lua is ignored).
- Anything else: post mods\ViewMemory.log and the vise.log lines starting
  with "viewmemory:" or "fpturn:".

COMPATIBILITY
- View Memory works with VODKA, Larp More Better and Tequila (it uses their F7
  first person and their settings files). In other launchers it does nothing.
- First Person Turn should work wherever VISE runs, but is tested on these three
  only.
- NativeFirstPerson: do not use it together with the camera menu option. Both
  change the same menu; this pack leaves the menu alone if it finds other code.
- VISF-VISE-Port: supported since 2.0.0 (see 15).
- HotCoffee: V is its key for the next animation, so the change-camera key is
  ignored during its scenes.
- Some antivirus programs may be wary of an unsigned DLL that sends a key press
  and changes the game in memory (the steady view in aircraft and the three
  experimental options).
  The full source code is included so you can check or build it yourself.
- Microsoft Defender reports the ViewMemory.dll of 2.0.0 as "Wacatac.B!ml" since
  29 December 2026. Names ending in "!ml" are guesses by machine learning. The
  DLL is built from the included source and makes no network connections. Since 2.1.0
  it carries its name, version and source address (Properties > Details). On 2 January
  2027 it also reported the DLLs of 2.1.1 and 2.3.0 ("Wacatac.C!ml", "Wacatac.B!ml").
  If you still have one of those, take the newest version instead. If your
  antivirus reports it, please tell me the exact name and the mod version.

THANKS
NativeFirstPerson (0xAuro) and @reqlay for finding the game's hidden first-person
camera menu entry. No code from NativeFirstPerson is used.

CHANGES
2.3.3  Fixed: with Tequila 2.0 the mod no longer switched the view by itself (no
       remembered views, no third person in cover or when throwing, the camera key did
       nothing). Tequila 2.0 keeps a second copy of the script files in native\scripts,
       and the DLL looked there instead of in the main folder.
       New: if you have changed Tequila's own first-person key (possible since Tequila
       1.0.1), the mod uses that key now instead of always pressing F7.
       Fixed: if another window was in front of the game just when the view had to
       change, the next fade to black could be missing, and a parachute landing right
       after it could shake again. Tested outside the game only.
       Updating from 2.3.2: close the game and replace mods\ViewMemory.dll and
       scripts\viewmemory.luau. From older versions: replace all three files.
       ViewMemory.log shows "ViewMemory 1.19 loaded".
2.3.2  Changed: the gun in your left hand is now shown by default (see 19). If you have
       used the switch in the VISE menu before, your own choice stays.
       Fixed: the screen could go black for over a second although the view did not
       change, for example at the first vehicle after starting the game (reported on
       LMB). Now it only goes black when the view really changes, and if the change
       does not come, the black ends early.
       Fixed: in first person the view could spin when you jumped into water. Now it is
       held steady until you swim (see 21). Not yet confirmed in the game. There is a
       switch in the VISE menu, on by default.
       Fixed: landing with a parachute in first person shook, and you could be stuck
       until you jumped (see 22). There is a switch in the VISE menu, on by default.
       Updating from any older version: close the game and replace all three files.
       ViewMemory.log shows "ViewMemory 1.18 loaded".
2.3.1  Fixed: in a vehicle, first person could look to the side, in the direction you
       looked before getting in. It happened when you changed to first person with
       your camera key, and could happen with "Third person while getting into
       vehicles" switched on. Now you look straight ahead.
       Fixed: your third-person camera distance (near or far) was lost when you got
       into a vehicle in first person. Now it comes back by itself (see 20). There is
       a switch in the VISE menu, on by default.
       Updating from 2.3.0: close the game and replace mods\ViewMemory.dll and
       scripts\viewmemory.luau. From older versions: replace all three files.
       ViewMemory.log shows "ViewMemory 1.17 loaded".
2.3.0  New (experimental): see the gun in your left hand in first person. Before, the
       hand looked empty. Off by default; switch it on in the VISE menu (see 19).
       Fixed: when you took something out of a car trunk in first person, you could be
       stuck for several seconds. The fast body turn got in the way of the game.
       Updating from any older version: close the game and replace all three files.
       ViewMemory.log shows "ViewMemory 1.16 loaded".
2.2.1  Fixed: when you changed the view while driving fast, the screen stayed black for
       1.5 seconds or longer, long enough to crash. Now you see the road again after
       about a quarter of a second, at any speed.
       Updating from 2.2.0: replace only scripts\viewmemory.luau. The DLL is the
       same as in 2.2.0. From older versions see 2.2.0.
2.2.0  New: steady first person in planes and helicopters. The view no longer jumps up
       and down in the cockpit when you climb or dive (see 18). VISE menu, default ON.
       Updating from 1.9.2 or newer: close the game and replace
       mods\ViewMemory.dll and scripts\viewmemory.luau. From older versions:
       replace all three files. ViewMemory.log shows "ViewMemory 1.15 loaded".
2.1.1  Fixed: in first person, switching between Jason and Lucia could hang when they
       were far apart, and you stayed the same character. The view now goes to third
       person for the switch and back afterwards (see 17).
       Updating from 2.1.0: replace only scripts\viewmemory.luau. From older
       versions see 2.1.0.
2.1.0  New: the view is remembered separately for cars, bikes, boats, planes and
       helicopters (see 1). Nothing to set up; your old vehicle view is the start.
       New: when Jason and Lucia kiss, the view goes to third person and back
       afterwards (see 16). VISE menu, default ON.
       Changed: ViewMemory.dll now contains its name, version and source address.
       Microsoft Defender started to report the DLL of 2.0.0 by mistake (see
       COMPATIBILITY).
       Tequila 0.8.2 has its own switch for the "First person" / "Third person"
       message: "Camera switch notice" in F10. The pack's own switch and FOV
       setting are not shown there (see 14).
       Updating from 1.9.2 or newer: close the game and replace
       mods\ViewMemory.dll and scripts\viewmemory.luau. From older versions:
       replace all three files.
2.0.0  New: support for VISF-VISE-Port (see 15). In Tequila's native version the
       view twitched as soon as VISF was running, and VISF's scene camera did not
       get the mouse. During VISF's scenes the change-camera key and the views are
       now left to VISF, and your view comes back afterwards. Nothing to set up.
       Tested with VISF-VISE-Port 1.2.6 on Tequila 0.8.1 only.
       Updating from 1.9.2 or 1.9.3: close the game and replace
       mods\ViewMemory.dll and scripts\viewmemory.luau. From older versions:
       replace all three files. If you have 1.9.4, you already have these files.
1.9.3  Fix, only for Tequila's native version: after the update to Tequila 0.8 the
       "First person" / "Third person" message came back and the first-person FOV
       from the VISE menu did nothing. Both work again; 0.7.2 is still supported.
       Updating from 1.9.2: close the game and replace mods\ViewMemory.dll. From
       older versions: close the game and replace all three files.
1.9.2  Fix: shooting from the hip next to a car, wall or railing could jump to
       third person and back, as if you had taken cover.
       The 1.9.1 fix is now confirmed in the game for a fall with ragdoll and
       getting up; a car crash and a dive into water are not confirmed yet.
       New versions are now mainly tested on Tequila.
       Updating from 1.9.1: replace scripts\viewmemory.luau. From 1.9.0: also
       scripts\firstperson_turn.luau. From older versions: close the game and
       replace all three files.
1.9.1  Fix: the view could start spinning in first person after a car crash, a
       jump or a dive into water. The fast body turn now keeps off while your
       body is thrown around, and for 1 second after that. Tested in a
       simulation, not yet confirmed with a real crash or dive in the game.
       Updating from 1.9.0: replace scripts\firstperson_turn.luau. From older
       versions: close the game and replace all three files.
1.9.0  New, only for Tequila's native version (see 14): change the view without
       Tequila's "First person" / "Third person" message (off by default), and
       set the first-person FOV in the VISE menu. Little tested so far.
       Nothing changes in VODKA, Larp More Better and Tequila classic.
       New name: First Person Enhanced for VODKA/LMB/Tequila, also in the F4
       menu. Your settings stay.
       Updating from 1.8.0: close the game and replace mods\ViewMemory.dll and
       scripts\viewmemory.luau. From older versions: replace all three files.
1.8.0  New: works with Tequila, too, in its classic and its native version. See
       INSTALL IN TEQUILA. Older versions could crash its native version while
       the game was starting.
       New name: VODKA/LMB/Tequila First Person Enhanced.
       Fix: Remember aiming mode could change to the shoulder by itself when one
       press of the sights key was counted twice.
       Updating: close the game and replace all three files.
1.7.1  Fix: the screen could fade to black in the middle of a cutscene, for
       example when your character got in or out of a vehicle there. The pack no
       longer fades in cutscenes. Fades of the game itself are not touched.
       Updating from 1.7.0: replace scripts\viewmemory.luau. The other two files
       are unchanged.
1.7.0  New: works with Larp More Better (LMB / LARP), too, also when VODKA is
       installed on the same PC. See INSTALL IN LARP MORE BETTER.
       New name: VODKA/LMB First Person Enhanced (was VODKA First Person Enhanced).
       Updating: close the game and replace all three files.
1.6.3  New: First person as a passenger, a switch in the VISE menu, default OFF
       (see 13).
       Changed, after player reports about slow pickups and clunky melee in first
       person: the fast body turn waits after the interact key and during melee
       swings, and a short right click in a melee fight no longer switches to
       third person. Please report whether this helps.
       Updating from 1.6.0, 1.6.1 or 1.6.2: replace both .luau files in
       scripts\. The DLL is unchanged.
1.6.2  Fix: Remember aiming mode sometimes did not bring the sights back in a
       shootout, mostly after shooting from the hip.
       Fix: pressing the sights key yourself when the sights were missing was
       remembered as shoulder aim.
       Updating from 1.6.0 or 1.6.1: replace scripts\viewmemory.luau, nothing
       else.
1.6.1  Fix: the character's own face and beard flashed in front of the camera at
       the start of getting into a vehicle in first person, most of all when
       running up to it.
       Updating from 1.6.0: replace scripts\viewmemory.luau, nothing else.
1.6.0  New: getting in and out of vehicles in first person with a steady camera
       (see 12). Before, you looked into the character's body or the camera
       whipped around.
       New: four switches in the VISE menu: third person while getting into
       vehicles, in cover and on calls, and the fast body turn.
       Changed: getting in no longer switches to third person by default. For
       the old behaviour switch on "Third person while getting into vehicles".
       Updating from 1.5.0 or 1.5.1: replace both .luau files in scripts\. The
       DLL is unchanged. From older versions: replace all three files.
1.5.1  Fix: aiming close to a wall, railing, car or on a boat jumped to third
       person and straight back.
       Fix: after a phone call the pack could take first person for stuck and
       show a hint to press F7. That hint is removed.
       Phone calls started by the game are now recognised by how the call
       starts, not only the ringing ones (see 8).
       Updating from 1.5.0: replace scripts\viewmemory.luau, nothing else.
1.5.0  New: change camera key for on foot and in vehicles: V if your key layout
       does not use it, or any free key you choose in the VISE menu (see 10).
       New (experimental): first person in the game's own camera menu. Off by
       default; switch it on in the VISE menu (see 11).
       Fix: the fades flashed on VISE 0.9.9 with frame generation on.
       Cover: shorter fades, and first person comes back sooner.
       Follows VODKA's own first-person key setting (VODKA 0.9.1 and newer).
       Updating from 1.4.1: close the game, replace mods\ViewMemory.dll and
       scripts\viewmemory.luau. ViewMemory.log shows "ViewMemory 1.8 loaded".
       From older versions: replace all three files.
1.4.1  New: cover works when you play in first person. The view switches to third
       person while you are in cover (see 9).
       Fix: First Person Turn no longer turns the body in cover.
       Updating from 1.4.0: replace both .luau files.
1.4.0  New (experimental): Remove camera-cut blink, no more black flash when you
       take out the phone. Off by default; switch it on in the VISE menu.
       If you used the separate NoCutBlink.dll, delete it from mods\.
       New: third person during an incoming call answered with a weapon out (the
       phone covered the first-person camera).
       Fix: the screen could stay black: a cancelled vehicle entry followed by
       a throw aim, getting out and starting to get back in (first person in
       vehicles), or loading / a stall in the middle of a fade.
       Fix: F7 during a cutscene no longer blacks it out, and a cutscene's
       camera is no longer saved as your own view.
       Fix: Remember aiming mode now follows all keys you bound to RS (before,
       only C and the middle mouse button were noticed), and no longer presses
       C when RS is unbound or on the mouse wheel.
       Fix: the fades now also show with frame generation on. Before, the
       view change waited for a fade that was never drawn.
       Fix: First Person Turn waits for the game to turn the body again after
       third person or an interaction (possible camera jerk).
       Fix: wrong F7 press when VODKA's settings file was locked at start;
       log paths with special letters were blank.
       Updating: close the game, replace mods\ViewMemory.dll and both .luau
       files. ViewMemory.log shows "ViewMemory 1.7 loaded".
1.3.3  With first person in vehicles too, getting in plays in third person and
       first person comes back once you are seated.
1.3.2  Fix: quick re-aims sometimes cancelled the aim instead of going back to
       the sights.
1.3.1  Throws switch with a plain cut instead of a fade.
1.3.0  New: Remember aiming mode (VISE menu, default ON): aims come back down
       the sights or from the shoulder, the way you last aimed.
       New: every first/third person switch fades to black and back (vehicles,
       throws, F7); the fade waits until the camera has really moved.
       Getting into a vehicle switches view at the start of the entry, so the
       head no longer twists through the entry animation.
       Throwing: works with toggle-to-aim; the harpoon (swimming/diving) no
       longer triggers the throw view.
       Updating: close the game, replace mods\ViewMemory.dll and both .luau
       files. ViewMemory.log shows "ViewMemory 1.3.1 loaded".
1.2.0  New: throwing works in first person. Aiming with a throwable item
       (knife, hammer...) switches to third person for the throw and back
       to first person afterwards.
       First Person Turn: no longer turns the body while you get into or out
       of a vehicle (camera jumps during vehicle entry).
       ViewMemory.dll: more robust when a file is read while being written,
       and never saves its own late key press as your view choice.
       Updating: close the game, replace mods\ViewMemory.dll and both .luau
       files. ViewMemory.log now shows "ViewMemory 1.2.1 loaded".
1.1.1  Fix: ViewMemory did nothing on portable VODKA installs and custom data
       folders ("settings.ini not found, ViewMemory idle" in ViewMemory.log).
       It now uses the data folder VODKA itself uses, and waits for
       settings.ini instead of giving up. Updating: replace mods\ViewMemory.dll
       (close the game first). The .luau files are unchanged from 1.1.0.
1.1.0  Fix: no underwater sound/effect when leaving first person (VODKA bug).
       Fix: way out of the "stuck in first person, F7 only changes FOV" state.
       First Person Turn: no more camera jerks during interactions (door
       keypads, painting) and when picking up or holding items (photos).
       Updating: replace both .luau files; ViewMemory.dll is unchanged.
1.0.1  Documentation and images only: author name removed. No code changes.
1.0.0  First release.

This mod contains:
– No files belonging to Rockstar Games
– No port or files required for a port
– No bypassing of anti-piracy protections
