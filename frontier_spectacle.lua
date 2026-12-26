-- frontier_spectacle.lua
-- Fireworks, mood lighting and some sky/photo toys for free roam.
--
-- How the fireworks work: nothing fires immediately. Every "shell" is a table
-- pushed onto S.queue with a fire time (ms); fire_due_shells() pops them as
-- their time comes. That scheduler is what lets the big show be one long,
-- readable setlist of calls instead of a tangle of timers.
--
-- Networking: fireworks bursts and the firefly swarm are always networked so
-- the whole session sees them, as are the Concussion-mode ADD_EXPLOSION booms.
-- Aura lights, Lens grades and weather are client-side only (no network API).
--
-- Hit "Reset everything" before you Unload or weather/FX/fireflies can linger.

natives.load_natives()

local TITLE   = "Frontier Spectacle"
local VERSION = "1.0"

local function now() return MISC.GET_GAME_TIMER() end

-- HSV->RGB, everything 0..1. the colour source for every shell and light.
local function hsv(h, s, v)
    h = (h % 1.0) * 6.0
    local i = math.floor(h)
    local f = h - i
    local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
    if i == 0 then return v, t, p
    elseif i == 1 then return q, v, p
    elseif i == 2 then return p, v, t
    elseif i == 3 then return p, q, v
    elseif i == 4 then return t, p, v
    else return v, p, q end
end

local function player()
    local handle = PLAYER.PLAYER_PED_ID()
    if handle == 0 or not ENTITY.DOES_ENTITY_EXIST(handle) then return nil end
    local ped = Ped.new(handle)
    if not ped:is_valid() then return nil end
    return ped
end

local function player_coords()
    local ped = player()
    if not ped then return nil end
    return ped:get_position():get_coords()
end

-- one big state bag: menu callbacks write it, the main loop reads it.
local S = {

    shells        = 12,
    distance      = 45.0,
    width         = 50.0,
    height        = 25.0,
    surround      = false,
    finale        = false,
    next_finale   = 0,
    queue         = {},
    launched      = 0,

    concussion    = false,
    boom_scale    = 1.0,
    boom_shake    = 1.2,
    shape         = 1,

    halo          = false,
    carousel      = false,
    halo_range    = 6.0,
    halo_speed    = 1.0,
    fireflies     = false,
    firefly_fx    = nil,

    film          = 0,
    dream         = false,
    dream_power   = 0.6,
}

