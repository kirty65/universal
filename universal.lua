--[[
    universal.lua — ESP + Aimbot in one script for gui-library (iOS 26 liquid glass UI).
    No game-specific offsets: reads live players / NPCs, Humanoids and the active
    Camera, so it works across most Roblox places (PvP, prop hide-and-seek, NPC hunt).

    Load:
        loadstring(game:HttpGet("https://raw.githubusercontent.com/kirty65/universal/main/universal.lua"))()

    Requires gui-library (fetched below from its own repo, never modified):
        https://raw.githubusercontent.com/kirty65/gui-library/main/gui_library.lua

    Tabs: ESP and Aimbot in one window (plus the built-in Settings tab).

    ESP: body-part-only box (tools / accessories / slap handles excluded), prop /
    hide-and-seek detection always on (name, attributes, tags, child values,
    bounded depth-3 scan), automatic NPC tracking (live Humanoid + tagged prop
    forms), auto reset (1 s refresh, CharacterAdded/Removing, manual Reset ESP),
    full team signature check, FPS cap, dirty-checked Drawing setters.

    Aimbot: FOV or Distance targeting, Head / Body / HumanoidRootPart part
    picker, Camera CFrame (BindToRenderStep after game camera) or Mouse move,
    frame-rate independent smoothing, team check, NPC targets, optional wall
    check raycast, FOV circle.
]]

local REPO = "https://raw.githubusercontent.com/kirty65/gui-library/main/"
local Library = loadstring(game:HttpGet(REPO .. "gui_library.lua"))()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

-- Config mirrored from the UI ------------------------------------------------------------------------------------------
local Cfg = {
    -- ESP
    EspEnabled = false,
    EspTeamCheck = true,
    EspBox = true,
    EspHealth = true,
    EspName = true,
    EspDistance = true,
    EspTracer = false,
    EspAutoReset = true,
    EspMaxDistance = 1000,
    EspHealthColor = false,
    EspTeamColor = false,
    EspUpdateFPS = 60,
    -- Aimbot
    AimEnabled = false,
    AimActivation = "Hold key",       -- "Hold key" | "Toggle key" | "Always"
    AimTeamCheck = true,
    AimTargetNPCs = true,
    AimWallCheck = false,
    AimShowFOV = true,
    AimTargetMode = "FOV",            -- "FOV" | "Distance"
    AimTargetPart = "Head",           -- "Head" | "Body" | "HumanoidRootPart"
    AimFOV = 160,
    AimMaxDistance = 500,
    AimSmoothness = 8,
    AimMethod = "Camera CFrame",      -- "Camera CFrame" | "Mouse move"
}

local WHITE = Color3.fromRGB(255, 255, 255)
local PROP_COLOR = Color3.fromRGB(255, 159, 10)
local NPC_COLOR = Color3.fromRGB(190, 120, 255)
local NPC_PROP_COLOR = Color3.fromRGB(255, 92, 141)

local AUTO_REFRESH = 1            -- seconds between automatic rig/humanoid re-resolve
local PROP_SCAN_INTERVAL = 2      -- seconds between prop scans per player
local NPC_SCAN_INTERVAL = 2       -- seconds between NPC scans
local PROP_SCAN_NODES = 450       -- instance budget per prop scan
local NPC_SCAN_BUDGET = 500       -- instance budget per NPC scan
local MAX_NPCS = 36               -- nearest NPC targets tracked for ESP
local MAX_AIM_NPCS = 24           -- nearest Humanoid NPCs considered by aimbot
local TEAM_REFRESH = 0.5

local holdingKey = false
local toggledOn = false
local hardReset -- forward declaration; assigned after ESP renderer helpers

-- Body part whitelist (R6 + R15). Direct children of the Character only, so
-- Tool handles, accessories and effect parts are excluded by construction.
local BODY_NAMES = {
    Head = true,
    Torso = true,
    ["Left Arm"] = true,
    ["Right Arm"] = true,
    ["Left Leg"] = true,
    ["Right Leg"] = true,
    UpperTorso = true,
    LowerTorso = true,
    LeftUpperArm = true,
    LeftLowerArm = true,
    LeftHand = true,
    RightUpperArm = true,
    RightLowerArm = true,
    RightHand = true,
    LeftUpperLeg = true,
    LeftLowerLeg = true,
    LeftFoot = true,
    RightUpperLeg = true,
    RightLowerLeg = true,
    RightFoot = true,
}

-- UI -------------------------------------------------------------------------------------------------------------------
local Window = Library:CreateWindow({
    Title = "Universal",
    Author = "ESP + Aimbot · any game",
    Icon = "◎",
    Footer = "RightShift hides menu · RightControl ESP · MB2 aim",
    Size = UDim2.fromOffset(760, 560),
    AutoShow = true,
})

-- ESP tab --------------------------------------------------------------------------------------------------------------
local EspTab = Window:AddTab("ESP")
local EspMain = EspTab:AddGroupbox({ Name = "ESP", Side = "Left" })
local EspVisuals = EspTab:AddGroupbox({ Name = "Visuals", Side = "Right" })
local EspFraming = EspTab:AddGroupbox({ Name = "Framing", Side = "Right" })

local espEnabledToggle
espEnabledToggle = EspMain:AddToggle("ESP_Enabled", { Text = "Enable ESP", Default = false })
espEnabledToggle:OnChanged(function(v) Cfg.EspEnabled = v == true end)

espEnabledToggle:AddKeyPicker("ESP_Key", { Default = "RightControl", Mode = "Toggle" }):OnClick(function(state)
    espEnabledToggle:SetValue(state == true)
end)

EspMain:AddToggle("ESP_TeamCheck", { Text = "Team check", Default = true }):OnChanged(function(v) Cfg.EspTeamCheck = v == true end)
EspMain:AddToggle("ESP_Box", { Text = "Box", Default = true }):OnChanged(function(v) Cfg.EspBox = v == true end)
EspMain:AddToggle("ESP_Health", { Text = "Health bar", Default = true }):OnChanged(function(v) Cfg.EspHealth = v == true end)
EspMain:AddToggle("ESP_Name", { Text = "Name", Default = true }):OnChanged(function(v) Cfg.EspName = v == true end)
EspMain:AddToggle("ESP_Distance", { Text = "Distance", Default = true }):OnChanged(function(v) Cfg.EspDistance = v == true end)
EspMain:AddToggle("ESP_Tracer", { Text = "Tracer", Default = false }):OnChanged(function(v) Cfg.EspTracer = v == true end)
EspMain:AddToggle("ESP_AutoReset", { Text = "Auto reset", Default = true }):OnChanged(function(v) Cfg.EspAutoReset = v == true end)

EspVisuals:AddToggle("ESP_HealthColor", { Text = "Health colouring", Default = false }):OnChanged(function(v) Cfg.EspHealthColor = v == true end)
EspVisuals:AddToggle("ESP_TeamColor", { Text = "Team colouring", Default = false }):OnChanged(function(v) Cfg.EspTeamColor = v == true end)

EspFraming:AddSlider("ESP_MaxDistance", { Text = "Max distance", Default = 1000, Min = 50, Max = 5000, Rounding = 0, Suffix = " studs" })
    :OnChanged(function(v) Cfg.EspMaxDistance = tonumber(v) or 1000 end)
EspFraming:AddDropdown("ESP_FPS", { Text = "Update rate", Values = { "30 FPS", "60 FPS", "120 FPS" }, Default = "60 FPS" })
    :OnChanged(function(v)
        local n = tonumber(tostring(v):match("%d+")) or 60
        Cfg.EspUpdateFPS = math.clamp(n, 10, 240)
    end)
EspFraming:AddButton({ Text = "Reset ESP", Func = function()
    if hardReset then hardReset() end
end })

-- Aimbot tab -----------------------------------------------------------------------------------------------------------
local AimTab = Window:AddTab("Aimbot")
local AimMain = AimTab:AddGroupbox({ Name = "Aimbot", Side = "Left" })
local AimTarget = AimTab:AddGroupbox({ Name = "Target", Side = "Right" })
local AimExtras = AimTab:AddGroupbox({ Name = "Aim", Side = "Right" })

local aimEnabledToggle = AimMain:AddToggle("Aim_Enabled", { Text = "Enable aimbot", Default = false })
aimEnabledToggle:OnChanged(function(v) Cfg.AimEnabled = v == true end)

