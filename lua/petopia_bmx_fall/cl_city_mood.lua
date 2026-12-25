--[[--------------------------------------------------------------------------
    lua/petopia_bmx_fall/cl_city_mood.lua

    The hour and the season of a map's city: a late autumn afternoon on
    gm_skatepark. Everything here is client-side looks and sound, nothing else:

        sky        the map's bright noon sky drawn over with a low golden one
        haze       warm fog that softens the skyline into the distance
        grade      a slight warm, low-sun colour grade over the whole frame
        lamps      the street lamps' glow, and dynamic lights from the nearest
                   few, so riders and ramps under them are lit
        leaves     the odd leaf letting go of a tree and drifting down on the
                   wind, settling on the ground for a while
        ambience   the wind in those trees, far traffic, a gust of leaves
                   brushing past, and now and then a bird or a crow

    The map's definition (sh_city_maps.lua) says what: its `mood` table. A
    map with no mood gets none of this.

    Convars (client):
        bmx_city_mood     1  sky, haze, grade and lamp lights
        bmx_city_leaves   1  falling leaves
        bmx_city_ambience 1  wind, far traffic, leaves and bird calls
----------------------------------------------------------------------------]]

local City = BMX.City

local cvMood = CreateClientConVar("bmx_city_mood", "1", true, false, "BMX: the city's late-afternoon sky, haze and lamp light (1/0)")
local cvLeaves = CreateClientConVar("bmx_city_leaves", "1", true, false, "BMX: leaves falling from the city's trees (1/0)")
local cvAmbience = CreateClientConVar("bmx_city_ambience", "1", true, false, "BMX: the city's quiet sounds: wind, far traffic, leaves, birds (1/0)")

local function mood()
    if not cvMood:GetBool() or not City.Enabled() then return nil end
    local L = City._layout
    return L and City.meshes and L.mood or nil
end

--------------------------------------------------------------------------
-- Sky. Each face of a cube round the camera, drawn after the map's own 2D
-- sky so it replaces it. Faces by the direction they look in; `skyYaw` turns
-- the whole box so the bright part of the clouds sits where the map's sun is.
--------------------------------------------------------------------------
City._skyMats = City._skyMats or {}
local function skyMat(name, face, tint)
    local key = name .. face
    local m = City._skyMats[key]
    if m then return m end
    m = CreateMaterial("bmxsky_" .. key:gsub("%W", "_"), "UnlitGeneric", {
        ["$basetexture"] = name .. face,
        ["$nofog"] = "1",
        ["$ignorez"] = "1",
        ["$color"] = string.format("[%g %g %g]", tint[1], tint[2], tint[3]),
    })
    City._skyMats[key] = m
    return m
end

