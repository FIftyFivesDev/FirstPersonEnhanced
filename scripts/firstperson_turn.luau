--!strict
-- FirstPersonTurn 1.11: in first person on foot, your body turns as fast as your camera.
--
-- The game turns the character slowly (about 250-350 deg/s outside, slower at home),
-- and the first-person view can only turn so far from the body, so fast mouse turns
-- feel clamped and sluggish. This turns the body toward the camera at up to
-- TURN_DPS while you are turning the view. No keys; with viewmemory.luau installed it
-- can be switched off in the VISE menu ("Fast body turn in first person").
--
-- Only active when all of these are true:
--   first person (_IS_IN_FULL_FIRST_PERSON_MODE), gameplay camera rendering, on foot,
--   you turned the camera within the last HOLD_S seconds,
--   not ragdoll / dead / in a scenario (sitting, leaning...) / swimming / diving /
--   climbing / vaulting / jumping / falling / parachuting / in melee / in cover /
--   in an interaction (anim scene: door keypads, painting...) / attached.
--   If the game turns the body back right after us (held items such as photos),
--   it pauses until the game is seen turning the body freely again.
--   It only joins a turn the game itself has started (never moves a held body).
--   After the interact key (picking up cash...), while the game takes something for you
--   (car trunk...) and during melee attacks it waits.
--   While the body is thrown around (crash, fall, jump, dive, water, getting up, in a
--   vehicle) it keeps off, and for STEADY_S after that.

local TAG = "fpturn: "
local TURN_DPS = 1800      -- max body turn speed we apply (game: ~300)
local DEADZONE_DEG = 2     -- ignore tiny differences
local LOOK_DEG_PER_S = 20  -- camera counts as "being turned" above this speed
local HOLD_S = 0.35        -- keep following this long after the camera stops

local function log(m: string)
    vise.log(TAG .. m)
end
if not vise.native.available() then
    log("natives unavailable")
    return
end

local function call(name: string, sig: string, ...: any): (boolean, any, any, any)
    return pcall(vise.native.call, name, sig, ...)
end
local function is_true(name: string, sig: string, ...: any): boolean
    local ok, v = call(name, sig, ...)
    return ok and v == true
end
local function wrap(a: number): number -- radians to [-pi, pi)
    return (a + math.pi) % (2 * math.pi) - math.pi
end

local started = false
local prev_yaw: number? = nil
local since_look = math.huge
local err_logged = false

local NULL_SCENE = string.rep("\0", 16) -- empty scene handle = "any scene"
-- Snap-back: if the game turns the body back right after we turned it, it is in
-- control. Pause until the game is seen turning the body toward the camera by
-- itself again, and for at least PAUSE_MIN_S (longer for repeated snaps). Covers
-- held items (photos, letters...) that hold the body without a detectable flag.
local PAUSE_MIN_S = { 2, 8, 20, 45 }
local FREE_DPS = 40        -- game turning the body toward the camera faster than this = free
local FREE_S = 0.25        -- ...for this long
local SNAP_MEMORY_S = 30   -- snaps closer together than this escalate the pause
local last_set: number? = nil           -- heading we set last tick (radians)
local paused = false
local pause_t = 0.0
local pause_min = 0.0
local free_t = 0.0
local prev_heading: number? = nil
local snaps = 0
local clock = 0.0
local last_snap = -math.huge

-- Never start on our own. At the start of each camera turn, and again after
-- anything that interrupts it, the mod first watches the body: it only joins in
-- once the game itself turns the body toward the camera. Animations that hold the
-- body (picking up a photo, inspecting items) don't, so they are never touched.
local ENGAGE_DPS = 15      -- game's own turn toward the camera needed to join in
local engaged = false
local last_reason = ""
local scene_checked = false

-- HotCoffee tells us while one of its scenes runs (every half second): body and
-- view are its own then.
local scene_until = 0.0
pcall(function()
    vise.events.on("hotcoffee_scene", function(p: any)
        scene_until = if type(p) == "table" and p.active == false then 0.0 else vise.time.clock() + 1.5
    end)
end)

