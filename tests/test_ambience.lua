--[[--------------------------------------------------------------------------
    The city's ambience (cl_city_mood.lua, sound/petopia/): the wind, the far
    traffic, the gusts of leaves and the bird calls.

    The one that matters most is the count of channels: the engine keeps about
    7 MB of every channel it ever opened (cl_city.lua, SOUND_POOL), so nothing
    a player does may open a fourth.
----------------------------------------------------------------------------]]

local F = require("lib.fixture")
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "tests"
local root = here .. "/.."

-- A client on the map with the city up, its Think hook on hand, and every
-- sound recorded. `opt.fail`: no file opens. `opt.map`: another map's name.
local function client(opt)
    opt = opt or {}
    local _, world = F.server()
    local cl = F.client(world)
    local env = cl.env
    env.game.GetMap = function() return "petopia_bmx_fall" end
    env.Mesh = function() local m = {} function m:Draw() end function m:Destroy() end return m end
    env.MATERIAL_QUADS = 4
    env.CreateMaterial = function(name) return { name = name } end
    env.mesh = { Begin = function() end, Position = function() end, TexCoord = function() end,
                 Color = function() end, AdvanceVertex = function() end, End = function() end }
    env.SysTime = function() return 0 end
    env.GMOD_CHANNEL_STOPPED, env.GMOD_CHANNEL_PLAYING, env.GMOD_CHANNEL_PAUSED = 0, 1, 2
    local S = { channels = {}, calls = {}, asked = 0, files = {} }
    env.sound = {
        PlayFile = function(path, flags, cb)
            S.asked = S.asked + 1
            S.files[path] = (S.files[path] or 0) + 1
            if opt.fail then return cb(nil, 2, "BASS_ERROR_FILEOPEN") end
            local ch = { path = path, flags = flags, vol = 1,
                         playing = not flags:find("noplay", 1, true) }
            function ch:IsValid() return not self.stopped end
            function ch:EnableLooping(b) self.loop = b end
            function ch:Set3DFadeDistance() end
            function ch:SetVolume(v) self.vol = v end
            function ch:SetPos(p) self.x, self.y, self.z = p.x, p.y, p.z end
            function ch:Play() self.playing = true end
            function ch:Pause() self.playing = false end
            function ch:GetState() return self.playing and 1 or 2 end
            function ch:Stop() self.playing = false self.stopped = true end
            S.channels[#S.channels + 1] = ch
            cb(ch)
        end,
        Play = function(path, pos, level, pitch, vol)
            S.calls[#S.calls + 1] = { path = path, pos = pos, vol = vol, t = world.time }
        end,
    }
    local eye = env.Vector(1700, -500, 120)
    env.EyePos = function() return eye end
    local City = env.BMX.City
    City.ClientClear()
    T.ok(City.ClientBuild(), "built")
    local think = env.hook.GetTable().Think.BMXCityAmbience
    T.ok(think, "the ambience has its Think hook")
    local t = 100
    local C = { env = env, City = City, S = S, eye = eye, think = think, world = world }
    -- run `s` seconds of frames; each(t) after every one
    function C.run(s, each)
        local stop = t + s
        while t < stop do
            t = t + 0.05
            world.time = t
            think()
            if each then each(t) end
        end
    end
    function C.ch(name)
        for _, c in ipairs(S.channels) do if c.path == City.AmbienceLoops[name] then return c end end
    end
    function C.heard()
        local n = 0
        for _, c in ipairs(S.channels) do if c.playing and c.vol > 0 then n = n + 1 end end
        return n
    end
    return C
end

T.test("ambience: wind and traffic fade in and stay, quiet, looping, placed in the city", function()
    local C = client()
    local last, jump = 0, 0
    C.run(20, function()
        local w = C.ch("wind")
        if w then jump = math.max(jump, math.abs(w.vol - last)) last = w.vol end
    end)
    local A = C.City._layout.mood.ambience
    for _, name in ipairs({ "wind", "traffic" }) do
        local ch = C.ch(name)
        T.ok(ch and ch.playing and ch.loop, name .. " is playing, looped")
        T.ok(ch.vol > 0.05 and ch.vol <= 0.35, name .. " is quiet: " .. ch.vol)
        T.ok(ch.flags:find("3d", 1, true), name .. " is a sound in the world")
    end
    T.ok(jump > 0 and jump <= 0.05, "it fades, never steps: " .. jump)
    T.eq(C.ch("traffic").y, A.trafficAt[2], "the traffic is where the map says")
    local p = C.City.Maps.petopia_bmx_fall.park
    T.ok(A.trafficAt[2] > p[5] + 2000, "well outside the park")
end)

T.test("ambience: the wind comes from the trees' side, and moves smoothly as the rider does", function()
    local C = client()
    local City = C.City
    C.run(2)
    local list = {}
    for _, p in ipairs(City.plants) do if not p.still then list[#list + 1] = p end end
    T.ok(#list > 5, "trees to hear")
    local c = list[1].center
    local _, _, _, near = City.WindAt(list, c.x, c.y, c.z)
    T.near(near, 1, 1e-6, "right under a tree")
    local _, _, _, far = City.WindAt(list, c.x, c.y, c.z + 20000)
    T.ok(far < 0.01, "far from any: " .. far)
    -- across the park at 1000 u/s, a step every 0.1 s
    local lx, ly, most = nil, nil, 0
    for x = -200, 3500, 100 do
        local wx, wy = City.WindAt(list, x, -500, 120)
        if lx then most = math.max(most, math.sqrt((wx - lx) ^ 2 + (wy - ly) ^ 2)) end
        lx, ly = wx, wy
    end
    T.ok(most < 250, "never jumps from tree to tree: " .. most)
    T.eq(select(4, City.WindAt({}, 1, 2, 3)), 0, "no trees, no wind in them")
end)

T.test("ambience: gusts of leaves come and go, crossing past the rider from the west", function()
    local C = client()
    local gusts, on, west, east, loudest = 0, false, nil, nil, 0
    local quiet = 0
    C.run(240, function()
        local l = C.ch("leaves")
        local now = l ~= nil and l.playing
        if now and not on then gusts = gusts + 1 west = l.x end
        if now then east = l.x loudest = math.max(loudest, l.vol) else quiet = quiet + 1 end
        if on and not now then T.ok(west < C.eye.x and east > C.eye.x, "from the west to the east of the rider") end
        on = now
    end)
    T.ok(gusts >= 4 and gusts <= 14, "a gust every half minute or so: " .. gusts)
    T.ok(loudest > 0.15 and loudest <= C.City._layout.mood.ambience.leaves, "heard: " .. loudest)
    T.ok(quiet > 240 * 20 / 2, "and most of the time there is none")
    -- it ends as softly as it starts
    T.near(C.City.GustAt(0), 0, 1e-9, "from nothing")
    T.near(C.City.GustAt(5.999), 0, 1e-4, "to nothing")
    T.eq(C.City.GustAt(6), nil, "then over")
end)

T.test("ambience: a bird or a crow now and then, from a tree or over it, never a channel", function()
    local C = client()
    local City = C.City
    C.run(600)
    local n = #C.S.calls
    T.ok(n >= 15 and n <= 70, "in ten minutes: " .. n)
    local last, crows, birds = 0, 0, 0
    for _, c in ipairs(C.S.calls) do
        T.ok(c.t - last >= 8.9, "never two at once")
        last = c.t
        local crow = c.path:find("crow", 1, true) ~= nil
        if crow then crows = crows + 1 else birds = birds + 1 end
        T.ok(c.vol > 0 and c.vol <= 0.5, "quiet")
        local dx, dy = c.pos.x - C.eye.x, c.pos.y - C.eye.y
        T.ok(dx * dx + dy * dy > 340 * 340, "not in the rider's ear")
        local tree = false
        for _, p in ipairs(City.plants) do
            if not p.still and p.center.x == c.pos.x and p.center.y == c.pos.y
                and math.abs(p.center.z + (crow and 500 or 0) - c.pos.z) < 0.01 then tree = true end
        end
        T.ok(tree, "at a tree")
    end
    T.ok(birds > crows and crows > 0, birds .. " birds, " .. crows .. " crows")
    T.eq(#C.S.channels, 3, "the calls opened no channel")
end)

T.test("ambience: three channels ever, through every switch, cleanup and rebuild", function()
    local C = client()
    local env, City = C.env, C.City
    local opens, before = 0, 0
    C.run(3, function()
        opens = math.max(opens, C.S.asked - before)
        before = C.S.asked
    end)
    T.eq(opens, 1, "one file opened in a frame at most")
    for i = 1, 40 do
        C.run(1)
        local name = ({ "bmx_city_ambience", "bmx_city_mood", "bmx_city_draw" })[1 + i % 3]
        env.GetConVar(name):SetInt(0)
        C.run(0.3)
        T.eq(C.heard(), 0, "quiet with " .. name .. " 0")
        env.GetConVar(name):SetInt(1)
        C.run(0.3)
        if i % 10 == 0 then City.ClientClear() C.run(0.3) T.eq(C.heard(), 0, "quiet with no city") City.ClientBuild() end
        if i % 7 == 0 then env.hook.Run("PreCleanupMap") end
    end
    C.run(60)
    T.eq(#C.S.channels, 3, "channels opened")
    for path, n in pairs(C.S.files) do T.eq(n, 1, path .. " opened once") end
    for _, ch in ipairs(C.S.channels) do T.ok(not ch.stopped, "none stopped: its memory would be lost") end
    T.ok(C.heard() >= 2, "and it all still plays")
end)

T.test("ambience: off means silent at once, no calls either, and back again on", function()
    for _, name in ipairs({ "bmx_city_ambience", "bmx_city_mood", "bmx_city_draw" }) do
        local C = client()
        C.run(20)
        T.ok(C.heard() >= 2, "playing")
        C.env.GetConVar(name):SetInt(0)
        C.run(0.15)
        T.eq(C.heard(), 0, name .. " 0: silent")
        for _, ch in ipairs(C.S.channels) do T.ok(not ch.playing, "and paused") end
        local n = #C.S.calls
        C.run(120)
        T.eq(#C.S.calls, n, "no bird calls either")
        T.eq(C.heard(), 0, "still silent")
        C.env.GetConVar(name):SetInt(1)
        C.run(5)
        T.ok(C.heard() >= 2, name .. " 1: back")
    end
end)

T.test("ambience: switched off from the start, nothing is ever opened", function()
    local C = client()
    C.env.GetConVar("bmx_city_ambience"):SetInt(0)
    C.run(30)
    T.eq(C.S.asked, 0, "no channel")
    T.eq(#C.S.calls, 0, "no call")
end)

T.test("ambience: a map cleanup stops it, and it fades in again", function()
    local C = client()
    C.run(20)
    T.ok(C.heard() >= 2, "playing")
    C.env.hook.Run("PreCleanupMap")
    T.eq(C.heard(), 0, "stopped")
    C.run(0.15)
    T.ok(C.ch("wind").vol < 0.08, "from nothing again: " .. C.ch("wind").vol)
    C.run(5)
    T.ok(C.heard() >= 2, "playing")
end)

T.test("ambience: files that will not open are asked for once, and nothing breaks", function()
    local C = client({ fail = true })
    C.run(60)
    T.eq(C.S.asked, 3, "once each")
    T.eq(#C.S.calls, 0, "and no calls: their files are not there either")
end)

T.test("ambience: a frame between two updates makes no garbage", function()
    local C = client()
    C.run(20)
    local think = C.think
    think()
    collectgarbage() collectgarbage("stop")
    local before = collectgarbage("count")
    for _ = 1, 2000 do think() end
    local kb = collectgarbage("count") - before
    collectgarbage("restart")
    T.ok(kb < 8, string.format("%.1f KB in 2000 frames", kb))
end)

-- A paused game draws frame after frame at one time. The step after now, less now, is
-- not always the step (0.1 in floating point), and at some times every such frame did
-- the whole update again.
T.test("ambience: one update a step, at whatever time the frames come", function()
    local C = client()
    C.run(2)
    local City, world = C.City, C.world
    local n, real = 0, City.WindAt
    City.WindAt = function(...) n = n + 1 return real(...) end
    for i = 1, 200 do
        world.time = 1000 + i * 0.37
        n = 0
        for _ = 1, 5 do C.think() end
        T.eq(n, 1, "updates at " .. world.time)
    end
    world.time = 3                       -- the clock set back: it goes on, no long wait
    n = 0
    C.think()
    T.eq(n, 1, "after the clock went back")
    City.WindAt = real
end)

T.test("ambience: a row in Options > BMX, beside the leaves", function()
    local C = client()
    local rows = {}
    for _, r in ipairs(C.env.BMX.Settings.List or {}) do rows[r.name] = r end
    local row, leaves = rows.bmx_city_ambience, rows.bmx_city_leaves
    T.ok(row and leaves, "both rows")
    T.eq(row.category, leaves.category, "same page")
    T.eq(row.scope, "client", "each player's own")
end)

-- The files -----------------------------------------------------------------

local function wav(name)
    local f = assert(io.open(root .. "/sound/petopia/" .. name, "rb"))
    local s = f:read("*a")
    f:close()
    local function u(at, n)
        local v = 0
        for i = n, 1, -1 do v = v * 256 + s:byte(at + i - 1) end
        return v
    end
    T.eq(s:sub(1, 4) .. s:sub(9, 16), "RIFFWAVEfmt ", name .. " is a WAV")
    T.eq(s:sub(37, 40), "data", name .. " data chunk")
    local w = { size = #s, pcm = u(21, 2), channels = u(23, 2), rate = u(25, 4), bits = u(35, 2), n = u(41, 4) / 2 }
    function w.at(i)            -- sample i, 0-based
        local v = u(45 + i * 2, 2)
        return v >= 32768 and v - 65536 or v
    end
    return w
end

T.test("ambience files: every one the code names is there, mono, small, and nothing else is", function()
    local City = client().City
    local want, total = { ["LICENSE.md"] = true }, 0
    for _, p in pairs(City.AmbienceLoops) do want[p:match("^sound/petopia/(.+)$")] = "loop" end
    for _, l in ipairs({ City.BirdCalls, City.CrowCalls }) do
        for _, p in ipairs(l) do want[p:match("^petopia/(.+)$")] = "call" end
    end
    for name, kind in pairs(want) do
        if kind ~= true then
            local w = wav(name)
            T.eq(w.pcm, 1, name .. " PCM") T.eq(w.channels, 1, name .. " mono (a 3D sound must be)") T.eq(w.bits, 16, name .. " 16 bit")
            T.ok(w.rate == 22050 or w.rate == 44100, name .. " a rate Source plays")
            local s = w.n / w.rate
            if kind == "loop" then T.ok(s >= 6 and s <= 10, name .. " " .. s .. " s") else T.ok(s < 2, name .. " short") end
            total = total + w.size
        end
    end
    T.ok(total < 2.5e6, "all of them: " .. total)
    local p = io.popen('ls "' .. root .. '/sound/petopia"')
    for f in p:lines() do T.ok(want[f], f .. " is used") end
    p:close()
end)

T.test("ambience files: the loops have no seam, the calls start and end at nothing", function()
    local City = client().City
    for name, p in pairs(City.AmbienceLoops) do
        local w = wav(p:match("([^/]+)$"))
        -- the step over the loop's end against the steps of the second before it
        local big = 0
        for i = w.n - w.rate, w.n - 2 do big = math.max(big, math.abs(w.at(i + 1) - w.at(i))) end
        local step = math.abs(w.at(0) - w.at(w.n - 1))
        T.ok(step <= big, name .. ": step " .. step .. " over the end, " .. big .. " inside")
        -- and no dip or bump: the first and last 0.1 s are about as loud
        local a, b = 0, 0
        for i = 0, w.rate / 10 - 1 do a = a + w.at(i) ^ 2 b = b + w.at(w.n - 1 - i) ^ 2 end
        local r = math.sqrt(a / b)
        T.ok(r > 0.5 and r < 2, name .. " as loud on both sides: " .. r)
    end
    for _, l in ipairs({ City.BirdCalls, City.CrowCalls }) do
        for _, p in ipairs(l) do
            local w = wav(p:match("([^/]+)$"))
            T.ok(math.abs(w.at(0)) < 200 and math.abs(w.at(w.n - 1)) < 200, p .. " no click")
        end
    end
end)

-- gmad packs only file types it knows, and a .txt or .md under sound/ is not
-- one: it stops the whole upload unless addon.json's `ignore` keeps it out.
T.test("ambience files: what gmad would refuse under sound/ is on addon.json's ignore list", function()
    local f = assert(io.open(root .. "/addon.json", "rb"))
    local pats = {}
    for p in f:read("*a"):match('"ignore"%s*:%s*(%b[])'):gmatch('"([^"]+)"') do
        pats[#pats + 1] = "^" .. p:gsub("[%.%-%+%(%)]", "%%%0"):gsub("%*", ".*") .. "$"
    end
    f:close()
    local n = 0
    local p = io.popen('cd "' .. root .. '" && find sound -type f')
    for path in p:lines() do
        n = n + 1
        local skipped = false
        for _, pat in ipairs(pats) do if path:find(pat) then skipped = true end end
        local takes = path:find("%.wav$") or path:find("%.mp3$") or path:find("%.ogg$")
        T.ok(skipped or takes, path .. " can be packed or is left out")
        if takes then T.ok(not skipped, path .. " ships") end
    end
    p:close()
    T.ok(n >= 9, "files under sound/: " .. n)
end)