-- face -> the direction the camera looks to see it, and its right and up
-- (Source's skybox convention: ft looks +x... turned by skyYaw)
local FACES = {
    { "ft", Vector(1, 0, 0), Vector(0, -1, 0), Vector(0, 0, 1) },
    { "bk", Vector(-1, 0, 0), Vector(0, 1, 0), Vector(0, 0, 1) },
    { "lf", Vector(0, 1, 0), Vector(1, 0, 0), Vector(0, 0, 1) },
    { "rt", Vector(0, -1, 0), Vector(-1, 0, 0), Vector(0, 0, 1) },
    { "up", Vector(0, 0, 1), Vector(0, -1, 0), Vector(-1, 0, 0) },
    { "dn", Vector(0, 0, -1), Vector(0, -1, 0), Vector(1, 0, 0) },
}
City.SkyFaces = FACES

function City.DrawSky(m)
    local S = 2000
    local yaw = m.skyYaw or 0
    local tint = m.skyTint or { 1, 1, 1 }
    render.OverrideDepthEnable(true, false)
    cam.Start3D(Vector(0, 0, 0), EyeAngles())
    for _, f in ipairs(FACES) do
        local d, r, u = Vector(f[2]), Vector(f[3]), Vector(f[4])
        if yaw ~= 0 then
            local a = Angle(0, yaw, 0)
            d:Rotate(a) r:Rotate(a) u:Rotate(a)
        end
        local c = d * S
        render.SetMaterial(skyMat(m.sky, f[1], tint))
        -- top-left, top-right, bottom-right, bottom-left
        render.DrawQuad(c - r * S + u * S, c + r * S + u * S, c + r * S - u * S, c - r * S - u * S)
    end
    cam.End3D()
    render.OverrideDepthEnable(false, false)
end

hook.Add("PostDraw2DSkyBox", "BMXCityMood", function()
    local m = mood()
    if m and m.sky then City.DrawSky(m) end
end)

--------------------------------------------------------------------------
-- Haze: warm, thin, far. The skyline fades into it; the park does not.
--------------------------------------------------------------------------
local function fog(m, scale)
    local f = m.fog
    if not f then return end
    render.FogMode(MATERIAL_FOG_LINEAR)
    render.FogStart(f.start * (scale or 1))
    render.FogEnd(f.finish * (scale or 1))
    render.FogMaxDensity(f.density)
    render.FogColor(f.color[1], f.color[2], f.color[3])
    return true
end
hook.Add("SetupWorldFog", "BMXCityMood", function()
    local m = mood()
    if m then return fog(m) end
end)
hook.Add("SetupSkyboxFog", "BMXCityMood", function(scale)
    local m = mood()
    if m then return fog(m, scale) end
end)

--------------------------------------------------------------------------
-- The grade: a little warmer, a little less bright, a little less saturated.
--------------------------------------------------------------------------
hook.Add("RenderScreenspaceEffects", "BMXCityMood", function()
    local m = mood()
    if not m or not m.grade or not DrawColorModify then return end
    local g = m.grade
    DrawColorModify({
        ["$pp_colour_addr"] = g.addr or 0, ["$pp_colour_addg"] = g.addg or 0, ["$pp_colour_addb"] = g.addb or 0,
        ["$pp_colour_brightness"] = g.brightness or 0, ["$pp_colour_contrast"] = g.contrast or 1,
        ["$pp_colour_colour"] = g.colour or 1,
        ["$pp_colour_mulr"] = g.mulr or 0, ["$pp_colour_mulg"] = g.mulg or 0, ["$pp_colour_mulb"] = g.mulb or 0,
    })
end)

--------------------------------------------------------------------------
-- Lamps: a glow at every lamp head, and real dynamic lights at the few
-- nearest the camera (the engine has a handful of them; the floor's pools
-- are baked, these light the ramps, the bikes and the riders).
--------------------------------------------------------------------------
local GLOW
-- Few, and models only: a dlight on the world re-lights its lightmaps every
-- frame, which on this map's one huge floor face cost two-thirds of the frame
-- rate. The floor's light pools are baked into the overlay instead, which
-- covers the world floor anyway.
local DLIGHTS = 4

-- NOT on `sky`: GMod passes bDrawingSkybox = true on every ordinary frame
-- of gm_skatepark (measured on a live client, 63 of 63), so returning on it
-- drew no glow at all and only the lamp models' own tiny bulbs showed.
hook.Add("PostDrawTranslucentRenderables", "BMXCityMoodLamps", function(depth, sky, sky3d)
    if depth or sky3d then return end
    local m = mood()
    local L = City._layout
    if not m or not L or not L.lamps then return end
    local c = m.lampColor or { 255, 190, 120 }
    local col = Color(c[1], c[2], c[3], 230)
    GLOW = GLOW or Material("sprites/light_glow02_add")
    render.SetMaterial(GLOW)
    for _, l in ipairs(L.lamps) do
        local h = l._head or Vector(l.head[1], l.head[2], l.head[3])
        l._head = h
        -- a halo and a bright ball the size of the lamp's globe
        render.DrawSprite(h, 190, 190, col)
        render.DrawSprite(h, 60, 60, color_white)
    end
end)

function City.NearestLamps(L, eye, n)
    local list = {}
    for _, l in ipairs(L.lamps or {}) do
        local dx, dy, dz = l.head[1] - eye.x, l.head[2] - eye.y, l.head[3] - eye.z
        list[#list + 1] = { l = l, d = dx * dx + dy * dy + dz * dz }
    end
    table.sort(list, function(a, b) return a.d < b.d end)
    local out = {}
    for i = 1, math.min(n, #list) do out[i] = list[i].l end
    return out
end

hook.Add("Think", "BMXCityMoodLamps", function()
    local m = mood()
    local L = City._layout
    if not m or not L or not L.lamps or not DynamicLight then return end
    local c = m.lampColor or { 255, 190, 120 }
    for i, l in ipairs(City.NearestLamps(L, EyePos(), DLIGHTS)) do
        local d = DynamicLight(0x4C00 + i)
        if d then
            d.pos = Vector(l.head[1], l.head[2], l.head[3] - 24)
            d.r, d.g, d.b = c[1], c[2], c[3]
            d.brightness = m.lampBrightness or 1.4
            d.decay = 1000
            d.size = m.lampSize or 560
            d.dietime = CurTime() + 0.5
            d.noworld = true
        end
    end
end)

--------------------------------------------------------------------------
-- Falling leaves. Now and then a leaf lets go of a tree near the camera and
-- drifts down, fluttering, carried east by the west wind; it lies on the
-- ground a while, then is gone. Drawn as small two-sided quads in the
-- autumn colours; at most MAX at once.
--------------------------------------------------------------------------
local MAX = 90
local PALETTE = {
    { 196, 74, 28 }, { 214, 120, 30 }, { 222, 168, 52 }, { 150, 52, 30 }, { 170, 96, 40 }, { 120, 70, 36 },
}
City._leaves = City._leaves or {}
local nextLeaf = 0

local function trees()
    local out = {}
    for _, p in ipairs(City.plants or {}) do if not p.still then out[#out + 1] = p end end
    return out
end
-- the list for the plants there are now, made again only when they are
local treeList, treeFor
local function treesNow()
    if treeFor ~= City.plants then treeList, treeFor = trees(), City.plants end
    return treeList
end

function City.SpawnLeaf(tree, rnd, ground)
    rnd = rnd or math.random
    local P = City.Plants[tree.kind]
    local s = tree.radius / math.max(P.r, P.h / 2)
    local r = P.r * s * 0.6
    local a = rnd() * math.pi * 2
    local c = PALETTE[1 + math.floor(rnd() * #PALETTE)]
    return {
        pos = Vector(tree.pos.x + math.cos(a) * r * rnd(), tree.pos.y + math.sin(a) * r * rnd(),
                     tree.pos.z + P.h * s * (0.45 + rnd() * 0.45)),
        ground = ground or (tree.pos.z + 1),
        fall = 34 + rnd() * 26,
        drift = Vector(30 + rnd() * 40, (rnd() - 0.5) * 30, 0),
        phase = rnd() * 6.28, spin = (rnd() - 0.5) * 400, yaw = rnd() * 360,
        size = 4 + rnd() * 3.5,
        col = { c[1] * 0.85, c[2] * 0.85, c[3] * 0.85 },
        rest = nil,
    }
end

-- Move every leaf on by dt; drop the ones that have lain long enough.
function City.StepLeaves(leaves, dt, t)
    for i = #leaves, 1, -1 do
        local f = leaves[i]
        if f.rest then
            if t > f.rest then table.remove(leaves, i) end
        else
            local flutter = math.sin(t * 2.6 + f.phase)
            f.pos.x = f.pos.x + (f.drift.x + flutter * 26) * dt
            f.pos.y = f.pos.y + (f.drift.y + math.cos(t * 2.1 + f.phase) * 18) * dt
            f.pos.z = f.pos.z - f.fall * (0.75 + 0.35 * flutter * flutter) * dt
            f.yaw = f.yaw + f.spin * dt
            if f.pos.z <= f.ground then
                f.pos.z = f.ground
                f.rest = t + 9 + (f.phase % 1) * 6
            end
        end
    end
end

hook.Add("Think", "BMXCityLeaves", function()
    local m = mood()
    if not m or not cvLeaves:GetBool() or not City.plants then
        if #City._leaves > 0 then City._leaves = {} end
        return
    end
    local treeList = treesNow()
    local t = CurTime()
    local dt = math.min(FrameTime(), 0.1)
    City.StepLeaves(City._leaves, dt, t)
    if t >= nextLeaf and #treeList > 0 and #City._leaves < MAX then
        nextLeaf = t + (m.leafEvery or 0.25) * (0.5 + math.random())
        -- a tree near the camera, so the leaves fall where somebody is
        local eye = EyePos()
        for _ = 1, 6 do
            local tr = treeList[math.random(#treeList)]
            if tr.pos:DistToSqr(eye) < 2200 * 2200 then
                -- a tree in the park drops its leaves on the park's floor
                local L, ground = City._layout, nil
                local pk = L and L.def and L.def.park
                if pk and tr.pos.x > pk[1] and tr.pos.x < pk[4] and tr.pos.y > pk[2] and tr.pos.y < pk[5] and tr.pos.z < pk[3] + 100 then
                    ground = pk[3] + 1.5
                end
                City._leaves[#City._leaves + 1] = City.SpawnLeaf(tr, nil, ground)
                break
            end
        end
    end
end)

-- not on `sky` either: it is true on every frame here (see the lamps above)
hook.Add("PostDrawTranslucentRenderables", "BMXCityLeaves", function(depth, sky, sky3d)
    if depth or sky3d then return end
    local leaves = City._leaves
    if #leaves == 0 then return end
    local t = CurTime()
    render.SetColorMaterial()
    mesh.Begin(MATERIAL_QUADS, #leaves * 2)
    local ang = Angle()
    for _, f in ipairs(leaves) do
        -- tumbling in the air, flat on the ground
        if f.rest then ang.p, ang.y, ang.r = 0, f.yaw, 0
        else ang.p, ang.y, ang.r = math.sin(t * 3.1 + f.phase) * 60, f.yaw, math.cos(t * 2.3 + f.phase) * 50 end
        local fw, rt = ang:Forward() * f.size, ang:Right() * (f.size * 0.55)
        local p = f.pos
        local a = 255
        if f.rest then a = math.Clamp((f.rest - t) * 128, 0, 255) end
        local r, g, b = f.col[1], f.col[2], f.col[3]
        -- both windings: a leaf has two sides
        for _, v in ipairs({ { p + fw, p + rt, p - fw, p - rt }, { p + fw, p - rt, p - fw, p + rt } }) do
            for k = 1, 4 do
                mesh.Position(v[k]) mesh.Color(r, g, b, a) mesh.AdvanceVertex()
            end
        end
    end
    mesh.End()
end)

--------------------------------------------------------------------------
-- Ambience: what the city sounds like when no train is passing. Three quiet
-- loops, placed in the world: the wind (in the trees, on the side they are),
-- the traffic (from beyond the walls, the map's `traffic` point), and a gust
-- of leaves that crosses the park past the rider. Over them a bird in one of
-- the trees now and then, or a crow over the roofs. The files are made by
-- tools/sound/make_sounds.py; how loud and how often is the map's
-- `mood.ambience`.
--
-- THREE CHANNELS, EVER. The engine keeps ~7 MB of every channel it opened,
-- stopped or not (cl_city.lua, SOUND_POOL), so each loop has one channel,
-- opened the first time it is wanted and from then on only paused and played
-- again, whatever the settings or a cleanup do. One that failed to open is not
-- asked for again. The calls are the engine's own short sounds (sound.Play):
-- they hold no channel.
--------------------------------------------------------------------------
City.AmbienceLoops = {
    wind = "sound/petopia/wind_trees.wav",
    traffic = "sound/petopia/traffic.wav",
    leaves = "sound/petopia/leaves.wav",
}
City.BirdCalls = { "petopia/bird1.wav", "petopia/bird2.wav", "petopia/bird3.wav" }
City.CrowCalls = { "petopia/crow1.wav", "petopia/crow2.wav" }
-- the order they are looked after in: the leaves' gust also lifts the wind
local LOOPS = { "leaves", "wind", "traffic" }

City._ambience = City._ambience or {}       -- name -> { ch, vol, pos }: a loop asked for, once

local STEP = 0.1            -- seconds between updates: slow fades need no more
local FADE = 0.35 * STEP    -- the most a loop's volume moves in one
local GUST_TIME = 6         -- seconds a gust takes to cross
local GUST_PATH = 2600      -- and how far it runs, west to east
local nextStep, nextCall, nextGust = 0, 0, 0
local gustStart, gustX, gustY, gustZ    -- the gust under way, if any

-- Where the wind is heard from: the middle of the trees, the near ones counting
-- most, so it moves smoothly as the rider does and never jumps from tree to
-- tree; and how near they are, 0..1. Numbers, not a Vector: it runs all the time.
function City.WindAt(list, ex, ey, ez)
    local sum, x, y, z, near = 0, 0, 0, 0, 0
    for i = 1, #list do
        local c = list[i].center
        local dx, dy, dz = c.x - ex, c.y - ey, c.z - ez
        local w = 250000 / (dx * dx + dy * dy + dz * dz + 250000)     -- half at 500 u
        sum = sum + w
        x, y, z = x + c.x * w, y + c.y * w, z + c.z * w
        if w > near then near = w end
    end
    if sum == 0 then return ex, ey, ez, 0 end
    return x / sum, y / sum, z / sum, near
end

-- A gust `since` seconds old: how strong it is (0..1..0) and how far along its
-- path (-0.5..0.5). Nil once it is over.
function City.GustAt(since)
    if since < 0 or since >= GUST_TIME then return nil end
    local k = since / GUST_TIME
    local s = math.sin(math.pi * k)
    return s * s, k - 0.5
end

local function openLoop(name, x, y, z)
    local s = { vol = 0, pos = Vector(x, y, z) }
    City._ambience[name] = s
    sound.PlayFile(City.AmbienceLoops[name], "3d noblock noplay", function(ch)
        if not ch then return end
        s.ch = ch
        ch:EnableLooping(true)
        -- full size anywhere in the park: how loud it is, is worked out here;
        -- the leaves are a thing that passes, so those do fall off
        ch:Set3DFadeDistance(name == "leaves" and 700 or 9000, 0)
        ch:SetVolume(0)
    end)
end

-- Bring a loop toward volume `want` at x, y, z. One at nothing is paused.
local function setLoop(name, want, x, y, z)
    local s = City._ambience[name]
    local ch = s and s.ch
    if not ch or not ch:IsValid() then return end
    local vol = math.max(s.vol - FADE, math.min(s.vol + FADE, want))
    if vol > 0 then
        s.pos.x, s.pos.y, s.pos.z = x, y, z
        ch:SetPos(s.pos)
        if s.vol == 0 then ch:Play() end
    elseif s.vol > 0 then
        ch:Pause()
    end
    if vol ~= s.vol then ch:SetVolume(vol) end
    s.vol = vol
end

-- Everything quiet at once, the channels kept.
function City.AmbienceOff()
    for _, s in pairs(City._ambience) do
        if s.vol > 0 and s.ch and s.ch:IsValid() then s.ch:SetVolume(0) s.ch:Pause() end
        s.vol = 0
    end
    gustStart = nil
end

-- A bird in a tree not too near, or (one call in three) a crow high over it.
local function call(A, list, ex, ey)
    local crow = math.random(3) == 1
    local lo, hi = crow and 900 or 350, crow and 4500 or 2200
    for _ = 1, 6 do
        local c = list[math.random(#list)].center
        local d = (c.x - ex) ^ 2 + (c.y - ey) ^ 2
        if d > lo * lo and d < hi * hi then
            local calls = crow and City.CrowCalls or City.BirdCalls
            sound.Play(calls[math.random(#calls)], crow and Vector(c.x, c.y, c.z + 500) or c,
                       crow and 88 or 78, math.random(94, 106), (A.birds or 0.4) * (0.7 + 0.3 * math.random()))
            return
        end
    end
end

local cvDrawCity
local function between(range, default)
    local lo, hi = range and range[1] or default, range and range[2] or default * 2
    return lo + math.random() * (hi - lo)
end

hook.Add("Think", "BMXCityAmbience", function()
    local t = CurTime()
    -- (more than a second to go is a clock that was set back, not a wait; twice the
    -- same time, as in a paused game, is no new step)
    if t < nextStep and nextStep - t < 1 then return end
    nextStep = t + STEP
    cvDrawCity = cvDrawCity or GetConVar("bmx_city_draw")
    local m = cvAmbience:GetBool() and cvDrawCity:GetBool() and mood()
    local A = m and m.ambience
    if not A or not City.plants or not (sound and sound.PlayFile) then
        City.AmbienceOff()
        nextCall, nextGust = 0, 0
        return
    end
    local list = treesNow()
    local eye = EyePos()
    local ex, ey, ez = eye.x, eye.y, eye.z
    -- not all at once as the city comes up: the first call and gust are a wait away
    if nextCall == 0 then
        nextCall, nextGust = t + between(A.birdEvery, 10), t + between(A.gustEvery, 15)
    end

    -- one file opened in an update, never three in a frame
    for i = 1, #LOOPS do
        if not City._ambience[LOOPS[i]] then openLoop(LOOPS[i], ex, ey, ez) break end
    end

    -- the gust: it sets off up the wind of where the rider is now and keeps
    -- to that line, so it goes by, and a rider who leaves it leaves it
    if not gustStart and t >= nextGust then
        gustStart, gustX, gustY, gustZ = t, ex, ey + (math.random() - 0.5) * 700, ez - 40
    end
    local gust, along = nil, nil
    if gustStart then
        gust, along = City.GustAt(t - gustStart)
        if not gust then
            gustStart = nil
            nextGust = t + between(A.gustEvery, 15)
        end
    end
    if gust then
        setLoop("leaves", (A.leaves or 0) * gust, gustX + along * GUST_PATH, gustY, gustZ)
    else
        setLoop("leaves", 0, ex, ey, ez)
    end

    local wx, wy, wz, near = City.WindAt(list, ex, ey, ez)
    setLoop("wind", (A.wind or 0) * (0.55 + 0.45 * near) * (0.8 + 0.5 * (gust or 0)), wx, wy, wz + 200)

    local from = A.trafficAt
    if from then setLoop("traffic", A.traffic or 0, from[1], from[2], from[3]) end

    -- (no call on a client without the files, a server's own copy of the map not on
    -- the Workshop: the engine would complain in the console at every one)
    local wind = City._ambience.wind
    if t >= nextCall and #list > 0 and wind and wind.ch then
        nextCall = t + between(A.birdEvery, 10)
        call(A, list, ex, ey)
    end
end)

-- A map cleanup starts the place over: quiet, then the loops fade in again.
hook.Add("PreCleanupMap", "BMXCityAmbience", City.AmbienceOff)
