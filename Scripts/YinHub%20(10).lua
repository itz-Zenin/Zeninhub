-- Yin Hub: Overview
-- Inf Range from "DH Z Inf Range" (message 2): Mouse.Hit is overridden to your own pinned position while the skill casts.
-- No Gravity / teleport code. Positioning is a near-instant tween straight up.

-- ===== CONFIG =====
local CONFIG = {
    Title = "Yin Hub: Overview",
    MenuKey = Enum.KeyCode.G,
    UiScale = 0.85,

    -- Climb: a tween of ClimbTime seconds straight up ClimbBy studs. Small ClimbTime = "instant".
    ClimbBy = 500,           -- your value
    ClimbTime = 0.15,        -- seconds, uncalibrated (the Tzuan clip shows a climb of about one second or less)
    ClimbHeight = nil,       -- absolute world Y; overrides ClimbBy when set

    -- Cycle timing, all uncalibrated.
    CastGap = 0.5,           -- seconds between different weapons' casts
    PostCastWait = 0.75,     -- seconds between the last cast and the reset
    EmptyGrace = 3,          -- seconds with zero other players before hop/reset
    RespawnSettle = 1,
    SkipTeammates = false,

    -- Auto Bounty
    AutoHop = true,          -- hop to a new server when nobody else is in this one
    ResumeDelay = 4,         -- seconds after joining before auto-resume
    ScriptFile = "YinHub.lua",          -- save this script in your executor workspace under this name to auto-resume after a hop
    SessionFile = "YinHub_session.json",
    SessionTimeout = 900,    -- seconds without activity before a new session starts
}

-- Weapons, cast once each per life in this order. Dragonheart's values come from message 2.
-- Electric Claw: key Z is yours; its cooldown attribute is unknown, so it uses a fixed `interval` (uncalibrated)
-- and assumes the tap cast. For exact timing, find its "...Cooldown" attribute on your Character in Dex.
local PROFILES = {
    { name = "Dragonheart", tool = "Dragonheart", key = Enum.KeyCode.Z,
      attribute = "ZSwordCooldown", lag = 0.75, castThreshold = 1.5 },
    { name = "Electric Claw", match = "electric", key = Enum.KeyCode.Z,
      attribute = nil, lag = 0, interval = 2 },
}

-- Optional overrides for values the script otherwise looks up itself. nil = use the runtime lookup.
local Hooks = {
    getBounty = nil, -- (): number?
    getLevel = nil,  -- (): number?
}

-- ===== SERVICES =====
if not game:IsLoaded() then game.Loaded:Wait() end
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualInputManager = game:GetService("VirtualInputManager")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local LocalizationService = game:GetService("LocalizationService")
local Stats = game:GetService("Stats")

-- ===== STATE =====
local genv = getgenv and getgenv() or _G
if genv.__YinRepro then genv.__YinRepro() end
while not Players.LocalPlayer do task.wait() end
local player = Players.LocalPlayer
local conns = {}
local running, hopping = false, false
local generation = 0
local notice, noticeUntil = "", 0
local aimUntil = 0
local casts, startedAt = 0, 0
local collideSaved, pinConn, float = {}, nil, nil
local phase = "Idle"
local aimSelf, aimReads = nil, 0
local Session = { start = os.time(), hops = 0, kills = 0, baseline = nil, resume = false, seen = os.time() }
local serverKills, serverBase = 0, nil
local regionCode, fps = nil, 60
local refreshUi

-- ===== SESSION (survives server hops when the executor has a filesystem) =====
local function fsReady()
    return type(readfile) == "function" and type(writefile) == "function" and type(isfile) == "function"
end
local function saveSession()
    if not fsReady() then return end
    Session.seen = os.time()
    pcall(writefile, CONFIG.SessionFile, HttpService:JSONEncode(Session))