-- The menu switch lives in viewmemory.luau. Without that script: always on.
local enabled = true
pcall(function()
    vise.events.on("firstperson_turn", function(p: any)
        local on = not (type(p) == "table" and p.enabled == false)
        if on ~= enabled then
            enabled = on
            log(if on then "switched on" else "switched off in the menu")
        end
    end)
end)

-- How fast the game itself turned the body toward the camera since the last tick
-- (deg/s); 0 when it did not, or when the body was already within min_lag_deg.
local function game_turn_dps(before: number?, heading: number, yaw: number, dt: number, min_lag_deg: number): number
    if before == nil then
        return 0
    end
    local lag = wrap(yaw - before)
    local turned = wrap(heading - before)
    if math.abs(lag) <= math.rad(min_lag_deg) or turned * lag <= 0 then
        return 0
    end
    return math.deg(math.abs(turned)) / dt
end

local function note(reason: string)
    if reason ~= last_reason then
        last_reason = reason
        if reason ~= "" then
            log("paused: " .. reason)
        end
    end
end

-- Getting into or out of a vehicle. The game turns the body to the door
-- while the player still counts as on foot; turning it toward the camera then
-- fights the animation and the view jumps. IS_PED_IN_ANY_VEHICLE with the
-- first flag true also counts a ped that is still getting in.
local function in_vehicle_move(ped: string): boolean
    if is_true("PED::IS_PED_GETTING_INTO_A_VEHICLE", "h->b", ped)
        or is_true("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, true, false, false) then
        note("getting into a vehicle")
        return true
    end
    if is_true("PED::IS_PED_JUMPING_OUT_OF_VEHICLE", "h->b", ped) then
        note("leaving a vehicle")
        return true
    end
    return false
end

-- The game's cover natives are stubs (always 0); these running tasks were found
-- live: 22 = getting into cover, 26 = in cover.
local COVER_TASKS = { 22, 26 }
local function in_cover(ped: string): boolean
    for _, id in COVER_TASKS do
        if is_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, id) then
            note("cover")
            return true
        end
    end
    return false
end

-- Picking something up: the game first lines the body up with the item. No state is
-- known for that moment, and turning the body toward the camera then may keep it from
-- ever getting there (player report: stuck for seconds). So the interact key counts:
-- E / Right in VODKA's stock layout, D-pad right on a controller.
local INTERACT_KEYS = { 0x45, 0x27 }
local INTERACT_S = 2.5 -- hands off this long after the key is let go
local interact_until = -math.huge
local function interacting(): boolean
    pcall(function()
        local down = vise.input.pad_is_down("DPAD_RIGHT")
        for _, vk in INTERACT_KEYS do
            down = down or vise.input.is_down(vk)
        end
        if down then
            interact_until = clock + INTERACT_S
        end
    end)
    return clock < interact_until
end

-- Taking something, for example out of a car trunk: the game walks the body up to it and
-- lines it up, also without the interact key. Turning the body then makes that take
-- seconds, and the player cannot move until it is done. Seen live: task 13 from the first
-- step to the end and 330 while taking it; neither runs while the player walks.
local TAKE_TASKS = { 13, 330 }
local function taking(ped: string): boolean
    for _, id in TAKE_TASKS do
        if is_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, id) then
            return true
        end
    end
    return false
end

-- A swing turns and moves the body by itself, also without an opponent, when
-- IS_PED_IN_MELEE_COMBAT stays false.
local MELEE_S = 0.6 -- and this long after it, for the next swing of a combo
local melee_until = -math.huge
local function swinging(ped: string): boolean
    if is_true("PED::IS_PED_PERFORMING_MELEE_ACTION", "h->b", ped) then
        melee_until = clock + MELEE_S
    end
    return clock < melee_until
end

