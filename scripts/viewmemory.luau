--!strict
-- ViewMemory (game side), part of First Person Enhanced for VODKA/LMB/Tequila.
--
-- Tells ViewMemory.dll whether the player is on foot, in a vehicle or throwing.
-- The DLL remembers VODKA's F7 first-person state per context and restores it by
-- pressing F7, because a script cannot press keys. This script also:
--   * fades to black over vehicle and F7 view switches (throws are plain cuts),
--   * switches to third person while a throwable item is aimed in first person,
--   * switches to third person for an incoming call answered with a weapon out,
--   * switches to third person while in cover,
--   * switches to third person while the game changes between Jason and Lucia,
--   * brings back sights / shoulder aim on the next aim (VISE menu switch),
--   * changes the camera with a key of the player's choice (default V, VISE menu),
--   * works around two VODKA F7 bugs (see "F7 fixes").
--
-- Output: vise.storage key "state" -> scripts/.data/viewmemory.json
--   ctx   = "none" | "foot" | "vehicle" | "bike" | "boat" | "plane" | "heli"
--           | "throw" (forced third person, never remembered)
--   sight = number; a new value asks the DLL for one press of the sights key
--   view_toggle = number; the same for VODKA's first-person key
-- Written only on a change, never per tick. The DLL also reads four menu switches:
-- "no_cut_blink" removes the game's camera-cut blink, "camera_menu_slot" adds first
-- person to the game's own camera menu (nil = never touched = off for both),
-- "left_hand_gun" shows the gun in the left hand and "steady_air_view" keeps the view
-- still in planes and helicopters (nil = on for both).

local VERSION = "1.66"

local function log(m: string)
    vise.log("viewmemory: " .. m)
end

if not vise.native.available() then
    log("natives unavailable, not running")
    return
end

-- ---------------------------------------------------------------- game state
local NULL_SCENE = string.rep("\0", 16) -- empty scene handle = "any scene"

local function native_true(name: string, sig: string, ...: any): boolean
    local ok, v = pcall(vise.native.call, name, sig, ...)
    return ok and v == true
end

local function in_first_person(): boolean
    return native_true("CAMERA::_IS_IN_FULL_FIRST_PERSON_MODE", "->b")
end

-- HotCoffee tells us while one of its scenes runs (every half second): body and
-- view are its own then.
local scene_until = 0.0
pcall(function()
    vise.events.on("hotcoffee_scene", function(p: any)
        scene_until = if type(p) == "table" and p.active == false then 0.0 else vise.time.clock() + 1.5
    end)
end)