end
local function loadSession()
    if not fsReady() or not isfile(CONFIG.SessionFile) then return end
    local ok, data = pcall(function() return HttpService:JSONDecode(readfile(CONFIG.SessionFile)) end)
    if ok and type(data) == "table" and type(data.start) == "number" and type(data.seen) == "number"
        and os.time() - data.seen <= CONFIG.SessionTimeout then
        Session.start = data.start
        Session.hops = tonumber(data.hops) or 0
        Session.kills = tonumber(data.kills) or 0
        Session.baseline = type(data.baseline) == "number" and data.baseline or nil
        Session.resume = data.resume == true
    end
end
loadSession()

-- ===== UTILITIES =====
local function notify(text)
    notice, noticeUntil = text, os.clock() + 3
end
local function connect(signal, fn)
    local conn = signal:Connect(function(...)
        local ok, err = pcall(fn, ...)
        if not ok then warn("[Yin Hub] " .. tostring(err)) end
    end)
    conns[#conns + 1] = conn
    return conn
end
local function myParts()
    local char = player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if hum and hrp and hum.Health > 0 then return char, hum, hrp end
end
local function findTool(name)
    local char, backpack = player.Character, player:FindFirstChildOfClass("Backpack")
    return char and char:FindFirstChild(name) or backpack and backpack:FindFirstChild(name)
end
local function profileTool(profile)
    if profile.tool then return findTool(profile.tool) end
    for _, container in ipairs({ player.Character, player:FindFirstChildOfClass("Backpack") }) do
        for _, child in ipairs(container and container:GetChildren() or {}) do
            if child:IsA("Tool") and child.Name:lower():find(profile.match, 1, true) then return child end
        end
    end
end
local function availableProfiles()
    local list = {}
    for _, profile in ipairs(PROFILES) do
        if profile.key and profileTool(profile) then list[#list + 1] = profile end
    end
    return list
end
local function equipTool(tool)
    local _, hum = myParts()
    if not hum or not tool then return false end
    if tool.Parent ~= player.Character then pcall(function() hum:EquipTool(tool) end) end
    return tool.Parent == player.Character
end
local function tapKey(key, hold)
    local ok = pcall(function()
        VirtualInputManager:SendKeyEvent(true, key, false, game)
        if hold then task.wait(hold) end
        VirtualInputManager:SendKeyEvent(false, key, false, game)
    end)
    if not ok and keypress and keyrelease then
        local code = string.byte(key.Name)
        keypress(code)
        task.wait(hold or 0.02)
        keyrelease(code)
    end
end
local function profileCooldown(profile)
    if profile.attribute then
        local char = player.Character
        local ends = char and char:GetAttribute(profile.attribute)
        return type(ends) == "number" and math.max(0, ends + (profile.lag or 0) - workspace:GetServerTimeNow()) or 0
    end
    return math.max(0, (profile.lastCast or 0) + (profile.interval or 1) - os.clock())
end

-- ===== BOUNTY / LEVEL (resolved at runtime from your own player data; "-" when not found) =====
local bountyValue, levelValue
local watched, lastBounty
local function scanValue(container, predicate)
    for _, child in ipairs(container and container:GetChildren() or {}) do
        if (child:IsA("IntValue") or child:IsA("NumberValue")) and predicate(child.Name:lower()) then return child end
    end
end
local function watchBounty(value)
    if watched == value then return end
    watched, lastBounty = value, value.Value
    serverBase = serverBase or value.Value
    Session.baseline = Session.baseline or value.Value
    connect(value.Changed, function(new)
        local delta = new - lastBounty
        lastBounty = new
        if delta > 0 and running then
            Session.kills += 1
            serverKills += 1
        end
    end)
end
local function readBounty()
    if type(Hooks.getBounty) == "function" then
        local ok, v = pcall(Hooks.getBounty)
        return ok and type(v) == "number" and v or nil
    end
    if not (bountyValue and bountyValue.Parent) then
        local isBounty = function(n) return n:find("bounty", 1, true) ~= nil end
        bountyValue = scanValue(player:FindFirstChild("leaderstats"), isBounty) or scanValue(player:FindFirstChild("Data"), isBounty)
    end
    if bountyValue then
        watchBounty(bountyValue)
        return bountyValue.Value
    end
end
local function readLevel()
    if type(Hooks.getLevel) == "function" then
        local ok, v = pcall(Hooks.getLevel)
        return ok and type(v) == "number" and v or nil
    end
    if not (levelValue and levelValue.Parent) then
        local isLevel = function(n) return n == "level" end
        levelValue = scanValue(player:FindFirstChild("Data"), isLevel) or scanValue(player:FindFirstChild("leaderstats"), isLevel)
    end
    return levelValue and levelValue.Value or nil
end

-- "Open" = every other player. It must not require a loaded character: far players
-- are not streamed to the client, and Inf Range never needs to see them.
local function countOpen()
    local count = 0
    for _, other in ipairs(Players:GetPlayers()) do
        if other ~= player
            and not (CONFIG.SkipTeammates and other.Team and player.Team and other.Team == player.Team) then
            count += 1
        end
    end
    return count
end

-- ===== AIM (Mouse.Hit override, from message 2) =====
local function hookMouse()
    if genv.__YinMouseHook then return end
    local module = require(ReplicatedStorage:WaitForChild("Mouse", 10))
    local lock = setreadonly or function() end
    local mt = (getrawmetatable or getmetatable)(module)
    if mt then lock(mt, false) else mt = {} setmetatable(module, mt) end
    local real = rawget(module, "Hit")
    local oldIndex, oldNewindex = mt.__index, mt.__newindex
    mt.__index = function(self, key)
        if key == "Hit" then
            local pos = genv.__YinAim and genv.__YinAim()
            if pos then return CFrame.new(pos) end
            if real ~= nil then return real end
        end
        if type(oldIndex) == "function" then return oldIndex(self, key) end
        return oldIndex and oldIndex[key]
    end
    mt.__newindex = function(self, key, value)
        if key == "Hit" and (real ~= nil or not oldNewindex) then real = value return end
        if type(oldNewindex) == "function" then return oldNewindex(self, key, value) end
        rawset(oldNewindex or self, key, value)
    end
    rawset(module, "Hit", nil)
    lock(mt, true)
    genv.__YinMouseHook = true
end
genv.__YinAim = function()
    if os.clock() >= aimUntil or not aimSelf then return nil end
    aimReads += 1
    return aimSelf
end

-- ===== PIN / NOCLIP (from message 2) =====
local function setNoclip(on)
    if on then
        local char = player.Character
        for _, part in ipairs(char and char:GetDescendants() or {}) do
            if part:IsA("BasePart") and part.CanCollide then
                collideSaved[part] = true
                part.CanCollide = false
            end
        end
    else
        for part in pairs(collideSaved) do part.CanCollide = true end
        table.clear(collideSaved)
    end
end
local function releasePin()
    if pinConn then pinConn:Disconnect() pinConn = nil end
    if float then float:Destroy() float = nil end
    setNoclip(false)
end
local function startPin(cf)
    local _, _, hrp = myParts()
    if not hrp then return end
    releasePin()
    float = Instance.new("BodyVelocity")
    float.MaxForce = Vector3.new(1e5, 1e5, 1e5)
    float.P = 1e4
    float.Velocity = Vector3.zero
    float.Parent = hrp
    pinConn = RunService.Heartbeat:Connect(function()
        local _, _, root = myParts()
        if not root then return end
        if root ~= hrp then releasePin() return end
        root.CFrame = cf
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        setNoclip(true)
    end)
end

local function stop()
    running = false
    generation += 1
    aimUntil, phase = 0, "Idle"
    releasePin()
    if refreshUi then refreshUi() end
end

-- ===== SERVER HOP =====
local function queueResume()
    local queue = (type(queue_on_teleport) == "function" and queue_on_teleport)
        or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)
    if type(queue) ~= "function" then notify("No queue_on_teleport: re-run after the hop") return end
    if type(isfile) ~= "function" or not isfile(CONFIG.ScriptFile) then
        notify("Save the script as " .. CONFIG.ScriptFile .. " to auto-resume")
        return
    end
    pcall(queue, string.format("loadstring(readfile(%q))()", CONFIG.ScriptFile))
end
-- Yields. Returns true when the teleport was requested.
local function hopServer()
    if hopping then return false end
    hopping = true
    local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100", game.PlaceId)
    local okGet, body = pcall(function() return game:HttpGet(url) end)
    local okJson, data = false, nil
    if okGet then okJson, data = pcall(HttpService.JSONDecode, HttpService, body) end
    if not okJson or type(data) ~= "table" or type(data.data) ~= "table" then
        notify("Server list failed")
        hopping = false
        return false
    end
    local choices = {}
    for _, server in ipairs(data.data) do
        if type(server) == "table" and server.id ~= game.JobId
            and type(server.playing) == "number" and type(server.maxPlayers) == "number"
            and server.playing < server.maxPlayers - 1 then
            choices[#choices + 1] = server.id
        end
    end
    if #choices == 0 then
        notify("No open server")
        hopping = false
        return false
    end
    Session.hops += 1
    Session.resume = running
    saveSession()
    queueResume()
    notify("Hopping")
    local okTp, errTp = pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, choices[math.random(#choices)], player)
    if not okTp then
        warn("[Yin Hub] " .. tostring(errTp))
        Session.hops = Session.hops - 1
        Session.resume = false
        saveSession()
        notify("Hop failed")
        hopping = false
        return false
    end
    stop()
    task.wait(10)
    hopping = false
    return true
end

-- ===== TWEEN CLIMB =====
-- Tweens straight up to targetY in ClimbTime seconds, then pins there and records the aim position (message 2's aimSelf).
local function climbTo(targetY, active)
    local _, _, hrp = myParts()
    if not hrp then return false end
    releasePin()
    local from = hrp.Position
    if from.Y < targetY then
        local goal = CFrame.new(from.X, targetY, from.Z) * (hrp.CFrame - hrp.CFrame.Position)
        float = Instance.new("BodyVelocity")
        float.MaxForce = Vector3.new(1e5, 1e5, 1e5)
        float.P = 1e4
        float.Velocity = Vector3.zero
        float.Parent = hrp
        pinConn = RunService.Heartbeat:Connect(function()
            local _, _, root = myParts()
            if not root then return end
            if root ~= hrp then releasePin() return end
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            setNoclip(true)
        end)
        local climb = TweenService:Create(hrp, TweenInfo.new(math.max(CONFIG.ClimbTime, 0.03), Enum.EasingStyle.Linear), { CFrame = goal })
        local done = false
        local doneConn = climb.Completed:Connect(function() done = true end)
        climb:Play()
        local deadline = os.clock() + CONFIG.ClimbTime + 3
        while active() and not done and os.clock() < deadline do
            local _, _, root = myParts()
            if not root or root ~= hrp then break end
            task.wait()
        end
        doneConn:Disconnect()
        if not done then
            climb:Cancel()
            releasePin()
            return false
        end
    end
    local _, _, root = myParts()
    if not root then releasePin() return false end
    aimSelf = root.Position
    startPin(CFrame.new(aimSelf))
    return true
end

-- ===== FARM =====
-- Casts every available weapon once at your pinned spot. Returns "cast", "empty", "dead" or "blocked".
local function attackPhase(active)
    local pending = availableProfiles()
    if #pending == 0 then
        stop()
        notify("No Dragonheart or Electric Claw")
        return "blocked"
    end
    if not pinConn then
        local _, _, root = myParts()
        if not root then return "dead" end
        aimSelf = root.Position
        startPin(CFrame.new(aimSelf))
    end
    local emptySince
    while active() do
        local char = myParts()
        if not char then return "dead" end
        openCount = countOpen()
        phase = string.format("Inf Range: attacking %d open", openCount)
        if openCount == 0 then
            emptySince = emptySince or os.clock()
            if os.clock() - emptySince >= CONFIG.EmptyGrace then return "empty" end
            task.wait(0.1)
        else
            emptySince = nil
            local profile = pending[1]
            local tool = profileTool(profile)
            if not tool then
                table.remove(pending, 1)
                if #pending == 0 then return "cast" end
            elseif profileCooldown(profile) > 0 then
                task.wait()
            else
                if tool.Parent ~= char then equipTool(tool) task.wait(0.15) end
                if not active() then return "dead" end
                aimUntil = os.clock() + 3
                tapKey(profile.key)
                local cast = false
                if profile.attribute then
                    local nextTap = os.clock() + 0.15
                    repeat
                        task.wait()
                        if profileCooldown(profile) > (profile.castThreshold or 1.5) then cast = true end
                    until cast or os.clock() >= nextTap
                else
                    task.wait(0.15) -- no cooldown signal known for this weapon: assume the tap cast
                    cast = true
                end
                if cast then
                    casts += 1
                    profile.lastCast = os.clock()
                    print(string.format("[Yin Hub] cast %d (%s) | aim reads %d", casts, profile.name, aimReads))
                    table.remove(pending, 1)
                    local hold = #pending == 0 and CONFIG.PostCastWait or CONFIG.CastGap
                    local began = os.clock()
                    while active() and os.clock() - began < hold do task.wait() end
                    if #pending == 0 then return "cast" end
                end
            end
        end
    end
    return "dead"
end

-- Respawn -> climb -> cast -> reset (or hop when nobody else is in the server), repeated until stopped.
local function farmCycle(myGeneration)
    local function active() return running and generation == myGeneration end
    while active() do
        phase = "Waiting for respawn"
        while active() and not (myParts() and #availableProfiles() > 0) do task.wait(0.25) end
        if not active() then return end
        task.wait(CONFIG.RespawnSettle)
        if CONFIG.AutoHop and countOpen() == 0 then
            phase = "No players, hopping"
            if hopServer() then return end
            task.wait(5)
        else
            local ready = false
            local _, _, spawnRoot = myParts()
            if spawnRoot and active() then
                phase = "Inf Range: climbing to Sea 2 height"
                ready = climbTo(CONFIG.ClimbHeight or (spawnRoot.Position.Y + CONFIG.ClimbBy), active)
            end
            local result = "dead"
            if ready and active() then result = attackPhase(active) end
            releasePin()
            if not active() or result == "blocked" then return end
            if result == "empty" and CONFIG.AutoHop then
                phase = "No players, hopping"
                if hopServer() then return end
            end
            local _, hum = myParts()
            if hum then
                phase = "Resetting"
                hum.Health = 0
            end
            local deadline = os.clock() + 8
            while active() and myParts() and os.clock() < deadline do task.wait(0.1) end
        end
    end
end

local function start()
    if not myParts() then notify("Spawn first") return end
    if #availableProfiles() == 0 then notify("No Dragonheart or Electric Claw") return end
    local ok, err = pcall(hookMouse)
    if not ok then
        notify("Executor not supported")
        warn("[Yin Hub] " .. tostring(err))
        return
    end
    casts, aimReads, startedAt = 0, 0, os.clock()
    running = true
    generation += 1
    local myGeneration = generation
    refreshUi()
    task.spawn(function()
        local okLoop, errLoop = pcall(farmCycle, myGeneration)
        if not okLoop then
            warn("[Yin Hub] " .. tostring(errLoop))
            notify("Error, see console")
        end
        if generation == myGeneration and running then stop() end
    end)
end

-- ===== FORMATTING =====
local function short(n)
    local a = math.abs(n)
    if a >= 1e9 then return string.format("%.2fB", n / 1e9) end
    if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
    if a >= 1e3 then return string.format("%.1fK", n / 1e3) end
    return tostring(math.floor(n))
end
local function signed(n)
    return (n >= 0 and "+" or "-") .. short(math.abs(n))
end
local function commas(n)
    local reversed = tostring(math.floor(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (reversed:gsub("^,", ""))
end
local function formatTime(seconds)
    return string.format("%02d:%02d:%02d", seconds // 3600, (seconds % 3600) // 60, seconds % 60)
end

-- ===== GUI (black / white) =====
local INK = Color3.fromRGB(8, 8, 8)
local CARD = Color3.fromRGB(22, 22, 22)
local TEXT = Color3.fromRGB(255, 255, 255)
local DIM = Color3.fromRGB(140, 140, 140)
local LINE = Color3.fromRGB(48, 48, 48)
local EASE = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local F_REG, F_MED, F_BOLD = Enum.Font.BuilderSans, Enum.Font.BuilderSansMedium, Enum.Font.BuilderSansBold
local RIGHT, CENTER = Enum.TextXAlignment.Right, Enum.TextXAlignment.Center

local function make(class, parent, props)
    local inst = Instance.new(class)
    for key, value in pairs(props) do inst[key] = value end
    inst.Parent = parent
    return inst
end
local function tween(inst, goal) TweenService:Create(inst, EASE, goal):Play() end
local function round(inst, radius) make("UICorner", inst, { CornerRadius = UDim.new(0, radius) }) end
local function outline(inst, color)
    return make("UIStroke", inst, { Color = color, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
end
local function text(parent, x, y, w, h, size, font, color, str, align)
    return make("TextLabel", parent, {
        Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), BackgroundTransparency = 1,
        Font = font, TextSize = size, TextColor3 = color, Text = str,
        TextXAlignment = align or Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
    })
end

local gui = Instance.new("ScreenGui")
gui.Name = "YinHub"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function() gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
if not gui.Parent then gui.Parent = player:WaitForChild("PlayerGui") end

local panel = make("Frame", gui, {
    Size = UDim2.fromOffset(360, 372), Position = UDim2.new(0, 16, 0.12, 0),
    BackgroundColor3 = INK, BackgroundTransparency = 0.02, BorderSizePixel = 0, Active = true,
})
round(panel, 16)
outline(panel, LINE)

-- Header
local header = make("TextButton", panel, { Size = UDim2.new(1, 0, 0, 56), BackgroundTransparency = 1, Text = "", AutoButtonColor = false })
text(header, 20, 10, 190, 26, 19, F_BOLD, TEXT, CONFIG.Title)
local subtitle = text(header, 20, 36, 190, 14, 11, F_REG, DIM, "Session & player")

local pill = make("Frame", panel, {
    Position = UDim2.fromOffset(214, 16), Size = UDim2.fromOffset(76, 24), BackgroundColor3 = CARD, BorderSizePixel = 0,
})
round(pill, 12)
local pillDot = make("Frame", pill, { Position = UDim2.fromOffset(10, 8), Size = UDim2.fromOffset(8, 8), BackgroundColor3 = DIM, BorderSizePixel = 0 })
round(pillDot, 4)
local pillText = text(pill, 24, 4, 48, 16, 12, F_MED, TEXT, "Idle")

local minimizeBtn = make("TextButton", panel, {
    Position = UDim2.fromOffset(294, 16), Size = UDim2.fromOffset(24, 24), BackgroundTransparency = 1, Text = "–",
    Font = F_MED, TextSize = 18, TextColor3 = DIM, ZIndex = 2,
})
local closeBtn = make("TextButton", panel, {
    Position = UDim2.fromOffset(322, 16), Size = UDim2.fromOffset(24, 24), BackgroundTransparency = 1, Text = "×",
    Font = F_MED, TextSize = 20, TextColor3 = DIM, ZIndex = 2,
})

local page = make("Frame", panel, { Position = UDim2.fromOffset(0, 62), Size = UDim2.fromOffset(360, 306), BackgroundTransparency = 1 })

-- Profile card
local profileCard = make("Frame", page, { Position = UDim2.fromOffset(14, 0), Size = UDim2.fromOffset(332, 62), BackgroundColor3 = CARD, BorderSizePixel = 0 })
round(profileCard, 12)
local avatar = make("ImageLabel", profileCard, {
    Position = UDim2.fromOffset(12, 9), Size = UDim2.fromOffset(44, 44), BackgroundColor3 = LINE, BorderSizePixel = 0, Image = "",
})
round(avatar, 22)
outline(avatar, TEXT)
local nameLabel = text(profileCard, 66, 10, 150, 20, 16, F_BOLD, TEXT, player.DisplayName)
local subLabel = text(profileCard, 66, 32, 150, 16, 12, F_REG, DIM, "@" .. player.Name)
text(profileCard, 212, 8, 108, 12, 10, F_MED, DIM, "BOUNTY", RIGHT)
local bountyBig = text(profileCard, 192, 22, 128, 28, 22, F_BOLD, TEXT, "-", RIGHT)

-- Stat strip
local strip = make("Frame", page, { Position = UDim2.fromOffset(14, 70), Size = UDim2.fromOffset(332, 58), BackgroundColor3 = CARD, BorderSizePixel = 0 })
round(strip, 12)
local stripValues = {}
for i, caption in ipairs({ "Bounty earned", "Kills", "Server hops", "Session time" }) do
    local x = (i - 1) * 83
    stripValues[i] = text(strip, x, 8, 83, 24, 18, F_BOLD, TEXT, "-", CENTER)
    text(strip, x, 33, 83, 14, 10, F_REG, DIM, caption, CENTER)
end

-- Cards
local function card(x, title)
    local f = make("Frame", page, { Position = UDim2.fromOffset(x, 136), Size = UDim2.fromOffset(162, 112), BackgroundColor3 = CARD, BorderSizePixel = 0 })
    round(f, 12)
    text(f, 12, 9, 140, 12, 10, F_MED, DIM, title)
    return f
end
local function row(parent, index, caption)
    local y = 28 + (index - 1) * 20
    text(parent, 12, y, 78, 16, 12, F_REG, DIM, caption)
    return text(parent, 82, y, 68, 16, 12, F_MED, TEXT, "-", RIGHT)
end
local serverCard = card(14, "THIS SERVER")
local netCard = card(184, "CONNECTION")
local sKills, sBounty, sTeam, sRegion = row(serverCard, 1, "Kills"), row(serverCard, 2, "Bounty"), row(serverCard, 3, "Team"), row(serverCard, 4, "Region")
local nPing, nLoss, nFps, nOpen = row(netCard, 1, "Ping"), row(netCard, 2, "Packet loss"), row(netCard, 3, "FPS"), row(netCard, 4, "Open players")

-- The only control
local farmBtn = make("TextButton", page, {
    Position = UDim2.fromOffset(14, 258), Size = UDim2.fromOffset(332, 40), AutoButtonColor = false,
    BackgroundColor3 = CARD, BorderSizePixel = 0, Font = F_BOLD, TextSize = 15, TextColor3 = TEXT, Text = "Auto Bounty: OFF",
})
round(farmBtn, 12)
outline(farmBtn, LINE)
connect(farmBtn.Activated, function()
    if running then stop() else start() end
end)

-- Minimized icon
local icon = make("TextButton", gui, {
    Size = UDim2.fromOffset(52, 52), BackgroundColor3 = INK, BackgroundTransparency = 0.02, BorderSizePixel = 0,
    AutoButtonColor = false, Text = "", Visible = false,
})
round(icon, 16)
outline(icon, LINE)
local iconMark = make("Frame", icon, {
    AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(20, 20),
    BackgroundColor3 = TEXT, BorderSizePixel = 0, Rotation = 45,
})
round(iconMark, 5)

local panelScale = make("UIScale", panel, { Scale = CONFIG.UiScale })
local iconScale = make("UIScale", icon, { Scale = 1 })
local function setMinimized(minimized)
    local from, to = minimized and panel or icon, minimized and icon or panel
    local scale, rest = minimized and iconScale or panelScale, minimized and 1 or CONFIG.UiScale
    to.Position = from.Position
    from.Visible, to.Visible = false, true
    scale.Scale = rest * 0.85
    tween(scale, { Scale = rest })
end
connect(minimizeBtn.Activated, function() setMinimized(true) end)
connect(closeBtn.Activated, function() if genv.__YinRepro then genv.__YinRepro() end end)

function refreshUi()
    farmBtn.Text = "Auto Bounty: " .. (running and "ON" or "OFF")
    tween(farmBtn, { BackgroundColor3 = running and TEXT or CARD, TextColor3 = running and INK or TEXT })
    tween(pillDot, { BackgroundColor3 = running and TEXT or DIM })
    pillText.Text = running and "Active" or "Idle"
end

-- Avatar and region load once, off the main thread.
task.spawn(function()
    local ok, content = pcall(Players.GetUserThumbnailAsync, Players, player.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
    if ok and avatar.Parent then avatar.Image = content end
end)
task.spawn(function()
    local ok, code = pcall(LocalizationService.GetCountryRegionForPlayerAsync, LocalizationService, player)
    if ok and type(code) == "string" then regionCode = code end
end)

local function pingMs()
    local ok, value = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
    return ok and type(value) == "number" and value or nil
end

local lastUi, lastSave = 0, os.clock()
connect(RunService.RenderStepped, function(dt)
    if dt > 0 then fps = fps * 0.9 + (1 / dt) * 0.1 end
end)
connect(RunService.Heartbeat, function()
    if os.clock() - lastUi < 0.1 then return end
    lastUi = os.clock()

    local line = running and phase or nil
    if os.clock() < noticeUntil then line = notice end
    subtitle.Text = line or "Session & player"

    local bounty = readBounty()
    local lvl = readLevel()
    subLabel.Text = (lvl and ("Lv. " .. commas(lvl) .. "  ") or "") .. "@" .. player.Name
    bountyBig.Text = bounty and short(bounty) or "-"
    stripValues[1].Text = (bounty and Session.baseline) and signed(bounty - Session.baseline) or "-"
    stripValues[2].Text = bounty and tostring(Session.kills) or "-"
    stripValues[3].Text = tostring(Session.hops)
    stripValues[4].Text = formatTime(math.max(0, os.time() - Session.start))

    sKills.Text = bounty and ("+" .. serverKills) or "-"
    sBounty.Text = (bounty and serverBase) and signed(bounty - serverBase) or "-"
    sTeam.Text = player.Team and player.Team.Name or "None"
    sRegion.Text = regionCode or "-"

    local ping = pingMs()
    nPing.Text = ping and string.format("%d ms", math.floor(ping)) or "-"
    nLoss.Text = "-"
    nFps.Text = tostring(math.floor(fps + 0.5))
    nOpen.Text = tostring(countOpen())

    if os.clock() - lastSave > 15 then
        lastSave = os.clock()
        saveSession()
    end
end)

local function isPress(input)
    return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end
local function dragOrClick(handle, targetFrame, onClick)
    local dragStart, startPos, dragged = nil, nil, false
    connect(handle.InputBegan, function(input)
        if isPress(input) then dragStart, startPos, dragged = input.Position, targetFrame.Position, false end
    end)
    connect(UserInputService.InputChanged, function(input)
        if not dragStart then return end
        if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then return end
        local delta = input.Position - dragStart
        if delta.Magnitude > 6 then dragged = true end
        if dragged then
            targetFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    connect(UserInputService.InputEnded, function(input)
        if isPress(input) then dragStart = nil end
    end)
    connect(handle.Activated, function()
        if dragged then dragged = false return end
        onClick()
    end)
end
dragOrClick(header, panel, function() end)
dragOrClick(icon, icon, function() setMinimized(false) end)
connect(UserInputService.InputBegan, function(input, typing)
    if not typing and input.KeyCode == CONFIG.MenuKey then setMinimized(panel.Visible) end
end)

-- ===== INIT =====
genv.__YinRepro = function()
    saveSession()
    stop()
    for _, conn in ipairs(conns) do conn:Disconnect() end
    gui:Destroy()
    genv.__YinRepro, genv.__YinAim = nil, nil
end
refreshUi()

-- Auto-resume after a hop
if Session.resume then
    Session.resume = false
    saveSession()
    task.spawn(function()
        task.wait(CONFIG.ResumeDelay)
        local deadline = os.clock() + 30
        while os.clock() < deadline and not (myParts() and #availableProfiles() > 0) do task.wait(0.5) end
        if not running then start() end
    end)
end
print(string.format("[Yin Hub] loaded | menu: %s", CONFIG.MenuKey.Name))