-- the firework ptfx live in the train dict (don't ask). KINDS = burst
-- variants we pull from at random so they're not all identical.
local FW_DICT  = "scr_lom_train"
local FW_KINDS = {
    "scr_ind1_firework_burst",
    "scr_ind1_firework_burst_long",
    "scr_ind1_firework_burst_short",
    "scr_ind1_firework_points",
    "scr_ind1_firework_ribbon",
}

-- explosion tags for FIRE.ADD_EXPLOSION - the networked boom/flash/shake.
-- FIREWORK (30) is the real aerial-firework explosion; ONLY_SOUND is a
-- networked bang with no visual.
local EXP = {
    FIREWORK   = 30,
    ONLY_SOUND = 13,
    SPARKS     = 29,
    GREEN      = 31,
    BIG        = 1,
    MEDIUM     = 20,
    HUGE       = 23,
    VSMALL     = 12,
}

-- shapes a volley can draw as a billboard facing you. 1 = normal scatter,
-- 2+ are outlines generated in shape_points.
local SHAPES = { "Spread", "Ring", "Heart", "Star", "Diamond", "Spiral", "Flower", "Infinity", "Sunburst" }

-- n points walked evenly around an N-point star outline (inner = waist).
-- shared by Star and Sunburst.
local function star_outline(n, points, inner)
    local verts = {}
    local vn = points * 2
    for k = 0, vn - 1 do
        local a = -math.pi / 2.0 + k * (math.pi / points)
        local rad = (k % 2 == 0) and 1.0 or inner
        verts[k + 1] = { math.cos(a) * rad, math.sin(a) * rad }
    end
    local pts = {}
    for i = 1, n do
        local f = ((i - 1) / n) * vn
        local seg = math.floor(f) % vn
        local nf = f - math.floor(f)
        local v0 = verts[seg + 1]
        local v1 = verts[(seg + 1) % vn + 1]
        pts[i] = { v0[1] + (v1[1] - v0[1]) * nf, v0[2] + (v1[2] - v0[2]) * nf }
    end
    return pts
end

-- normalised outlines in [-1,1]. heart is the classic parametric curve,
-- flower is a 5-petal rose, infinity is a figure-8, spiral winds outward.
local function shape_points(kind, n)
    local pts = {}
    if kind == 2 then
        for i = 1, n do
            local a = ((i - 1) / n) * math.pi * 2.0
            pts[i] = { math.cos(a), math.sin(a) }
        end
    elseif kind == 3 then
        for i = 1, n do
            local t = ((i - 1) / n) * math.pi * 2.0
            local u = 16.0 * math.sin(t) ^ 3
            local v = 13.0 * math.cos(t) - 5.0 * math.cos(2.0 * t) - 2.0 * math.cos(3.0 * t) - math.cos(4.0 * t)
            pts[i] = { u / 17.0, v / 17.0 }
        end
    elseif kind == 4 then
        pts = star_outline(n, 5, 0.42)
    elseif kind == 5 then
        local verts = { { 0.0, 1.0 }, { 1.0, 0.0 }, { 0.0, -1.0 }, { -1.0, 0.0 } }
        for i = 1, n do
            local f = ((i - 1) / n) * 4.0
            local seg = math.floor(f) % 4
            local nf = f - math.floor(f)
            local v0 = verts[seg + 1]
            local v1 = verts[(seg + 1) % 4 + 1]
            pts[i] = { v0[1] + (v1[1] - v0[1]) * nf, v0[2] + (v1[2] - v0[2]) * nf }
        end
    elseif kind == 6 then
        for i = 1, n do
            local t = (i - 1) / n
            local a = t * math.pi * 2.0 * 3.0
            local r = 0.15 + 0.85 * t
            pts[i] = { math.cos(a) * r, math.sin(a) * r }
        end
    elseif kind == 7 then
        for i = 1, n do
            local a = ((i - 1) / n) * math.pi * 2.0
            local r = math.cos(5.0 * a)
            pts[i] = { math.cos(a) * r, math.sin(a) * r }
        end
    elseif kind == 8 then
        for i = 1, n do
            local a = ((i - 1) / n) * math.pi * 2.0
            pts[i] = { math.cos(a), math.sin(a) * math.cos(a) }
        end
    elseif kind == 9 then
        pts = star_outline(n, 12, 0.6)
    end
    return pts
end

local function request_fireworks()
    if STREAMING.HAS_NAMED_PTFX_ASSET_LOADED(FW_DICT) then return true end
    STREAMING.REQUEST_NAMED_PTFX_ASSET(FW_DICT)
    return false
end

local function view_heading()
    local rot = CAM.GET_GAMEPLAY_CAM_ROT(2)
    if rot then return math.rad(rot:get_z()) end
    local ped = player()
    return ped and math.rad(ENTITY.GET_ENTITY_HEADING(ped:get_handle())) or 0.0
end

-- the normal volley: shells spread along a line in front (or a ring, if
-- Surround). each one lands on S.queue with a fire time.
local function queue_volley(count, distance, width, height, palette_shift)
    local x, y, z = player_coords()
    if not x then
        notify.warn(TITLE, "No player ped yet - try again once you're in the world.")
        return
    end
    request_fireworks()

    local h = view_heading()
    local fx, fy = -math.sin(h), math.cos(h)
    local rx, ry = math.cos(h), math.sin(h)

    local t0 = now() + 250
    for i = 1, count do
        local px, py
        if S.surround then
            local a = h + (i / count) * math.pi * 2
            px = x - math.sin(a) * distance
            py = y + math.cos(a) * distance
        else
            local across = (count > 1 and ((i - 1) / (count - 1) - 0.5) or 0.0) * width
            local along  = distance + (math.random() - 0.5) * 12.0
            px = x + fx * along + rx * across
            py = y + fy * along + ry * across
        end
        local r, g, b = hsv((i / count) + (palette_shift or 0), 0.85, 1.0)
        S.queue[#S.queue + 1] = {
            t = t0 + i * 160,
            x = px,
            y = py,
            z = z + height + math.random() * 8.0,
            r = r, g = g, b = b,
            fx = FW_KINDS[math.random(#FW_KINDS)],
            scale = 0.9 + math.random() * 0.6,
            boom = S.concussion,
        }
    end
end

-- same as queue_volley but the shells trace a shape outline.
local function queue_pattern(kind, count, distance, size, height, palette_shift, boom, tag)
    local x, y, z = player_coords()
    if not x then
        notify.warn(TITLE, "No player ped yet - try again once you're in the world.")
        return
    end
    request_fireworks()

    local h = view_heading()
    local fx, fy = -math.sin(h), math.cos(h)
    local rx, ry = math.cos(h), math.sin(h)

    local pts = shape_points(kind, count)
    local stagger = math.max(30.0, 700.0 / count)
    local t0 = now() + 250
    for i = 1, count do
        local pt = pts[i]
        local px = x + fx * distance + rx * (pt[1] * size)
        local py = y + fy * distance + ry * (pt[1] * size)
        local pz = z + height + pt[2] * size
        local r, g, b = hsv((i / count) + (palette_shift or 0), 0.85, 1.0)
        S.queue[#S.queue + 1] = {
            t = t0 + i * stagger,
            x = px, y = py, z = pz,
            r = r, g = g, b = b,
            fx = FW_KINDS[math.random(#FW_KINDS)],
            scale = 1.0 + math.random() * 0.4,
            boom = boom, tag = tag,
        }
    end
end

-- "Da.Show" - the ~40s canned show. it's just a long setlist of shell() /
-- show_shape() calls scheduled onto S.queue. T is a running time cursor in
-- ms and each block bumps it along. read it top to bottom like a program.
local function run_example_show()
    local x, y, z = player_coords()
    if not x then
        notify.warn(TITLE, "No player ped yet - try again once you're in the world.")
        return
    end
    request_fireworks()

    local h = view_heading()
    local fx, fy = -math.sin(h), math.cos(h)
    local rx, ry = math.cos(h), math.sin(h)
    local D = math.max(S.distance, 30.0) + 55.0   -- push the show out front so it's not overhead
    local W = math.max(S.width, 44.0)
    local H = math.max(S.height, 20.0)

    -- one shell at (along, across, up) in your local frame; hue 0..1.
    local function shell(t, along, across, up, hue, scale, boom, tag, bscale, bshake)
        local px = x + fx * along + rx * across
        local py = y + fy * along + ry * across
        local r, g, b = hsv(hue % 1.0, 0.85, 1.0)
        S.queue[#S.queue + 1] = {
            t = t, x = px, y = py, z = z + up,
            r = r, g = g, b = b,
            fx = FW_KINDS[math.random(#FW_KINDS)], scale = scale,
            boom = boom, tag = tag, bscale = bscale, bshake = bshake,
        }
    end

    -- draw a shape as a billboard, spread over draw_ms so it 'draws in'.
    local function show_shape(baseT, kind, cnt, ssize, up, palette, boom, tag, draw_ms)
        local pts = shape_points(kind, cnt)
        local stag = draw_ms / cnt
        for i = 1, cnt do
            local pt = pts[i]
            shell(baseT + i * stag, D, pt[1] * ssize, up + pt[2] * ssize, (i / cnt) + palette, 1.1, boom, tag, 0.7, 1.0)
        end
    end

    -- a 10-shell sweep, L->R (dir>=0) or R->L.
    local function fan(baseT, step, up, dz, tag, dir)
        for i = 0, 9 do
            local frac = i / 9
            local across = (dir >= 0) and (frac - 0.5) or (0.5 - frac)
            shell(baseT + i * step, D + dz, across * W, up, frac, 1.0, (i % 2 == 0), tag, 0.7, 0.8)
        end
    end

    -- setlist starts here.
    local t0 = now() + 500
    local T = 0

    -- overture: rising alternating shells
    for i = 0, 5 do
        local side = (i % 2 == 0) and -1.0 or 1.0
        shell(t0 + i * 520, D, side * 6.0, H + i * 2.0, i / 7, 1.1 + i * 0.1, true, EXP.FIREWORK, 0.8, 1.0)
    end
    T = 3600

    -- rainbow fans, then a higher one back the other way
    fan(t0 + T, 150, H + 4.0, 0.0, EXP.FIREWORK, 1)
    T = T + 10 * 150 + 250
    fan(t0 + T, 150, H + 9.0, 6.0, EXP.SPARKS, -1)
    T = T + 10 * 150 + 450

    -- RING
    show_shape(t0 + T, 2, 28, W * 0.52, H + 10.0, math.random(), false, EXP.FIREWORK, 950)
    T = T + 1700

    -- pillars: alternating high/low flanks
    for i = 0, 7 do
        local hi = (i % 2 == 0)
        local side = hi and -1.0 or 1.0
        shell(t0 + T + i * 240, D, side * W * 0.5, hi and H + 12.0 or H + 2.0, i / 8, hi and 1.4 or 1.0,
            hi, hi and EXP.FIREWORK or EXP.ONLY_SOUND, 1.0, 1.2)
    end
    T = T + 8 * 240 + 400

    -- SPIRAL
    show_shape(t0 + T, 6, 36, W * 0.56, H + 9.0, math.random(), false, EXP.FIREWORK, 1400)
    T = T + 2000

    -- comet sweep - a sine arc across the sky
    for i = 0, 11 do
        local frac = i / 11
        shell(t0 + T + i * 120, D + (frac - 0.5) * 20.0, (frac - 0.5) * W * 0.9, H + 5.0 + math.sin(frac * math.pi) * 10.0,
            frac + 0.3, 1.0, (i % 3 == 0), EXP.FIREWORK, 0.7, 0.9)
    end
    T = T + 12 * 120 + 350

    -- DIAMOND
    show_shape(t0 + T, 5, 26, W * 0.5, H + 12.0, math.random(), false, EXP.FIREWORK, 800)
    T = T + 1500

    shell(t0 + T, D, 0.0, H + 16.0, 0.6, 1.8, true, EXP.HUGE, 1.6, 2.2)
    T = T + 2300

    -- accelerando: salvos tightening 480 -> 150ms
    local interval = 480
    local tt = t0 + T
    for salvo = 0, 8 do
        for k = -1, 1 do
            shell(tt, D + (math.random() - 0.5) * 10.0, k * W * 0.33, H + 3.0 + salvo * 1.5,
                salvo * 0.12 + (k + 1) * 0.1, 1.0 + salvo * 0.05, salvo >= 4, EXP.FIREWORK, 0.8, 1.0)
        end
        tt = tt + interval
        interval = math.max(150, interval - 40)
    end
    T = T + (tt - (t0 + T)) + 350

    -- STAR
    show_shape(t0 + T, 4, 30, W * 0.55, H + 11.0, math.random(), false, EXP.FIREWORK, 1050)
    T = T + 1600

    -- FLOWER
    show_shape(t0 + T, 7, 38, W * 0.58, H + 10.0, 0.3, false, EXP.SPARKS, 1250)
    T = T + 1850

    -- double ring, small nested in big
    show_shape(t0 + T, 2, 24, W * 0.3, H + 10.0, 0.1, false, EXP.GREEN, 650)
    show_shape(t0 + T + 120, 2, 30, W * 0.62, H + 10.0, 0.55, false, EXP.FIREWORK, 800)
    T = T + 1700

    -- three-wave rainbow curtain, ends on green
    for wave = 0, 2 do
        local tag = (wave == 2) and EXP.GREEN or EXP.FIREWORK
        for i = 0, 10 do
            local frac = i / 10
            shell(t0 + T + wave * 240 + i * 20, D + wave * 5.0, (frac - 0.5) * W, H + 8.0 + wave * 5.0,
                frac + wave * 0.2, 1.2, (i % 3 == 0), tag, 1.0, 1.5)
        end
    end
    T = T + 1500

    -- INFINITY
    show_shape(t0 + T, 8, 30, W * 0.6, H + 9.0, math.random(), false, EXP.FIREWORK, 900)
    T = T + 1500

    -- scatter barrage
    for i = 0, 15 do
        shell(t0 + T + math.random(0, 1100), D + (math.random() - 0.5) * 16.0, (math.random() - 0.5) * W * 1.1,
            H + math.random() * 16.0, math.random(), 1.0 + math.random() * 0.5, (i % 2 == 0), EXP.FIREWORK, 0.9, 1.2)
    end
    T = T + 1500

    -- SUNBURST
    show_shape(t0 + T, 9, 42, W * 0.62, H + 12.0, math.random(), true, EXP.FIREWORK, 1050)
    T = T + 1800

    -- finale wall + four big flank detonations
    local wall = 24
    for i = 0, wall - 1 do
        local frac = i / (wall - 1)
        shell(t0 + T + math.random(0, 900), D + (math.random() - 0.5) * 14.0, (frac - 0.5) * W * 1.15,
            H + math.random() * 16.0, frac + math.random() * 0.2, 1.1 + math.random() * 0.5, true, EXP.FIREWORK, 1.0, 1.4)
    end
    for _, across in ipairs({ -W * 0.6, -W * 0.2, W * 0.2, W * 0.6 }) do
        shell(t0 + T + 250, D, across, H + 6.0, math.random(), 2.0, true, EXP.HUGE, S.boom_scale + 0.6, 2.5)
    end
    T = T + 1500

    -- ten rapid rising booms
    local crescendo = 180
    local ct = t0 + T
    for burst = 0, 9 do
        shell(ct, D + (math.random() - 0.5) * 18.0, (math.random() - 0.5) * W, H + 6.0 + burst * 1.0,
            math.random(), 1.2 + burst * 0.08, true, EXP.FIREWORK, 1.0, 1.6)
        ct = ct + crescendo
    end
    T = T + 10 * crescendo + 300

    -- FLOWER reprise (big)
    show_shape(t0 + T, 7, 40, W * 0.6, H + 11.0, math.random(), true, EXP.SPARKS, 1000)
    T = T + 1800

    -- HEART, the capstone
    show_shape(t0 + T, 3, 36, W * 0.58, H + 12.0, 0.95, true, EXP.FIREWORK, 1150)
    T = T + 1900

    for _, across in ipairs({ -W * 0.4, 0.0, W * 0.4 }) do
        shell(t0 + T, D, across, H + 10.0, math.random(), 2.4, true, EXP.HUGE, S.boom_scale + 1.0, 3.0)
    end

    notify.success(TITLE, "Da.Show Example - sit back and watch.")
end

-- the scheduler. every frame, fire any queued shell whose time has come.
-- ptfx and the explosion are both networked; anything not yet due is kept
-- for next frame.
local function fire_due_shells(t)
    if #S.queue == 0 then return end
    if not request_fireworks() then return end

    local keep = {}
    for _, s in ipairs(S.queue) do
        if s.t <= t then
            GRAPHICS.USE_PARTICLE_FX_ASSET(FW_DICT)
            GRAPHICS.SET_PARTICLE_FX_NON_LOOPED_COLOUR(s.r, s.g, s.b)
            GRAPHICS.START_NETWORKED_PARTICLE_FX_NON_LOOPED_AT_COORD(s.fx, s.x, s.y, s.z, 0.0, 0.0, 0.0, s.scale, false, false, false)
            S.launched = S.launched + 1
            if s.boom then
                FIRE.ADD_EXPLOSION(s.x, s.y, s.z, s.tag or EXP.FIREWORK, s.bscale or S.boom_scale, true, false, s.bshake or S.boom_shake)   -- networked: boom + flash + shake for everyone
            end
        else
            keep[#keep + 1] = s
        end
    end
    S.queue = keep
end

-- DRAW_LIGHT_WITH_RANGE is immediate-mode and local-only - redraw it every
-- frame it should be visible.
local function draw_light(x, y, z, r, g, b, range, intensity)
    GRAPHICS.DRAW_LIGHT_WITH_RANGE(x, y, z,
        math.floor(r * 255), math.floor(g * 255), math.floor(b * 255),
        range, intensity)
end

-- the follow-me halo and three orbiting 'lantern' lights. all local.
local function draw_aura(t)
    if not (S.halo or S.carousel) then return end
    local x, y, z = player_coords()
    if not x then return end

    local phase = (t / 1000.0) * S.halo_speed

    if S.halo then
        local r, g, b = hsv(phase * 0.15, 0.6, 1.0)
        draw_light(x, y, z + 1.2, r, g, b, S.halo_range, 4.0)
    end

    if S.carousel then
        for k = 0, 2 do
            local a = phase * 1.6 + k * (math.pi * 2 / 3)
            local r, g, b = hsv(k / 3 + phase * 0.05, 0.9, 1.0)
            draw_light(x + math.cos(a) * 2.6, y + math.sin(a) * 2.6, z + 0.9 + math.sin(phase * 3 + k) * 0.4,
                r, g, b, 3.5, 6.0)
        end
    end
end

-- looped firefly ptfx parented to you. the one looped effect in here, so we
-- keep its handle around to stop/restart it (and re-start it if the game
-- drops it - see the main loop).
local function set_fireflies(on)
    if on and not S.firefly_fx then
        local ped = player()
        if not ped then return end
        GRAPHICS.USE_PARTICLE_FX_ASSET("core")
        S.firefly_fx = GRAPHICS.START_NETWORKED_PARTICLE_FX_LOOPED_ON_ENTITY(
            "ent_amb_insect_firefly_swarm", ped:get_handle(),
            0.0, 0.0, 0.8, 0.0, 0.0, 0.0, 1.6, false, false, false)
        if S.firefly_fx == 0 then S.firefly_fx = nil end
    elseif not on and S.firefly_fx then
        if GRAPHICS.DOES_PARTICLE_FX_LOOPED_EXIST(S.firefly_fx) then
            GRAPHICS.STOP_PARTICLE_FX_LOOPED(S.firefly_fx, false)
        end
        S.firefly_fx = nil
    end
end

-- photo-mode film-stock post FX, by index.
local function film_name(n) return string.format("PhotoMode_FilterGame%02d", n) end

local function set_film(n)
    if S.film > 0 then GRAPHICS.ANIMPOSTFX_STOP(film_name(S.film)) end
    S.film = n
    if n > 0 then GRAPHICS.ANIMPOSTFX_PLAY(film_name(n)) end
end

-- a dreamy timecycle grade over everything.
local function set_dream(on)
    S.dream = on
    if on then
        GRAPHICS.SET_TIMECYCLE_MODIFIER("dreams_coyote_cliff")
        GRAPHICS.SET_TIMECYCLE_MODIFIER_STRENGTH(S.dream_power)
    else
        GRAPHICS.CLEAR_TIMECYCLE_MODIFIER()
    end
end

-- override weather. client-side, so a session can stomp it back.
local function set_weather(name, seconds)

    MISC.SET_WEATHER_TYPE(name, true, true, true, seconds or 8.0, false)
    log.info(string.format("weather -> %s (0x%s)", name, bit.tohex(util.joaat(name))))
end

-- put everything back. call this before you Unload the script.
local function reset_everything()
    S.queue, S.finale = {}, false
    S.fireflies = false
    S.halo, S.carousel = false, false
    set_fireflies(false)
    set_film(0)
    set_dream(false)
    GRAPHICS.ANIMPOSTFX_STOP_ALL()
    MISC.CLEAR_OVERRIDE_WEATHER()
    CLOCK.PAUSE_CLOCK(false, 0)
    notify.info(TITLE, "Everything reset. Safe to Unload or Reload the script now.")
end

-- ---- menu ----------------------------------------------------------------
-- ---- saved settings ------------------------------------------------------
-- your settings are kept in scripts/config/frontier_spectacle_saves.json by b0rk3d's
-- storage library. they load before the menu is built, so every control opens
-- where you left it, and once a second the main loop writes them back if any
-- changed. only settings are saved, never whether something is running. on an
-- older b0rk3d build without storage the script just uses its defaults.
local SAVED = { "shells", "distance", "width", "height", "surround", "shape", "boom_scale", "boom_shake", "halo_range", "halo_speed", "dream_power" }
local SAVED_MAX = { shape = #SHAPES }
local HAS_STORAGE = type(storage) == "table"
local saved_defaults = {}
local saved_last = nil
local saved_check = 0
for _, k in ipairs(SAVED) do saved_defaults[k] = S[k] end

local function settings_now()
    local out = {}
    for _, k in ipairs(SAVED) do out[k] = S[k] end
    return out
end

local function settings_same(a, b)
    for _, k in ipairs(SAVED) do
        if a[k] ~= b[k] then return false end
    end
    return true
end

-- a saved value of the wrong kind, or a dropdown pick past the end of its
-- list, is skipped and keeps the default.
local function load_settings()
    if not HAS_STORAGE then return end
    local ok, saved = pcall(storage.load, "settings")
    if ok and type(saved) == "table" then
        for _, k in ipairs(SAVED) do
            local v = saved[k]
            local max = SAVED_MAX[k]
            if type(v) == type(saved_defaults[k]) and (not max or (v >= 1 and v <= max)) then
                S[k] = v
            end
        end
    end
    saved_last = settings_now()
end

local function save_settings_if_changed()
    if not HAS_STORAGE or not saved_last then return end
    local t = MISC.GET_GAME_TIMER()
    if t < saved_check then return end
    saved_check = t + 1000
    local cur = settings_now()
    if settings_same(cur, saved_last) then return end
    saved_last = cur
    local ok, wrote = pcall(storage.save, "settings", cur)
    if not ok or not wrote then
        log.warn(TITLE .. ": couldn't write the settings file")
    end
end

-- puts every setting back to its default and forgets the saved file. the menu
-- controls keep showing the old values until the script is reloaded.
local function reset_settings()
    for _, k in ipairs(SAVED) do S[k] = saved_defaults[k] end
    saved_last = settings_now()
    if HAS_STORAGE then pcall(storage.delete, "settings") end
    notify.info(TITLE, "Settings back to defaults. Reload the script to see them in the menu.")
end

load_settings()


local sub = menu.add_submenu("Spectacle")

local fw = sub:add_category("Fireworks")
fw:add_text("A ring of colour-shifting shells around you. The whole session sees them.")
fw:add_separator()
fw:add_int_slider("Shells per volley", 3, 36, S.shells, function(v) S.shells = v end)
fw:add_float_slider("Distance in front (m)", 15.0, 150.0, S.distance, function(v) S.distance = v end)
fw:add_float_slider("Show width (m)", 0.0, 150.0, S.width, function(v) S.width = v end)
fw:add_float_slider("Burst height (m)", 10.0, 80.0, S.height, function(v) S.height = v end)
fw:add_checkbox("Surround me instead (ring at that distance)", S.surround, function(on) S.surround = on end)
fw:add_combo("Shape (drawn facing you)", SHAPES, S.shape, function(idx) S.shape = idx end)
fw:add_separator()
fw:add_button("Launch volley", function()
    if S.shape > 1 then
        queue_pattern(S.shape, math.max(S.shells, 14), S.distance, math.max(S.width, 24.0), S.height, math.random(), S.concussion, EXP.FIREWORK)
        notify.success(TITLE, SHAPES[S.shape] .. " away!")
    else
        queue_volley(S.shells, S.distance, S.width, S.height, math.random())
        notify.success(TITLE, string.format("%d shells away!", S.shells))
    end
end)
fw:add_checkbox("Grand finale (every 6 s)", false, function(on)
    S.finale = on
    S.next_finale = 0
    if on then notify.info(TITLE, "Grand finale started - untick to stop.") end
end)
fw:add_separator()
fw:add_checkbox("Concussion mode (real detonations: boom, flash, shake - networked)", false, function(on)
    S.concussion = on
    notify.info(TITLE, on and "Concussion mode ON - bursts now detonate, and the whole lobby feels it." or "Concussion mode off - quiet colour show only.")
end)
fw:add_float_slider("Boom size", 0.3, 3.0, S.boom_scale, function(v) S.boom_scale = v end)
fw:add_float_slider("Boom shake", 0.0, 3.0, S.boom_shake, function(v) S.boom_shake = v end)
fw:add_separator()
fw:add_button("Da.Show Example", function() run_example_show() end)

local aura = sub:add_category("Aura")
aura:add_text("Living light that follows you around.")
aura:add_separator()
aura:add_checkbox("Rainbow halo", false, function(on) S.halo = on end)
aura:add_checkbox("Lantern carousel (3 orbiting lights)", false, function(on) S.carousel = on end)
aura:add_float_slider("Halo range", 2.0, 15.0, S.halo_range, function(v) S.halo_range = v end)
aura:add_float_slider("Colour speed", 0.1, 4.0, S.halo_speed, function(v) S.halo_speed = v end)
aura:add_separator()
aura:add_checkbox("Firefly swarm", false, function(on)
    S.fireflies = on
    set_fireflies(on)
end)

local sky = sub:add_category("Sky")
sky:add_text("Local weather and clock. In a session the server may set them back.")
sky:add_separator()
sky:add_int_slider("Hour of day", 0, 23, CLOCK.GET_CLOCK_HOURS(), function(h)
    CLOCK.SET_CLOCK_TIME(h, CLOCK.GET_CLOCK_MINUTES(), 0)
end)
sky:add_checkbox("Freeze clock", false, function(on) CLOCK.PAUSE_CLOCK(on, 0) end)
sky:add_separator()
for _, w in ipairs({ "SUNNY", "HIGHPRESSURE", "FOG", "MISTY", "THUNDERSTORM", "SNOWLIGHT", "SANDSTORM", "BLIZZARD" }) do
    sky:add_button("Weather: " .. w, function() set_weather(w) end)
end
sky:add_button("Weather: back to normal", function() MISC.CLEAR_OVERRIDE_WEATHER() end)
sky:add_separator()
sky:add_button("Golden hour preset", function()
    CLOCK.SET_CLOCK_TIME(18, 40, 0)
    set_weather("HIGHPRESSURE", 4.0)
    set_film(3)
    S.halo = true
    notify.success(TITLE, "Golden hour. Grab your photo mode.")
end)

local lens = sub:add_category("Lens")
lens:add_text("Photo-mode film stocks and a dreamlike colour grade.")
lens:add_separator()
lens:add_int_slider("Film stock (0 = off)", 0, 10, 0, function(n) set_film(n) end)
lens:add_checkbox("Dreamscape", false, function(on) set_dream(on) end)
lens:add_float_slider("Dreamscape strength", 0.0, 1.0, S.dream_power, function(v)
    S.dream_power = v
    if S.dream then GRAPHICS.SET_TIMECYCLE_MODIFIER_STRENGTH(v) end
end)
lens:add_button("Clear all screen effects", function()
    set_film(0)
    set_dream(false)
    GRAPHICS.ANIMPOSTFX_STOP_ALL()
end)

local lab = sub:add_category("Lab")
lab:add_text(TITLE .. " v" .. VERSION .. "  -  Lua " .. _VERSION .. " / " .. (jit and jit.version or "?"))
lab:add_separator()
lab:add_button("Reset settings to defaults", reset_settings)
lab:add_input_text("Hash a string", "type a name, press Enter", function(text)
    notify.info("util.joaat", string.format("%s = 0x%s", text, bit.tohex(util.joaat(text))))
end)
lab:add_button("Where am I?", function()
    local ped = player()
    if not ped then return notify.warn(TITLE, "No player ped yet.") end
    local here = ped:get_position()
    local x, y, z = here:get_coords()
    local saint_denis = Vector3.new(2632.0, -1312.0, 52.0)
    notify.info(TITLE, string.format("%.1f, %.1f, %.1f  |  %.0f m to Saint Denis",
        x, y, z, here:get_distance(saint_denis)))
end)
lab:add_button("Fireworks launched so far", function()
    notify.info(TITLE, string.format("%d shells this session", S.launched))
end)
lab:add_separator()
lab:add_button("Reset everything", reset_everything)

log.info(TITLE .. " v" .. VERSION .. " loaded")
notify.success(TITLE, "Loaded - open \"Spectacle\" in the left menu.")

-- main loop: tick the auto-finale, fire due shells, draw the aura, and
-- babysit the firefly fx. whole frame is pcall'd with a capped error log.
script.run_in_callback(function()
    local errors = 0
    while true do
        menu.process_callbacks()
        save_settings_if_changed()

        local ok, err = pcall(function()
            local t = now()

            if S.finale and t >= S.next_finale then
                -- auto-finale volley on a timer
                queue_volley(6, S.distance, S.width * 0.7, S.height + 6.0, t / 7000.0)
                S.next_finale = t + 6000
            end

            fire_due_shells(t)
            draw_aura(t)

            if S.fireflies and S.firefly_fx and not GRAPHICS.DOES_PARTICLE_FX_LOOPED_EXIST(S.firefly_fx) then
                S.firefly_fx = nil
                set_fireflies(true)
            end
        end)

        if not ok then
            errors = errors + 1
            if errors <= 5 then log.warn("frame error: " .. tostring(err)) end
        end

        script.yield(0)
    end
end)