local aimKeyPicker = aimEnabledToggle:AddKeyPicker("Aim_Key", { Default = "MB2", Mode = "Hold" })

AimMain:AddDropdown("Aim_Activation", {
    Text = "Activation",
    Values = { "Hold key", "Toggle key", "Always" },
    Default = "Hold key",
}):OnChanged(function(v)
    Cfg.AimActivation = tostring(v)
    holdingKey = false
    toggledOn = false
end)
AimMain:AddToggle("Aim_TeamCheck", { Text = "Team check", Default = true }):OnChanged(function(v) Cfg.AimTeamCheck = v == true end)
AimMain:AddToggle("Aim_NPCs", { Text = "Target NPCs", Default = true }):OnChanged(function(v) Cfg.AimTargetNPCs = v == true end)
AimMain:AddToggle("Aim_WallCheck", { Text = "Wall check", Default = false }):OnChanged(function(v) Cfg.AimWallCheck = v == true end)
AimMain:AddToggle("Aim_FOVCircle", { Text = "Show FOV circle", Default = true }):OnChanged(function(v) Cfg.AimShowFOV = v == true end)

AimTarget:AddDropdown("Aim_TargetMode", {
    Text = "Target mode",
    Values = { "FOV", "Distance" },
    Default = "FOV",
}):OnChanged(function(v) Cfg.AimTargetMode = tostring(v) end)
AimTarget:AddDropdown("Aim_TargetPart", {
    Text = "Target part",
    Values = { "Head", "Body", "HumanoidRootPart" },
    Default = "Head",
}):OnChanged(function(v) Cfg.AimTargetPart = tostring(v) end)
AimTarget:AddSlider("Aim_FOV", { Text = "FOV radius", Default = 160, Min = 10, Max = 800, Rounding = 0, Suffix = " px" })
    :OnChanged(function(v) Cfg.AimFOV = tonumber(v) or 160 end)
AimTarget:AddSlider("Aim_MaxDistance", { Text = "Max distance", Default = 500, Min = 10, Max = 3000, Rounding = 0, Suffix = " studs" })
    :OnChanged(function(v) Cfg.AimMaxDistance = tonumber(v) or 500 end)

AimExtras:AddDropdown("Aim_Method", {
    Text = "Aim method",
    Values = { "Camera CFrame", "Mouse move" },
    Default = "Camera CFrame",
}):OnChanged(function(v)
    Cfg.AimMethod = tostring(v)
    if Cfg.AimMethod == "Mouse move" and not mousemoverel then
        Library:Notify({ Title = "Aimbot", Description = "mousemoverel not found in this executor. Camera CFrame still works." })
    end
end)
AimExtras:AddSlider("Aim_Smooth", { Text = "Smoothness", Default = 8, Min = 1, Max = 100, Rounding = 0 })
    :OnChanged(function(v) Cfg.AimSmoothness = tonumber(v) or 8 end)

-- Renderer backends ----------------------------------------------------------------------------------------------------
-- Every setter is dirty-checked: Drawing property writes cross into C++ and are
-- the main source of lag when called 60x/sec per player, so they only fire when
-- the rounded value actually changed.
local DRAW_FONT = 2 -- Gotham-ish UI font

local function createDrawingRenderer()
    local box = Drawing.new("Square")
    box.Thickness = 1.4
    box.Filled = false
    box.Color = Color3.fromRGB(255, 255, 255)
    box.Transparency = 1
    box.Visible = false

    local healthBg = Drawing.new("Square")
    healthBg.Thickness = 0
    healthBg.Filled = true
    healthBg.Color = Color3.fromRGB(0, 0, 0)
    healthBg.Transparency = 0.45
    healthBg.Visible = false

    local healthFill = Drawing.new("Square")
    healthFill.Thickness = 0
    healthFill.Filled = true
    healthFill.Color = Color3.fromRGB(52, 199, 89)
    healthFill.Transparency = 1
    healthFill.Visible = false

    local nameText = Drawing.new("Text")
    nameText.Size = 14
    nameText.Font = DRAW_FONT
    nameText.Center = true
    nameText.Outline = true
    nameText.OutlineColor = Color3.fromRGB(0, 0, 0)
    nameText.Color = Color3.fromRGB(255, 255, 255)
    nameText.Transparency = 1
    nameText.Visible = false

    local distText = Drawing.new("Text")
    distText.Size = 13
    distText.Font = DRAW_FONT
    distText.Center = true
    distText.Outline = true
    distText.OutlineColor = Color3.fromRGB(0, 0, 0)
    distText.Color = Color3.fromRGB(255, 255, 255)
    distText.Transparency = 1
    distText.Visible = false

    local tracer = Drawing.new("Line")
    tracer.Thickness = 1.4
    tracer.Color = Color3.fromRGB(255, 255, 255)
    tracer.Transparency = 1
    tracer.Visible = false

    local bx, by, bw, bh, bvis, bcol
    local hx, hy, hh, hcol, hvis, hbgx, hbgy, hbgh
    local ntext, nx, ny, ncol, nvis
    local dtext, dx, dy, dcol, dvis
    local tfx, tfy, ttx, tty, tcol, tvis

    return {
        kind = "drawing",
        setBox = function(color, x, y, w, h, visible)
            if not visible then
                if bvis ~= false then box.Visible = false bvis = false end
                return
            end
            if bvis ~= true then box.Visible = true bvis = true end
            if x ~= bx or y ~= by then
                box.Position = Vector2.new(x, y)
                bx, by = x, y
            end
            if w ~= bw or h ~= bh then
                box.Size = Vector2.new(w, h)
                bw, bh = w, h
            end
            if color ~= bcol then
                box.Color = color
                bcol = color
            end
        end,
        setHealth = function(color, x, y, w, h, frac, visible)
            if not visible then
                if hvis ~= false then
                    healthBg.Visible = false
                    healthFill.Visible = false
                    hvis = false
                end
                return
            end
            if hvis ~= true then
                healthBg.Visible = true
                healthFill.Visible = true
                hvis = true
            end
            if x ~= hbgx or y ~= hbgy or h ~= hbgh then
                healthBg.Position = Vector2.new(x, y)
                healthBg.Size = Vector2.new(w, h)
                hbgx, hbgy, hbgh = x, y, h
            end
            local fy = y + h * (1 - frac)
            local fh = math.max(1, h * frac)
            if x ~= hx or fy ~= hy or fh ~= hh then
                healthFill.Position = Vector2.new(x, fy)
                healthFill.Size = Vector2.new(w, fh)
                hx, hy, hh = x, fy, fh
            end
            if color ~= hcol then
                healthFill.Color = color
                hcol = color
            end
        end,
        setName = function(text, x, y, color, visible)
            if not visible then
                if nvis ~= false then nameText.Visible = false nvis = false end
                return
            end
            if nvis ~= true then nameText.Visible = true nvis = true end
            if text ~= ntext then
                nameText.Text = text
                ntext = text
            end
            if x ~= nx or y ~= ny then
                nameText.Position = Vector2.new(x, y)
                nx, ny = x, y
            end
            if color ~= ncol then
                nameText.Color = color
                ncol = color
            end
        end,
        setDistance = function(text, x, y, color, visible)
            if not visible then
                if dvis ~= false then distText.Visible = false dvis = false end
                return
            end
            if dvis ~= true then distText.Visible = true dvis = true end
            if text ~= dtext then
                distText.Text = text
                dtext = text
            end
            if x ~= dx or y ~= dy then
                distText.Position = Vector2.new(x, y)
                dx, dy = x, y
            end
            if color ~= dcol then
                distText.Color = color
                dcol = color
            end
        end,
        setTracer = function(from, to, color, visible)
            if not visible then
                if tvis ~= false then tracer.Visible = false tvis = false end
                return
            end
            if tvis ~= true then tracer.Visible = true tvis = true end
            if from.X ~= tfx or from.Y ~= tfy then
                tracer.From = from
                tfx, tfy = from.X, from.Y
            end
            if to.X ~= ttx or to.Y ~= tty then
                tracer.To = to
                ttx, tty = to.X, to.Y
            end
            if color ~= tcol then
                tracer.Color = color
                tcol = color
            end
        end,
        destroy = function()
            box:Remove()
            healthBg:Remove()
            healthFill:Remove()
            nameText:Remove()
            distText:Remove()
            tracer:Remove()
        end,
    }