-- The game throws the body around: crash, fall, jump, dive, water, getting up. The view
-- hangs on the body then, so a tumbling body looks like the player turning the camera;
-- following it would turn the body, which turns the view again: it spins. Checked in
-- every tick, also in third person and while seated, because the wait counts from its end.
-- (Not PED::IS_PED_EVASIVE_DIVING: it also writes to a pointer and faults with "h->b".)
local UNSTEADY = {
    { "PED::IS_PED_RAGDOLL", "ragdoll" },
    { "TASK::IS_PED_GETTING_UP", "getting up" },
    { "PED::IS_PED_FALLING", "falling" },
    { "PED::IS_PED_FALLING_OVER", "falling over" },
    { "PED::IS_PED_JUMPING", "jumping" },
    { "PED::IS_PED_LANDING", "landing" },
    { "PED::IS_PED_DIVING", "diving" },
    { "PED::IS_PED_SWIMMING", "swimming" },
    { "PED::IS_PED_SWIMMING_UNDER_WATER", "under water" },
    { "PED::IS_PED_CLIMBING", "climbing" },
    { "PED::IS_PED_VAULTING", "vaulting" },
    { "PED::IS_PED_IN_PARACHUTE_FREE_FALL", "free fall" },
    { "PED::IS_PED_JUMPING_OUT_OF_VEHICLE", "jumping out of a vehicle" },
}
-- Landing with a parachute: the game still holds the body when he already stands. Seen live:
-- we turned it 46 deg, the game turned it back, and he stood stuck for minutes, until a jump.
-- Task 68 ran all that time and ended with the jump; it does not run while he walks.
local CHUTE_TASK = 68
local STEADY_S = 1.0 -- hands off this long after the last of them
local AIR_S = 0.2    -- shorter hops (stairs, kerbs) do not count as being in the air
local steady_at = -math.huge
local air_for = 0.0
local function unsteady(ped: string, dt: number): string?
    local why: string? = nil
    for _, s in UNSTEADY do
        if is_true(s[1], "h->b", ped) then
            why = s[2]
            break
        end
    end
    air_for = if is_true("ENTITY::IS_ENTITY_IN_AIR", "h->b", ped) then air_for + dt else 0
    if why == nil and air_for >= AIR_S then
        why = "in the air"
    end
    if why == nil and is_true("TASK::GET_IS_TASK_ACTIVE", "h,i32->b", ped, CHUTE_TASK) then
        why = "parachute landing"
    end
    if why == nil and is_true("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false) then
        why = "in a vehicle"
    end
    if why ~= nil then
        steady_at = clock + STEADY_S
        return why
    end
    return if clock < steady_at then "just after that" else nil
end

-- Situations where the game must keep control of the body's heading.
local function blocked(ped: string): boolean
    local oka, inscene = call("ANIMSCENE::IS_ENTITY_PLAYING_ANIM_SCENE", "h,i32,h->b", ped, 31, NULL_SCENE)
    if not scene_checked then
        scene_checked = true
        log("anim-scene check " .. (if oka then "works" else "unavailable: " .. tostring(inscene)))
    end
    if oka and inscene == true then
        note("anim scene (interaction)")
        return true
    end
    if is_true("ENTITY::IS_ENTITY_ATTACHED", "h->b", ped) then
        note("attached")
        return true
    end
    return is_true("PED::IS_PED_RAGDOLL", "h->b", ped)
        or is_true("PED::IS_PED_DEAD_OR_DYING", "h,b->b", ped, true)
        or is_true("PED::IS_PED_USING_ANY_SCENARIO", "h,b->b", ped, false)
        or is_true("PED::IS_PED_SWIMMING", "h->b", ped)
        or is_true("PED::IS_PED_DIVING", "h->b", ped)
        or is_true("PED::IS_PED_CLIMBING", "h->b", ped)
        or is_true("PED::IS_PED_VAULTING", "h->b", ped)
        or is_true("PED::IS_PED_JUMPING", "h->b", ped)
        or is_true("PED::IS_PED_FALLING", "h->b", ped)
        or is_true("PED::IS_PED_IN_PARACHUTE_FREE_FALL", "h->b", ped)
        or is_true("PED::IS_PED_IN_MELEE_COMBAT", "h->b", ped)
end

vise.on_tick(function(dt: number)
    if not started then
        started = true
        log("ready (1.11)")
    end
    if dt <= 0 then
        return
    end
    clock += dt

    local okp, ped = call("PLAYER::PLAYER_PED_ID", "->h")
    local loose: string? = nil
    if enabled and okp and type(ped) == "string" and vise.native.handle_valid(ped) then
        loose = unsteady(ped, dt)
    end

    if not enabled or (scene_until > 0 and vise.time.clock() < scene_until) or not is_true("CAMERA::_IS_IN_FULL_FIRST_PERSON_MODE", "->b") then
        prev_yaw = nil
        last_set = nil
        prev_heading = nil
        since_look = math.huge
        engaged = false
        paused = paused and enabled
        return
    end

    local okr, _rx, _ry, yaw = call("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not okr or type(yaw) ~= "number" then
        prev_yaw = nil
        return
    end

    -- Is the player turning the view right now (or did just a moment ago)?
    if prev_yaw ~= nil and math.abs(math.deg(wrap(yaw - (prev_yaw :: number)))) / dt > LOOK_DEG_PER_S then
        since_look = 0
    else
        since_look += dt
    end
    prev_yaw = yaw
    if loose ~= nil then
        if loose ~= "just after that" then
            note(loose)
        end
        since_look = math.huge -- the view moved with the body, not by the player
        last_set = nil
        prev_heading = nil
        engaged = false
        return
    end
    if interacting() then
        note("interact key")
        last_set = nil
        prev_heading = nil
        engaged = false
        return
    end
    if since_look > HOLD_S and not paused then
        last_set = nil
        prev_heading = nil
        engaged = false
        return
    end

    if not okp or type(ped) ~= "string" or not vise.native.handle_valid(ped) then
        return
    end
    if swinging(ped) then
        note("melee attack")
        last_set = nil
        prev_heading = nil
        engaged = false
        return
    end
    if taking(ped) then
        note("the game takes something for you")
        last_set = nil
        prev_heading = nil
        engaged = false
        return
    end
    local okh, heading = call("ENTITY::GET_ENTITY_HEADING", "h->f32", ped)
    if not okh or type(heading) ~= "number" then
        return
    end
    local ph = prev_heading
    prev_heading = heading

    -- Paused: wait until the game turns the body toward the camera on its own.
    if paused then
        pause_t += dt
        if game_turn_dps(ph, heading, yaw, dt, 8) > FREE_DPS then
            free_t += dt
        else
            free_t = math.max(0, free_t - dt)
        end
        if pause_t >= pause_min and free_t >= FREE_S then
            paused = false
            engaged = true
            note("")
            log(string.format("resumed after %.1f s (game turns the body freely again)", pause_t))
        end
        last_set = nil
        return
    end

    -- Did the game snap the body back, away from the camera, since our last turn?
    if last_set ~= nil then
        local moved = math.abs(wrap(heading - (last_set :: number)))
        local limit = math.rad(math.max(8, 150 * dt)) -- the free game never turns the body away
        if moved > limit and math.abs(wrap(yaw - heading)) > math.abs(wrap(yaw - (last_set :: number))) then
            snaps = if clock - last_snap < SNAP_MEMORY_S then snaps + 1 else 1
            last_snap = clock
            pause_min = PAUSE_MIN_S[math.min(snaps, #PAUSE_MIN_S)]
            paused = true
            pause_t = 0
            free_t = 0
            last_set = nil
            engaged = false
            last_reason = "snap"
            log(string.format("paused: game is holding the body (snapped back %.0f deg, snap #%d, min %d s)",
                math.deg(moved), snaps, pause_min))
            return
        end
    end
    last_set = nil
    if since_look > HOLD_S then
        engaged = false
        return
    end

    if not engaged then
        if game_turn_dps(ph, heading, yaw, dt, 4) <= ENGAGE_DPS then
            return
        end
        engaged = true
    end

    local diff = wrap(yaw - heading)
    if math.abs(diff) < math.rad(DEADZONE_DEG) then
        return
    end
    if not is_true("PED::IS_PED_ON_FOOT", "h->b", ped)
        or not is_true("CAMERA::IS_GAMEPLAY_CAM_RENDERING", "->b")
        or in_vehicle_move(ped)
        or in_cover(ped)
        or blocked(ped) then
        engaged = false
        return
    end
    note("")

    local step = math.rad(TURN_DPS) * dt
    local target = wrap(heading + math.clamp(diff, -step, step))
    local ok, e = call("ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, target)
    if ok then
        last_set = target
    elseif not err_logged then
        err_logged = true
        log("set heading failed: " .. tostring(e))
    end
end)