-- The game, not a cutscene or interaction scene, owns the camera.
local function camera_is_ours(ped: string): boolean
    return not (scene_until > 0 and vise.time.clock() < scene_until)
        and native_true("CAMERA::IS_GAMEPLAY_CAM_RENDERING", "->b")
        and not native_true("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
        and not native_true("ANIMSCENE::IS_ENTITY_PLAYING_ANIM_SCENE", "h,i32,h->b", ped, 31, NULL_SCENE)
end

local function in_water(ped: string): boolean
    return native_true("PED::IS_PED_SWIMMING", "h->b", ped) or native_true("PED::IS_PED_DIVING", "h->b", ped)
end

-- 0 = empty hands, nil = unavailable.
local function selected_weapon(ped: string): number?
    local ok, weapon = pcall(vise.native.call, "WEAPON::GET_SELECTED_PED_WEAPON", "h->u32", ped)
    return if ok and type(weapon) == "number" then weapon else nil
end

-- nil = the check itself failed.
local function is_gun(weapon: number): boolean?
    local ok, gun = pcall(vise.native.call, "WEAPON::IS_WEAPON_A_GUN", "u32->b", weapon)
    return if ok then gun == true else nil
end

-- ---------------------------------------------------------------- saved settings
local function stored(key: string, default: boolean): boolean
    local v = vise.storage.get(key)
    return if type(v) == "boolean" then v else default
end

local remember_sights = stored("remember_sights", true)
-- Menu switches: situations played in third person when the player uses first person.
local third_vehicle = stored("third_vehicle", false)
local third_cover = stored("third_cover", true)
local third_call = stored("third_call", true)
local body_turn = stored("body_turn", true) -- for firstperson_turn.luau, see body_turn_tick
-- First person as a passenger while there is no fight, see "riding along".
local ride: any = { option = stored("passenger_first", false), now = false, boarding = false }
-- Tequila's native version: views without F7 (and its message), an FOV of our own; see tq.tick.
local tq: any = { option = stored("tequila_direct", false), fov = 0, own_fov = 0, state = 0, scene = false, kiss = false }
tq.kiss_option = stored("third_kiss", true)
tq.water_option = stored("steady_water", true)
tq.chute_option = stored("chute_view", true)
local last_aim_sights = stored("last_aim_sights", true) -- true = sights, false = shoulder

-- The view the DLL keeps per context (same defaults as the DLL), learned while
-- playing, so a fade is only shown when the view will really change.
local view_of: { [string]: boolean } = {
    foot = stored("view_foot", true),
    vehicle = stored("view_vehicle", false),
    board = false, -- get-in animation, always third person (see player_context)
    call = false,  -- incoming call with a weapon out, the same (see phone_tick)
    cover = false, -- in cover, the same (see cover_tick)
    scene = false, -- VISF scene, the same (see tq.scene_tick)
    switch = false, -- Jason <-> Lucia, the same (see tq.switch_tick)
    kiss = false,  -- kissing, the same (see tq.kiss_tick)
    chute = false, -- parachute landing, the same (see tq.chute_tick)
    ride = true,   -- passenger without a fight: for this ride only, never stored
}
-- One view per kind of vehicle. In this script the context stays "vehicle" for all of them:
-- tq.kind says which kind it is, view_of.vehicle is the view of that kind, and the DLL gets
-- the kind's name. Cars and everything not listed go by "vehicle". See tq.kind_tick.
tq.kind = "vehicle"
tq.kind_at, tq.kind_tries = 0.0, 0
tq.views = { vehicle = view_of.vehicle }
for _, kind in { "bike", "boat", "plane", "heli" } do
    tq.views[kind] = stored("view_" .. kind, view_of.vehicle)
end

-- Change-camera key, chosen in the VISE menu. 0 = off.
local camera_key_default = 0x56 -- V, like in GTA V; VODKA's default layout has the map there, then it is refused
local key_names: { [number]: string } = {
    [0x21] = "PAGE UP", [0x22] = "PAGE DOWN", [0x23] = "END", [0x24] = "HOME",
    [0x6A] = "NUM *", [0x6B] = "NUM +", [0x6D] = "NUM -", [0x6E] = "NUM .", [0x6F] = "NUM /",
    [0xBA] = ";", [0xBB] = "=", [0xBC] = ",", [0xBD] = "-", [0xBE] = ".", [0xBF] = "/", [0xC0] = "`",
    [0xDC] = "\\", [0xDE] = "'", [0x05] = "MOUSE4", [0x06] = "MOUSE5",
}
for c = 0x30, 0x39 do
    key_names[c] = string.char(c)
    key_names[c + 0x30] = "NUM " .. string.char(c)
end
for c = 0x41, 0x5A do
    key_names[c] = string.char(c)
end
for c = 1, 12 do
    key_names[0x6F + c] = "F" .. tostring(c)
end
-- Keys VODKA and VISE use themselves, and the game's: its default layout until the
-- DLL has told us what bindings.ini really says.
local layer_keys: { [number]: boolean } = {}
for c in string.gmatch("UO7890", ".") do
    layer_keys[string.byte(c)] = true
end
for c = 4, 10 do
    layer_keys[0x6F + c] = true
end
local game_keys: { [number]: boolean } = { [0x05] = true, [0x06] = true }
for c in string.gmatch("WASDQERFTGXCMIJKL", ".") do
    game_keys[string.byte(c)] = true
end

local camera_key: number = camera_key_default
do
    local v = vise.storage.get("camera_key")
    if type(v) == "number" and (v == 0 or key_names[v] ~= nil) then
        camera_key = v
    end
end
local menu_page: any = nil
local key_listen_at: number? = nil -- since when the menu waits for a new key

local function camera_key_label(text: string?)
    if menu_page ~= nil then
        menu_page:set_label("camera_key", text or ("Change camera key: " .. (key_names[camera_key] or "off")
            .. (if game_keys[camera_key] then " (used by the game, choose another)" else "")))
    end
end

local function set_camera_key(vk: number)
    camera_key = vk
    key_listen_at = nil
    vise.storage.set("camera_key", vk)
    camera_key_label()
    log("change-camera key: " .. (key_names[vk] or "off"))
end

local bridge: any = nil
local okmenu, MenuBridge = pcall(require, "menu_bridge")
if okmenu and type(MenuBridge) == "table" then
    bridge = (MenuBridge :: any).new()
    local page = bridge:add_menu("vodka_first_person_enhanced", "First Person Enhanced for VODKA/LMB/Tequila",
        "First-person view memory, weapon sight options and camera fixes.")
    page:add_toggle("remember_sights", "Remember aiming mode",
        "Remembers shoulder aim or sights (scope / iron sights) and restores it on the next RMB aim. Default: On.",
        remember_sights, function(value: boolean)
            remember_sights = value
            vise.storage.set("remember_sights", value)
            log("remember aiming mode: " .. (if value then "ON" else "OFF"))
        end)
    page:add_toggle("no_cut_blink", "Remove camera-cut blink (EXPERIMENTAL)",
        "Removes the short black flash when you take out the phone and on some camera cuts. Experimental: only for game build 1.0.2.1; switch it off if a camera change looks wrong. Default: Off.",
        stored("no_cut_blink", false), function(value: boolean)
            vise.storage.set("no_cut_blink", value) -- ViewMemory.dll applies it within a second
            log("remove camera-cut blink: " .. (if value then "ON" else "OFF"))
        end)
    menu_page = page
    page:add_action("camera_key", "Change camera key",
        "Switches between first and third person, like F7. Click, then press the new key. Esc cancels, Delete switches the key off. Keys the game or VODKA use are refused. Default: V.",
        function()
            key_listen_at = vise.time.clock()
            camera_key_label("Press the new change camera key...")
        end)
    camera_key_label()
    page:add_toggle("camera_menu_slot", "First person in the camera menu (EXPERIMENTAL)",
        "Adds First person to the game's own camera menu (hold D-pad down, then Y). Experimental: only for game build 1.0.2.1; switch it off if the camera menu misbehaves. Default: Off.",
        stored("camera_menu_slot", false), function(value: boolean)
            vise.storage.set("camera_menu_slot", value) -- ViewMemory.dll applies it within a second
            log("first person in the camera menu: " .. (if value then "ON" else "OFF"))
        end)
    page:add_toggle("steady_air_view", "Steady first person in planes and helicopters",
        "On: the first-person camera no longer jumps up and down in the cockpit when you climb or dive. Off: the game's own movement. Only for game build 1.0.2.1. Default: On.",
        stored("steady_air_view", true), function(value: boolean)
            vise.storage.set("steady_air_view", value) -- ViewMemory.dll applies it within a second
            log("steady view in aircraft: " .. (if value then "ON" else "OFF"))
        end)
    page:add_toggle("keep_distance", "Keep your third-person camera distance",
        "The game saves near or far separately for on foot, cars, bikes and so on, but forgets to use it when you get in in first person. On: it is put back when the view goes to third person. Only for game build 1.0.2.1. Default: On.",
        stored("keep_distance", true), function(value: boolean)
            vise.storage.set("keep_distance", value) -- ViewMemory.dll applies it within a second
            log("keep the camera distance: " .. (if value then "ON" else "OFF"))
        end)
    page:add_toggle("left_hand_gun", "Show the gun in your left hand (EXPERIMENTAL)",
        "In first person the game does not draw a second gun you hold in the left hand. On: it is drawn. A long gun on your back stays hidden. Experimental: only for game build 1.0.2.1. Default: On.",
        stored("left_hand_gun", true), function(value: boolean)
            vise.storage.set("left_hand_gun", value) -- ViewMemory.dll applies it within a second
            log("gun in the left hand: " .. (if value then "ON" else "OFF"))
        end)
    local function switch(id: string, label: string, help: string, value: boolean, set: (boolean) -> ())
        page:add_toggle(id, label, help, value, function(v: boolean)
            set(v)
            vise.storage.set(id, v)
            log(label .. ": " .. (if v then "ON" else "OFF"))
        end)
    end
    switch("third_vehicle", "Third person while getting into vehicles",
        "On: the get-in animation plays in third person. Off: it plays in your on-foot view; in first person you cannot look around until you sit. Default: Off.",
        third_vehicle, function(v: boolean) third_vehicle = v end)
    switch("third_cover", "Third person in cover",
        "On: taking cover in first person switches to third person. Off: you stay in first person, but the game then often drops you out of cover. Default: On.",
        third_cover, function(v: boolean) third_cover = v end)
    switch("third_call", "Third person when someone calls you (weapon out)",
        "On: such a call plays in third person. Off: you stay in first person, but the phone can cover the view. Default: On.",
        third_call, function(v: boolean) third_call = v end)
    switch("third_kiss", "Third person when kissing",
        "On: when Jason and Lucia kiss, the camera goes to third person and comes back afterwards. Off: you stay in first person, but the view ends up inside the other one's head. Default: On.",
        tq.kiss_option, function(v: boolean) tq.kiss_option = v end)
    switch("steady_water", "Steady first person when you jump into water",
        "On: when you land in water, the first-person view stays steady until you swim; for about two seconds you cannot look around. Off: the game's own view, which can spin when you hit the water. Default: On.",
        tq.water_option, function(v: boolean) tq.water_option = v end)
    switch("chute_view", "Clean parachute landing in first person",
        "On: near the ground the mod's own first-person camera takes over while the game lands in third person behind it. Off: the game's own first person, where the landing shakes and you can get stuck until you jump. Default: On.",
        tq.chute_option, function(v: boolean) tq.chute_option = v end)
    switch("body_turn", "Fast body turn in first person",
        "On: your body turns as fast as you move the mouse (First Person Turn). Off: the game's own slow turning. Default: On.",
        body_turn, function(v: boolean) body_turn = v end)
    switch("passenger_first", "First person as a passenger",
        "On: riding along you are in first person while there is no fight, even if your vehicle view is third person. When you aim, are wanted or get attacked, your vehicle view comes back. Default: Off.",
        ride.option, function(v: boolean) ride.option = v end)
    -- Only added in Tequila's native version, once ViewMemory.dll has found its values (tq.tick).
    tq.add_menu = function()
        switch("tequila_direct", "Switch view without the F7 message (Tequila native)",
            "On: the mod changes the view inside Tequila instead of pressing F7, so no First person / Third person message. Your own F7 still shows it. Only Tequila's native version; no effect elsewhere. Default: Off.",
            tq.option, function(v: boolean) tq.option = v end)
        local FOV_MIN, FOV_MAX, FOV_STEP = 70, 120, 5
        local v = vise.storage.get("fp_fov")
        if type(v) == "number" and v >= FOV_MIN and v <= FOV_MAX then
            tq.fov = math.floor(v)
        end
        local function set_fov(value: number)
            tq.fov = value
            vise.storage.set("fp_fov", value) -- ViewMemory.dll applies it at once
            page:set_label("fp_fov", "First-person FOV (Tequila native): " .. (if value == 0 then "launcher setting" else tostring(value)))
        end
        local function step_fov(by: number)
            local from = if tq.fov ~= 0 then tq.fov elseif tq.own_fov ~= 0 then tq.own_fov else 85
            set_fov(math.clamp(math.floor(from / FOV_STEP + 0.5) * FOV_STEP + by, FOV_MIN, FOV_MAX))
            log("first-person FOV: " .. tq.fov)
        end
        page:add_action("fp_fov", "First-person FOV (Tequila native)",
            "Click: back to the FOV set in Tequila. The two entries below set your own, 70 to 120. Only Tequila's native version; in other launchers use their F10 menu.",
            function()
                set_fov(0)
                log("first-person FOV: launcher setting")
            end)
        page:add_action("fp_fov_up", "First-person FOV: wider (+5)", "Shows more. Only Tequila's native version.", function() step_fov(FOV_STEP) end)
        page:add_action("fp_fov_down", "First-person FOV: narrower (-5)", "Shows less. Only Tequila's native version.", function() step_fov(-FOV_STEP) end)
        if tq.fov ~= 0 then
            page:set_label("fp_fov", "First-person FOV (Tequila native): " .. tq.fov)
        else
            page:set_label("fp_fov", "First-person FOV (Tequila native): launcher setting")
        end
        bridge:sync(true)
    end
    bridge:sync(true)
else
    log("VISE menu bridge unavailable; remember aiming mode remains " .. (if remember_sights then "ON" else "OFF"))
end

-- ---------------------------------------------------------------- fade
-- A black full-screen rectangle drawn with the game's own sprites, or on the VISE
-- HUD overlay if they are not available. With frame generation the overlay is not
-- drawn (VISE 0.9.8) or flashes (0.9.9). It is redrawn
-- on real frames only (20 fps here; frame generation does not redraw it), so the
-- ramp is linear and runs on a real clock. Shorter times flickered in live tests.
local FADE_IN_S = 0.25
local FADE_OUT_S = 0.35
local FADE_HOLD_S = 0.10    -- stay black this long after the camera arrived
local QUICK_IN_S = 0.10     -- cover, where every moment counts: shorter, no hold
local QUICK_OUT_S = 0.15
local OVERLAY_LOST_S = 0.5  -- not drawn for this long: there is no overlay
local FADE_TIMEOUT_S = 1.2  -- never keep the screen dark longer than this
tq.DRIVE_DARK_S = 0.5       -- the player's own change in a vehicle: he has to see the road
tq.NO_SWITCH_S = 0.7        -- the view has not changed after this long: it will not
tq.CAMERA_S = 0.5           -- the view has changed, its camera should be there by now
local TICK_LOST_S = 0.5     -- no game tick for this long: nobody would clear the fade

local fade_a = 0.0                  -- drawn alpha
local fade_target = 0.0             -- 0 = clear, 1 = black
local fade_age = 0.0                -- since the fade was requested
local fade_wait_fp: boolean? = nil  -- stay black until the view is (not) first person
local fade_hold = -1.0              -- >= 0: seconds since the camera arrived
local fade_quick = false            -- the cover times apply
local hud_clock = -math.huge -- last time VISE drew the overlay
local tick_clock = 0.0

local function fade_clear()
    fade_target = 0
    fade_wait_fp = nil
end

-- Go black; the caller switches the view once covered() is true.
local function fade_cover()
    if fade_target == 0 then
        fade_age = 0
    end
    fade_target = 1
    fade_wait_fp = nil
end

-- Stay black until the view has really changed, then fade back.
local function fade_until(want_fp: boolean)
    fade_target = 1
    fade_age = 0
    fade_wait_fp = want_fp
    fade_hold = -1
    tq.fade_max = FADE_TIMEOUT_S
    tq.ped_was = nil
    tq.changed_for = 0
end

local function covered(): boolean
    return fade_a >= 0.97
end

-- The first-person flag flips ~3 ticks before the camera moves into the head, so
-- fading back on the flag alone would show the cut. Check the camera itself.
-- Its position is one tick old (measured in a plane), the player's is not: at speed he is
-- metres ahead of his own eyes. So compare with where he was a tick ago as well; without
-- that the screen stayed black until the timeout on every change in a fast car.
local function camera_arrived(ped: string, want_fp: boolean): boolean
    local okc, cx, cy, cz = pcall(vise.native.call, "CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
    local okp, px, py, pz = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    if not okc or not okp or type(cx) ~= "number" or type(px) ~= "number" then
        return true -- cannot tell: rely on the flag
    end
    local function away(x: number, y: number, z: number): number
        local dx, dy, dz = (cx :: number) - x, (cy :: number) - y, (cz :: number) - z
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end
    local d = away(px :: number, py :: number, pz :: number)
    local was = tq.ped_was
    if was ~= nil then
        d = math.min(d, away(was[1], was[2], was[3]))
    end
    tq.ped_was = { px, py, pz }
    return if want_fp then d < 1.0 else d > 1.2
end

-- ped = nil while there is no player ped; only the timeout runs then.
local function fade_tick(dt: number, ped: string?)
    if fade_target == 0 then
        return
    end
    fade_age += dt
    local waited = fade_wait_fp ~= nil and tq.fade_max == tq.DRIVE_DARK_S
    if fade_age >= (if fade_wait_fp ~= nil then tq.fade_max else FADE_TIMEOUT_S) or native_true("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b") then
        fade_clear() -- too long, or a cutscene has started meanwhile
    elseif fade_wait_fp == nil or ped == nil then
        return
    elseif fade_hold >= 0 then
        fade_hold += dt
        if fade_quick or fade_hold >= FADE_HOLD_S then
            fade_clear()
        end
    else
        local arrived = camera_arrived(ped, fade_wait_fp :: boolean) -- every tick: it notes his position
        local changed = in_first_person() == fade_wait_fp
        tq.changed_for = if changed then tq.changed_for + dt else 0
        if changed and (arrived or tq.changed_for >= tq.CAMERA_S) then
            fade_hold = 0
        elseif not changed and fade_age >= tq.NO_SWITCH_S then
            log(string.format("no view change came: black ended after %.2f s", fade_age))
            fade_clear()
        end
    end
    if waited and fade_target == 0 then
        log(string.format("view change in a vehicle: black for %.2f s%s", fade_age, if fade_age >= tq.DRIVE_DARK_S then " (camera not seen arriving)" else ""))
    end
end

-- The function existing does not mean VISE draws the overlay ("Frame generation
-- safe mode" in vise.log). So ask when it last ran.
local function overlay_draws(): boolean
    return vise.time.clock() - hud_clock < OVERLAY_LOST_S
end

local function fade_step(dt: number)
    if fade_a < fade_target then
        fade_a = math.min(1, fade_a + dt / (if fade_quick then QUICK_IN_S else FADE_IN_S))
    elseif fade_a > fade_target then
        fade_a = math.max(0, fade_a - dt / (if fade_quick then QUICK_OUT_S else FADE_OUT_S))
    end
end

-- VISE's own sprite library. Without it (or if a call fails): the overlay, else plain cuts.
local okd, sprites: any = pcall(require, "ui_kit_draw")
if not okd or type(sprites) ~= "table" then
    sprites = nil
end

local sprites_draw = false -- the game draws our sprites: the overlay stays out of it
local overlay_noted = false

local function fades_show(): boolean
    return sprites_draw or overlay_draws()
end

-- Sprites are part of the game's own picture, so frame generation handles them.
-- They last one game frame: this runs at the end of every tick.
local function sprite_tick(dt: number)
    if sprites_draw and not overlay_noted and overlay_draws() then
        overlay_noted = true
        log("VISE draws its overlay too; fades stay with the game sprites")
    end
    if sprites_draw or not overlay_draws() then
        fade_step(math.clamp(dt, 0, 0.1))
    end
    -- The first call loads the picture: do it before the first fade needs it.
    if sprites == nil or (fade_a <= 0.001 and sprites.backend() ~= nil) then
        return
    end
    local ok, e = pcall(function()
        local first = sprites.backend() == nil
        sprites.begin_frame(dt)
        local game = sprites.backend() == "game"
        if first then
            log("fades: " .. (if game then "game sprites" else "VISE overlay"))
        end
        if game and fade_a > 0.001 then
            sprites.rect(0, 0, sprites.width(), sprites.height(), { 0, 0, 0, fade_a })
        end
        sprites.end_frame()
        sprites_draw = game
    end)
    if not ok then
        sprites = nil
        sprites_draw = false
        log("sprite fade failed, VISE overlay from now on: " .. tostring(e))
    end
end

local hud_ok = type((vise :: any).ui) == "table" and type((vise :: any).ui.on_hud) == "function"
if hud_ok then
    vise.ui.on_hud(function()
        local c = vise.time.clock()
        local dt = math.clamp(c - hud_clock, 0, 0.1)
        hud_clock = c
        if sprites_draw then
            return
        end
        if c - tick_clock > TICK_LOST_S then
            fade_clear()
        end
        fade_step(dt)
        if fade_a <= 0.001 then
            return
        end
        local ok, w, h = pcall(vise.ui.viewport_size)
        if ok and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then
            vise.ui.draw_rect(0, 0, w, h, 0, 0, 0, fade_a)
        end
    end)
else
    log("HUD overlay unavailable")
end

-- ---------------------------------------------------------------- messages to the DLL
local published: string? = nil
local since_publish = 0.0
local sight_token = 0
local toggle_token = 0

-- "none": the DLL presses the first-person key when asked, but remembers no view.
local function write_state(ctx: string)
    vise.storage.set("state", { ctx = if ctx == "board" or ctx == "call" or ctx == "cover" or ctx == "scene" or ctx == "kiss" or ctx == "chute" or ctx == "switch" then "throw" elseif ctx == "ride" then "none" elseif ctx == "vehicle" then tq.kind else ctx, sight = sight_token, view_toggle = toggle_token })
end

local function publish(ctx: string)
    published = ctx
    since_publish = 0
    write_state(ctx)
    log("context " .. (if ctx == "vehicle" then tq.kind else ctx))
end

-- What the player sits in or is getting into. Asked once per vehicle, not all the time.
tq.KINDS = {
    { "plane", "VEHICLE::IS_THIS_MODEL_A_PLANE" }, { "heli", "VEHICLE::IS_THIS_MODEL_A_HELI" },
    { "boat", "VEHICLE::IS_THIS_MODEL_A_BOAT" }, { "boat", "VEHICLE::_IS_THIS_MODEL_A_JETSKI" },
    { "bike", "VEHICLE::IS_THIS_MODEL_A_BIKE" }, { "bike", "VEHICLE::IS_THIS_MODEL_A_BICYCLE" },
    { "bike", "VEHICLE::IS_THIS_MODEL_A_QUADBIKE" },
}
function tq.kind_tick(ped: string, seated: boolean)
    if not seated and not native_true("PED::IS_PED_GETTING_INTO_A_VEHICLE", "h->b", ped) then
        tq.veh, tq.kind_tries = nil, 0
        return
    end
    local now = vise.time.clock()
    if tq.veh ~= nil and now < tq.kind_at then
        return
    end
    tq.kind_at = now + 0.5
    local okv, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if not okv or type(veh) ~= "string" or not vise.native.handle_valid(veh) or veh == tq.veh then
        return
    end
    local okm, model = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", veh)
    local kind, failed = "vehicle", 0
    if okm and model ~= nil then
        for _, k in tq.KINDS do
            local ok, yes = pcall(vise.native.call, k[2], "u64->b", model)
            if not ok then
                failed += 1
            elseif yes == true then
                kind = k[1]
                break
            end
        end
    else
        tq.kind_tries += 1
        if tq.kind_tries < 20 then
            return -- not known yet: ask again
        end
        model = "unknown"
    end
    tq.veh, tq.kind_tries = veh, 0
    log(string.format("vehicle type: %s (model %s%s%s)", if kind == "vehicle" then "car or other" else kind, tostring(model),
        if seated then "" else ", getting in", if failed > 0 then ", " .. failed .. " checks failed" else ""))
    if kind ~= tq.kind then
        tq.kind = kind
        view_of.vehicle = tq.views[kind]
        if published == "vehicle" then
            published = "other vehicle" -- so that context_tick changes to this kind's view
        end
    end
end

local function request_sights(ctx: string)
    -- Clock-based, so a reloaded script never repeats a token.
    sight_token = math.max(math.floor(vise.time.clock() * 1000), sight_token + 1)
    write_state(ctx)
end

-- ---------------------------------------------------------------- F7 fixes
-- 1. VODKA's own exit from first person renders the camera at the map origin for
--    2 ticks (underwater sound and effect). Switching the game's view to third
--    person on the tick of the key press, before VODKA acts, avoids that.
-- 2. VODKA issue #2782: sometimes the game itself stays in first person and F7
--    only changes the FOV. If first person survives an F7 press, leave it here.
-- Both act only after an F7 press, never on their own.
local UNSTICK_S = 0.7 -- VODKA switches within a few frames; wait longer than that
local RECHECK_S = 0.4 -- still first person this long after unsticking = VODKA holds it

local okui, game_ui = pcall(require, "game_ui")
local fp_key: number? = 0x76 -- VODKA's first-person key, published by the DLL; nil = switched off
local throwing = false       -- third-person throw mode is active
local eye_cam: number? = nil -- our own camera while getting in or out in first person
local eye_phase: string? = nil -- seated, our entry camera still shown: "out" of first person, then back "in"
local f7_wait = -1.0         -- >= 0: seconds since F7 was pressed in first person
local recheck = -1.0         -- >= 0: seconds since we left a stuck first person
local player_f7 = false      -- the player pressed F7 since the last context switch
local helper_f7_until = 0.0  -- until then the next F7 press is the DLL's, not the player's
local helper_f7_fp = false   -- and it is meant to end in first person

local function expect_helper_f7(want_fp: boolean)
    helper_f7_until = vise.time.clock() + 1.5
    helper_f7_fp = want_fp
end

local function leave_first_person(): (boolean, any)
    return pcall(vise.native.call, "CAMERA::_SET_VIEW_MODE_FIRST_PERSON", "b->", false)
end

local function f7_pressed(ped: string)
    local was_fp = in_first_person()
    -- Behind our own camera the game's still has to be switched (1), or it lands in the sea.
    -- The same below VISF's camera, also when its scene starts out of one of the game's own.
    local ours = eye_cam ~= nil or tq.water_cam ~= nil or tq.chute_cam ~= nil or tq.scene or tq.switching or tq.kiss or camera_is_ours(ped)
    local by_helper = vise.time.clock() < helper_f7_until
    helper_f7_until = 0
    player_f7 = player_f7 or not by_helper
    recheck = -1
    if by_helper and helper_f7_fp then
        f7_wait = -1 -- on the way into first person: being there already is not "stuck"
        return
    end
    f7_wait = if was_fp then 0 else -1
    if was_fp and ours then
        leave_first_person()
    end
    -- VODKA reads the player's key itself and switches at once: go straight to
    -- black. The DLL's presses are already covered (or plain cuts, for throws).
    if fades_show() and ours and not tq.scene and not tq.switching and not by_helper and not throwing then
        fade_a = 1
        fade_until(not was_fp)
        fade_quick = native_true("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
        if fade_quick then
            tq.fade_max = tq.DRIVE_DARK_S
        end
    end
end

-- Tequila native: ViewMemory.dll changes the view without a key and announces it on its page
-- (bytes 26-30, see publish_keys there). That counts as its F7 press. On the way out it lets
-- go of first person the moment the game's own view is set to third person here.
-- The menu entries for it, only where they work: byte 26 is set once the DLL has found the values.
function tq.menu_tick()
    local now = vise.time.clock()
    if tq.add_menu == nil or now < (tq.look_at or 0) then
        return
    end
    tq.look_at = now + 1
    local ok, page = pcall(function(): buffer?
        return vise.memory.read(0x564D4B000000, 64) -- SIGHT_KEYS_ADDR
    end)
    if ok and page ~= nil and buffer.readstring(page, 0, 8) == "VMKEYS01" and buffer.readu8(page, 26) ~= 0 then
        tq.own_fov = buffer.readu8(page, 30)
        local add = tq.add_menu
        tq.add_menu = nil
        add()
        log("Tequila native: its menu entries added")
    end
end

-- VISF (another mod) has a camera of its own in its scenes and changes it with V, a usual
-- camera key here, too: both switched at once, and first person below its camera hides the
-- head. During a scene the game is in third person, and the keys are VISF's alone.
-- ViewMemory.dll reports the scenes: byte 31 = 0 no VISF, 1 there, 2 in a scene.
function tq.scene_tick()
    local now = vise.time.clock()
    if not tq.visf and now < (tq.visf_at or 0) then
        return
    end
    tq.visf_at = now + 1
    local ok, page = pcall(function(): buffer?
        return vise.memory.read(0x564D4B000000, 64) -- SIGHT_KEYS_ADDR
    end)
    local state = if ok and page ~= nil and buffer.readstring(page, 0, 8) == "VMKEYS01" then buffer.readu8(page, 31) else 0
    tq.visf = state ~= 0
    if tq.scene ~= (state == 2) then
        tq.scene = state == 2
        log(if tq.scene then "VISF scene: the view is VISF's" else "VISF scene over")
    end
end

-- Changing between Jason and Lucia far apart: in first person the game never gets past the
-- first step (GET_PLAYER_SWITCH_STATE stays 0), gives up after 16 s and nobody is changed.
-- In third person that step takes 1 s. So: third person for as long as the change runs.
function tq.switch_tick()
    local running = native_true("STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS", "->b")
    if tq.switching ~= running then
        if running or tq.switching then
            log(if running then "character switch: third person" else "character switch over")
        end
        tq.switching = running
    end
end

function tq.tick(ped: string): boolean
    if not tq.option and tq.state ~= 2 then
        return false
    end
    local ok, page = pcall(function(): buffer?
        return vise.memory.read(0x564D4B000000, 64) -- SIGHT_KEYS_ADDR
    end)
    if not ok or page == nil or buffer.readstring(page, 0, 8) ~= "VMKEYS01" then
        return false
    end
    tq.state = buffer.readu8(page, 26)
    tq.own_fov = buffer.readu8(page, 30)
    local count = buffer.readu8(page, 28)
    local new = tq.seen ~= nil and tq.seen ~= count
    tq.seen = count
    if tq.state ~= 2 then
        return false
    elseif new then
        f7_pressed(ped)
    elseif buffer.readu8(page, 27) == 1 and in_first_person() and (eye_cam ~= nil or tq.water_cam ~= nil or tq.chute_cam ~= nil or tq.scene or tq.switching or tq.kiss or camera_is_ours(ped)) then
        leave_first_person() -- the DLL has not seen it yet
    end
    return new
end

local function f7_tick(dt: number, ped: string)
    if tq.tick(ped) then
        return
    end
    if fp_key ~= nil and vise.input.just_pressed(fp_key) then
        f7_pressed(ped)
    elseif recheck >= 0 then
        recheck += dt
        if recheck < RECHECK_S then
            return
        end
        recheck = -1
        if in_first_person() then
            log("still first person after unstick (VODKA first person is on)")
        else
            log("unstuck: third person")
        end
    elseif f7_wait >= 0 then
        f7_wait += dt
        if f7_wait < UNSTICK_S then
            return
        end
        f7_wait = -1
        if not in_first_person() then
            return -- F7 worked normally
        end
        if eye_cam == nil and tq.water_cam == nil and tq.chute_cam == nil and not camera_is_ours(ped) then
            log("F7 left no first person, but a scene/cutscene owns the camera; not touching it")
            return
        end
        local ok, e = leave_first_person()
        log("stuck first person after F7 -> game view set to third person: " .. (if ok then "ok" else tostring(e)))
        if ok then
            recheck = 0
        end
    end
end

-- ---------------------------------------------------------------- remembered aiming mode
-- A fresh aim starts from the shoulder; one press of the sights key (RS, normally
-- C) enters the fitted scope or iron sights. Restore the last mode once per aim.
-- The player's own press changes the remembered mode, the DLL's must not.
local SIGHT_KEYS_ADDR = 0x564D4B000000 -- page published by ViewMemory.dll (see publish_keys there)
local SIGHT_KEYS_POLL_S = 1.0          -- the player can rebind while playing

local sight_keys: { number } = { 0x43 } -- keys bound to RS; default C
local sight_keys_text = ""
local sight_keys_at = 0.0
-- Free aim turns true one tick before the aim camera is up, and a sights press
-- landing in that tick cancels the aim.
local function aim_cam_up(): boolean
    local ok, v = pcall(vise.native.call, "CAMERA::IS_AIM_CAM_ACTIVE", "->b")
    return not ok or v ~= false -- cannot tell: do not wait
end

local function refresh_sight_keys()
    local c = vise.time.clock()
    if c < sight_keys_at then
        return
    end
    sight_keys_at = c + SIGHT_KEYS_POLL_S
    local ok, page = pcall(function(): buffer?
        return vise.memory.read(SIGHT_KEYS_ADDR, 64)
    end)
    if not ok or page == nil or buffer.readstring(page, 0, 8) ~= "VMKEYS01" then
        return -- not published (yet): keep what we have
    end
    local found: { number } = {}
    local text = ""
    for i = 1, math.min(buffer.readu8(page, 8), 15) do
        found[i] = buffer.readu8(page, 8 + i)
        text ..= string.format(" 0x%02X", found[i])
    end
    if text == "" then
        text = " none"
    end
    local fp = buffer.readu8(page, 24) -- 0 = a DLL older than 1.8
    local new_fp: number? = if fp == 0xFF then nil elseif fp == 0 then 0x76 else fp
    if new_fp ~= fp_key then
        fp_key = new_fp
        log("VODKA's first-person key: " .. (if new_fp then key_names[new_fp] or string.format("0x%02X", new_fp) else "off"))
    end
    if buffer.readu8(page, 25) == 1 then
        local was = game_keys[camera_key]
        for vk = 1, 255 do
            game_keys[vk] = bit32.btest(buffer.readu8(page, 32 + vk // 8), bit32.lshift(1, vk % 8))
        end
        if game_keys[camera_key] ~= was then
            camera_key_label()
            if game_keys[camera_key] then
                log("change-camera key " .. key_names[camera_key] .. " is used by the game: not used")
            end
        end
    end
    if text ~= sight_keys_text then
        sight_keys_text = text
        sight_keys = found
        log("sights keys (RS):" .. text)
    end
end

local fov_foot: number? = nil -- resting zoom of first person on foot, see fov_learn

local sights_tick: (dt: number, ped: string, ctx: string, aiming: boolean, fp: boolean) -> ()
do -- a block of its own: a script may have 200 locals at its top level
    -- Shooting from the hip also counts as free aim, on and off about every 0.1 s, but
    -- the picture does not zoom in (live, in shootouts). A sights press spent on that was
    -- missing when he really aimed. So the zoom decides; without one, an RMB / LT press.
    -- A press before the zoom has started is lost (live: at 67.1-67.7 of 67.7 nearly always,
    -- at 66.3 never), and while it opens again after an aim it is hip fire, not an aim.
    local ZOOM_MIN = 1.2     -- degrees below the resting zoom that count as aiming
    local ZOOM_MOVES = 0.1   -- degrees per tick: closing in or opening
    local NO_ZOOM_S = 0.6    -- a weapon that does not zoom: an RMB aim must hold this long
    local RMB_RECENT_S = 0.6 -- the aim belongs to an RMB / LT press this long ago
    local STEADY_S = 0.25    -- how long an aim must hold when we cannot tell
    local CANCELLED_S = 0.35 -- an aim that ends this soon after our press was cancelled by it
    local MAX_CANCELS = 3    -- then no more presses until the next RMB aim
    local CHECK_S = 0.6      -- the zoom has settled this long after the press
    local MISSED = 1.12      -- this much wider than the weapon's sights: the press was lost
    local SCOPE = 0.42       -- sights this far in are a scope with its own zoom levels: no retry

    local sights_done = false       -- this aim has been handled
    local in_sights = false         -- this aim, as far as we know (a fresh aim is not)
    local generated_rs_until = 0.0  -- until then the next sights press is the DLL's
    local was_aiming = false
    local aim_age = 0.0
    local aim_steady = 0.0          -- how long this aim has to hold first
    local aim_by_rmb = false        -- this aim began with an RMB / LT press
    local retried = false
    local zoom_now, zoom_before = -1.0, -1.0 -- this tick and the last one
    local check_weapon = 0
    local sights_zoom: { [number]: number } = {} -- per weapon, narrowest seen after a press
    local cancels = 0
    local trigger_was = false
    local trigger_at = -math.huge   -- last RMB / LT press
    local request_at = -math.huge   -- last sights press we asked for
    local aim_end_at = -math.huge
    local check_fov: number? = nil  -- rendered zoom at the request, for the log line after it

    local function zoom(): number
        local ok, v = pcall(vise.native.call, "CAMERA::GET_FINAL_RENDERED_CAM_FOV", "->f32")
        return if ok and type(v) == "number" then v else -1
    end

    local function aim_started(c: number)
        aim_age = 0
        in_sights = false
        sights_done = false
        retried = false
        aim_by_rmb = c - trigger_at <= RMB_RECENT_S and trigger_at > aim_end_at
        if aim_by_rmb then
            cancels = 0
            aim_steady = 0
            return
        end
        if aim_end_at - request_at < CANCELLED_S then
            cancels += 1
            log(string.format("aim came back by itself after our sights press (%d)", cancels))
        end
        aim_steady = STEADY_S * cancels
        sights_done = cancels >= MAX_CANCELS
    end

    -- Is this a real aim, not a shot from the hip?
    local function really_aims(c: number): boolean
        local rest = fov_foot
        if rest ~= nil and zoom_now > 0 and zoom_now < rest - ZOOM_MIN then
            local change = if zoom_before > 0 then zoom_now - zoom_before else 0
            if change < -ZOOM_MOVES then
                return aim_age >= aim_steady
            end
            return change <= ZOOM_MOVES and aim_age >= math.max(aim_steady, STEADY_S)
        end
        if vise.input.is_down("LMB") or vise.input.pad_is_down("RT") then
            return false
        end
        if rest ~= nil then
            return (aim_by_rmb or trigger_at > aim_end_at) and aim_age >= NO_ZOOM_S
        end
        return aim_by_rmb or aim_age >= math.max(aim_steady, STEADY_S)
    end

    local function press_sights(c: number, ctx: string, weapon: number)
        in_sights = true
        generated_rs_until = c + 0.75
        request_at = c
        check_fov = zoom()
        check_weapon = weapon
        request_sights(ctx)
    end

    -- After a press: did the aim survive it, did the picture reach the sights?
    local function check_press(c: number, ctx: string, aiming: boolean)
        local before, now = check_fov or -1, zoom()
        check_fov = nil
        log(string.format("sights check: aim %s after %.2f s, zoom %.1f -> %.1f", if aiming then "kept" else "ended",
            c - request_at, before, now))
        if not aiming or not in_sights or now <= 0 then
            return
        end
        local known = sights_zoom[check_weapon]
        if known ~= nil and now > known * MISSED then
            local rest = fov_foot
            if not retried and rest ~= nil and known > rest * SCOPE and ctx == "foot" and not throwing then
                retried = true
                log("sights not reached: once more")
                press_sights(c, ctx, check_weapon)
            end
            return
        end
        if known == nil or now < known then
            sights_zoom[check_weapon] = now
        end
    end

    -- One press can be seen twice: as the key, and as the RS click made out of it, which may
    -- come a few ticks later. Counted twice, it turned the remembered mode round (live:
    -- SHOULDER right after our own press, with the picture in the sights).
    local ECHO_S = 0.25   -- the other way the same press can come in
    local BOUNCE_S = 0.15 -- the same way again: faster than anybody presses twice
    local open_way: string? = nil -- the last press, until its echo has come
    local open_at = -math.huge
    local way_at: { [string]: number } = { key = -math.huge, pad = -math.huge }
    local function one_press(c: number, key: boolean, pad: boolean): boolean
        if not key and not pad then
            return false
        end
        local way = if key then "key" else "pad"
        local since = c - way_at[way]
        if key then
            way_at.key = c
        end
        if pad then
            way_at.pad = c
        end
        if key ~= pad and open_way ~= nil and open_way ~= way and c - open_at <= ECHO_S then
            log(string.format("one sights press seen twice (%s, %s %.2f s later): counted once", open_way :: string, way, c - open_at))
            open_way = nil
            return false
        elseif since < BOUNCE_S then
            log(string.format("sights press again after %.2f s (%s): not counted", since, way))
            return false
        end
        open_way = if key and pad then nil else way
        open_at = c
        return true
    end

    function sights_tick(dt: number, ped: string, ctx: string, aiming: boolean, fp: boolean)
        refresh_sight_keys()
        local c = vise.time.clock()
        -- Read every key every tick: a press from before the aim must not be reported during it.
        local by_key, by_pad = false, vise.input.pad_just_pressed("RS")
        for _, vk in sight_keys do
            if vise.input.just_pressed(vk) then
                by_key = true
            end
        end
        local pressed = one_press(c, by_key, by_pad)
        local tapped = vise.input.just_pressed("RMB")
        local down = vise.input.is_down("RMB") or vise.input.pad_is_down("LT")
        if tapped or (down and not trigger_was) then
            trigger_at = c
        end
        trigger_was = down
        zoom_before, zoom_now = zoom_now, zoom()
        -- The DLL's own press can arrive after its aim has ended.
        if pressed and c <= generated_rs_until then
            generated_rs_until = 0
            pressed = false
        end

        if check_fov ~= nil and (not aiming or c - request_at > CHECK_S) then
            check_press(c, ctx, aiming and fp)
        end
        if not aiming then
            if was_aiming then
                was_aiming = false
                aim_end_at = c
            end
            return
        end
        if not was_aiming then
            was_aiming = true
            aim_started(c)
        else
            aim_age += dt
        end

        if not (remember_sights and fp and ctx == "foot") or throwing or in_water(ped) or not camera_is_ours(ped) then
            return
        end
        local weapon = selected_weapon(ped)
        if weapon == nil or weapon == 0 or is_gun(weapon) ~= true then
            return
        end

        if pressed then
            -- What the player switched to in this aim counts, not "the other mode": when
            -- the sights were not restored, his press asks for them.
            sights_done = true
            in_sights = not in_sights
            if last_aim_sights ~= in_sights then
                last_aim_sights = in_sights
                vise.storage.set("last_aim_sights", last_aim_sights)
                log("aiming mode remembered: " .. (if last_aim_sights then "SIGHTS" else "SHOULDER"))
            end
        end
        if sights_done or not aim_cam_up() or not really_aims(c) then
            return
        end
        sights_done = true
        if #sight_keys == 0 then
            return -- RS is unbound: the DLL has nothing to press
        end
        if last_aim_sights then
            press_sights(c, ctx, weapon)
            log(string.format("remembered sights requested for 0x%08X%s", weapon, if aim_by_rmb then "" else string.format(" (after %.2f s)", aim_age)))
        else
            log(string.format("shoulder aim restored for 0x%08X", weapon))
        end
    end
end

-- ---------------------------------------------------------------- change-camera key
-- The DLL presses VODKA's first-person key for it, so fades, view memory and the
-- F7 fixes all treat it as the player's own F7.
local CAMERA_AGAIN_S = 0.4 -- a view change needs about this long

local camera_asked_at = -math.huge
local camera_tick_at = -math.huge

local function key_listen_tick()
    local since = key_listen_at
    if since == nil then
        return
    end
    local age = vise.time.clock() - since
    if age > 10 then
        key_listen_at = nil
        camera_key_label()
        return
    end
    local hit: number? = nil
    for vk in key_names do -- read all of them: an old press must not count later
        if vise.input.just_pressed(vk) then
            hit = vk
        end
    end
    local cancel, off = vise.input.just_pressed(0x1B), vise.input.just_pressed(0x2E)
    if age < 0.4 then
        return -- the click or key that opened this
    elseif cancel then
        key_listen_at = nil
        camera_key_label()
    elseif off then
        set_camera_key(0)
    elseif hit ~= nil then
        if layer_keys[hit] or game_keys[hit] or hit == fp_key then
            camera_key_label(key_names[hit] .. " is already used, press another key...")
        else
            set_camera_key(hit)
        end
    end
end

-- First person in a vehicle takes over the direction of the third-person camera, and that one
-- keeps looking where the player looked before he got in (live: 80 degrees to the side). The
-- game takes the command to look ahead only in third person, so it has to come before the
-- change. True while the camera still turns; gives up after a moment.
function tq.turning_ahead(ped: string): boolean
    local c = vise.time.clock()
    if tq.turn_at == nil or c - tq.turn_at > 1 then
        tq.turn_at = c
    end
    if c - tq.turn_at > 0.25 then
        return false
    end
    local okh, heading = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", ped)
    local okr, _, _, yaw = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not okh or not okr or type(heading) ~= "number" or type(yaw) ~= "number" then
        return false
    end
    local off = (math.deg(yaw - heading) + 180) % 360 - 180
    if math.abs(off) <= 8 then
        return false
    end
    if c == tq.turn_at then
        log(string.format("first person in a vehicle: camera turned ahead, it was %.0f deg off", off))
    end
    pcall(vise.native.call, "CAMERA::_CUT_GAMEPLAY_CAM_TO_RELATIVE_HEADING_AND_PITCH", "f32,f32->", 0.0, 0.0)
    return true
end

local function camera_key_tick(ped: string)
    local c = vise.time.clock()
    local resumed = c - camera_tick_at > 0.5 -- pressed while the game was paused or loading
    camera_tick_at = c
    if tq.key_held ~= nil then -- pressed already, the camera turns ahead first
        if c - tq.key_held < 0.5 and tq.turning_ahead(ped) then
            return
        end
        local late = c - tq.key_held >= 0.5
        tq.key_held = nil
        if not late and not in_first_person() then
            toggle_token = math.max(math.floor(c * 1000), toggle_token + 1)
            write_state(published or "none")
        end
        return
    end
    if key_listen_at ~= nil or camera_key == 0 or camera_key == fp_key or game_keys[camera_key] then
        return
    end
    if not vise.input.just_pressed(camera_key) or resumed or c - camera_asked_at < CAMERA_AGAIN_S then
        return
    end
    if not camera_is_ours(ped) then
        log("change-camera key ignored: a scene or cutscene owns the camera")
        return
    end
    camera_asked_at = c
    if fp_key == nil then
        log("change-camera key: VODKA's first-person key is off")
        if okui and type(game_ui) == "table" then
            pcall((game_ui :: any).hint, "View Memory", "Set VODKA's First-person key (F10 menu) to change the camera.", 5)
        end
        return
    end
    log("change-camera key")
    if not in_first_person() and native_true("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false) and tq.turning_ahead(ped) then
        tq.key_held = c
        if fades_show() then -- as f7_pressed does, a moment later
            fade_a = 1
            fade_until(true)
            fade_quick = true
            tq.fade_max = tq.DRIVE_DARK_S
        end
        return
    end
    toggle_token = math.max(math.floor(c * 1000), toggle_token + 1)
    write_state(published or "none")
end

-- ---------------------------------------------------------------- context switches
local STABLE_S = 0.25   -- a new context must hold this long before it is published
local COVER_MAX_S = 0.6 -- then wait at most this long for the screen to be black
local LEARN_S = 1.5     -- a context must be this old before its view is learned

local candidate: string? = nil -- new context, not published yet
local candidate_age = 0.0

local function cancel_switch()
    if candidate ~= nil then
        candidate = nil
        if fade_wait_fp == nil then
            fade_clear()
        end
    end
end

-- In a call with a weapon out, the game holds the phone right in front of
-- VODKA's head camera (putting the weapon away does not help, not even
-- on the first tick of state 15; tested live).
-- Calls with empty hands are fine, and the player's own calls stay in first person (his
-- choice; the phone holds the game's first person there anyway). Phone states seen live:
-- opened by the player 9 (home screen) -> 0 (dialling) -> 4 (talking), incoming 15 -> 4,
-- away -1. So a phone that does not start on the home screen is a call by the game.
local PHONE_HOME = 9
local CALL_RETRY_S = 0.5
local ARMED_S = 1.0 -- with the phone out the game reports empty hands: a weapon this recent counts

local phone_out = false
local phone_state = -1
local phone_judged = false -- known who started it
local phone_armed = false
local unarmed_for = math.huge
local in_call = false
local call_retry = 0.0

local function phone_tick(dt: number, ped: string, fp: boolean)
    local was_out, was_state = phone_out, phone_state
    local ok, state = pcall(vise.native.call, "MOBILE::_GET_MOBILE_PHONE_STATE_FOR_PED", "h->i32", ped)
    phone_state = if ok and type(state) == "number" then state else -1
    phone_out = phone_state ~= -1 or native_true("PED::IS_PED_RUNNING_MOBILE_PHONE_TASK", "h,b->b", ped, false)
    unarmed_for = if (selected_weapon(ped) or 0) ~= 0 then 0 else unarmed_for + dt
    if phone_out and not was_out then
        phone_judged = false
        phone_armed = unarmed_for <= ARMED_S
        log("phone out, weapon " .. (if phone_armed then "yes" else "no"))
    end
    if phone_state ~= was_state then
        log(string.format("phone state %d -> %d", was_state, phone_state))
    end
    if not in_call then
        if phone_out and not phone_judged and phone_state ~= -1 then
            phone_judged = true
            if third_call and phone_state ~= PHONE_HOME and phone_armed and (fp or throwing) and camera_is_ours(ped) then
                in_call = true
                log("call by the game with a weapon out -> third person")
            end
        end
        return
    end
    if not phone_out or not third_call then
        in_call = false
        log("phone away -> back")
        return
    end
    -- The phone can hold the game's own first person after VODKA has left it.
    call_retry += dt
    if fp and published == "call" and since_publish > 1 and not player_f7 and call_retry >= CALL_RETRY_S
        and camera_is_ours(ped) then
        call_retry = 0
        leave_first_person()
    end
end

-- In first person the game turns the body back to the camera, as if aiming, and so
-- out of cover: the entry is dropped after 0.15-0.6 s or the player stands off the
-- wall. The cover natives are stubs (always 0); these running tasks were found live.
local TASK_ENTER_COVER = 22
local TASK_IN_COVER = 26
local COVER_BACK_S = 0.5  -- out of cover this long before first person returns
local COVER_AGAIN_S = 0.5 -- first person may still be on its way back this long
-- Aiming close to a wall, railing or car runs the same two tasks for about 0.1 s,
-- starting in the same tick as the aim. That is no cover, unless it outlasts the aim.
local AIM_COVER_S = 0.15     -- cover this soon after the start of an aim comes from the aim
local AIM_COVER_END_S = 0.25 -- cover still there this long after the aim is real

-- So does a shot from the hip next to a car, but at any time (live: 0.4 s, view
-- jumped to third person and back). Cover that starts with the trigger down or just let
-- go has to last, unless the cover button was pressed (stock layout: Q, Mouse5, RB).
local shot: any = { AFTER_S = 0.6, LASTS_S = 0.6, KEY_S = 1.0, ago = math.huge, key_ago = math.huge, cover_for = 0.0, by = false }
function shot.tick(dt: number, task_before: boolean, task: boolean)
    shot.ago = if vise.input.is_down("LMB") or vise.input.pad_is_down("RT") then 0 else shot.ago + dt
    shot.key_ago = if vise.input.is_down(0x51) or vise.input.is_down(0x06) or vise.input.pad_is_down("RB") then 0 else shot.key_ago + dt
    if task and not task_before then
        shot.cover_for = 0
        shot.by = shot.ago <= shot.AFTER_S
    elseif task then
        shot.cover_for += dt
    elseif shot.by then
        shot.by = false
        log(string.format("cover for %.2f s while shooting: ignored", shot.cover_for + dt))
    end
    if shot.by and (shot.key_ago <= shot.KEY_S or shot.cover_for >= shot.LASTS_S) then
        shot.by = false
    end
end

local cover_task = false
local cover_real = false -- cover_task, and not just from aiming
local cover_by_aim = false
local aim_for = 0.0
local no_aim_for = 0.0
local in_cover = false
local cover_off_for = 0.0
local cover_left = false -- the last switch to "foot" came from cover

local function cover_tick(dt: number, ped: string, seated: boolean, aiming: boolean, fp: boolean)
    local task_before, before = cover_task, cover_real
    aim_for = if aiming then aim_for + dt else 0
    no_aim_for = if aiming then 0 else no_aim_for + dt
    cover_task = not seated and (native_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, TASK_ENTER_COVER)
        or native_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, TASK_IN_COVER))
    if not cover_task or no_aim_for >= AIM_COVER_END_S then
        cover_by_aim = false
    elseif not task_before and aiming and aim_for - dt <= AIM_COVER_S then
        cover_by_aim = true
    end
    shot.tick(dt, task_before, cover_task)
    cover_real = cover_task and not cover_by_aim and not shot.by
    if in_cover then
        cover_off_for = if cover_task then 0 else cover_off_for + dt
        if seated or not third_cover or cover_off_for >= COVER_BACK_S then
            in_cover = false
            cover_left = true
            log("out of cover -> back")
        end
    elseif third_cover and cover_real and not before and camera_is_ours(ped)
        and (fp or published == "cover" or (cover_left and published == "foot" and since_publish < COVER_AGAIN_S)) then
        in_cover = true
        cover_left = false
        cover_off_for = 0
        log("cover in first person -> third person")
    end
end

-- ---------------------------------------------------------------- riding along
-- Menu switch: first person as a passenger while there is no fight, for players whose
-- vehicle view is third person. That view stays remembered: for the DLL a ride is
-- "none", where it presses the key when asked and stores nothing. The player's own
-- change of the camera counts until he gets out.
do
    local CALM_S = 5.0    -- no fight for this long
    local LOOK_S = 0.2    -- between two looks at the fight
    local SETTLED_S = 1.5 -- after a switch, before we ask for the next one
    local CHANGED_S = 0.3 -- the view differs this long: the player changed it
    local ASK_AGAIN_S = 2.0
    local ASKS = 3

    local calm_for = CALM_S
    local look_in = 0.0
    local fight: string? = nil
    local asks = 0        -- > 0: first person asked for, not there yet
    local differs_for = 0.0

    local function number_of(name: string, sig: string, ...: any): number
        local ok, v = pcall(vise.native.call, name, sig, ...)
        return if ok and type(v) == "number" then v else 0
    end

    -- Somebody else at the wheel, or nil.
    local function driver_for(ped: string): string?
        local okv, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
        if not okv or type(veh) ~= "string" or not vise.native.handle_valid(veh) then
            return nil
        end
        local okd, driver = pcall(vise.native.call, "VEHICLE::GET_DRIVER_OF_VEHICLE", "h->h", veh)
        if not okd or type(driver) ~= "string" or not vise.native.handle_valid(driver) then
            return nil
        end
        local who: string = driver
        return if who == ped then nil else who
    end

    local function fight_seen(ped: string, driver: string?): string?
        if number_of("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped) > 0 then
            return "wanted"
        elseif number_of("PED::COUNT_PEDS_IN_COMBAT_WITH_TARGET", "h->i32", ped) > 0
            or (driver ~= nil and number_of("PED::COUNT_PEDS_IN_COMBAT_WITH_TARGET", "h->i32", driver) > 0) then
            return "attacked"
        end
        return nil
    end

    -- Ask the DLL for a press of the first-person key; the caller writes the state.
    function ride.ask()
        asks += 1
        toggle_token = math.max(math.floor(vise.time.clock() * 1000), toggle_token + 1)
        expect_helper_f7(true)
    end

    function ride.tick(dt: number, ped: string, seated: boolean, aiming: boolean, fp: boolean)
        if not ride.option or view_of.vehicle then
            if eye_phase == nil then
                ride.now, ride.boarding = false, false
            end
            calm_for = CALM_S
            return
        end
        local driver = if seated then driver_for(ped) else nil
        look_in -= dt
        if look_in <= 0 then
            look_in = LOOK_S
            fight = fight_seen(ped, driver)
        end
        local why = fight or (if aiming then "aiming" else nil)
        calm_for = if why ~= nil then 0 else calm_for + dt

        if not seated then
            ride.now = false
            view_of.ride = true -- a new ride starts in first person
            ride.boarding = calm_for >= CALM_S
                and number_of("PED::GET_SEAT_PED_IS_TRYING_TO_ENTER", "h->i32", ped) >= 0
            return
        elseif eye_phase ~= nil then
            return -- our entry camera is handing over: finish that first
        end

        local before = ride.now
        ride.now = driver ~= nil and calm_for >= CALM_S
        if ride.now and not before and view_of.ride ~= fp then
            -- Only from a settled view, or two key presses cross; not into a scene.
            local shown = view_of[tostring(published)] -- nil: nothing published yet
            ride.now = shown == fp and since_publish >= SETTLED_S
                and fp_key ~= nil and camera_is_ours(ped)
        end
        if ride.now ~= before then
            asks, differs_for = 0, 0
            log(if ride.now then "passenger, no fight -> first person"
                elseif why ~= nil then "passenger, " .. why .. " -> your vehicle view"
                else "no longer a passenger")
        end
        if not ride.now or published ~= "ride" then
            return
        end

        if view_of.ride == fp then
            asks, differs_for = 0, 0
        elseif asks > 0 then
            if since_publish > ASK_AGAIN_S * asks and camera_is_ours(ped) then
                if asks >= ASKS then
                    asks = 0
                    view_of.ride = fp
                    log("passenger: first person did not come, left as it is")
                else
                    ride.ask()
                    write_state("ride")
                end
            end
        elseif camera_is_ours(ped) then
            differs_for += dt
            if differs_for >= CHANGED_S then
                view_of.ride = fp
                log("passenger: view changed by the player, kept for this ride")
            end
        end
    end
end

-- Jason and Lucia kissing. After the button both walk up to each other for up to 3 s (tasks 233
-- and 238, off for 0.1 s at times), then the game plays it as an anim scene of both (live: 8 and
-- 14 s). Their heads are together 1-4 s into it, 0.45 m apart, and first person looks out of the
-- other one's head. The other one can be in a scene of their own all the time and doors are
-- scenes, too: so a scene counts only face to face and close, or closer than people sit or stand,
-- and walking up only while the player looks at the other one.
tq.kiss_off = 0.0
function tq.kiss_tick(dt: number, ped: string, seated: boolean, fp: boolean)
    local WALK_NEAR, NEAR, CLOSE, FACING = 1.9, 1.3, 0.55, math.rad(110)
    local able = tq.kiss_option and not seated and (fp or tq.kiss) and not (scene_until > 0 and vise.time.clock() < scene_until)
    local playing = able and native_true("ANIMSCENE::IS_ENTITY_PLAYING_ANIM_SCENE", "h,i32,h->b", ped, 31, NULL_SCENE)
    local walking = able and not playing and (native_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, 233)
        or native_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, 238))
    if tq.kiss then
        tq.kiss_scene = tq.kiss_scene or playing
        tq.kiss_off = if playing or walking then 0 else tq.kiss_off + dt
        if tq.kiss_off >= (if tq.kiss_scene then 0.2 else 0.6) then
            log(if tq.kiss_scene then "kiss over -> back" else "no kiss after all -> back")
            tq.kiss, tq.kiss_with = false, nil
        end
        return
    elseif not playing and not walking then
        tq.kiss_with = nil
        return
    elseif not native_true("CAMERA::IS_GAMEPLAY_CAM_RENDERING", "->b") or native_true("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b") then
        return
    end
    if tq.kiss_with == nil then -- once per try: the other one, or false
        tq.kiss_with = false
        for _, who in { 0x072B3FF4, 0xD058819F } do -- Jason, Lucia
            local okc, char: any = pcall(vise.native.call, "PERSCHAR::_QUERY_PERSCHAR_INDEX_FROM_HASH", "u32->h", who)
            if okc and type(char) == "string" and vise.native.handle_valid(char) then
                local okp, found: any = pcall(vise.native.call, "PERSCHAR::_GET_PERSCHAR_PED_INDEX", "h->h", char)
                if okp and type(found) == "string" and found ~= ped and vise.native.handle_valid(found) then
                    tq.kiss_with = found
                end
            end
        end
    end
    local other = tq.kiss_with
    if not other or not vise.native.handle_valid(other) then
        return
    end
    local ok1, x: any, y: any, z: any = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    local ok2, u: any, v: any, w: any = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", other, true)
    if not ok1 or not ok2 or type(x) ~= "number" or type(u) ~= "number" then
        return
    end
    local apart = math.sqrt((x - u) ^ 2 + (y - v) ^ 2 + (z - w) ^ 2)
    if apart > (if playing then NEAR else WALK_NEAR) then
        return
    end
    local ok3, mine: any = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", ped)
    local ok4, theirs: any = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", other)
    local known = ok3 and ok4 and type(mine) == "number" and type(theirs) == "number"
    local turned = if known then math.abs((mine - theirs + math.pi) % (2 * math.pi) - math.pi) else 0
    local yes
    if playing then
        yes = (turned >= FACING or apart <= CLOSE)
            and native_true("ANIMSCENE::IS_ENTITY_PLAYING_ANIM_SCENE", "h,i32,h->b", other, 31, NULL_SCENE)
    else -- looking at the other one, within 50 degrees
        yes = known and (u - x) * -math.sin(mine) + (v - y) * math.cos(mine) >= 0.64 * apart
    end
    if yes then
        tq.kiss, tq.kiss_scene, tq.kiss_off = true, playing, 0
        log(string.format("kiss in first person (%s) -> third person (%.2f m apart, turned %.0f deg)", if playing then "scene" else "walking up", apart, math.deg(turned)))
    end
end

-- Getting in counts as "vehicle" from the start of the animation: "in vehicle"
-- turns true only once seated, and VODKA's head camera twists through the 3-4 s
-- before that. With first person in vehicles too, the animation is played in
-- third person ("board") and first person returns once seated. With the menu switch
-- off, the on-foot view stays until the player is seated.
local function player_context(ped: string, seated: boolean): string
    if seated then
        return if eye_phase == "out" then "board" elseif ride.now then "ride" else "vehicle"
    elseif third_vehicle and native_true("PED::IS_PED_GETTING_INTO_A_VEHICLE", "h->b", ped) then
        return if view_of.vehicle then "board" else "vehicle"
    elseif tq.chute_phase == "out" then
        return "chute"
    elseif tq.chute_phase == "in" then
        return "foot"
    elseif tq.kiss then
        return "kiss"
    elseif in_call then
        return "call"
    elseif in_cover then
        return "cover"
    end
    return "foot"
end

-- This script and the DLL each remember the views. Where the two differed (one of the files
-- lost, or a DLL that cannot press the key), the screen went black for a change that never
-- came, until this script had learned the view: at the first vehicle after every start (a
-- player's report from LMB). The DLL makes the changes, so ask it (bytes 64-72 of its page, see
-- publish_views there). Returns nil if it does not say: older than 1.18, or not there.
tq.VIEW_BYTES = { foot = 67, vehicle = 68, bike = 69, boat = 70, plane = 71, heli = 72 }
function tq.dll_page(): buffer?
    local ok, page = pcall(function(): buffer?
        return vise.memory.read(0x564D4B000000, 73) -- SIGHT_KEYS_ADDR
    end)
    if ok and page ~= nil and buffer.len(page) >= 73 and buffer.readstring(page, 0, 8) == "VMKEYS01" and buffer.readu8(page, 64) == 1 then
        return page
    end
    return nil
end
function tq.will_switch(ctx: string): boolean?
    local page = if ctx == "ride" then nil else tq.dll_page() -- a ride asks for the key itself
    if page == nil then
        return nil
    end
    local at = tq.VIEW_BYTES[if ctx == "vehicle" then tq.kind else ctx] -- nil: always third person
    local wanted = at ~= nil and buffer.readu8(page, at) == 1
    return buffer.readu8(page, 66) == 1 and (buffer.readu8(page, 65) == 1) ~= wanted
end
-- Its memory counts, except for the view that is being learned right now.
function tq.take_views()
    local now = vise.time.clock()
    if now < (tq.views_at or 0) or fade_target ~= 0 or (published ~= nil and since_publish <= LEARN_S) then
        return
    end
    tq.views_at = now + 1
    local page = tq.dll_page()
    if page == nil then
        return
    end
    for name, at in tq.VIEW_BYTES do
        local view = buffer.readu8(page, at) == 1
        local foot = name == "foot"
        local mine = if foot then view_of.foot else tq.views[name]
        if mine ~= view and published ~= (if foot then "foot" else "vehicle") then
            log(string.format("view memory: %s is first person %s, as the DLL has it", name, if view then "on" else "off"))
            if foot then
                view_of.foot = view
            else
                tq.views[name] = view
                if name == tq.kind then
                    view_of.vehicle = view
                end
            end
            vise.storage.set("view_" .. name, view)
        end
    end
end
-- Did the change we went black for come? If not, no more black until one does.
-- It may also come late: the DLL waits while another window is in front.
function tq.check_switch(fp: boolean)
    if tq.no_switch and fp == tq.late and published == tq.want_ctx and tq.dll_page() ~= nil then
        tq.no_switch, tq.late = false, nil
        log("the view has followed after all: fades are back")
    end
    if tq.want == nil then
        return
    elseif published ~= tq.want_ctx then
        tq.want = nil
    elseif fp == tq.want then
        tq.want = nil
        tq.no_switch = false
    elseif vise.time.clock() - tq.want_at > 1.2 then
        tq.late = tq.want
        tq.want = nil
        if not tq.no_switch then
            tq.no_switch = true
            log("the view does not follow (is ViewMemory.dll running?): no fades until it does")
        end
    end
end

local function context_tick(dt: number, ped: string, ctx: string, fp: boolean)
    tq.check_switch(fp)
    if ctx == published then
        cancel_switch()
        since_publish += dt
        tq.take_views()
        if ctx ~= "board" and ctx ~= "call" and ctx ~= "cover" and ctx ~= "scene" and ctx ~= "kiss" and ctx ~= "chute" and ctx ~= "switch" and ctx ~= "ride" and view_of[ctx] ~= fp and since_publish > LEARN_S
            and fade_target == 0 and camera_is_ours(ped) then
            view_of[ctx] = fp
            if ctx == "vehicle" then
                tq.views[tq.kind] = fp
                for kind, view in tq.views do -- all of them, as the DLL does
                    vise.storage.set("view_" .. kind, view)
                end
            else
                vise.storage.set("view_" .. ctx, fp)
            end
        end
        return
    end

    if ctx ~= candidate then
        cancel_switch()
        candidate = ctx
        candidate_age = 0
    else
        candidate_age += dt
    end
    -- The fade starts at once, in parallel with the stability wait.
    -- Taking cover cannot wait for it: straight to black, like the player's own F7.
    -- Behind our own entry camera nobody sees the switch: no wait, no fade.
    -- Nor can a fight that starts while riding along.
    local at_once = ctx == "cover" or ctx == "scene" or ctx == "switch" or eye_phase ~= nil or tq.chute_cam ~= nil or (published == "ride" and ctx == "vehicle")
    -- Nor is there anything to hide in a cutscene, which has a camera of its own. There the
    -- player gets in and out of vehicles as well, and the screen went black for it.
    local fade = eye_phase == nil and tq.chute_cam == nil and ctx ~= "switch" and fades_show() and published ~= nil and view_of[ctx] ~= fp
        and (eye_cam ~= nil or tq.water_cam ~= nil or native_true("CAMERA::IS_GAMEPLAY_CAM_RENDERING", "->b")) -- the first two: our own
        and not native_true("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
    if fade and (tq.no_switch or tq.will_switch(ctx) == false) then
        fade = false
    end
    local from_cover = published == "cover" and ctx == "foot" -- COVER_BACK_S was the stability wait
    if fade then
        fade_quick = at_once or from_cover
        fade_cover()
        if at_once then
            fade_a = 1
        end
    elseif fade_wait_fp == nil then
        fade_clear() -- begun just before a cutscene
    end
    if (not at_once and not from_cover and candidate_age < STABLE_S) or (fade and not covered() and candidate_age < STABLE_S + COVER_MAX_S) then
        return
    end
    -- Got in in third person: our entry camera was not there to turn the game's ahead.
    if ctx == "vehicle" and published == "board" and eye_phase == nil and view_of.vehicle and not fp and tq.turning_ahead(ped) then
        return
    end
    candidate = nil
    local after_call = published == "call" -- VODKA is off, even if the phone kept first person
    if ctx == "ride" and view_of.ride and not fp then
        ride.ask()
    end
    publish(ctx)
    player_f7 = false
    if view_of[ctx] ~= fp or (after_call and fp) then
        expect_helper_f7(view_of[ctx])
    end
    if view_of[ctx] ~= fp and ctx ~= "ride" then
        tq.want, tq.want_ctx, tq.want_at = view_of[ctx], ctx, vise.time.clock()
    end
    if fade then
        fade_until(view_of[ctx])
    end
end

-- ---------------------------------------------------------------- throwing
-- VODKA's first person disables the game's throw action. Switch to real third
-- person as soon as a throwable item is aimed, before the click; the player then
-- throws normally. Only the game's free-aim state counts, not the mouse button:
-- with toggle-to-aim RMB is up for the whole aim, and going back while the game
-- still aims freezes the raised throw pose.
local RELEASE_S = 0.6             -- aim over this long before going back (re-aim = stay)
local RELEASE_AFTER_THROW_S = 0.9 -- let the throw animation finish
local UNARMED = 0xF59F9D17        -- what a held hammer reports
local MELEE_AIM_S = 0.3           -- in a fist or knife fight a short RMB is no throw

local throw_age = 0.0
local throw_clicked = false
local released_for = 0.0
local aim_noted = false -- one decision line per aim

local function aim_note(m: string)
    if not aim_noted then
        aim_noted = true
        log(m)
    end
end

-- Held items are not recognisable by hash: anything in the hand that is not a gun
-- counts. Empty hands free-aim too (fists), but are not "armed".
local function holds_throwable(ped: string): boolean
    local weapon = selected_weapon(ped)
    if weapon == nil then
        aim_note("throw aim skipped: selected weapon unavailable")
        return false
    elseif weapon == 0 then
        aim_note("throw aim skipped: empty hands")
        return false
    elseif weapon == UNARMED then
        return true -- IS_PED_ARMED is false for the hammer
    end
    local gun = is_gun(weapon)
    if gun ~= false then
        aim_note(string.format("throw aim skipped: 0x%08X %s", weapon, if gun then "is a gun" else "could not be checked"))
        return false
    end
    local ok, armed = pcall(vise.native.call, "WEAPON::IS_PED_ARMED", "h,i32->b", ped, 7)
    if ok and armed ~= true then
        aim_note(string.format("throw aim skipped: 0x%08X, nothing in hand", weapon))
        return false
    end
    return true
end

-- Returns true while throw mode owns the context.
local function throw_tick(dt: number, ped: string, ctx: string, aiming: boolean, fp: boolean): boolean
    if throwing then
        throw_age += dt
        if vise.input.just_pressed("LMB") and not throw_clicked then
            throw_clicked = true
            log("throw click seen in third-person throw mode")
        end
        released_for = if aiming then 0 else released_for + dt
        if released_for < (if throw_clicked then RELEASE_AFTER_THROW_S else RELEASE_S) then
            return true
        end
        -- Never press F7 into a cutscene/scene camera or the death/respawn screen.
        if not camera_is_ours(ped) or native_true("PED::IS_PED_DEAD_OR_DYING", "h,b->b", ped, true) then
            aim_note("aim over, but a cutscene/scene or death owns the camera: waiting")
            return true
        end
        log(string.format("aim over after %.1f s (thrown: %s) -> back", throw_age, tostring(throw_clicked)))
        throwing = false
        expect_helper_f7(view_of[ctx] == true)
        publish(ctx)
        return true
    end

    if not aiming then
        aim_noted = false
        return false
    end
    if ctx ~= "foot" or not fp or not camera_is_ours(ped) then
        return false
    end
    if in_water(ped) then
        aim_note("throw aim skipped: swimming/diving") -- the harpoon is not a throwable
        return false
    end
    if not holds_throwable(ped) then
        return false
    end
    if aim_for < MELEE_AIM_S and native_true("PED::IS_PED_IN_MELEE_COMBAT", "h->b", ped) then
        return false
    end
    log("throw aim in first person -> third person")
    throwing = true
    throw_age = 0
    throw_clicked = false
    released_for = 0
    aim_noted = false
    candidate = nil
    fade_clear()
    expect_helper_f7(false)
    publish("throw")
    return true
end

-- Getting in in first person (menu switch off). VODKA's camera sits at the face but keeps
-- its direction while the body swings into the seat, up to 105 deg off: a view into his
-- own shoulder. The game takes no command for its own camera there (tested live), so a
-- camera of our own takes over: at the eyes, looking where the body faces.
local EYE_OUT = 0.10       -- metres in front of the middle of the face
local EYE_NEAR = 0.10      -- near clip: hides his own face
-- At the start the camera still glides forward while he runs into it: his lips were up to
-- 0.43 m in front of it (live), so the beard flashed. The camera leads by the way the face
-- moved in the last frame (GET_ENTITY_SPEED reads 0 during the entry, while he slides up
-- to 0.2 m a frame), and the near clip follows the face.
local EYE_NEAR_MAX = 0.45
local EYE_SLACK = 0.10     -- extra at the start, when the head lunges
local EYE_SLACK_S = 0.7
local eye_last: { number }? = nil  -- where he was in the last frame: himself, then his face
local eye_step = { 0.0, 0.0, 0.0 } -- movement in one frame
local eye_held = false
local EYE_BEARD = 0.06     -- beard and skin in front of the foremost bone
local EYE_PITCH = -12.0    -- degrees
local EYE_EASE_S = 0.2     -- from the game's camera to ours
local EYE_MAX_S = 8.0      -- never longer than this
-- Once he sits, the game's camera looks out of a side window, and turning it by command
-- lands anywhere in first person (tested live). So leave first person, turn the camera
-- forward there and come back (playing Lucia it keeps the direction it had in third
-- person); our camera hides that.
local EYE_OUT_S = 0.35     -- in third person this long
local EYE_TURN_S = 0.8     -- or up to this long until the camera faces forward
local EYE_STRAIGHT = 8     -- degrees that count as forward
local EYE_IN_S = 0.3       -- back in first person this long before ours goes
local EYE_BACK_S = 2.5     -- both together at most
local EYE_BACK_MS = 300    -- then blend back to it

-- Getting out in first person: the game whips its camera around for a frame, then looks
-- 37 deg right and sweeps 30 deg left (live, both characters). Our camera is on from the
-- start of the task, 3 frames earlier, and looks ahead until he stands outside.
local TASK_LEAVE_VEHICLE = 2
local EXIT_PITCH = -6.0
local EXIT_STRAIGHT = 10   -- degrees that count as ahead
local EXIT_TURN_S = 0.4    -- outside: this long to turn the game's camera ahead
local eye_exit = false     -- our camera is on for getting out
local exit_skip = false    -- this exit goes without it
local exit_ahead = 0.0     -- world direction, degrees
local exit_for = 0.0       -- since he left the seat
local exit_tries = 0

local eye_old: number? = nil -- blended out, to be destroyed
local eye_old_for = 0.0
local eye_face: { number } = {}
local eye_face_ped = ""
local eye_age, eye_back, eye_view_for = 0.0, 0.0, 0.0
local eye_yaw_out = 0.0
local eye_off = { 0.0, 0.0, 0.0 }
local eye_yaw, eye_pitch = 0.0, 0.0
-- Zoom: on foot and in a vehicle first person differ (68 and 55 here). Ours glides from
-- one to the other. Only the rendered value counts: GET_GAMEPLAY_CAM_FOV reads 54 while
-- the screen shows 68 (live), and has the third-person zoom during the hidden switch.
local FOV_IN_S = 2.3   -- spread over the whole movement, slow at both ends
local FOV_OUT_S = 1.3
local FOV_RATIO = 55 / 68  -- until both have been seen
local fov_car: number? = nil
local fov_last, fov_same_for = 0.0, 0.0
local eye_fov, eye_fov_from, eye_fov_to = 68.0, 68.0, 68.0
local eye_skip = false -- this entry goes without it

local function wrap180(a: number): number
    return (a + 180) % 360 - 180
end

local function eye_destroy(cam: number)
    pcall(vise.native.call, "CAMERA::DESTROY_CAM", "i32,b->", cam, false)
end

local function eye_stop(blend: boolean, why: string)
    local cam = eye_cam
    if cam == nil then
        return
    end
    eye_cam = nil
    eye_phase = nil
    local what = if eye_exit then "getting out" else "getting in"
    eye_exit = false
    pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", false, blend, if blend then EYE_BACK_MS else 0, true, false, 0)
    if blend then
        eye_old, eye_old_for = cam, 0
    else
        eye_destroy(cam)
    end
    log(string.format("%s: own camera off after %.1f s (%s)", what, eye_age, why))
end

local function bone(ped: string, i: number): (number?, number, number)
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, i)
    if ok and type(x) == "number" and not (x == 0 and z == 0) then
        return x, y :: any, z :: any
    end
    return nil, 0, 0
end

-- The bones of the face: those near the highest one, while he still stands.
local function find_face(ped: string): boolean
    table.clear(eye_face)
    local ok, ex, ey, ez = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    if not ok or type(ex) ~= "number" then
        return false
    end
    local all: { [number]: { number } } = {}
    local top: { number }? = nil
    for i = 0, 255 do
        local x, y, z = bone(ped, i)
        if x ~= nil and math.abs(x - ex) < 1.2 and math.abs(y - (ey :: any)) < 1.2 and math.abs(z - (ez :: any)) < 1.3 then
            local q = { x, y, z }
            all[i] = q
            if top == nil or z > (top :: { number })[3] then
                top = q
            end
        end
    end
    if top == nil or (top :: { number })[3] - (ez :: any) < 0.5 then
        return false
    end
    local t = top :: { number }
    for i, q in all do
        if q ~= t and (q[1] - t[1]) ^ 2 + (q[2] - t[2]) ^ 2 + (q[3] - t[3]) ^ 2 < 0.28 ^ 2 then
            table.insert(eye_face, i)
        end
    end
    eye_face_ped = if #eye_face >= 8 then ped else ""
    return #eye_face >= 8
end

local function face_middle(ped: string): (number?, number, number)
    local sx, sy, sz, n = 0.0, 0.0, 0.0, 0
    for _, i in eye_face do
        local x, y, z = bone(ped, i)
        if x ~= nil then
            sx += x; sy += y; sz += z; n += 1
        end
    end
    if n < 4 then
        return nil, 0, 0
    end
    return sx / n, sy / n, sz / n
end

-- Near clip that hides his face, seen from this camera.
local function face_near(ped: string, cx: number, cy: number, cz: number, yaw: number, pitch: number): number
    local ax, ay, az = -math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch)
    local reach = -1.0
    for _, i in eye_face do
        local x, y, z = bone(ped, i)
        if x ~= nil then
            reach = math.max(reach, (x - cx) * ax + (y - cy) * ay + (z - cz) * az)
        end
    end
    -- He may move on before the picture is drawn.
    local step = math.max(eye_step[1] * ax + eye_step[2] * ay + eye_step[3] * az, 0)
    local slack = EYE_SLACK * math.clamp(2 - eye_age / EYE_SLACK_S, 0, 1)
    return math.clamp(reach + step + EYE_BEARD + slack, EYE_NEAR, EYE_NEAR_MAX)
end

-- Movement since the last frame; a jump (teleport, first call) counts as none.
local function eye_moved(x: number, y: number, z: number)
    local q = eye_last
    eye_last = { x, y, z }
    if q == nil then
        eye_step = { 0, 0, 0 }
        return
    end
    local d = { x - q[1], y - q[2], z - q[3] }
    -- As the entry starts the game holds him still for one frame, then moves him 0.25 m at
    -- once (live): keep the lead through a single frame like that.
    local now2 = d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2
    local before2 = eye_step[1] ^ 2 + eye_step[2] ^ 2 + eye_step[3] ^ 2
    if not eye_held and before2 > 0.05 ^ 2 and now2 < before2 * 0.3 ^ 2 then
        eye_held = true
        return
    end
    eye_held = false
    eye_step = if now2 < 0.5 ^ 2 then d else { 0, 0, 0 }
end

local function rendered_fov(): number?
    local ok, fov = pcall(vise.native.call, "CAMERA::GET_FINAL_RENDERED_CAM_FOV", "->f32")
    return if ok and type(fov) == "number" and fov > 20 and fov < 130 then fov else nil
end

-- Learn the resting zoom of both first-person views.
local function fov_learn(dt: number, ped: string, seated: boolean, fp: boolean)
    local fov = if fp and eye_cam == nil and eye_old == nil and no_aim_for > 1 and not phone_out and camera_is_ours(ped)
        then rendered_fov() else nil
    if fov == nil or math.abs(fov - fov_last) > 0.1 then
        fov_last, fov_same_for = fov or 0, 0
        return
    end
    fov_same_for += dt
    if fov_same_for >= 0.5 then
        if seated then
            fov_car = fov
        else
            fov_foot = fov
        end
    end
end

local function eye_tick(dt: number, ped: string, seated: boolean, fp: boolean)
    if eye_old ~= nil then
        eye_old_for += dt
        if eye_old_for > EYE_BACK_MS / 1000 + 0.2 then
            eye_destroy(eye_old :: number)
            eye_old = nil
        end
    end
    if eye_cam == nil then
        local okp, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
        if fp and okp and type(x) == "number" then
            eye_moved(x, y :: any, z :: any)
        else
            eye_last = nil
        end
    end
    local entering = native_true("PED::IS_PED_GETTING_INTO_A_VEHICLE", "h->b", ped)
    local leaving = (seated or eye_exit) and native_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, TASK_LEAVE_VEHICLE)
    if not leaving and not eye_exit then
        exit_skip = false
    end
    local start_exit = eye_cam == nil and leaving and seated and fp and not entering and not exit_skip
    if not entering and eye_cam == nil then
        eye_skip = false
        if not start_exit then
            return
        end
    end
    if eye_exit then
        eye_age += dt
        local why: string? = nil
        if not fp then
            eye_stop(false, "no longer first person")
            return
        elseif eye_age > EYE_MAX_S then
            why = "time limit"
        elseif native_true("PED::IS_PED_JUMPING_OUT_OF_VEHICLE", "h->b", ped) or native_true("PED::IS_PED_RAGDOLL", "h->b", ped) then
            why = "jumped or fell"
        elseif seated and not leaving then
            why = "stays in"
        end
        if why ~= nil then
            exit_skip = true
            eye_stop(true, why)
            return
        end
    elseif start_exit then
        if native_true("PED::IS_PED_JUMPING_OUT_OF_VEHICLE", "h->b", ped) or not camera_is_ours(ped) then
            return
        end
    elseif eye_cam ~= nil then
        eye_age += dt
        if (not fp and eye_phase == nil) or third_vehicle then
            eye_stop(false, "no longer first person")
            eye_skip = true
            return
        elseif eye_age > EYE_MAX_S then
            eye_stop(true, "time limit")
            eye_skip = true
            return
        elseif not entering and not seated then
            eye_stop(true, "entry cancelled")
            return
        end
    elseif third_vehicle or not fp or seated or eye_skip then
        return
    elseif not camera_is_ours(ped) then
        return
    end

    local okh, heading = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", ped)
    local okr, gpitch, _, gyaw = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if eye_cam == nil and not (start_exit and eye_face_ped == ped) and not find_face(ped) then
        eye_skip = true
        exit_skip = true
        log("own camera: face not found, the game's camera stays")
        return
    end
    local fx, fy, fz = face_middle(ped)
    if not okh or type(heading) ~= "number" or not okr or type(gyaw) ~= "number" or type(gpitch) ~= "number" or fx == nil then
        eye_stop(true, "position unknown")
        eye_skip = true
        exit_skip = true
        return
    end
    if eye_cam ~= nil then
        eye_moved(fx, fy, fz)
    else
        eye_last = { fx, fy, fz } -- from now on his face; this frame's step is his own
    end
    local body = math.deg(heading)
    local pitch_to = EYE_PITCH
    if start_exit or eye_exit then
        if seated then
            exit_ahead = body -- outside, the body turns away from the car for a moment
        end
        body = exit_ahead
        pitch_to = EXIT_PITCH
    end
    local game_yaw = wrap180(math.deg(gyaw) - body)

    if eye_cam == nil then -- start exactly where the game's camera is
        eye_age, eye_back, eye_view_for = 0, 0, 0
        tq.eye_again = false
        eye_fov = rendered_fov() or eye_fov
        eye_fov_from = eye_fov
        eye_fov_to = if start_exit then fov_foot or eye_fov / FOV_RATIO
            elseif view_of.vehicle or ride.boarding then fov_car or eye_fov * FOV_RATIO
            else eye_fov
        eye_yaw, eye_pitch = game_yaw, math.deg(gpitch) - pitch_to
    else
        local keep = math.exp(-dt / EYE_EASE_S)
        local p = math.clamp(eye_age / (if eye_exit then FOV_OUT_S else FOV_IN_S), 0, 1)
        eye_fov = eye_fov_from + (eye_fov_to - eye_fov_from) * p * p * (3 - 2 * p)
        eye_yaw *= keep
        eye_pitch *= keep
        for i = 1, 3 do
            eye_off[i] *= keep
        end
    end
    local yaw, pitch = math.rad(body + eye_yaw), math.rad(math.clamp(pitch_to + eye_pitch, -60, 60))
    local px = (fx :: number) - math.sin(yaw) * math.cos(pitch) * EYE_OUT
    local py = fy + math.cos(yaw) * math.cos(pitch) * EYE_OUT
    local pz = fz + math.sin(pitch) * EYE_OUT
    if eye_cam == nil then
        local okc, cx, cy, cz = pcall(vise.native.call, "CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
        eye_off = if okc and type(cx) == "number" then { cx - px, (cy :: any) - py, (cz :: any) - pz } else { 0, 0, 0 }
        for i = 1, 3 do
            if math.abs(eye_off[i]) > 0.5 then
                eye_off = { 0, 0, 0 }
            end
        end
        local ok, cam = pcall(vise.native.call, "CAMERA::CREATE_CAMERA_WITH_PARAMS", "u32,v3,v3,f32,b,i32->i32",
            vise.joaat("DEFAULT_SCRIPTED_CAMERA"), px + eye_off[1], py + eye_off[2], pz + eye_off[3], pitch, 0.0, yaw, eye_fov, true, 2)
        if not ok or type(cam) ~= "number" or cam == 0 then
            eye_skip = true
            exit_skip = true
            log("own camera could not be made: " .. tostring(cam))
            return
        end
        px += eye_step[1]; py += eye_step[2]; pz += eye_step[3]
        eye_cam = cam
        pcall(vise.native.call, "CAMERA::SET_CAM_COORD", "i32,v3,b->", cam, px + eye_off[1], py + eye_off[2], pz + eye_off[3], false)
        pcall(vise.native.call, "CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", cam,
            face_near(ped, px + eye_off[1], py + eye_off[2], pz + eye_off[3], yaw, pitch))
        pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", cam, true)
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", true, false, 0, true, false, 0)
        eye_exit = start_exit
        exit_for, exit_tries = 0, 0
        log(string.format("%s: own camera on (%d face bones, game camera %.0f deg off the body)", if start_exit then "getting out" else "getting in", #eye_face, game_yaw))
        return
    end
    local cam = eye_cam :: number
    px += eye_step[1]; py += eye_step[2]; pz += eye_step[3]
    local ok1 = pcall(vise.native.call, "CAMERA::SET_CAM_COORD", "i32,v3,b->", cam, px + eye_off[1], py + eye_off[2], pz + eye_off[3], false)
    local ok2 = pcall(vise.native.call, "CAMERA::SET_CAM_ROT", "i32,v3,i32,b->", cam, pitch, 0.0, yaw, 2, false)
    pcall(vise.native.call, "CAMERA::SET_CAM_FOV", "i32,f32->", cam, eye_fov)
    pcall(vise.native.call, "CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", cam,
        face_near(ped, px + eye_off[1], py + eye_off[2], pz + eye_off[3], yaw, pitch))
    if not ok1 or not ok2 then
        eye_stop(false, "camera refused")
        eye_skip = true
        exit_skip = true
        return
    end
    if eye_exit then
        if seated or not view_of.foot then
            return -- third person on foot: the normal switch ends it under black
        end
        exit_for += dt
        local ahead = math.abs(game_yaw) <= EXIT_STRAIGHT
        if exit_for >= EXIT_TURN_S or (ahead and exit_for > 0.1) then
            eye_stop(true, string.format("outside, game camera %.0f deg off after %d turns", game_yaw, exit_tries))
        elseif not ahead and exit_tries < 3 and exit_for > exit_tries * 0.12 then
            exit_tries += 1
            local okh2, rel = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_RELATIVE_HEADING", "->f32")
            if okh2 and type(rel) == "number" then
                pcall(vise.native.call, "CAMERA::_CUT_GAMEPLAY_CAM_TO_RELATIVE_HEADING_AND_PITCH", "f32,f32->",
                    math.rad(wrap180(math.deg(rel) - game_yaw)), math.rad(pitch_to))
            end
        end
        return
    end
    if not seated or not (view_of.vehicle or ride.now) then
        return -- third person in vehicles: the normal switch ends it under black
    end
    eye_back += dt
    if eye_phase == nil then
        eye_phase = "out"
        eye_view_for = 0
    elseif eye_phase == "out" then
        eye_view_for = if fp then 0 else eye_view_for + dt
        local straight = math.abs(game_yaw) <= EYE_STRAIGHT
        if eye_view_for > 0.1 and not straight then
            pcall(vise.native.call, "CAMERA::_CUT_GAMEPLAY_CAM_TO_RELATIVE_HEADING_AND_PITCH", "f32,f32->", 0.0, 0.0)
        end
        if (eye_view_for >= EYE_OUT_S and straight) or eye_view_for >= EYE_TURN_S or eye_back >= EYE_BACK_S / 2 then
            eye_yaw_out = game_yaw
            eye_phase = "in"
            eye_view_for = 0
        end
    else
        eye_view_for = if fp then eye_view_for + dt else 0
        if eye_view_for >= EYE_IN_S and math.abs(game_yaw) > 25 and not tq.eye_again and eye_age < 5 then
            log(string.format("getting in: game camera %.0f deg off in first person, once more", game_yaw))
            tq.eye_again = true
            eye_phase, eye_view_for, eye_back = "out", 0, 0
        elseif eye_view_for >= EYE_IN_S or eye_back >= EYE_BACK_S then
            eye_stop(true, string.format("seated; game camera off the body: third person %.0f, first person %.0f deg", eye_yaw_out, game_yaw))
        end
    end
end

-- Landing in water in first person. The game's camera hangs on the head, and the animation that
-- turns the jump into swimming throws the head around: recorded live, the view swung 72 deg left
-- and 150 right while the body did not turn at all, from 0.13 to 1.2 s after "swimming" came on.
-- So a camera of our own takes over right there: at the same place, looking where he looked when
-- he landed, only coming up from looking down. In the air nothing changes. Then the game's
-- camera is turned to the same direction and takes over again. No mouse look meanwhile.
-- Only out of the air: walking into water or coming up at a wave is no reason.
tq.WATER_S = 1.5        -- steady at least this long
tq.WATER_LONG_S = 2.6   -- and until the game's camera has come to rest, at most this long: in
tq.WATER_REST_S = 0.2   -- a second recording the last swing came 1.4 to 1.9 s after landing
tq.WATER_REST_DPS = 100
tq.WATER_TURN_S = 0.4   -- then up to this long to turn the game's camera
tq.WATER_GLIDE_S = 1.0  -- did not work: glide over to where it looks, at most this long
tq.WATER_MAX_S = 5.0
tq.WATER_UP_S = 1.0     -- from looking down to looking ahead
tq.WATER_STRAIGHT = 10  -- degrees
tq.AIR_GAP_S = 0.5      -- "jumping" and "in the air" end just before "swimming" starts
tq.DRY_S = 0.4          -- out of the water this long before it counts as landing in it
tq.air_ago, tq.dry_for = math.huge, 0.0
function tq.water_stop(blend: boolean, why: string)
    local cam = tq.water_cam
    if cam == nil then
        return
    end
    tq.water_cam = nil
    pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", false, blend, if blend then EYE_BACK_MS else 0, true, false, 0)
    if blend and eye_old == nil then
        eye_old, eye_old_for = cam, 0
    else
        eye_destroy(cam)
    end
    log(string.format("water: own camera off after %.1f s (%s); the game's swung up to %.0f deg, mouse %.2f", tq.water_age, why, tq.water_swing, tq.water_mouse))
end
function tq.water_tick(dt: number, ped: string, seated: boolean, aiming: boolean, fp: boolean)
    local okp, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    local was = tq.water_was -- rendered camera positions are one tick old, so compare with him then
    tq.water_was = if okp and type(x) == "number" then { x, y, z } else nil
    if seated or not tq.water_option or tq.water_was == nil then
        tq.water_stop(false, if seated then "in a vehicle" else "switched off")
        tq.air_ago, tq.dry_for = math.huge, 0
        return
    end
    local wet = native_true("PED::IS_PED_SWIMMING", "h->b", ped)
    local air = native_true("PED::IS_PED_JUMPING", "h->b", ped) or native_true("ENTITY::IS_ENTITY_IN_AIR", "h->b", ped)
        or native_true("PED::IS_PED_DIVING", "h->b", ped)
    tq.air_ago = if air then 0 else tq.air_ago + dt
    local landed = wet and tq.dry_for >= tq.DRY_S and tq.air_ago <= tq.AIR_GAP_S
    tq.dry_for = if wet then 0 else tq.dry_for + dt
    if tq.water_cam == nil and not (landed and fp and not aiming and was ~= nil and eye_cam == nil and eye_old == nil and tq.chute_cam == nil and camera_is_ours(ped)) then
        -- His face is found while he still stands upright, at the start of a jump.
        if air and not wet and fp and eye_cam == nil and eye_face_ped ~= ped and tq.water_face ~= ped then
            tq.water_face = ped
            find_face(ped)
        end
        return
    end

    local okr, gpitch, _, gyaw = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not okr or type(gpitch) ~= "number" or type(gyaw) ~= "number" then
        tq.water_stop(false, "direction unknown")
        return
    end
    gpitch, gyaw = math.deg(gpitch), math.deg(gyaw)
    local okc, cx, cy, cz = pcall(vise.native.call, if tq.water_cam == nil then "CAMERA::GET_FINAL_RENDERED_CAM_COORD" else "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    local off: { number }? = nil -- from him to the game's camera
    if okc and type(cx) == "number" and was ~= nil then
        off = { cx - was[1], (cy :: any) - was[2], (cz :: any) - was[3] }
        if (off :: any)[1] ^ 2 + (off :: any)[2] ^ 2 + (off :: any)[3] ^ 2 > 1.2 ^ 2 then
            off = nil
        end
    end
    local function near(): number
        if eye_face_ped ~= ped then
            return EYE_NEAR
        end
        local o = tq.water_off
        return face_near(ped, (x :: any) + o[1], (y :: any) + o[2], (z :: any) + o[3], math.rad(tq.water_yaw), math.rad(tq.water_pitch))
    end

    if tq.water_cam == nil then
        if off == nil then
            log("water: no steady view, the camera is not at his head")
            return
        end
        tq.water_off, tq.water_yaw, tq.water_pitch, tq.water_from = off, gyaw, gpitch, gpitch
        tq.water_age, tq.water_calm, tq.water_turn, tq.water_tries, tq.water_glide = 0, 0, 0, 0, 0
        tq.water_swing, tq.water_mouse = 0, 0
        tq.water_game, tq.water_rest = gyaw, 0
        local o = tq.water_off
        local ok, cam = pcall(vise.native.call, "CAMERA::CREATE_CAMERA_WITH_PARAMS", "u32,v3,v3,f32,b,i32->i32",
            vise.joaat("DEFAULT_SCRIPTED_CAMERA"), x + o[1], (y :: any) + o[2], (z :: any) + o[3], math.rad(gpitch), 0.0, math.rad(gyaw), rendered_fov() or fov_foot or 68.0, true, 2)
        if not ok or type(cam) ~= "number" or cam == 0 then
            log("water: own camera could not be made: " .. tostring(cam))
            return
        end
        tq.water_cam = cam
        pcall(vise.native.call, "CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", cam, near())
        pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", cam, true)
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", true, false, 0, true, false, 0)
        log(string.format("water: landed in first person, own camera on (looking %.0f deg down)", -gpitch))
        return
    end

    tq.water_age += dt
    if not fp then
        tq.water_stop(false, "no longer first person")
        return
    elseif native_true("PED::IS_PED_GETTING_INTO_A_VEHICLE", "h->b", ped) then
        tq.water_stop(false, "getting into a vehicle")
        return
    elseif native_true("PED::IS_PED_DEAD_OR_DYING", "h,b->b", ped, true) then
        tq.water_stop(false, "dead")
        return
    elseif aiming or tq.dry_for > 0.3 or tq.water_age > tq.WATER_MAX_S then
        tq.water_stop(true, if aiming then "aiming" elseif tq.dry_for > 0.3 then "out of the water" else "time limit")
        return
    end
    for _, c in { "INPUT_LOOK_LR", "INPUT_LOOK_UD" } do -- for the log: was it the player?
        local okm, v = pcall(vise.native.call, "PAD::GET_CONTROL_NORMAL", "i32,u32->f32", 0, vise.joaat(c))
        if okm and type(v) == "number" then
            tq.water_mouse = math.max(tq.water_mouse, math.abs(v))
        end
    end
    local thrown = native_true("PED::IS_PED_RAGDOLL", "h->b", ped) or native_true("TASK::IS_PED_GETTING_UP", "h->b", ped)
    tq.water_calm = if thrown and tq.water_turn == 0 then 0 else tq.water_calm + dt
    local aside = wrap180(gyaw - tq.water_yaw)
    tq.water_rest = if math.abs(wrap180(gyaw - tq.water_game)) > tq.WATER_REST_DPS * dt then 0 else tq.water_rest + dt
    tq.water_game = gyaw
    if tq.water_turn == 0 then
        tq.water_swing = math.max(tq.water_swing, math.abs(aside))
    end
    local p = math.clamp(tq.water_age / tq.WATER_UP_S, 0, 1)
    if tq.water_glide == 0 then
        tq.water_pitch = tq.water_from + (math.clamp(tq.water_from, -5, 20) - tq.water_from) * p * p * (3 - 2 * p)
    end
    if off ~= nil then -- his head bobs: follow it softly
        local keep = math.exp(-dt / 0.15)
        for i = 1, 3 do
            tq.water_off[i] = (off :: any)[i] + (tq.water_off[i] - (off :: any)[i]) * keep
        end
    end
    if tq.water_turn > 0 or (tq.water_calm >= tq.WATER_S and (tq.water_rest >= tq.WATER_REST_S or tq.water_calm >= tq.WATER_LONG_S)) then
        tq.water_turn += dt
        if tq.water_glide == 0 and math.abs(aside) <= tq.WATER_STRAIGHT and (tq.water_tries > 0 or tq.water_turn > 0.1) then
            tq.water_stop(true, string.format("swimming, game camera %.0f deg off after %d turns", aside, tq.water_tries))
            return
        elseif tq.water_turn < tq.WATER_TURN_S then
            if math.abs(aside) > tq.WATER_STRAIGHT and tq.water_tries < 3 and tq.water_turn > tq.water_tries * 0.12 then
                tq.water_tries += 1
                local okh, rel = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_RELATIVE_HEADING", "->f32")
                if okh and type(rel) == "number" then
                    pcall(vise.native.call, "CAMERA::_CUT_GAMEPLAY_CAM_TO_RELATIVE_HEADING_AND_PITCH", "f32,f32->",
                        math.rad(wrap180(math.deg(rel) - aside)), math.rad(tq.water_pitch))
                end
            end
        else -- it does not turn: go to where it looks, without a jump
            tq.water_glide += dt
            local part = 1 - math.exp(-dt / 0.2)
            tq.water_yaw += aside * part
            tq.water_pitch += (gpitch - tq.water_pitch) * part
            if math.abs(aside) < 4 or tq.water_glide >= tq.WATER_GLIDE_S then
                tq.water_stop(true, string.format("swimming, glided to the game camera, %.0f deg left", aside))
                return
            end
        end
    end
    local cam, o = tq.water_cam, tq.water_off
    local ok1 = pcall(vise.native.call, "CAMERA::SET_CAM_COORD", "i32,v3,b->", cam, x + o[1], (y :: any) + o[2], (z :: any) + o[3], false)
    local ok2 = pcall(vise.native.call, "CAMERA::SET_CAM_ROT", "i32,v3,i32,b->", cam, math.rad(tq.water_pitch), 0.0, math.rad(tq.water_yaw), 2, false)
    pcall(vise.native.call, "CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", cam, near())
    if not ok1 or not ok2 then
        tq.water_stop(false, "camera refused")
    end
end

-- Landing with a parachute in first person. Recorded live: from the tick the parachute lets go the
-- landing animation and the first-person view both turn the body, 45 deg back and forth in every
-- tick for 2 s, and then he stands stuck in the landing task (68) until he jumps. In third
-- person the landing is clean and the task ends after about 3 s. So shortly before the ground
-- the game goes to third person ("throw" for the DLL), and a camera of our own at his eyes keeps
-- the first-person picture. The game's camera still follows the mouse, ours copies its direction.
tq.CHUTE_TASK = 68
tq.CHUTE_NEAR = 30.0     -- metres above the ground: about 5 s, a dive under the parachute 2 s
tq.CHUTE_DONE_S = 0.3    -- landing over this long
tq.CHUTE_LAND_S = 9.0    -- at most this long after the landing
tq.CHUTE_MAX_S = 120.0
tq.CHUTE_SWITCH_S = 1.5  -- the game's view must have changed by then
function tq.chute_stop(blend: boolean, why: string)
    local cam = tq.chute_cam
    tq.chute_phase = nil
    if cam == nil then
        return
    end
    tq.chute_cam = nil
    pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", false, blend, if blend then EYE_BACK_MS else 0, true, false, 0)
    if blend and eye_old == nil then
        eye_old, eye_old_for = cam, 0
    else
        eye_destroy(cam)
    end
    log(string.format("parachute: own camera off after %.1f s (%s)", tq.chute_age, why))
end
-- Near clip that hides his own face, as in face_near, but without the lead of the vehicle entry.
function tq.chute_near(ped: string, cx: number, cy: number, cz: number, yaw: number, pitch: number): number
    local reach = -1.0
    if eye_face_ped == ped then
        local ax, ay, az = -math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch)
        for _, i in eye_face do
            local x, y, z = bone(ped, i)
            if x ~= nil then
                reach = math.max(reach, (x - cx) * ax + (y - cy) * ay + (z - cz) * az)
            end
        end
    end
    return math.clamp(reach + EYE_BEARD + 0.04, EYE_NEAR, EYE_NEAR_MAX)
end
function tq.chute_tick(dt: number, ped: string, seated: boolean, aiming: boolean, fp: boolean)
    local okp, x, y, z = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    local was = tq.chute_was
    tq.chute_was = if okp and type(x) == "number" then { x, y, z } else nil
    if seated or not tq.chute_option or tq.chute_was == nil or was == nil then
        tq.chute_stop(false, if seated then "in a vehicle" else "switched off or no position")
        return
    end
    local landing = native_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, tq.CHUTE_TASK)
    if tq.chute_cam == nil and not landing then
        tq.chute_skip = false
        return
    end
    local flying = native_true("ENTITY::IS_ENTITY_ATTACHED", "h->b", ped) or native_true("ENTITY::IS_ENTITY_IN_AIR", "h->b", ped)

    if tq.chute_cam == nil then
        if tq.chute_skip or not fp or aiming or eye_cam ~= nil or eye_old ~= nil or tq.water_cam ~= nil or not camera_is_ours(ped) then
            return
        end
        if flying then
            local okh, high = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEIGHT_ABOVE_GROUND", "h,b->f32", ped, false)
            if okh and type(high) == "number" and high > tq.CHUTE_NEAR then
                return
            end
        end
        if tq.no_switch or tq.will_switch("chute") == false then
            tq.chute_skip = true
            log("parachute: the view cannot be switched, the landing stays as it is")
            return
        end
        local okr, gpitch, _, gyaw = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
        local okc, cx, cy, cz = pcall(vise.native.call, "CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
        if not okr or type(gpitch) ~= "number" or type(gyaw) ~= "number" or not okc or type(cx) ~= "number" then
            tq.chute_skip = true
            return
        end
        -- rendered positions are one tick old: compare with him then
        tq.chute_off = { cx - was[1], (cy :: any) - was[2], (cz :: any) - was[3] }
        for i = 1, 3 do
            if math.abs(tq.chute_off[i]) > 1.2 then
                tq.chute_off = { 0, 0, 0.6 }
                break
            end
        end
        local ok, cam = pcall(vise.native.call, "CAMERA::CREATE_CAMERA_WITH_PARAMS", "u32,v3,v3,f32,b,i32->i32",
            vise.joaat("DEFAULT_SCRIPTED_CAMERA"), (x :: any) + tq.chute_off[1], (y :: any) + tq.chute_off[2], (z :: any) + tq.chute_off[3], gpitch, 0.0, gyaw, rendered_fov() or fov_foot or 68.0, true, 2)
        if not ok or type(cam) ~= "number" or cam == 0 then
            tq.chute_skip = true
            log("parachute: own camera could not be made: " .. tostring(cam))
            return
        end
        tq.chute_cam, tq.chute_phase = cam, "out"
        tq.chute_age, tq.chute_for, tq.chute_done, tq.chute_ground, tq.chute_third = 0, 0, 0, 0, false
        tq.chute_yaw, tq.chute_pitch, tq.chute_dyaw, tq.chute_dpitch = math.deg(gyaw), math.deg(gpitch), 0, 0
        tq.chute_fp, tq.chute_same = fp, 0
        pcall(vise.native.call, "CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", cam, EYE_NEAR)
        pcall(vise.native.call, "CAMERA::SET_CAM_ACTIVE", "i32,b->", cam, true)
        pcall(vise.native.call, "CAMERA::RENDER_SCRIPT_CAMS", "b,b,i32,b,b,i32->", true, false, 0, true, false, 0)
        log("parachute: near the ground in first person, own camera on" .. (if flying then "" else " (already down)"))
        return
    end

    tq.chute_age += dt
    tq.chute_for += dt
    if tq.chute_fp ~= fp then
        tq.chute_fp, tq.chute_same = fp, 0
    else
        tq.chute_same += dt
    end
    local wet = in_water(ped)
    local thrown = native_true("PED::IS_PED_RAGDOLL", "h->b", ped) or native_true("TASK::IS_PED_GETTING_UP", "h->b", ped)
    tq.chute_ground = if flying and not wet then 0 else tq.chute_ground + dt
    tq.chute_done = if landing or thrown or (flying and not wet) then 0 else tq.chute_done + dt
    if native_true("PED::IS_PED_DEAD_OR_DYING", "h,b->b", ped, true) then
        tq.chute_skip = true
        tq.chute_stop(false, "dead")
        return
    elseif native_true("PED::IS_PED_GETTING_INTO_A_VEHICLE", "h->b", ped) then
        tq.chute_stop(false, "getting into a vehicle")
        return
    elseif tq.chute_age > tq.CHUTE_MAX_S then
        tq.chute_skip = true
        tq.chute_stop(true, "time limit")
        return
    end
    if tq.chute_phase == "out" then
        if not fp then
            tq.chute_third = true
        elseif tq.chute_same > (if tq.chute_third then 0.3 else tq.CHUTE_SWITCH_S) then
            tq.chute_skip = true
            tq.chute_stop(true, if tq.chute_third then "you changed the view" else "the game's view did not change")
            return
        end
        -- after water: until he swims calmly, see tq.water_tick
        if tq.chute_done >= (if wet then tq.WATER_S else tq.CHUTE_DONE_S) or tq.chute_ground >= tq.CHUTE_LAND_S or (aiming and tq.chute_done > 0) then
            if not view_of.foot then
                tq.chute_stop(false, "third person on foot")
                return
            end
            tq.chute_phase, tq.chute_for = "in", 0 -- context "foot": back to first person behind our camera
        end
    elseif (fp and tq.chute_same >= EYE_IN_S + 0.3) or tq.chute_for >= EYE_BACK_S then
        tq.chute_stop(fp, string.format("down, back in first person %s, %.1f s after the landing", tostring(fp), tq.chute_ground))
        return
    end

    -- Direction: the game's camera. Around a change of its view ours holds still, then closes the gap.
    local okr, gpitch, _, gyaw = pcall(vise.native.call, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if okr and type(gpitch) == "number" and type(gyaw) == "number" then
        gpitch, gyaw = math.deg(gpitch), math.deg(gyaw)
        if tq.chute_same < 0.12 and (tq.chute_third or not fp) then
            tq.chute_dyaw, tq.chute_dpitch = wrap180(tq.chute_yaw - gyaw), tq.chute_pitch - gpitch
        else
            local keep = math.exp(-dt / 0.25)
            tq.chute_dyaw *= keep
            tq.chute_dpitch *= keep
        end
        tq.chute_yaw, tq.chute_pitch = gyaw + tq.chute_dyaw, math.clamp(gpitch + tq.chute_dpitch, -85, 85)
    end
    local yaw, pitch = math.rad(tq.chute_yaw), math.rad(tq.chute_pitch)
    local fx, fy, fz = nil, 0.0, 0.0
    if eye_face_ped == ped then
        fx, fy, fz = face_middle(ped)
    end
    if fx ~= nil then -- else: stays where the game's camera was
        local to = { (fx :: any) - math.sin(yaw) * math.cos(pitch) * EYE_OUT - (x :: any), fy + math.cos(yaw) * math.cos(pitch) * EYE_OUT - (y :: any), fz + math.sin(pitch) * EYE_OUT - (z :: any) }
        if to[1] ^ 2 + to[2] ^ 2 + to[3] ^ 2 < 1.5 ^ 2 then
            local keep = math.exp(-dt / (if tq.chute_age < 0.5 then 0.15 else 0.05))
            for i = 1, 3 do
                tq.chute_off[i] = to[i] + (tq.chute_off[i] - to[i]) * keep
            end
        end
    end
    local o = tq.chute_off
    local px, py, pz = (x :: any) + o[1], (y :: any) + o[2], (z :: any) + o[3]
    local near = tq.chute_near(ped, px, py, pz, yaw, pitch)
    -- he moves on before the picture is drawn
    local sx, sy, sz = (x :: any) - was[1], (y :: any) - was[2], (z :: any) - was[3]
    if sx * sx + sy * sy + sz * sz < 2.0 ^ 2 then
        px += sx; py += sy; pz += sz
    end
    local cam = tq.chute_cam
    local ok1 = pcall(vise.native.call, "CAMERA::SET_CAM_COORD", "i32,v3,b->", cam, px, py, pz, false)
    local ok2 = pcall(vise.native.call, "CAMERA::SET_CAM_ROT", "i32,v3,i32,b->", cam, pitch, 0.0, yaw, 2, false)
    pcall(vise.native.call, "CAMERA::SET_CAM_NEAR_CLIP", "i32,f32->", cam, near)
    if not ok1 or not ok2 then
        tq.chute_skip = true
        tq.chute_stop(false, "camera refused")
    end
end

-- ---------------------------------------------------------------- main
vise.on_unload(function(_reason: string)
    eye_stop(false, "unloaded")
    tq.water_stop(false, "unloaded")
    tq.chute_stop(false, "unloaded")
    if eye_old ~= nil then
        eye_destroy(eye_old :: number)
    end
    write_state("none") -- the DLL stops acting on old data
end)

-- firstperson_turn.luau is a script of its own and works without this one, so it only
-- hears about the menu switch. Repeated, because it may load or reload at any time.
local body_turn_told: boolean? = nil
local body_turn_told_at = -math.huge

local function body_turn_tick()
    local c = vise.time.clock()
    local body_turn = body_turn and not tq.scene and not tq.switching
    if body_turn ~= body_turn_told or c - body_turn_told_at >= 1 then
        body_turn_told = body_turn
        body_turn_told_at = c
        pcall(function()
            vise.events.emit("firstperson_turn", { enabled = body_turn })
        end)
    end
end

local started = false
local function main_tick(dt: number)
    tick_clock = vise.time.clock()
    tq.scene_tick()
    tq.switch_tick()
    body_turn_tick()
    if not started then
        started = true
        write_state("none") -- drop what a crashed session left behind
        log("ready (" .. VERSION .. ", remember aiming mode " .. (if remember_sights then "ON" else "OFF") .. ")")
    end
    key_listen_tick()
    if bridge ~= nil then
        bridge:poll()
        tq.menu_tick()
        if bridge:is_dirty() then
            bridge:sync()
        end
    end

    local okp, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not okp or type(ped) ~= "string" or not vise.native.handle_valid(ped) then
        eye_stop(false, "no player")
        tq.water_stop(false, "no player")
        tq.chute_stop(false, "no player")
        cancel_switch()
        fade_tick(dt, nil)
        return
    end
    fade_tick(dt, ped)
    f7_tick(dt, ped)
    if not tq.scene and not tq.switching then
        camera_key_tick(ped)
    end

    local okv, seated = pcall(vise.native.call, "PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
    if not okv then
        return
    end
    local fp = in_first_person()
    if tq.scene then
        throwing = false
        eye_stop(false, "VISF scene")
        tq.water_stop(false, "VISF scene")
        tq.chute_stop(false, "VISF scene")
        context_tick(dt, ped, "scene", fp)
        return
    elseif tq.switching then
        throwing = false
        eye_stop(false, "character switch")
        tq.water_stop(false, "character switch")
        tq.chute_stop(false, "character switch")
        context_tick(dt, ped, "switch", fp)
        return
    end
    fov_learn(dt, ped, seated == true, fp)
    local aiming = native_true("PLAYER::IS_PLAYER_FREE_AIMING", "i32->b", 0)
    tq.kind_tick(ped, seated == true)
    ride.tick(dt, ped, seated == true, aiming, fp)
    tq.water_tick(dt, ped, seated == true, aiming, fp)
    tq.chute_tick(dt, ped, seated == true, aiming, fp)
    eye_tick(dt, ped, seated == true, fp)
    phone_tick(dt, ped, fp)
    tq.kiss_tick(dt, ped, seated == true, fp)
    cover_tick(dt, ped, seated == true, aiming, fp)
    local ctx = player_context(ped, seated == true)
    sights_tick(dt, ped, ctx, aiming, fp)
    if not throw_tick(dt, ped, ctx, aiming, fp) then
        context_tick(dt, ped, ctx, fp)
    end
end

vise.on_tick(function(dt: number)
    main_tick(dt)
    sprite_tick(dt)
end)