end

local frameGui
local function getFrameGui()
    if frameGui and frameGui.Parent then return frameGui end
    frameGui = Instance.new("ScreenGui")
    frameGui.Name = "Library_ESP_Fallback"
    frameGui.IgnoreGuiInset = true
    frameGui.ResetOnSpawn = false
    frameGui.DisplayOrder = 999
    local ok = false
    if gethui then
        ok = pcall(function() frameGui.Parent = gethui() end)
    end
    if not ok or not frameGui.Parent then
        local ok2 = pcall(function() frameGui.Parent = LocalPlayer:WaitForChild("PlayerGui", 5) end)
        if not ok2 or not frameGui.Parent then
            frameGui.Parent = LocalPlayer:FindFirstChild("PlayerGui")
        end
    end
    return frameGui
end

local function createFrameRenderer()
    local parent = getFrameGui()

    local boxFrame = Instance.new("Frame")
    boxFrame.AnchorPoint = Vector2.new(0, 0)
    boxFrame.BackgroundTransparency = 1
    boxFrame.BorderSizePixel = 0
    boxFrame.Visible = false
    boxFrame.Parent = parent
    local boxStroke = Instance.new("UIStroke")
    boxStroke.Thickness = 1.4
    boxStroke.Color = Color3.fromRGB(255, 255, 255)
    boxStroke.Parent = boxFrame

    local healthBg = Instance.new("Frame")
    healthBg.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
    healthBg.BackgroundTransparency = 0.45
    healthBg.BorderSizePixel = 0
    healthBg.Visible = false
    healthBg.Parent = parent

    local healthFill = Instance.new("Frame")
    healthFill.BackgroundColor3 = Color3.fromRGB(52, 199, 89)
    healthFill.BorderSizePixel = 0
    healthFill.Visible = false
    healthFill.Parent = parent

    local function makeLabel()
        local t = Instance.new("TextLabel")
        t.BackgroundTransparency = 1
        t.BorderSizePixel = 0
        t.Font = Enum.Font.GothamBold
        t.TextSize = 13
        t.TextColor3 = Color3.fromRGB(255, 255, 255)
        t.TextStrokeTransparency = 0
        t.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
        t.Visible = false
        t.Parent = parent
        return t
    end
    local nameLabel = makeLabel()
    nameLabel.Size = UDim2.fromOffset(200, 16)
    nameLabel.TextXAlignment = Enum.TextXAlignment.Center
    local distLabel = makeLabel()
    distLabel.Size = UDim2.fromOffset(120, 16)
    distLabel.TextSize = 12
    distLabel.TextXAlignment = Enum.TextXAlignment.Center

    local tracer = Instance.new("Frame")
    tracer.AnchorPoint = Vector2.new(0.5, 0.5)
    tracer.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    tracer.BorderSizePixel = 0
    tracer.Visible = false
    tracer.ZIndex = 1
    tracer.Parent = parent

    local bx, by, bw, bh, bvis, bcol
    local hx, hy, hh, hfrac, hcol, hvis
    local ntext, nx, ny, ncol, nvis
    local dtext, dx, dy, dcol, dvis
    local tpx, tpy, tlen, trot, tcol, tvis

    local function setVis(frame, current, desired)
        if current ~= desired then
            frame.Visible = desired
            return desired
        end
        return current
    end

    return {
        kind = "frame",
        setBox = function(color, x, y, w, h, visible)
            if not visible then
                bvis = setVis(boxFrame, bvis, false)
                return
            end
            bvis = setVis(boxFrame, bvis, true)
            if x ~= bx or y ~= by then
                boxFrame.Position = UDim2.fromOffset(x, y)
                bx, by = x, y
            end
            if w ~= bw or h ~= bh then
                boxFrame.Size = UDim2.fromOffset(w, h)
                bw, bh = w, h
            end
            if color ~= bcol then
                boxStroke.Color = color
                bcol = color
            end
        end,
        setHealth = function(color, x, y, w, h, frac, visible)
            if not visible then
                if hvis ~= false then
                    healthBg.Visible = false
                    healthFill.Visible = false
                    hvis = false
                end
                return
            end
            if hvis ~= true then
                healthBg.Visible = true
                healthFill.Visible = true
                hvis = true
            end
            if x ~= hx or y ~= hy or h ~= hh then
                healthBg.Position = UDim2.fromOffset(x, y)
                healthBg.Size = UDim2.fromOffset(w, h)
                hx, hy, hh = x, y, h
            end
            if color ~= hcol then
                healthFill.BackgroundColor3 = color
                hcol = color
            end
            if x ~= hx or y ~= hy or frac ~= hfrac then
                local fy = math.floor(y + h * (1 - frac))
                local fh = math.max(1, math.floor(h * frac))
                healthFill.Position = UDim2.fromOffset(x, fy)
                healthFill.Size = UDim2.fromOffset(w, fh)
                hfrac = frac
            end
        end,
        setName = function(text, x, y, color, visible)
            if not visible then
                nvis = setVis(nameLabel, nvis, false)
                return
            end
            nvis = setVis(nameLabel, nvis, true)
            if text ~= ntext then
                nameLabel.Text = text
                ntext = text
            end
            local px, py = math.floor(x - 100), math.floor(y)
            if px ~= nx or py ~= ny then
                nameLabel.Position = UDim2.fromOffset(px, py)
                nx, ny = px, py
            end
            if color ~= ncol then
                nameLabel.TextColor3 = color
                ncol = color
            end
        end,
        setDistance = function(text, x, y, color, visible)
            if not visible then
                dvis = setVis(distLabel, dvis, false)
                return
            end
            dvis = setVis(distLabel, dvis, true)
            if text ~= dtext then
                distLabel.Text = text
                dtext = text
            end
            local px, py = math.floor(x - 60), math.floor(y)
            if px ~= dx or py ~= dy then
                distLabel.Position = UDim2.fromOffset(px, py)
                dx, dy = px, py
            end
            if color ~= dcol then
                distLabel.TextColor3 = color
                dcol = color
            end
        end,
        setTracer = function(from, to, color, visible)
            if not visible then
                tvis = setVis(tracer, tvis, false)
                return
            end
            local dx2, dy2 = to.X - from.X, to.Y - from.Y
            local len = math.sqrt(dx2 * dx2 + dy2 * dy2)
            if len < 1 then
                tvis = setVis(tracer, tvis, false)
                return
            end
            tvis = setVis(tracer, tvis, true)
            local px = math.floor((from.X + to.X) * 0.5)
            local py = math.floor((from.Y + to.Y) * 0.5)
            local rot = math.deg(math.atan2(dy2, dx2))
            if px ~= tpx or py ~= tpy then
                tracer.Position = UDim2.fromOffset(px, py)
                tpx, tpy = px, py
            end
            if len ~= tlen or rot ~= trot then
                tracer.Size = UDim2.fromOffset(math.floor(len), 2)
                tracer.Rotation = rot
                tlen, trot = len, rot
            end
            if color ~= tcol then
                tracer.BackgroundColor3 = color
                tcol = color
            end
        end,
        destroy = function()
            boxFrame:Destroy()
            healthBg:Destroy()
            healthFill:Destroy()
            nameLabel:Destroy()
            distLabel:Destroy()
            tracer:Destroy()
        end,
    }
end

local rendererKind = nil
local function createRenderer()
    if rendererKind == "frame" then return createFrameRenderer() end
    if rendererKind == "drawing" then return createDrawingRenderer() end
    if Drawing and Drawing.new then
        local ok, r = pcall(createDrawingRenderer)
        if ok and r then
            rendererKind = "drawing"
            return r
        end
    end
    rendererKind = "frame"
    return createFrameRenderer()
end

-- Team check (shared by ESP and Aimbot) --------------------------------------------------------------------------------
-- Team signature = (source key, value). Supports Player.Team, team-like
-- attributes on the Player or Character, team Value objects directly under the
-- Player/Character (or inside one folder such as leaderstats), and a non-default
-- Player.TeamColor. Cached per player for half a second.
local TEAM_ATTRS = {
    "Team", "TeamId", "TeamName", "TeamColor", "TeamColorName",
    "Side", "Faction", "Allegiance",
}
local TEAM_VALUE_NAMES = {
    Team = true, TeamId = true, TeamName = true, TeamColor = true,
    TeamColorName = true, Side = true, Faction = true, Allegiance = true,
}
local DEFAULT_TEAM_COLORS = { ["White"] = true, ["Medium stone grey"] = true }

local function readValueObj(obj)
    local ok, v = pcall(function() return obj.Value end)
    if ok then return v end
    return nil
end

local function scanTeamValues(root)
    if not root then return nil, nil end
    local checked = 0
    for _, c in ipairs(root:GetChildren()) do
        checked += 1
        if checked > 30 then break end
        if c:IsA("ValueBase") and TEAM_VALUE_NAMES[c.Name] then
            local v = readValueObj(c)
            if v ~= nil and v ~= false then return c.Name, v end
        elseif c:IsA("Folder") or c:IsA("Configuration") then
            local n = 0
            for _, cc in ipairs(c:GetChildren()) do
                n += 1
                if n > 30 then break end
                if cc:IsA("ValueBase") and TEAM_VALUE_NAMES[cc.Name] then
                    local v = readValueObj(cc)
                    if v ~= nil and v ~= false then return cc.Name, v end
                end
            end
        end
    end
    return nil, nil
end

local function readTeam(plr, char)
    local team = plr.Team
    if team ~= nil then
        return "Team", team
    end
    for _, a in ipairs(TEAM_ATTRS) do
        local v = plr:GetAttribute(a)
        if v ~= nil and v ~= false then return "Attr:" .. a, v end
    end
    if char then
        for _, a in ipairs(TEAM_ATTRS) do
            local v = char:GetAttribute(a)
            if v ~= nil and v ~= false then return "Attr:" .. a, v end
        end
    end
    local k, v = scanTeamValues(plr)
    if k then return "Val:" .. k, v end
    if char then
        k, v = scanTeamValues(char)
        if k then return "Val:" .. k, v end
    end
    local tc = plr.TeamColor
    if tc ~= nil and not DEFAULT_TEAM_COLORS[tc.Name] then
        return "TeamColor", tc
    end
    return nil, nil
end

local function isSameTeam(k1, v1, k2, v2)
    if k1 == nil or k2 == nil then return false end
    return k1 == k2 and v1 == v2
end

local teamCache = {}
local function getPlayerTeam(plr, now)
    local c = teamCache[plr]
    if c and now < c.at then return c.k, c.v end
    local k, v = readTeam(plr, plr.Character)
    teamCache[plr] = { at = now + TEAM_REFRESH, k = k, v = v }
    return k, v
end

local lpTeamAt, lpTeamKey, lpTeamVal, lpTeamObj = 0, nil, nil, nil
local function getLocalTeam(now)
    local curTeam = LocalPlayer.Team
    if now >= lpTeamAt or curTeam ~= lpTeamObj then
        lpTeamAt = now + TEAM_REFRESH
        lpTeamObj = curTeam
        lpTeamKey, lpTeamVal = readTeam(LocalPlayer, LocalPlayer.Character)
    end
    return lpTeamKey, lpTeamVal
end

local function areTeammates(plr, now)
    local k, v = getPlayerTeam(plr, now)
    local lk, lv = getLocalTeam(now)
    return isSameTeam(k, v, lk, lv)
end

-- Per-target state -----------------------------------------------------------------------------------------------------
local states = {}       -- [Player] = ESP state
local npcStates = {}    -- [Instance] = ESP state
local charConns = {}    -- [Player] = { connections }
local ZERO2 = Vector2.new()

local function newState()
    return {
        r = createRenderer(),
        drawn = false,
        color = WHITE,
        refreshAt = 0,
        partsCheckAt = 0,
        scanAt = 0,
    }
end

local function hideAll(st)
    if st.drawn and st.r then
        local r = st.r
        r.setBox(st.color, 0, 0, 0, 0, false)
        r.setHealth(st.color, 0, 0, 0, 0, 1, false)
        r.setName("", 0, 0, st.color, false)
        r.setDistance("", 0, 0, st.color, false)
        r.setTracer(ZERO2, ZERO2, st.color, false)
        st.drawn = false
    end
end

local function destroyState(st)
    if st and st.r then
        pcall(st.r.destroy)
        st.r = nil
    end
end

local function clearCaches(st)
    st.char = nil
    st.hum = nil
    st.parts = nil
    st.root = nil
    st.rigFallback = false
    st.isProp = false
    st.prop = nil
    st.propSize = nil
    st.propPivot = nil
    st.propCenterLocal = nil
    st.refreshAt = 0
    st.partsCheckAt = 0
    st.scanAt = 0
    st.humCheckAt = 0
    st.propRefreshAt = 0
    st.distInt = nil
    st.distStr = nil
end

local function healthColor(frac)
    return Color3.fromRGB(math.floor(255 * (1 - frac)), math.floor(200 * frac) + 55, 60)
end

-- Player lifecycle / auto reset ----------------------------------------------------------------------------------------
local function resetPlayerState(plr)
    local st = states[plr]
    if st then
        hideAll(st)
        clearCaches(st)
    end
end

local function bindPlayer(plr)
    if plr == LocalPlayer then return end
    local old = charConns[plr]
    if old then
        for _, c in ipairs(old) do
            pcall(function() c:Disconnect() end)
        end
    end
    local list = {}
    table.insert(list, plr.CharacterAdded:Connect(function()
        if Cfg.EspAutoReset then resetPlayerState(plr) end
    end))
    table.insert(list, plr.CharacterRemoving:Connect(function()
        if Cfg.EspAutoReset then resetPlayerState(plr) end
    end))
    charConns[plr] = list
end

local function removePlayer(plr)
    local st = states[plr]
    if st then
        destroyState(st)
        states[plr] = nil
    end
    local list = charConns[plr]
    if list then
        for _, c in ipairs(list) do
            pcall(function() c:Disconnect() end)
        end
        charConns[plr] = nil
    end
end

-- NPC scan (shared by ESP markers and Aimbot targets) ------------------------------------------------------------------
-- Humanoid NPC models and prop-form NPCs tagged / attributed as NPC. Bounded
-- BFS, nearest MAX_NPCS kept for each list, dropped ESP states pruned.
local NPC_ATTRS = { "NPC", "IsNPC", "AI", "IsAI", "Hunter", "Seeker" }
local NPC_TAGS = { NPC = true, AI = true, Hunter = true, Seeker = true, Hider = true, Monster = true }

local function matchesNPC(inst)
    for _, attr in ipairs(NPC_ATTRS) do
        local v = inst:GetAttribute(attr)
        if v ~= nil and v ~= false then return true end
    end
    local ok, tags = pcall(inst.GetTags, inst)
    if ok and tags then
        for _, t in ipairs(tags) do
            if NPC_TAGS[t] then return true end
        end
    end
    return false
end

local npcHumanoids = {} -- nearest Humanoid NPC models (array)
local npcProps = {}     -- nearest prop-form NPC instances (array)
local npcScanAt = 0

local function refreshNpcTargets(origin)
    local chars = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then chars[p.Character] = true end
    end
    local queue = {}
    local head, tail = 1, 0
    for _, c in ipairs(Workspace:GetChildren()) do
        tail += 1
        queue[tail] = c
    end
    local humanoids, props = {}, {}
    local visited = 0
    while head <= tail and visited < NPC_SCAN_BUDGET do
        local inst = queue[head]
        head += 1
        visited += 1
        if inst.Parent ~= nil and not chars[inst] then
            local matched = false
            if inst:IsA("Model") then
                if inst:FindFirstChildOfClass("Humanoid") then
                    matched = true
                    local ok, pivot = pcall(function() return inst:GetPivot().Position end)
                    if ok and pivot then
                        humanoids[#humanoids + 1] = { inst = inst, d = (pivot - origin).Magnitude }
                    end
                elseif matchesNPC(inst) then
                    matched = true
                    local ok, pivot = pcall(function() return inst:GetPivot().Position end)
                    if ok and pivot then
                        props[#props + 1] = { inst = inst, d = (pivot - origin).Magnitude }
                    end
                end
            elseif inst:IsA("BasePart") and matchesNPC(inst) then
                matched = true
                props[#props + 1] = { inst = inst, d = (inst.Position - origin).Magnitude }
            end
            if not matched and (inst:IsA("Folder") or inst:IsA("Model")) then
                local n = 0
                for _, c in ipairs(inst:GetChildren()) do
                    if not chars[c] and (c:IsA("Folder") or c:IsA("Model") or c:IsA("BasePart")) then
                        n += 1
                        if n > 120 then break end
                        tail += 1
                        queue[tail] = c
                    end
                end
            end
        end
    end
    table.sort(humanoids, function(a, b) return a.d < b.d end)
    table.sort(props, function(a, b) return a.d < b.d end)

    local humList, propList = {}, {}
    local newHum, newProp = {}, {}
    local humCount = math.min(#humanoids, MAX_NPCS)
    for i = 1, humCount do
        local inst = humanoids[i].inst
        humList[i] = inst
        newHum[inst] = true
    end
    local propCount = math.min(#props, MAX_NPCS)
    for i = 1, propCount do
        local inst = props[i].inst
        propList[i] = inst
        newProp[inst] = true
    end

    for inst, st in pairs(npcStates) do
        if not newHum[inst] and not newProp[inst] then
            hideAll(st)
            destroyState(st)
            npcStates[inst] = nil
        end
    end
    npcHumanoids = humList
    npcProps = propList
end

local function ensureNpcScan(now, origin)
    if now >= npcScanAt then
        npcScanAt = now + NPC_SCAN_INTERVAL
        refreshNpcTargets(origin)
    end
end

-- ESP: prop detection / rig resolution ---------------------------------------------------------------------------------
local PLAYER_ATTRS = {
    "Player", "UserId", "Owner", "OwnerId", "Character", "Plr",
    "PlayerName", "PlayerUserId", "MorphedPlayer", "PropOwner",
}
local PLAYER_VALUE_NAMES = {
    Player = true, Owner = true, UserId = true, OwnerId = true,
    Character = true, Plr = true,
}

local function valueMatches(v, plr, uid)
    if v == nil then return false end
    if v == plr then return true end
    local s = tostring(v)
    return s == uid or s == plr.Name or s == plr.DisplayName
end

local function matchesPlayer(inst, plr, uid)
    for _, attr in ipairs(PLAYER_ATTRS) do
        if valueMatches(inst:GetAttribute(attr), plr, uid) then return true end
    end
    local n = inst.Name
    if n == plr.Name or n == plr.DisplayName or n == uid then return true end
    local okTags, tags = pcall(inst.GetTags, inst)
    if okTags and tags then
        for _, t in ipairs(tags) do
            if valueMatches(t, plr, uid) then return true end
        end
    end
    local checked = 0
    for _, c in ipairs(inst:GetChildren()) do
        checked += 1
        if checked > 12 then break end
        if c:IsA("ValueBase") and PLAYER_VALUE_NAMES[c.Name] then
            local okv, v = pcall(function() return c.Value end)
            if okv and valueMatches(v, plr, uid) then return true end
        end
    end
    return false
end

-- Bounded depth-3 BFS for a morphed prop linked to the player.
local function scanProp(plr)
    local uid = tostring(plr.UserId)
    local skip = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then skip[p.Character] = true end
    end
    local queue, depths = {}, {}
    local head, tail = 1, 0
    for _, m in ipairs(Workspace:GetChildren()) do
        tail += 1
        queue[tail] = m
        depths[tail] = 1
    end
    local visited = 0
    local ok, found = pcall(function()
        while head <= tail and visited < PROP_SCAN_NODES do
            local inst = queue[head]
            local d = depths[head]
            head += 1
            visited += 1
            if inst.Parent ~= nil and not skip[inst] then
                if (inst:IsA("Model") or inst:IsA("BasePart")) and matchesPlayer(inst, plr, uid) then
                    return inst
                end
                if d < 3 and (inst:IsA("Folder") or inst:IsA("Model")) then
                    local n = 0
                    for _, c in ipairs(inst:GetChildren()) do
                        if not skip[c] and (c:IsA("Folder") or c:IsA("Model") or c:IsA("BasePart")) then
                            n += 1
                            if n > 100 then break end
                            tail += 1
                            queue[tail] = c
                            depths[tail] = d + 1
                        end
                    end
                end
            end
        end
        return nil
    end)
    if ok then return found end
    return nil
end

local function propBounds(prop, st)
    -- Returns model centre position + half extents. The centre is the real
    -- bounding-box centre offset from the pivot part, so the box frames the
    -- whole morph model instead of sitting on one limb, and follows rotation.
    if prop:IsA("BasePart") then
        return prop.Position, prop.Size * 0.5
    end
    local pivot = prop.PrimaryPart or prop:FindFirstChildWhichIsA("BasePart")
    if not pivot then return nil end
    if st.propSize == nil or st.propPivot ~= pivot then
        local ok, cf, size = pcall(prop.GetBoundingBox, prop)
        st.propPivot = pivot
        if ok and cf and size then
            st.propSize = size
            st.propCenterLocal = pivot.CFrame:PointToObjectSpace(cf.Position)
        else
            st.propSize = Vector3.new(4, 4, 4)
            st.propCenterLocal = Vector3.zero
        end
    end
    return pivot.CFrame:PointToWorldSpace(st.propCenterLocal), st.propSize * 0.5
end

local function isExcludedPart(part)
    return part:FindFirstAncestorWhichIsA("Tool") ~= nil
        or part:FindFirstAncestorWhichIsA("Accoutrement") ~= nil
end

-- Direct BasePart children whose name is in BODY_NAMES; wrapped rigs get a
-- bounded descendant scan that skips Tools and Accessories.
local function resolveBody(char)
    local parts = {}
    local root = nil
    for _, d in ipairs(char:GetChildren()) do
        if d:IsA("BasePart") then
            if BODY_NAMES[d.Name] then
                table.insert(parts, d)
            elseif d.Name == "HumanoidRootPart" then
                root = d
            end
        end
    end
    if #parts == 0 then
        local n, seen = 0, 0
        for _, d in ipairs(char:GetDescendants()) do
            n += 1
            if n > 800 then break end
            if d:IsA("BasePart") and BODY_NAMES[d.Name] and not isExcludedPart(d) then
                table.insert(parts, d)
                seen += 1
                if seen >= 40 then break end
            end
        end
    end
    if not root then root = char.PrimaryPart end
    return parts, root or parts[1]
end

-- Fallback for custom rigs with non-standard part names: every BasePart in the
-- model except Tools and Accessories. Capped so huge morphs cannot stall a frame.
local function fallbackParts(char)
    local parts = {}
    local n = 0
    for _, d in ipairs(char:GetDescendants()) do
        n += 1
        if n > 800 then break end
        if d:IsA("BasePart") and not isExcludedPart(d) then
            table.insert(parts, d)
            if #parts >= 48 then break end
        end
    end
    return parts
end

local function resolveRig(model)
    local named, root = resolveBody(model)
    if #named >= 2 then
        return named, root, false
    end
    local all = fallbackParts(model)
    if #all >= 1 then
        return all, root or all[1], true
    end
    if #named == 1 then
        return named, root or named[1], true
    end
    return named, root, false
end

local function refreshRig(st, model)
    st.char = model
    st.hum = model:FindFirstChildOfClass("Humanoid")
    local parts, root, fallback = resolveRig(model)
    st.parts = parts
    st.root = root
    st.rigFallback = fallback
    st.refreshAt = os.clock() + AUTO_REFRESH
    st.partsCheckAt = st.refreshAt
    st.humCheckAt = st.refreshAt
end

-- World AABB from a cached part list.
local function partsAABB(parts)
    if not parts or #parts == 0 then return nil end
    local minX, minY, minZ = math.huge, math.huge, math.huge
    local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
    for i = 1, #parts do
        local p = parts[i]
        if p.Parent == nil then return nil end
        local pos = p.Position
        local half = p.Size * 0.5
        local x0, x1 = pos.X - half.X, pos.X + half.X
        local y0, y1 = pos.Y - half.Y, pos.Y + half.Y
        local z0, z1 = pos.Z - half.Z, pos.Z + half.Z
        if x0 < minX then minX = x0 end
        if x1 > maxX then maxX = x1 end
        if y0 < minY then minY = y0 end
        if y1 > maxY then maxY = y1 end
        if z0 < minZ then minZ = z0 end
        if z1 > maxZ then maxZ = z1 end
    end
    return minX, minY, minZ, maxX, maxY, maxZ
end

-- ESP drawing / target processing --------------------------------------------------------------------------------------
local function drawState(st, env, root, minX, minY, minZ, maxX, maxY, maxZ, color, label, frac, showHealthBar)
    local rootPos = root.Position
    local dx, dy, dz = rootPos.X - env.camPos.X, rootPos.Y - env.camPos.Y, rootPos.Z - env.camPos.Z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    local drawn = false

    if dist <= env.maxDist then
        local camCF, cam, vp = env.camCF, env.cam, env.vp
        local okProj = true
        local sMinX, sMinY, sMaxX, sMaxY = math.huge, math.huge, -math.huge, -math.huge
        -- 8 AABB corners -> project
        for ix = 0, 1 do
            local x = ix == 0 and minX or maxX
            for iy = 0, 1 do
                local y = iy == 0 and minY or maxY
                for iz = 0, 1 do
                    local z = iz == 0 and minZ or maxZ
                    local world = Vector3.new(x, y, z)
                    local rel = camCF:PointToObjectSpace(world)
                    if rel.Z >= 0 then
                        okProj = false
                        break
                    end
                    local sp = cam:WorldToViewportPoint(world)
                    if sp.X < sMinX then sMinX = sp.X end
                    if sp.Y < sMinY then sMinY = sp.Y end
                    if sp.X > sMaxX then sMaxX = sp.X end
                    if sp.Y > sMaxY then sMaxY = sp.Y end
                end
                if not okProj then break end
            end
            if not okProj then break end
        end

        local w, h = sMaxX - sMinX, sMaxY - sMinY
        if okProj and w > 1 and h > 1 then
            local bx = math.floor(sMinX + 0.5)
            local by = math.floor(sMinY + 0.5)
            local bw = math.max(1, math.floor(w + 0.5))
            local bh = math.max(1, math.floor(h + 0.5))
            if bx < vp.X and bx + bw > 0 and by < vp.Y and by + bh > 0 then
                st.color = color
                local r = st.r
                local cx = bx + math.floor(bw * 0.5)

                if env.showBox then
                    r.setBox(color, bx, by, bw, bh, true)
                else
                    r.setBox(color, 0, 0, 0, 0, false)
                end

                if env.showHealth and showHealthBar then
                    r.setHealth(healthColor(frac), bx - 6, by, 3, bh, frac, true)
                else
                    r.setHealth(color, 0, 0, 0, 0, 1, false)
                end

                if env.showName then
                    r.setName(label, cx, by - 18, color, true)
                else
                    r.setName("", 0, 0, color, false)
                end

                if env.showDist then
                    local studs = math.floor(dist + 0.5)
                    if st.distInt ~= studs then
                        st.distInt = studs
                        st.distStr = studs .. " studs"
                    end
                    r.setDistance(st.distStr, cx, by + bh + 3, color, true)
                else
                    r.setDistance("", 0, 0, color, false)
                end

                if env.showTracer then
                    r.setTracer(Vector2.new(vp.X * 0.5, vp.Y), Vector2.new(cx, by + bh), color, true)
                else
                    r.setTracer(ZERO2, ZERO2, color, false)
                end

                st.drawn = true
                drawn = true
            end
        end
    end

    if not drawn and st.drawn then
        hideAll(st)
    end
end

local function processPlayer(plr, env)
    local st = states[plr]
    if not st then
        st = newState()
        states[plr] = st
    end

    if env.teamCheck and areTeammates(plr, env.now) then
        hideAll(st)
        return
    end

    local char = plr.Character
    if st.char ~= char then
        hideAll(st)
        clearCaches(st)
        if char then refreshRig(st, char) end
    end
    if not char then
        hideAll(st)
        return
    end

    -- Auto reset tick: refresh cached Humanoid and rig once per second.
    if Cfg.EspAutoReset and env.now >= st.refreshAt then
        refreshRig(st, char)
    end
    local hum = st.hum
    if hum and hum.Parent ~= char then
        hum = char:FindFirstChildOfClass("Humanoid")
        st.hum = hum
        st.parts = nil
        st.refreshAt = 0
    end
    if not hum and env.now >= (st.humCheckAt or 0) then
        st.humCheckAt = env.now + AUTO_REFRESH
        hum = char:FindFirstChildOfClass("Humanoid")
        if hum then
            st.hum = hum
            local parts, root, fallback = resolveRig(char)
            st.parts, st.root, st.rigFallback = parts, root, fallback
        end
    end

    if hum and hum.Health > 0 then
        -- Live rig: body parts only, tools/accessories excluded.
        st.prop = nil
        st.propSize = nil
        st.propPivot = nil
        st.propCenterLocal = nil
        if not Cfg.EspAutoReset and (not st.parts or #st.parts == 0 or st.parts[1].Parent == nil) then
            if env.now >= (st.partsCheckAt or 0) then
                st.partsCheckAt = env.now + AUTO_REFRESH
                local parts, root, fallback = resolveRig(char)
                st.parts, st.root, st.rigFallback = parts, root, fallback
            end
        end
        local a, b, c, d, e, f = partsAABB(st.parts)
        if not a then
            hideAll(st)
            return
        end
        local root = st.root
        if not root or root.Parent == nil then
            root = st.parts[1]
            st.root = root
        end
        local frac = math.clamp(hum.Health / math.max(1, hum.MaxHealth), 0, 1)
        local isProp = st.rigFallback == true
        st.isProp = isProp
        local color
        if isProp then
            color = PROP_COLOR
        elseif env.teamColorOn and plr.Team and plr.Team.TeamColor then
            color = plr.Team.TeamColor.Color
        elseif env.healthColorOn then
            color = healthColor(frac)
        else
            color = WHITE
        end
        local label = plr.DisplayName .. (isProp and " [prop]" or "")
        drawState(st, env, root, a, b, c, d, e, f, color, label, frac, not isProp)
        return
    end

    if hum then
        -- Dead Humanoid: never box the corpse.
        hideAll(st)
        return
    end

    -- Morphed prop / no Humanoid. Rescan on an interval so a prop pool reusing
    -- models cannot leave a stale box behind; fall back to the character model
    -- itself when no linked prop is found.
    st.isProp = true
    local prop = st.prop
    if prop and prop.Parent == nil then
        prop = nil
        st.prop = nil
    end
    if env.now >= (st.scanAt or 0) then
        st.scanAt = env.now + PROP_SCAN_INTERVAL
        local scanned = scanProp(plr)
        if scanned then
            if scanned ~= prop then
                st.propSize = nil
                st.propPivot = nil
                st.propCenterLocal = nil
            end
            prop = scanned
            st.prop = scanned
        elseif prop and prop ~= char then
            prop = nil
            st.prop = nil
        end
    end
    if not prop then
        if char:IsA("Model") and char:FindFirstChildWhichIsA("BasePart") then
            prop = char
        else
            hideAll(st)
            return
        end
    end
    if not prop or prop.Parent == nil then
        hideAll(st)
        return
    end
    if Cfg.EspAutoReset and env.now >= (st.propRefreshAt or 0) then
        -- Refresh morph bounds once a second so scale / shape changes follow.
        st.propRefreshAt = env.now + AUTO_REFRESH
        st.propSize = nil
    end
    local pos, half = propBounds(prop, st)
    if not pos or not half then
        hideAll(st)
        return
    end
    local root = (prop:IsA("BasePart") and prop) or prop.PrimaryPart or prop:FindFirstChildWhichIsA("BasePart")
    if not root then
        hideAll(st)
        return
    end
    st.root = root
    drawState(st, env, root,
        pos.X - half.X, pos.Y - half.Y, pos.Z - half.Z,
        pos.X + half.X, pos.Y + half.Y, pos.Z + half.Z,
        PROP_COLOR, plr.DisplayName .. " [prop]", 1, false)
end

local function processNPC(inst, env)
    if inst.Parent == nil then
        local st = npcStates[inst]
        if st then
            hideAll(st)
            destroyState(st)
            npcStates[inst] = nil
        end
        return
    end

    local st = npcStates[inst]
    if not st then
        st = newState()
        st.char = inst
        st.hum = inst:FindFirstChildOfClass("Humanoid")
        st.refreshAt = 0
        npcStates[inst] = st
    end

    local hum = st.hum
    if hum and hum.Parent ~= inst then
        st.hum = inst:FindFirstChildOfClass("Humanoid")
        hum = st.hum
        st.parts = nil
        st.refreshAt = 0
    end

    if Cfg.EspAutoReset and env.now >= st.refreshAt then
        st.refreshAt = env.now + AUTO_REFRESH
        if inst:IsA("Model") then
            local h = inst:FindFirstChildOfClass("Humanoid")
            if h ~= st.hum then
                st.hum = h
                st.parts = nil
                st.root = nil
            end
            hum = st.hum
            if hum then
                local parts, root, fallback = resolveRig(inst)
                st.parts, st.root, st.rigFallback = parts, root, fallback
            end
        end
    elseif not hum and inst:IsA("Model") and env.now >= (st.humCheckAt or 0) then
        st.humCheckAt = env.now + AUTO_REFRESH
        hum = inst:FindFirstChildOfClass("Humanoid")
        if hum then
            st.hum = hum
            local parts, root, fallback = resolveRig(inst)
            st.parts, st.root, st.rigFallback = parts, root, fallback
        end
    end

    if hum and hum.Health > 0 then
        if not Cfg.EspAutoReset and (not st.parts or #st.parts == 0 or st.parts[1].Parent == nil) then
            if env.now >= (st.partsCheckAt or 0) then
                st.partsCheckAt = env.now + AUTO_REFRESH
                local parts, root, fallback = resolveRig(inst)
                st.parts, st.root, st.rigFallback = parts, root, fallback
            end
        end
        local a, b, c, d, e, f = partsAABB(st.parts)
        if not a then
            hideAll(st)
            return
        end
        local root = st.root
        if not root or root.Parent == nil then
            root = st.parts[1]
            st.root = root
        end
        local frac = math.clamp(hum.Health / math.max(1, hum.MaxHealth), 0, 1)
        drawState(st, env, root, a, b, c, d, e, f, NPC_COLOR, inst.Name .. " [npc]", frac, true)
        return
    end

    if hum then
        hideAll(st)
        return
    end

    -- Prop-form NPC: tagged / attributed model or part without a Humanoid.
    if Cfg.EspAutoReset and env.now >= (st.propRefreshAt or 0) then
        st.propRefreshAt = env.now + AUTO_REFRESH
        st.propSize = nil
    end
    local pos, half = propBounds(inst, st)
    if not pos or not half then
        hideAll(st)
        return
    end
    local root = (inst:IsA("BasePart") and inst) or inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
    if not root then
        hideAll(st)
        return
    end
    st.root = root
    st.isProp = true
    drawState(st, env, root,
        pos.X - half.X, pos.Y - half.Y, pos.Z - half.Z,
        pos.X + half.X, pos.Y + half.Y, pos.Z + half.Z,
        NPC_PROP_COLOR, inst.Name .. " [npc prop]", 1, false)
end

-- ESP main loop --------------------------------------------------------------------------------------------------------
local espFrame = 0
local cleared = true
local espLastTick = 0

local function espRender()
    local now = os.clock()
    local interval = 1 / math.max(10, Cfg.EspUpdateFPS)
    if now - espLastTick < interval - 0.0005 and not (not Cfg.EspEnabled or Library.Unloaded) then
        return
    end
    espLastTick = now

    local cam = Workspace.CurrentCamera
    if not cam then return end

    if not Cfg.EspEnabled or Library.Unloaded then
        if not cleared then
            for _, st in pairs(states) do hideAll(st) end
            for _, st in pairs(npcStates) do hideAll(st) end
            cleared = true
        end
        return
    end
    cleared = false

    -- Auto reset: if the fallback ScreenGui was destroyed, rebuild renderers.
    if rendererKind == "frame" and frameGui ~= nil and frameGui.Parent == nil then
        hardReset()
    end

    espFrame += 1
    local vp = cam.ViewportSize
    local camCF = cam.CFrame
    local env = {
        now = now,
        cam = cam,
        camCF = camCF,
        camPos = camCF.Position,
        vp = vp,
        maxDist = Cfg.EspMaxDistance,
        teamCheck = Cfg.EspTeamCheck,
        showBox = Cfg.EspBox,
        showHealth = Cfg.EspHealth,
        showName = Cfg.EspName,
        showDist = Cfg.EspDistance,
        showTracer = Cfg.EspTracer,
        healthColorOn = Cfg.EspHealthColor,
        teamColorOn = Cfg.EspTeamColor,
    }

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr.UserId ~= LocalPlayer.UserId then
            processPlayer(plr, env)
        end
    end

    ensureNpcScan(now, env.camPos)
    for i = 1, #npcHumanoids do
        processNPC(npcHumanoids[i], env)
    end
    for i = 1, #npcProps do
        processNPC(npcProps[i], env)
    end
end

hardReset = function()
    for plr, st in pairs(states) do
        destroyState(st)
        states[plr] = nil
    end
    for inst, st in pairs(npcStates) do
        destroyState(st)
        npcStates[inst] = nil
    end
    npcHumanoids = {}
    npcProps = {}
    npcScanAt = 0
    if frameGui and not frameGui.Parent then
        frameGui = nil
    end
    cleared = true
end

-- Aimbot ---------------------------------------------------------------------------------------------------------------
local function bindKeyName()
    local v = aimKeyPicker.Value
    if typeof(v) == "EnumItem" then return v.Name end
    return v
end

local function inputMatchesKey(input, key)
    if not key or key == "None" then return false end
    if key == "MB1" then
        return input.UserInputType == Enum.UserInputType.MouseButton1
    elseif key == "MB2" then
        return input.UserInputType == Enum.UserInputType.MouseButton2
    end
    return input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode.Name == key
end

aimKeyPicker:OnChanged(function()
    holdingKey = false
    toggledOn = false
end)

local function isActive()
    if not Cfg.AimEnabled or Library.Unloaded then return false end
    local act = Cfg.AimActivation
    if act == "Always" then return true end
    if act == "Toggle key" then return toggledOn end
    return holdingKey
end

local BODY_ORDER = { "UpperTorso", "Torso", "LowerTorso" }

local function resolveAimPart(model, mode)
    if mode == "Head" then
        local head = model:FindFirstChild("Head") or model:FindFirstChild("Head", true)
        if head and head:IsA("BasePart") then return head end
    elseif mode == "Body" then
        for _, n in ipairs(BODY_ORDER) do
            local p = model:FindFirstChild(n) or model:FindFirstChild(n, true)
            if p and p:IsA("BasePart") then return p end
        end
    end
    local root = model:FindFirstChild("HumanoidRootPart")
    if root and root:IsA("BasePart") then return root end
    local prim = model.PrimaryPart
    if prim and prim.Parent ~= nil then return prim end
    return model:FindFirstChildWhichIsA("BasePart")
end

local function findTarget(cam, now)
    local camCF = cam.CFrame
    local camPos = camCF.Position
    local vp = cam.ViewportSize
    local cx, cy = vp.X * 0.5, vp.Y * 0.5
    local fov = Cfg.AimFOV
    local maxDist = Cfg.AimMaxDistance
    local wantPart = Cfg.AimTargetPart
    local modeFov = Cfg.AimTargetMode == "FOV"
    local teamCheck = Cfg.AimTeamCheck
    local wallCheck = Cfg.AimWallCheck

    local rayParams
    local function getRayParams()
        if rayParams then return rayParams end
        local rp = RaycastParams.new()
        local ok = pcall(function() rp.FilterType = Enum.RaycastFilterType.Exclude end)
        if not ok then pcall(function() rp.FilterType = Enum.RaycastFilterType.Blacklist end) end
        rp.IgnoreWater = true
        local filter = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p.Character then filter[#filter + 1] = p.Character end
        end
        for i = 1, #npcHumanoids do
            filter[#filter + 1] = npcHumanoids[i]
        end
        for i = 1, #npcProps do
            filter[#filter + 1] = npcProps[i]
        end
        rp.FilterDescendantsInstances = filter
        rayParams = rp
        return rp
    end

    local function wallBlocked(from, to)
        local dir = to - from
        if dir.Magnitude < 0.1 then return false end
        local ok, res = pcall(function() return Workspace:Raycast(from, dir, getRayParams()) end)
        if not ok then return false end
        return res ~= nil
    end

    local bestPos, bestScore
    local function consider(model)
        local hum = model:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return end
        local part = resolveAimPart(model, wantPart)
        if not part or part.Parent == nil then return end
        local aimPos = part.Position
        local dx, dy, dz = aimPos.X - camPos.X, aimPos.Y - camPos.Y, aimPos.Z - camPos.Z
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        if dist < 1 or dist > maxDist then return end
        local sp = cam:WorldToViewportPoint(aimPos)
        if sp.Z <= 0 then return end
        local sdx, sdy = sp.X - cx, sp.Y - cy
        local screenDist = math.sqrt(sdx * sdx + sdy * sdy)
        if modeFov and screenDist > fov then return end
        local score = modeFov and screenDist or dist
        if bestScore and score >= bestScore then return end
        if wallCheck and wallBlocked(camPos, aimPos) then return end
        bestScore = score
        bestPos = aimPos
    end

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr.UserId ~= LocalPlayer.UserId then
            local skip = false
            if teamCheck and areTeammates(plr, now) then skip = true end
            if not skip then
                local char = plr.Character
                if char then consider(char) end
            end
        end
    end

    if Cfg.AimTargetNPCs then
        local limit = math.min(#npcHumanoids, MAX_AIM_NPCS)
        for i = 1, limit do
            local model = npcHumanoids[i]
            if model.Parent ~= nil then consider(model) end
        end
    end

    return bestPos
end

-- Aimbot FOV circle ----------------------------------------------------------------------------------------------------
local fovDrawing, fovFrame, fovFrameGui
local fovLastPos, fovLastRadius

local function ensureFovVisual()
    if fovDrawing or fovFrame then return end
    if Drawing and Drawing.new then
        local ok, circle = pcall(function()
            local c = Drawing.new("Circle")
            c.Color = Color3.fromRGB(255, 255, 255)
            c.Thickness = 1.5
            c.Transparency = 0.85
            c.Filled = false
            c.NumSides = 48
            c.Visible = false
            return c
        end)
        if ok and circle then
            fovDrawing = circle
            return
        end
    end
    local parent
    if gethui then
        local ok, h = pcall(gethui)
        if ok and h then parent = h end
    end
    if not parent then parent = LocalPlayer:FindFirstChild("PlayerGui") end
    if not parent then return end
    local gui = Instance.new("ScreenGui")
    gui.Name = "Library_Universal_FOV"
    gui.IgnoreGuiInset = true
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 998
    gui.Parent = parent
    local frame = Instance.new("Frame")
    frame.AnchorPoint = Vector2.new(0.5, 0.5)
    frame.BackgroundTransparency = 1
    frame.BorderSizePixel = 0
    frame.Visible = false
    frame.Parent = gui
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = frame
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1.5
    stroke.Color = Color3.fromRGB(255, 255, 255)
    stroke.Transparency = 0.15
    stroke.Parent = frame
    fovFrameGui = gui
    fovFrame = frame
end

local function updateFovVisual(cam)
    local show = cam ~= nil and Cfg.AimEnabled and Cfg.AimShowFOV and not Library.Unloaded
    if show then ensureFovVisual() end
    if fovDrawing then
        if fovDrawing.Visible ~= show then fovDrawing.Visible = show end
        if show then
            local vp = cam.ViewportSize
            local cx, cy = vp.X * 0.5, vp.Y * 0.5
            if fovLastPos == nil or fovLastPos.X ~= cx or fovLastPos.Y ~= cy then
                fovLastPos = Vector2.new(cx, cy)
                fovDrawing.Position = fovLastPos
            end
            if fovLastRadius ~= Cfg.AimFOV then
                fovLastRadius = Cfg.AimFOV
                fovDrawing.Radius = Cfg.AimFOV
            end
        end
    end
    if fovFrame then
        if fovFrameGui and fovFrameGui.Parent == nil then
            fovFrameGui = nil
            fovFrame = nil
            return
        end
        if fovFrame.Visible ~= show then fovFrame.Visible = show end
        if show then
            local vp = cam.ViewportSize
            local diameter = math.max(2, math.floor(Cfg.AimFOV * 2))
            fovFrame.Position = UDim2.fromOffset(math.floor(vp.X * 0.5), math.floor(vp.Y * 0.5))
            fovFrame.Size = UDim2.fromOffset(diameter, diameter)
        end
    end
end

local function applyCameraAim(cam, aimPos, alpha)
    local camCF = cam.CFrame
    local dir = aimPos - camCF.Position
    if dir.Magnitude < 0.05 then return end
    local desired = CFrame.lookAt(camCF.Position, aimPos)
    cam.CFrame = camCF:Lerp(desired, alpha)
end

local function applyMouseAim(cam, aimPos, alpha)
    if not mousemoverel then return end
    local sp = cam:WorldToViewportPoint(aimPos)
    if sp.Z <= 0 then return end
    local vp = cam.ViewportSize
    local dx = sp.X - vp.X * 0.5
    local dy = sp.Y - vp.Y * 0.5
    if math.abs(dx) < 0.2 and math.abs(dy) < 0.2 then return end
    pcall(mousemoverel, dx * alpha, dy * alpha)
end

local AIM_RENDER_NAME = "Universal_Aimbot_Render"

local function aimRender(dt)
    if Library.Unloaded then return end
    local cam = Workspace.CurrentCamera
    if not Cfg.AimEnabled then
        updateFovVisual(nil)
        return
    end
    updateFovVisual(cam)
    if not cam then return end

    local now = os.clock()
    ensureNpcScan(now, cam.CFrame.Position)

    if not isActive() then return end
    local aimPos = findTarget(cam, now)
    if not aimPos then return end

    local step = math.clamp(tonumber(dt) or 0.016, 0, 0.1)
    local smooth = math.clamp(Cfg.AimSmoothness, 1, 100)
    local alpha = math.clamp(step * (60 / smooth), 0, 1)
    if Cfg.AimMethod == "Mouse move" then
        applyMouseAim(cam, aimPos, alpha)
    else
        applyCameraAim(cam, aimPos, alpha)
    end
end

local usedBind = pcall(function()
    RunService:BindToRenderStep(AIM_RENDER_NAME, Enum.RenderPriority.Camera.Value + 1, aimRender)
end)
local aimFallbackConn
if not usedBind then
    aimFallbackConn = RunService.RenderStepped:Connect(aimRender)
end

-- Wiring ---------------------------------------------------------------------------------------------------------------
local conns = {}
table.insert(conns, RunService.RenderStepped:Connect(espRender))
table.insert(conns, UIS.InputBegan:Connect(function(input)
    if Library.Unloaded then return end
    if UIS:GetFocusedTextBox() then return end
    if inputMatchesKey(input, bindKeyName()) then
        holdingKey = true
        if Cfg.AimActivation == "Toggle key" then
            toggledOn = not toggledOn
        end
    end
end))
table.insert(conns, UIS.InputEnded:Connect(function(input)
    if inputMatchesKey(input, bindKeyName()) then
        holdingKey = false
    end
end))
table.insert(conns, Players.PlayerAdded:Connect(function(plr)
    bindPlayer(plr)
end))
table.insert(conns, Players.PlayerRemoving:Connect(function(plr)
    removePlayer(plr)
    teamCache[plr] = nil
end))
for _, plr in ipairs(Players:GetPlayers()) do
    bindPlayer(plr)
end

Library:OnUnload(function()
    if usedBind then
        pcall(function() RunService:UnbindFromRenderStep(AIM_RENDER_NAME) end)
    end
    if aimFallbackConn then
        pcall(function() aimFallbackConn:Disconnect() end)
        aimFallbackConn = nil
    end
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
    conns = {}
    for plr, st in pairs(states) do
        destroyState(st)
        states[plr] = nil
    end
    for inst, st in pairs(npcStates) do
        destroyState(st)
        npcStates[inst] = nil
    end
    for _, list in pairs(charConns) do
        for _, c in ipairs(list) do
            pcall(function() c:Disconnect() end)
        end
    end
    charConns = {}
    teamCache = {}
    npcHumanoids = {}
    npcProps = {}
    if frameGui then
        pcall(function() frameGui:Destroy() end)
        frameGui = nil
    end
    if fovDrawing then
        pcall(function() fovDrawing:Remove() end)
        fovDrawing = nil
    end
    if fovFrameGui then
        pcall(function() fovFrameGui:Destroy() end)
        fovFrameGui = nil
        fovFrame = nil
    end
end)
