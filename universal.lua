--[[
    universal.lua — Voxel Wars suite (Aim, Trigger, ESP, Misc) on gui-library (iOS 26 glass UI).
    No game-specific offsets: reads live players / NPCs, Humanoids and the active
    Camera, so it works across most Roblox places (PvP, prop hide-and-seek, NPC hunt).

    Load:
        loadstring(game:HttpGet("https://raw.githubusercontent.com/kirty65/universal/main/universal.lua"))()

    Requires gui-library (fetched below from its own repo, never modified):
        https://raw.githubusercontent.com/kirty65/gui-library/main/gui_library.lua

    Tabs: Aim (camera-safe aim + silent packet engine), Trigger (trigger bot with
    reaction delay), ESP (players + bots/npcs), Misc (Anti-AFK, grass off, crates off,
    potato mode), Hub (65 open-source scripts curated from rscripts.net, GitHub
    and scriptblox.com, credit on every button), plus the built-in Settings tab
    with Save/Load config.

    ESP: body-part-only box (tools / accessories / slap handles excluded), prop /
    hide-and-seek detection always on (name, attributes, tags, child values,
    bounded depth-3 scan), automatic NPC tracking (live Humanoid + tagged prop
    forms), auto reset (1 s refresh, CharacterAdded/Removing, manual Reset ESP),
    full team signature check, FPS cap, dirty-checked Drawing setters.

    Magic Bullet: silent aim (mouse / ray hooks), remote rewrite (FireServer /
    InvokeServer target args), bullet track (steers freshly spawned projectiles).

    Aimbot: FOV or Distance targeting, Head / Body / HumanoidRootPart part
    picker, Camera CFrame (BindToRenderStep after game camera) or Mouse move,
    frame-rate independent smoothing, team check, NPC targets, optional wall
    check raycast, FOV circle.
]]

-- gui-library fetch with mirror fallbacks (raw GitHub first, then CDNs).
local function fetchSource(urls, minLen)
    local lastErr = "no url"
    local httpGet = game.HttpGet
    for _, u in ipairs(urls) do
        local ok, res = pcall(httpGet, game, u)
        if ok and type(res) == "string" and #res >= minLen then
            return res
        end
        if not ok then lastErr = tostring(res) end
    end
    error("fetch failed: " .. tostring(lastErr))
end

local function guiLibraryURLs()
    return {
        "https://raw.githubusercontent.com/kirty65/gui-library/main/gui_library.lua",
        "https://cdn.jsdelivr.net/gh/kirty65/gui-library@main/gui_library.lua",
        "https://raw.gitmirror.com/kirty65/gui-library/main/gui_library.lua",
        "https://ghproxy.net/https://raw.githubusercontent.com/kirty65/gui-library/main/gui_library.lua",
    }
end

local Library = loadstring(fetchSource(guiLibraryURLs(), 1000))()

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
    EspBots = true,                   -- NPC / bot marker tracking
    EspMaxDistance = 5000,
    EspHealthColor = false,
    EspTeamColor = false,
    EspUpdateFPS = 60,
    -- Aimbot
    AimEnabled = false,
    AimEngine = "Camera safe",        -- "Camera safe" | "Silent packet"
    AimActivation = "Hold key",       -- "Hold key" | "Toggle key" | "Always"
    AimTeamCheck = true,
    AimTargetNPCs = true,
    AimWallCheck = true,             -- playsafe default: skip targets behind cover
    AimShowFOV = true,
    AimTargetMode = "FOV",            -- "FOV" | "Distance"
    AimTargetPart = "Head",           -- "Head" | "Body" | "HumanoidRootPart"
    AimFOV = 70,                      -- playsafe but sticky: low FOV, fast smooth
    AimMaxDistance = 400,
    AimSmoothness = 4,
    AimMethod = "Camera CFrame",      -- "Camera CFrame" | "Mouse move"
    -- Magic Bullet (garapan mode default)
    MBEnabled = false,
    MBActivation = "Hold key",        -- "Hold key" | "Toggle key" | "Always"
    MBTeamCheck = true,
    MBTargetNPCs = true,
    MBHitChance = 100,
    MBShowFOV = true,
    MBTargetMode = "FOV",             -- "FOV" | "Distance"
    MBTargetPart = "Head",            -- "Head" | "Body" | "HumanoidRootPart"
    MBFOV = 240,
    MBMaxDistance = 1200,
    MBLead = true,
    MBLeadScale = 100,
    MBBulletSpeed = 900,
    MBSilentAim = true,
    MBMagicBullet = true,
    MBRemoteMode = "Smart",              -- "Smart" | "Weapon names" | "All remotes"
    MBRewriteInstances = true,
    MBBulletTrack = true,
    MBTrackRadius = 800,
    -- Trigger bot
    TrigEnabled = false,
    TrigActivation = "Always",        -- "Always" | "Hold key" | "Toggle key"
    TrigTeamCheck = true,
    TrigBots = true,
    TrigDelay = 70,                   -- ms between crosshair acquisition and shot
    TrigRange = 500,                  -- studs
    TrigFOV = 40,                     -- px radius around crosshair; 0 = dead centre only
    TrigShowFOV = true,
    TrigWallCheck = true,
    TrigHitChance = 100,
    -- Misc
    MiscAntiAFK = false,
    MiscGrassOff = false,
    MiscCratesOff = false,
    MiscPotato = false,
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
local TEAM_REFRESH = 0.2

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

-- UI (Voxel Wars layout) -----------------------------------------------------------------------------------------------
local Window = Library:CreateWindow({
    Title = "Voxel Wars",
    Author = "Aim · Trigger · ESP · Misc",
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
espEnabledToggle = EspMain:AddToggle("ESP_Enabled", { Text = "Player ESP", Default = false })
espEnabledToggle:OnChanged(function(v) Cfg.EspEnabled = v == true end)

espEnabledToggle:AddKeyPicker("ESP_Key", { Default = "RightControl", Mode = "Toggle" }):OnClick(function(state)
    espEnabledToggle:SetValue(state == true)
end)

EspMain:AddToggle("ESP_TeamCheck", { Text = "Team check", Default = true }):OnChanged(function(v) Cfg.EspTeamCheck = v == true end)
EspMain:AddToggle("ESP_Bots", { Text = "Bots / NPC ESP", Default = true }):OnChanged(function(v) Cfg.EspBots = v == true end)
EspMain:AddToggle("ESP_Box", { Text = "Box", Default = true }):OnChanged(function(v) Cfg.EspBox = v == true end)
EspMain:AddToggle("ESP_Health", { Text = "Health bar", Default = true }):OnChanged(function(v) Cfg.EspHealth = v == true end)
EspMain:AddToggle("ESP_Name", { Text = "Name", Default = true }):OnChanged(function(v) Cfg.EspName = v == true end)
EspMain:AddToggle("ESP_Distance", { Text = "Distance", Default = true }):OnChanged(function(v) Cfg.EspDistance = v == true end)
EspMain:AddToggle("ESP_Tracer", { Text = "Tracer", Default = false }):OnChanged(function(v) Cfg.EspTracer = v == true end)
EspMain:AddToggle("ESP_AutoReset", { Text = "Auto reset", Default = true }):OnChanged(function(v) Cfg.EspAutoReset = v == true end)

EspVisuals:AddToggle("ESP_HealthColor", { Text = "Health colouring", Default = false }):OnChanged(function(v) Cfg.EspHealthColor = v == true end)
EspVisuals:AddToggle("ESP_TeamColor", { Text = "Team colouring", Default = false }):OnChanged(function(v) Cfg.EspTeamColor = v == true end)

EspFraming:AddSlider("ESP_MaxDistance", { Text = "Max distance", Default = 5000, Min = 50, Max = 5000, Rounding = 0, Suffix = " studs" })
    :OnChanged(function(v) Cfg.EspMaxDistance = tonumber(v) or 5000 end)
EspFraming:AddDropdown("ESP_FPS", { Text = "Update rate", Values = { "30 FPS", "60 FPS", "120 FPS" }, Default = "60 FPS" })
    :OnChanged(function(v)
        local n = tonumber(tostring(v):match("%d+")) or 60
        Cfg.EspUpdateFPS = math.clamp(n, 10, 240)
    end)
EspFraming:AddButton({ Text = "Reset ESP", Func = function()
    if hardReset then hardReset() end
end })

-- Aim tab --------------------------------------------------------------------------------------------------------------
local AimTab = Window:AddTab("Aim")
local AimMain = AimTab:AddGroupbox({ Name = "Aim", Side = "Left" })
local AimTarget = AimTab:AddGroupbox({ Name = "Target", Side = "Right" })

local aimEnabledToggle = AimMain:AddToggle("Aim_Enabled", { Text = "Enable aim", Default = false })
aimEnabledToggle:OnChanged(function(v) Cfg.AimEnabled = v == true end)

local aimKeyPicker = aimEnabledToggle:AddKeyPicker("Aim_Key", { Default = "MB2", Mode = "Hold" })

AimMain:AddDropdown("Aim_Engine", {
    Text = "Aim engine",
    Values = { "Camera safe", "Silent packet" },
    Default = "Camera safe",
}):OnChanged(function(v)
    Cfg.AimEngine = tostring(v)
end)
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
AimMain:AddToggle("Aim_WallCheck", { Text = "Wall check", Default = true }):OnChanged(function(v) Cfg.AimWallCheck = v == true end)
AimMain:AddToggle("Aim_FOVCircle", { Text = "Show FOV circle", Default = true }):OnChanged(function(v) Cfg.AimShowFOV = v == true end)
AimMain:AddSlider("Aim_Smooth", { Text = "Aim speed / smoothness", Default = 4, Min = 1, Max = 100, Rounding = 0 })
    :OnChanged(function(v) Cfg.AimSmoothness = tonumber(v) or 4 end)
AimMain:AddDropdown("Aim_Method", {
    Text = "Aim method",
    Values = { "Camera CFrame", "Mouse move" },
    Default = "Camera CFrame",
}):OnChanged(function(v)
    Cfg.AimMethod = tostring(v)
    if Cfg.AimMethod == "Mouse move" and not mousemoverel then
        Library:Notify({ Title = "Aim", Description = "mousemoverel not found in this executor. Camera CFrame still works." })
    end
end)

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
AimTarget:AddSlider("Aim_FOV", { Text = "FOV radius", Default = 70, Min = 10, Max = 800, Rounding = 0, Suffix = " px" })
    :OnChanged(function(v) Cfg.AimFOV = tonumber(v) or 70 end)
AimTarget:AddSlider("Aim_MaxDistance", { Text = "Max distance", Default = 400, Min = 10, Max = 3000, Rounding = 0, Suffix = " studs" })
    :OnChanged(function(v) Cfg.AimMaxDistance = tonumber(v) or 400 end)

-- Silent packet engine (was the Magic Bullet tab; standalone master toggle kept).
local mbHoldingKey = false
local mbToggledOn = false
local mbEnabledToggle, mbKeyPicker

do
    local AimPacket = AimTab:AddGroupbox({ Name = "Silent packet", Side = "Left" })
    local AimPacketTarget = AimTab:AddGroupbox({ Name = "Packet target", Side = "Right" })
    mbEnabledToggle = AimPacket:AddToggle("MB_Enabled", { Text = "Enable silent packet (standalone)", Default = false })
    mbEnabledToggle:OnChanged(function(v) Cfg.MBEnabled = v == true end)
    mbKeyPicker = mbEnabledToggle:AddKeyPicker("MB_Key", { Default = "MB2", Mode = "Hold" })

    AimPacket:AddToggle("MB_SilentAim", { Text = "Silent aim (mouse / ray hooks)", Default = true })
        :OnChanged(function(v) Cfg.MBSilentAim = v == true end)
    AimPacket:AddToggle("MB_MagicBullet", { Text = "Magic bullet (remote rewrite)", Default = true })
        :OnChanged(function(v) Cfg.MBMagicBullet = v == true end)
    AimPacket:AddDropdown("MB_RemoteMode", {
        Text = "Remote scope",
        Values = { "Smart", "Weapon names", "All remotes" },
        Default = "Smart",
    }):OnChanged(function(v) Cfg.MBRemoteMode = tostring(v) end)
    AimPacket:AddToggle("MB_RewriteInstances", { Text = "Retarget character instances", Default = true })
        :OnChanged(function(v) Cfg.MBRewriteInstances = v == true end)
    AimPacket:AddToggle("MB_BulletTrack", { Text = "Bullet track (steer projectiles)", Default = true })
        :OnChanged(function(v) Cfg.MBBulletTrack = v == true end)
    AimPacket:AddSlider("MB_TrackRadius", { Text = "Track radius", Default = 800, Min = 50, Max = 2000, Rounding = 0, Suffix = " studs" })
        :OnChanged(function(v) Cfg.MBTrackRadius = tonumber(v) or 800 end)
    AimPacket:AddSlider("MB_HitChance", { Text = "Hit chance", Default = 100, Min = 1, Max = 100, Rounding = 0, Suffix = " %" })
        :OnChanged(function(v) Cfg.MBHitChance = math.clamp(tonumber(v) or 100, 1, 100) end)
    AimPacket:AddDropdown("MB_Activation", {
        Text = "Packet activation",
        Values = { "Hold key", "Toggle key", "Always" },
        Default = "Hold key",
    }):OnChanged(function(v)
        Cfg.MBActivation = tostring(v)
        mbHoldingKey = false
        mbToggledOn = false
    end)
    AimPacket:AddToggle("MB_TeamCheck", { Text = "Packet team check", Default = true }):OnChanged(function(v) Cfg.MBTeamCheck = v == true end)
    AimPacket:AddToggle("MB_NPCs", { Text = "Packet targets NPCs", Default = true }):OnChanged(function(v) Cfg.MBTargetNPCs = v == true end)
    AimPacket:AddToggle("MB_FOVCircle", { Text = "Packet FOV circle", Default = true }):OnChanged(function(v) Cfg.MBShowFOV = v == true end)

    AimPacketTarget:AddDropdown("MB_TargetMode", {
        Text = "Standalone target mode",
        Values = { "FOV", "Distance" },
        Default = "FOV",
    }):OnChanged(function(v) Cfg.MBTargetMode = tostring(v) end)
    AimPacketTarget:AddDropdown("MB_TargetPart", {
        Text = "Standalone target part",
        Values = { "Head", "Body", "HumanoidRootPart" },
        Default = "Head",
    }):OnChanged(function(v) Cfg.MBTargetPart = tostring(v) end)
    AimPacketTarget:AddSlider("MB_FOV", { Text = "Standalone FOV", Default = 240, Min = 10, Max = 800, Rounding = 0, Suffix = " px" })
        :OnChanged(function(v) Cfg.MBFOV = tonumber(v) or 240 end)
    AimPacketTarget:AddSlider("MB_MaxDistance", { Text = "Standalone max distance", Default = 1200, Min = 10, Max = 3000, Rounding = 0, Suffix = " studs" })
        :OnChanged(function(v) Cfg.MBMaxDistance = tonumber(v) or 1200 end)
    AimPacketTarget:AddToggle("MB_Lead", { Text = "Lead prediction", Default = true }):OnChanged(function(v) Cfg.MBLead = v == true end)
    AimPacketTarget:AddSlider("MB_LeadScale", { Text = "Lead amount", Default = 100, Min = 0, Max = 200, Rounding = 0, Suffix = " %" })
        :OnChanged(function(v) Cfg.MBLeadScale = tonumber(v) or 100 end)
    AimPacketTarget:AddSlider("MB_Speed", { Text = "Projectile speed", Default = 900, Min = 50, Max = 3000, Rounding = 0, Suffix = " studs/s" })
        :OnChanged(function(v) Cfg.MBBulletSpeed = math.clamp(tonumber(v) or 900, 50, 3000) end)
end

-- Trigger tab + Misc tab (block-scoped UI locals) ----------------------------------------------------------------------
do
    local TriggerTab = Window:AddTab("Trigger")
    local TrigMain = TriggerTab:AddGroupbox({ Name = "Trigger bot", Side = "Left" })
    local TrigTune = TriggerTab:AddGroupbox({ Name = "Timing", Side = "Right" })
    local trigEnabledToggle = TrigMain:AddToggle("Trig_Enabled", { Text = "Enable trigger bot", Default = false })
    trigEnabledToggle:OnChanged(function(v) Cfg.TrigEnabled = v == true end)
    trigEnabledToggle:AddKeyPicker("Trig_Key", { Default = "MB2", Mode = "Hold" }):OnChanged(function()
        Cfg.TrigHolding = false
        Cfg.TrigToggled = false
    end)

    TrigMain:AddDropdown("Trig_Activation", {
        Text = "Activation",
        Values = { "Always", "Hold key", "Toggle key" },
        Default = "Always",
    }):OnChanged(function(v)
        Cfg.TrigActivation = tostring(v)
        Cfg.TrigHolding = false
        Cfg.TrigToggled = false
    end)
    TrigMain:AddToggle("Trig_TeamCheck", { Text = "Team check", Default = true }):OnChanged(function(v) Cfg.TrigTeamCheck = v == true end)
    TrigMain:AddToggle("Trig_Bots", { Text = "Target bots / NPCs", Default = true }):OnChanged(function(v) Cfg.TrigBots = v == true end)
    TrigTune:AddSlider("Trig_Delay", { Text = "Reaction delay", Default = 70, Min = 20, Max = 250, Rounding = 0, Suffix = " ms" })
        :OnChanged(function(v) Cfg.TrigDelay = math.clamp(tonumber(v) or 70, 20, 250) end)
    TrigTune:AddSlider("Trig_Range", { Text = "Trigger range", Default = 500, Min = 20, Max = 1000, Rounding = 0, Suffix = " studs" })
        :OnChanged(function(v) Cfg.TrigRange = math.clamp(tonumber(v) or 500, 20, 1000) end)
    TrigTune:AddSlider("Trig_FOV", { Text = "Trigger FOV", Default = 40, Min = 0, Max = 300, Rounding = 0, Suffix = " px" })
        :OnChanged(function(v) Cfg.TrigFOV = math.clamp(tonumber(v) or 40, 0, 300) end)
    TrigMain:AddToggle("Trig_FOVCircle", { Text = "Show trigger FOV circle", Default = true }):OnChanged(function(v) Cfg.TrigShowFOV = v == true end)
    TrigMain:AddToggle("Trig_WallCheck", { Text = "Wall check", Default = true }):OnChanged(function(v) Cfg.TrigWallCheck = v == true end)
    TrigMain:AddSlider("Trig_HitChance", { Text = "Hit chance", Default = 100, Min = 1, Max = 100, Rounding = 0, Suffix = " %" })
        :OnChanged(function(v) Cfg.TrigHitChance = math.clamp(tonumber(v) or 100, 1, 100) end)
    TrigMain:AddLabel({ Text = "Fires when an enemy is inside Trigger FOV and visible. 0 px = dead-centre crosshair only.", DoesWrap = true })

    local MiscTab = Window:AddTab("Misc")
    local MiscMain = MiscTab:AddGroupbox({ Name = "Misc", Side = "Left" })
    local MiscPerf = MiscTab:AddGroupbox({ Name = "Performance", Side = "Right" })
    MiscMain:AddToggle("Misc_AntiAFK", { Text = "Anti-AFK", Default = false }):OnChanged(function(v) Cfg.MiscAntiAFK = v == true end)
    MiscPerf:AddToggle("Misc_GrassOff", { Text = "Grass off", Default = false }):OnChanged(function(v) Cfg.MiscGrassOff = v == true end)
    MiscPerf:AddToggle("Misc_CratesOff", { Text = "Crates off", Default = false }):OnChanged(function(v) Cfg.MiscCratesOff = v == true end)
    MiscPerf:AddToggle("Misc_Potato", { Text = "Potato mode", Default = false }):OnChanged(function(v) Cfg.MiscPotato = v == true end)
    MiscPerf:AddLabel({ Text = "Grass off / Crates off hide matching workspace parts; Potato mode drops render quality.", DoesWrap = true })
end

-- Hub: curated open-source scripts from rscripts.net, GitHub and scriptblox.com -----------------------------------------
do
    local HubTab = Window:AddTab("Hub")
    local HubVoxel = HubTab:AddGroupbox({ Name = "Voxel Wars", Side = "Left" })
    local HubUniv = HubTab:AddGroupbox({ Name = "Universal", Side = "Left" })
    local HubCombat = HubTab:AddGroupbox({ Name = "Combat / Aim", Side = "Right" })
    local HubEsp = HubTab:AddGroupbox({ Name = "ESP / Visuals", Side = "Right" })
    local HubFarm = HubTab:AddGroupbox({ Name = "Autofarm", Side = "Right" })

    HubVoxel:AddLabel({ Text = "olliE Hub — 65 open-source scripts curated from rscripts.net, GitHub and scriptblox.com. Every button fetches the source from its raw URL and runs it; author and source sit on the button.", DoesWrap = true })

    local HubEntries = {
        -- Voxel Wars
        { Box = HubVoxel, Label = "MAWF V1.7 Aim+ESP — Mawfkil [GitHub]", Game = "Voxel Wars", Name = "MAWF V1.7 Aim Assist + ESP", Author = "Mawfkil", URL = "https://raw.githubusercontent.com/Mawfkil/Voxel-Wars/main/script.lua" },
        { Box = HubVoxel, Label = "Voxel Ops V6.4 — lpulsarl [GitHub]", Game = "Voxel Wars", Name = "Voxel Ops V6.4 EN", Author = "lpulsarl", URL = "https://raw.githubusercontent.com/lpulsarl/VoxelOps.script/main/VoxelOps_V6.4_EN_Packed.lua" },
        { Box = HubVoxel, Label = "Voxel Combat v21 — VolodyaPro-1337 [GitHub]", Game = "Voxel Wars", Name = "Voxel Wars Combat v21", Author = "VolodyaPro-1337", URL = "https://raw.githubusercontent.com/VolodyaPro-1337/voxel-wars/main/voxel_wars_combat_v21.lua" },
        { Box = HubVoxel, Label = "Voxel Wars <ESP+AIMBOT> — Malgalel [rscripts]", Game = "Voxel Wars", Name = "Voxel Wars ESP + Aimbot", Author = "Malgalel", URL = "https://rscripts.net/raw/voxel-wars-lessespaimbotgreater_1797411369407_PZYvOeYBR8.txt" },
        -- Universal
        { Box = HubUniv, Label = "Infinite Yield — xyz", Game = "Universal", Name = "Infinite Yield", Author = "xyz", URL = "https://rscripts.net/raw/infinite-yield_1745515193900_pmDR8fLBnH.txt" },
        { Box = HubUniv, Label = "Universal Invisible — IplayRoblox", Game = "Universal", Name = "Universal Invisible", Author = "IplayRoblox", URL = "https://rscripts.net/raw/universal-invisible-script-open-source_1755323751414_oscF7DGFgJ.txt" },
        { Box = HubUniv, Label = "Chams ESP — dxllz0", Game = "Universal", Name = "Chams ESP Universal", Author = "dxllz0", URL = "https://rscripts.net/raw/open-source-chams-esp-universal_1775307106837_yJ4JPEPL4p.txt" },
        { Box = HubUniv, Label = "Anti AFK — Luongdaynetroi", Game = "Universal", Name = "Anti AFK Universal", Author = "Luongdaynetroi", URL = "https://rscripts.net/raw/anti-afk-universal_1779340235030_is12Wr4jXV.txt" },
        { Box = HubUniv, Label = "Anti Stun — isskkauw", Game = "Universal", Name = "Anti Stun Universal", Author = "isskkauw", URL = "https://rscripts.net/raw/anti-stun-open-source-universal_1783417330142_X4hSYCYdcg.txt" },
        { Box = HubUniv, Label = "Wall Hop — Mops", Game = "Universal", Name = "Wall Hop Universal", Author = "Mops", URL = "https://rscripts.net/raw/wall-hop-universal-open-source_1786699132462_MtjbJPBrcg.txt" },
        { Box = HubUniv, Label = "Hitbox Changer + ESP — romokaso [GitHub]", Game = "Universal", Name = "Hitbox Changer + ESP", Author = "romokaso", URL = "https://raw.githubusercontent.com/romokaso/Hitbox-expander-and-esp/main/Hitbox%20changer%20%26%20esp" },
        { Box = HubUniv, Label = "Hitbox Expander — leowyseduardo-dev [GitHub]", Game = "Universal", Name = "Hitbox Expander", Author = "leowyseduardo-dev", URL = "https://raw.githubusercontent.com/leowyseduardo-dev/street-soccer-ojail/main/loadstring/hitbox-expander.lua" },
        { Box = HubUniv, Label = "OJail CFrame Move — leowyseduardo-dev [GitHub]", Game = "Universal", Name = "OJail CFrame Movement", Author = "leowyseduardo-dev", URL = "https://raw.githubusercontent.com/leowyseduardo-dev/street-soccer-ojail/main/loadstring/ojail-anticheat-bypass.lua" },
        { Box = HubUniv, Label = "GenFlyTool Fly — geniuszly [GitHub]", Game = "Universal", Name = "GenFlyTool", Author = "geniuszly", URL = "https://raw.githubusercontent.com/geniuszly/GenFlyToolRoblox/main/main.lua" },
        { Box = HubUniv, Label = "Place Explorer — kuskebabi [GitHub]", Game = "Universal", Name = "Birdy Place Explorer", Author = "kuskebabi", URL = "https://raw.githubusercontent.com/kuskebabi/Birdy-Roblox-Place-Explorer/main/BirdyRobloxPlaceExplorer.lua" },
        { Box = HubUniv, Label = "Sohayb System — sohaibsndi-765 [GitHub]", Game = "Universal", Name = "Sohayb System", Author = "sohaibsndi-765", URL = "https://raw.githubusercontent.com/sohaibsndi-765/SohaybSystem.-Lua/main/SohaybSystem.lua" },
        { Box = HubUniv, Label = "Atonic's Fly — ACHUB [ScriptBlox]", Game = "Universal", Name = "Atonic's Fly Script", Author = "ACHUB", URL = "https://scriptblox.com/raw/Universal-Script-Atonics-Fly-Script-244955" },
        { Box = HubUniv, Label = "Mute Game Sounds — unknownking407 [ScriptBlox]", Game = "Universal", Name = "Mute Game Sounds", Author = "unknownking407", URL = "https://scriptblox.com/raw/Universal-Script-Mute-Game-Sounds-244706" },
        { Box = HubUniv, Label = "Wall Hop — LONELY_HUB [ScriptBlox]", Game = "Universal", Name = "Wall Hop", Author = "LONELY_HUB", URL = "https://scriptblox.com/raw/Universal-Script-WALL-HOP-231737" },
        { Box = HubUniv, Label = "Fake Wall Hop + Ladder — kfckfckfc1126 [ScriptBlox]", Game = "Universal", Name = "Fake Wall Hop & Ladder Flick", Author = "kfckfckfc1126", URL = "https://scriptblox.com/raw/Universal-Script-Fake-Wall-Hop-And-Ladder-Flick-Open-Source-237246" },
        { Box = HubUniv, Label = "Auto Wallhop OP — SrtFN [ScriptBlox]", Game = "Universal", Name = "Auto Wallhop OP", Author = "SrtFN", URL = "https://scriptblox.com/raw/Universal-Script-Auto-Wallhop-OP-244617" },
        { Box = HubUniv, Label = "FE YEET GUI Revival — voiderthedestroyerz [ScriptBlox]", Game = "Universal", Name = "FE YEET GUI Revival", Author = "voiderthedestroyerz", URL = "https://scriptblox.com/raw/Universal-Script-FE-YEET-GUI-Revival-by-me-240490" },
        { Box = HubUniv, Label = "HD Admin Helper — WOLLTHAY [ScriptBlox]", Game = "Wall Hop Practice", Name = "HD Admin Helper Pro", Author = "WOLLTHAY", URL = "https://scriptblox.com/raw/Wall-Hop-Practice-Bypass-Hd-Admin-X-235199" },
        { Box = HubUniv, Label = "Wall Hop Obby Admin GUI — Flipflop [ScriptBlox]", Game = "Wall Hop Obby", Name = "Admin Commands GUI", Author = "Flipflop", URL = "https://scriptblox.com/raw/Speed's-Wall-Hop-Obby-OP-ADMIN-KICK-EXPLODE-AND-MORE-127726" },
        -- Combat / Aim
        { Box = HubCombat, Label = "Aimbot+Trigger+ESP — thatoneopensourceguy", Game = "TECHY", Name = "Aimbot + Triggerbot + ESP + No Recoil", Author = "thatoneopensourceguy", URL = "https://rscripts.net/raw/open-source-aimbot-triggerbot-esp-no-recoil_1790896901975_giaQCs3FwL.txt" },
        { Box = HubCombat, Label = "Silent Aim [Flick] — Phemonaz", Game = "Flick", Name = "OPEN SOURCE Silent Aim", Author = "Phemonaz", URL = "https://rscripts.net/raw/open-source-silent-aim_1775864437103_8cO8j4ZTb4.txt" },
        { Box = HubCombat, Label = "SilentAim [Arsenal] — Phemonaz", Game = "Arsenal", Name = "SilentAim OPEN SOURCE", Author = "Phemonaz", URL = "https://rscripts.net/raw/silentaim-open-source_1791753083967_6ft4AVPKQd.txt" },
        { Box = HubCombat, Label = "Silent Aim [Scoped] — Phemonaz", Game = "Scoped", Name = "Open Source Silent Aim", Author = "Phemonaz", URL = "https://rscripts.net/raw/open-source-silent-aim_1780106048268_c3upWYROW3.txt" },
        { Box = HubCombat, Label = "Silent Aim [SHARP] — luhscripter", Game = "SHARP", Name = "OPEN SOURCE SILENT AIM", Author = "luhscripter", URL = "https://rscripts.net/raw/open-source-silent-aim_1786348410231_JSwQMH7Vhh.txt" },
        { Box = HubCombat, Label = "Silent Aim [Global Anarchy] — botmeow", Game = "Global Anarchy", Name = "OPEN SOURCE silent aim", Author = "botmeow", URL = "https://rscripts.net/raw/open-source-silent-aim_1789635660207_3V6qg87gwW.txt" },
        { Box = HubCombat, Label = "Silent Aim [RIFLE DUELS] — 090", Game = "RIFLE DUELS", Name = "Silent Aim Open Source", Author = "090", URL = "https://rscripts.net/raw/silent-aim-open-source_1793719166974_HLKW1MhaEO.txt" },
        { Box = HubCombat, Label = "SilentAim [KILLSTREAK] — Phemonaz", Game = "KILLSTREAK", Name = "SilentAim Open Source", Author = "Phemonaz", URL = "https://rscripts.net/raw/silentaim-open-source_1791696607087_nxlH4pg3AQ.txt" },
        { Box = HubCombat, Label = "Silent Aim + No Recoil [Hypershot] — luhscripter", Game = "Hypershot", Name = "Silent Aim, No Recoil / Spread", Author = "luhscripter", URL = "https://rscripts.net/raw/open-source-i-silent-aim-i-no-recoil-or-spread_1786878971020_h3kszGHNB9.txt" },
        { Box = HubCombat, Label = "Killaura [Jujutsu: Zero] — JJZplayer", Game = "Jujutsu: Zero", Name = "Killaura Keyless", Author = "JJZplayer", URL = "https://rscripts.net/raw/killaura-keyless-open-source_1792277328442_XdVWI1aazC.txt" },
        { Box = HubCombat, Label = "Killaura + Godmode [Fist Fight Arena] — 4yr6 [ScriptBlox]", Game = "Fist Fight Arena", Name = "Killaura + Godmode", Author = "4yr6", URL = "https://scriptblox.com/raw/Fist-Fight-Arena-killaura-godmode-open-source-free-keyless-244324" },
        { Box = HubCombat, Label = "Residence Massacre Hub — Randy_7879 [ScriptBlox]", Game = "Residence Massacre", Name = "Aiden Hub", Author = "Randy_7879", URL = "https://scriptblox.com/raw/XMAS-Residence-Massacre-Aiden-hub-244927" },
        { Box = HubCombat, Label = "Universal Aimbot Keyless — Idaho [ScriptBlox]", Game = "Universal", Name = "Aimbot Universal Keyless", Author = "Idaho", URL = "https://scriptblox.com/raw/Universal-Script-Aimbot-universal-keyless-244911" },
        { Box = HubCombat, Label = "Universal Aim Assist — tmfjkondratenko123-hue [GitHub]", Game = "Universal", Name = "Aim Assist", Author = "tmfjkondratenko123-hue", URL = "https://raw.githubusercontent.com/tmfjkondratenko123-hue/aim-assist-lua-roblox-/main/script-roblox-aim-assist.lua" },
        { Box = HubCombat, Label = "DERRRGOAT Aim Assist — juaanderr-eng [GitHub]", Game = "Universal", Name = "DERRRGOAT Aim Assist", Author = "juaanderr-eng", URL = "https://raw.githubusercontent.com/juaanderr-eng/DERRRGOAT/main/derrgoat.lua" },
        { Box = HubCombat, Label = "Secret Service AimBot — poop2-aa1 [GitHub]", Game = "Universal", Name = "Secret Service Protection AimBot", Author = "poop2-aa1", URL = "https://raw.githubusercontent.com/poop2-aa1/Universal-Mobile-AimBot-Script-Open-Source/main/Mobile%20Version%20of%20Universal%20AimBot.lua" },
        -- ESP / Visuals
        { Box = HubEsp, Label = "Simple ESP [RIVALS] — Dingle", Game = "RIVALS", Name = "Simple ESP (Open Source)", Author = "Dingle", URL = "https://rscripts.net/raw/simple-esp-open-source_1783572779228_0nQQqFu2XF.txt" },
        { Box = HubEsp, Label = "Needle ESP [Find the Needle] — SpyDot", Game = "Find the Needle", Name = "Simple Needle ESP", Author = "SpyDot", URL = "https://rscripts.net/raw/simple-needle-esp-open-source_1788297928757_UvA8RgJWVS.txt" },
        { Box = HubEsp, Label = "Vault / Paper ESP — Ginour", Game = "fight in a town", Name = "PAPER ESP | VAULT ESP", Author = "Ginour", URL = "https://rscripts.net/raw/open-source-paper-esp-or-vault-esp_1796500584432_0vrHxtlUvk.txt" },
        { Box = HubEsp, Label = "BODYCAM ESP — dxllz0", Game = "BODYCAM", Name = "BODYCAM Enemy / Hostage ESP", Author = "dxllz0", URL = "https://rscripts.net/raw/open-source-bodycam-enemy-hostage-esp_1777223021420_mtaWDjRfYY.txt" },
        { Box = HubEsp, Label = "Hitbox Expander [Racket Rivals] — Phemonaz", Game = "Racket Rivals", Name = "Hitbox Expander OPEN SOURCE", Author = "Phemonaz", URL = "https://rscripts.net/raw/hitbox-expander-open-source_1792225626490_Yd2uteCiaZ.txt" },
        { Box = HubEsp, Label = "Murder Mystery ESP — TeccaFr [GitHub]", Game = "Murder Mystery 2", Name = "Murder Mystery ESP", Author = "TeccaFr", URL = "https://raw.githubusercontent.com/TeccaFr/MurderMysteryScriptTecca/main/Murder.Lua" },
        { Box = HubEsp, Label = "Byte Hitbox — 1x8k [GitHub]", Game = "Universal", Name = "Byte Hitbox", Author = "1x8k", URL = "https://raw.githubusercontent.com/1x8k/hitbox.lua/main/hitbox.lua" },
        { Box = HubEsp, Label = "Anomaly ESP [Scary Shawarma Kiosk] — l10scripts", Game = "Scary Shawarma Kiosk: the ANOMALY", Name = "Anomaly ESP", Author = "l10scripts", URL = "https://rscripts.net/raw/anomaly-esp-open-source_1772341587646_LgXiVoTq2d.txt" },
        { Box = HubEsp, Label = "Giftsplosion Gifts ESP [MvS] — arch", Game = "Murderer VS Sheriff", Name = "Giftsplosion Gifts ESP", Author = "arch", URL = "https://rscripts.net/raw/giftsplosion-gifts-esp-open-source_1797674325430_mSWmtWaOPN.txt" },
        { Box = HubEsp, Label = "Goof ESP — Actuallystupid", Game = "GOOF", Name = "Goof ESP", Author = "Actuallystupid", URL = "https://rscripts.net/raw/goof-esp-open-source_1798046262637_DTm4eYiRvr.txt" },
        { Box = HubEsp, Label = "Crystal ESP [Mine a Mountain] — anonplayer", Game = "Mine a Mountain", Name = "Full Crystal ESP", Author = "anonplayer", URL = "https://rscripts.net/raw/open-source-full-esp-on-mythic-empyrean-pulsar-quasar_1788188997028_oNakj5JuTD.txt" },
        { Box = HubEsp, Label = "Trophies ESP [The Great Build] — arch", Game = "The Great Build", Name = "Trophies ESP", Author = "arch", URL = "https://rscripts.net/raw/open-source-trophies-esp_1795826226595_kwOGyeTczT.txt" },
        { Box = HubEsp, Label = "Elly ESP — Actuallystupid", Game = "Universal", Name = "Elly ESP", Author = "Actuallystupid", URL = "https://rscripts.net/raw/elly-esp-open-source_1794302433600_P0i3c53XQE.txt" },
        { Box = HubEsp, Label = "ENFORCER TBBF ESP [Tower Battles] — Ihttps [ScriptBlox]", Game = "Tower Battles Battlefront", Name = "ENFORCER TBBF", Author = "Ihttps", URL = "https://scriptblox.com/raw/New-Tower-Tower-Battles-Battlefront-ENFORCER-TBBF-244631" },
        -- Autofarm
        { Box = HubFarm, Label = "Titan Autofarm [AoT Rev] — kohrynth", Game = "Attack on Titan Revolution", Name = "Titan Autofarm", Author = "kohrynth", URL = "https://rscripts.net/raw/open-source-titan-autofarm_1787555853224_4siQPQHWP5.txt" },
        { Box = HubFarm, Label = "Forsaken Autofarm — Neine", Game = "Forsaken", Name = "Forsaken Auto Farm", Author = "Neine", URL = "https://rscripts.net/raw/open-source-forsaken-auto-farm_1744598703848_PiToGzz6va.txt" },
        { Box = HubFarm, Label = "Giant Simulator Autofarm — Anorexia", Game = "Giant Simulator", Name = "Smart Autofarm OP", Author = "Anorexia", URL = "https://rscripts.net/raw/giant-simulator-or-smart-autofarm-op-open-source_1779689748229_xI2zUb6sWl.txt" },
        { Box = HubFarm, Label = "Box Job Autofarm [Cali Streets] — dxllz0", Game = "Cali Streets", Name = "Box Job Autofarm", Author = "dxllz0", URL = "https://rscripts.net/raw/open-source-box-job-autofarm_1781389947428_niCrzOiIv1.txt" },
        { Box = HubFarm, Label = "Auto Doc [Shogun's Reign] — SoulLessTony", Game = "Shogun's Reign", Name = "Working Auto Doc", Author = "SoulLessTony", URL = "https://rscripts.net/raw/open-sourceworking-auto-doc-for-latest-update_1792990308740_WH7LLahXJR.txt" },
        { Box = HubFarm, Label = "GREED HUB v2 [Blox Fruits] — GREED-X486 [GitHub]", Game = "Blox Fruits", Name = "GREED HUB v2", Author = "GREED-X486", URL = "https://raw.githubusercontent.com/GREED-X486/GREEDHUB-v2/main/GREEDHUB-V2.lua" },
        { Box = HubFarm, Label = "Halloween Event Autofarm [Ride a Pet] — cyifogpt", Game = "Ride a Pet", Name = "Halloween Event Autofarm", Author = "cyifogpt", URL = "https://rscripts.net/raw/hallowen-event-autofarm-open-source_1791653835369_kp2cO8Repx.txt" },
        { Box = HubFarm, Label = "Raise A P3ter Autofarm — shinyoverdrive [ScriptBlox]", Game = "Raise a Peter", Name = "Raise A P3ter", Author = "shinyoverdrive", URL = "https://scriptblox.com/raw/Raise-a-Peter-Raise-A-P3ter-244691" },
        { Box = HubFarm, Label = "Shovel the Snow Autofarm — 4yr6 [ScriptBlox]", Game = "Shovel the Snow", Name = "Keyless Autofarm", Author = "4yr6", URL = "https://scriptblox.com/raw/Shovel-the-Snow-autofarm-keyless-opensource-240086" },
        { Box = HubFarm, Label = "Auto Kill All [Deagle Arena] — luhscripter", Game = "Deagle Arena", Name = "Auto Kill All (Ranked)", Author = "luhscripter", URL = "https://rscripts.net/raw/open-source-i-auto-kill-all-i-works-in-ranked_1787115042343_Ei4b937obq.txt" },
        { Box = HubFarm, Label = "Auto Farm + Roll [JJK Incremental] — m4xifl3x", Game = "Jujutsu Kaisen Incremental", Name = "Auto Farm / Auto Roll / Gamepasses", Author = "m4xifl3x", URL = "https://rscripts.net/raw/easter-update-or-auto-farm-or-auto-roll-or-free-gamepasses_1775410524266_Vg5RbhD5DK.txt" },
    }

    local function HubRun(entry)
        Library:Notify({ Title = "Hub", Description = "Loading " .. entry.Name .. " [" .. entry.Game .. "]..." })
        task.spawn(function()
            local ok, err = pcall(function()
                local source = game:HttpGet(entry.URL)
                local fn, compileErr = loadstring(source)
                if type(fn) ~= "function" then error(compileErr or "loadstring rejected the source") end
                fn()
            end)
            if ok then
                local src = "source"
                if entry.URL:find("rscripts.net", 1, true) then
                    src = "rscripts.net"
                elseif entry.URL:find("scriptblox.com", 1, true) then
                    src = "scriptblox.com"
                elseif entry.URL:find("githubusercontent.com", 1, true) then
                    src = "GitHub"
                end
                Library:Notify({ Title = "Hub", Description = "Loaded " .. entry.Name .. " — by " .. entry.Author .. " (" .. src .. ")" })
            else
                Library:Notify({ Title = "Hub", Description = tostring(entry.Name) .. " failed: " .. tostring(err) })
            end
        end)
    end

    for _, entry in ipairs(HubEntries) do
        entry.Box:AddButton({
            Text = entry.Label,
            Func = function() HubRun(entry) end,
        })
    end
end

-- Save / load settings -------------------------------------------------------------------------------------------------
local CONFIG_FILE = "universal_settings.json"
local ConfigService = game:GetService("HttpService")

local function collectSettings()
    local data = {}
    for key, el in pairs(Library.Options) do
        local ok, v = pcall(function() return el.Value end)
        if ok and v ~= nil then
            local tv = typeof(v)
            if tv == "EnumItem" then
                data[key] = v.Name
            elseif type(v) == "boolean" or type(v) == "number" or type(v) == "string" then
                data[key] = v
            end
        end
    end
    return data
end

local function applySettings(data)
    local applied = 0
    for key, v in pairs(data) do
        local el = Library.Options[key]
        if el and type(el.SetValue) == "function" then
            local ok = pcall(el.SetValue, el, v)
            if ok then applied += 1 end
        end
    end
    return applied
end

local settingsTab
for _, tb in ipairs(Window.Tabs or {}) do
    if tb.IsSettings then settingsTab = tb end
end
local ConfigBox = (settingsTab or AimTab):AddGroupbox({ Name = "Config", Side = "Left" })
ConfigBox:AddLabel({ Text = "Save or load every option: Aim, Trigger, ESP, Misc, theme and controls.", DoesWrap = true })
ConfigBox:AddButton({ Text = "Save settings", Func = function()
    local ok, res = pcall(function()
        local payload = ConfigService:JSONEncode({ version = 1, settings = collectSettings() })
        if type(writefile) == "function" then
            writefile(CONFIG_FILE, payload)
            return "file (" .. CONFIG_FILE .. ")"
        end
        if type(setclipboard) == "function" then
            setclipboard(payload)
            return "clipboard"
        end
        error("no writefile or setclipboard in this executor")
    end)
    if ok then
        Library:Notify({ Title = "Settings", Description = "Saved to " .. tostring(res) })
    else
        Library:Notify({ Title = "Settings", Description = "Save failed: " .. tostring(res) })
    end
end })
ConfigBox:AddButton({ Text = "Load settings", Func = function()
    local ok, res = pcall(function()
        local payload
        if type(readfile) == "function" then
            local okR, r = pcall(readfile, CONFIG_FILE)
            if okR and type(r) == "string" and #r > 0 then payload = r end
        end
        if not payload and type(getclipboard) == "function" then
            local okC, c = pcall(getclipboard)
            if okC and type(c) == "string" and string.sub(string.gsub(c, "^%s+", ""), 1, 1) == "{" then
                payload = c
            end
        end
        if not payload then
            error("no saved settings found (" .. CONFIG_FILE .. ")")
        end
        local decoded = ConfigService:JSONDecode(payload)
        local data = (type(decoded) == "table" and decoded.settings) or decoded
        if type(data) ~= "table" then error("bad config format") end
        return applySettings(data)
    end)
    if ok then
        Library:Notify({ Title = "Settings", Description = "Loaded " .. tostring(res) .. " options" })
    else
        Library:Notify({ Title = "Settings", Description = "Load failed: " .. tostring(res) })
    end
end })

local function mbBindKeyName()
    local v = mbKeyPicker.Value
    if typeof(v) == "EnumItem" then return v.Name end
    return v
end

mbKeyPicker:OnChanged(function()
    mbHoldingKey = false
    mbToggledOn = false
end)

local function mbIsActive()
    if Library.Unloaded then return false end
    -- Aim engine = Silent packet: the Aim toggle + Aim key drive the packet engine.
    if Cfg.AimEnabled and Cfg.AimEngine == "Silent packet" then
        local act = Cfg.AimActivation
        if act == "Always" then return true end
        if act == "Toggle key" then return toggledOn end
        return holdingKey
    end
    if not Cfg.MBEnabled then return false end
    local act = Cfg.MBActivation
    if act == "Always" then return true end
    if act == "Toggle key" then return mbToggledOn end
    return mbHoldingKey
end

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
    "team", "teamId", "teamName", "teamColor", "team_color",
    "team_side", "TeamSide",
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

local GENERIC_TEAM_VALUES = {
    ["none"] = true, ["neutral"] = true, ["ffa"] = true, ["free"] = true,
    ["unknown"] = true, ["nil"] = true, ["null"] = true, [""] = true,
}

-- Collect every usable team token for a player: Player.Team (name + color),
-- TeamColor (non-default), team attributes on Player/Character, and team-named
-- ValueBase objects directly under Player/Character or one Folder/Configuration
-- deep. Tokens are normalised to lowercase strings and matched by overlap, so
-- a mismatch in which source each player exposes no longer causes a miss.
local function collectTeamTokens(plr, char)
    local tokens = {}
    local function addToken(raw)
        if raw == nil or raw == false then return end
        local tv = typeof(raw)
        if tv == "EnumItem" then
            raw = raw.Name
        elseif tv == "Instance" then
            raw = raw.Name
        elseif tv == "Color3" then
            raw = "color:" .. tostring(math.floor(raw.R * 255 + 0.5)) .. "," .. tostring(math.floor(raw.G * 255 + 0.5)) .. "," .. tostring(math.floor(raw.B * 255 + 0.5))
        elseif tv == "BrickColor" then
            raw = raw.Name
        end
        if type(raw) == "number" then
            if raw == 0 then return end
            raw = tostring(raw)
        elseif type(raw) == "string" then
            raw = string.lower(raw)
            if GENERIC_TEAM_VALUES[raw] or raw == "0" then return end
        else
            return
        end
        tokens[raw] = true
        -- Normalise variants so "Red Team", "red_team", "Team Red" and "Red"
        -- all land on the same token.
        local compact = string.gsub(raw, "[^%w]", "")
        if #compact > 0 then tokens[compact] = true end
        local stripped = string.gsub(raw, "team", "")
        stripped = string.gsub(stripped, "[^%w]", "")
        if #stripped > 0 and stripped ~= compact then tokens[stripped] = true end
        local padded = " " .. string.gsub(raw, "[^%w]", " ") .. " "
        for _, color in ipairs({ "red", "blue", "green", "yellow", "orange", "purple", "pink", "cyan", "black", "brown", "teal", "lime", "maroon", "navy", "white" }) do
            if string.find(padded, " " .. color .. " ", 1, true) then
                tokens[color] = true
            end
        end
    end
    local function addTeamObject(team)
        if team == nil then return end
        local okName, tname = pcall(function() return team.Name end)
        if okName and type(tname) == "string" and not GENERIC_TEAM_VALUES[string.lower(tname)] then
            tokens[string.lower(tname)] = true
        end
        local okColor, tc = pcall(function() return team.TeamColor end)
        if okColor and tc ~= nil then
            local okCN, cname = pcall(function() return tc.Name end)
            if okCN and cname and not DEFAULT_TEAM_COLORS[cname] then addToken(cname) end
            local okC, col = pcall(function() return tc.Color end)
            if okC then addToken(col) end
        end
    end

    addTeamObject(plr.Team)
    local tc = plr.TeamColor
    if tc ~= nil and not DEFAULT_TEAM_COLORS[tc.Name] then
        addToken(tc.Name)
        pcall(function() addToken(tc.Color) end)
    end
    for _, a in ipairs(TEAM_ATTRS) do
        addToken(plr:GetAttribute(a))
    end
    if char then
        for _, a in ipairs(TEAM_ATTRS) do
            addToken(char:GetAttribute(a))
        end
    end
    local function scanValuesRoot(root)
        if not root then return end
        local checked = 0
        for _, c in ipairs(root:GetChildren()) do
            checked += 1
            if checked > 40 then break end
            if c:IsA("ValueBase") and TEAM_VALUE_NAMES[c.Name] then
                addToken(readValueObj(c))
            elseif c:IsA("Folder") or c:IsA("Configuration") then
                local n = 0
                for _, cc in ipairs(c:GetChildren()) do
                    n += 1
                    if n > 40 then break end
                    if cc:IsA("ValueBase") and TEAM_VALUE_NAMES[cc.Name] then
                        addToken(readValueObj(cc))
                    end
                end
            end
        end
    end
    scanValuesRoot(plr)
    if char then scanValuesRoot(char) end
    return tokens
end

local function normalizeTeamValue(raw)
    if raw == nil or raw == false then return nil end
    local tv = typeof(raw)
    if tv == "EnumItem" or tv == "Instance" then
        raw = raw.Name
    elseif tv == "Color3" then
        raw = "color:" .. tostring(math.floor(raw.R * 255 + 0.5)) .. "," .. tostring(math.floor(raw.G * 255 + 0.5)) .. "," .. tostring(math.floor(raw.B * 255 + 0.5))
    elseif tv == "BrickColor" then
        raw = raw.Name
    end
    if type(raw) == "number" then
        if raw == 0 then return nil end
        raw = tostring(raw)
    elseif type(raw) == "string" then
        raw = string.lower(raw)
        if GENERIC_TEAM_VALUES[raw] or raw == "0" then return nil end
    else
        return nil
    end
    local compact = string.gsub(raw, "[^%w]", "")
    if #compact == 0 or GENERIC_TEAM_VALUES[compact] then return nil end
    return compact
end

-- Keyed team values: attribute name (or ValueBase name) -> normalized value.
local function collectTeamAttrs(plr, char)
    local attrs = {}
    local function put(key, raw)
        local k = string.lower(key)
        if attrs[k] ~= nil then return end
        local v = normalizeTeamValue(raw)
        if v ~= nil then attrs[k] = v end
    end
    for _, a in ipairs(TEAM_ATTRS) do put(a, plr:GetAttribute(a)) end
    if char then
        for _, a in ipairs(TEAM_ATTRS) do put(a, char:GetAttribute(a)) end
    end
    local function scanRoot(root)
        if not root then return end
        local checked = 0
        for _, c in ipairs(root:GetChildren()) do
            checked += 1
            if checked > 40 then break end
            if c:IsA("ValueBase") and TEAM_VALUE_NAMES[c.Name] then
                put(c.Name, readValueObj(c))
            elseif c:IsA("Folder") or c:IsA("Configuration") then
                local n = 0
                for _, cc in ipairs(c:GetChildren()) do
                    n += 1
                    if n > 40 then break end
                    if cc:IsA("ValueBase") and TEAM_VALUE_NAMES[cc.Name] then
                        put(cc.Name, readValueObj(cc))
                    end
                end
            end
        end
    end
    scanRoot(plr)
    if char then scanRoot(char) end
    return attrs
end

local TEAM_PRIORITY = {
    "team", "teamname", "teamid", "teamcolor", "teamcolorname", "team_color",
    "team_side", "teamside", "side", "faction", "allegiance",
}

local teamCache = {}
local function getPlayerTeamData(plr, now)
    local c = teamCache[plr]
    if c and now < c.at then return c.tokens, c.attrs end
    local char = plr.Character
    local tokens = collectTeamTokens(plr, char)
    local attrs = collectTeamAttrs(plr, char)
    teamCache[plr] = { at = now + TEAM_REFRESH, tokens = tokens, attrs = attrs, char = char }
    return tokens, attrs
end

local lpTeamAt, lpTeamTokens, lpTeamAttrs, lpTeamChar = 0, {}, {}, nil
local function getLocalTeamData(now)
    local char = LocalPlayer.Character
    if now >= lpTeamAt or char ~= lpTeamChar then
        lpTeamAt = now + TEAM_REFRESH
        lpTeamChar = char
        lpTeamTokens = collectTeamTokens(LocalPlayer, char)
        lpTeamAttrs = collectTeamAttrs(LocalPlayer, char)
    end
    return lpTeamTokens, lpTeamAttrs
end

local function teamRelation(plr, now)
    if plr == nil or plr == LocalPlayer then return "neutral" end
    -- 1. Player.Team is authoritative when both sides expose it.
    local lteam, pteam = LocalPlayer.Team, plr.Team
    if lteam ~= nil and pteam ~= nil then
        if pteam == lteam then return "teammate" end
        if normalizeTeamValue(lteam.Name) == normalizeTeamValue(pteam.Name) then return "teammate" end
        return "enemy"
    end
    -- 2. Non-default TeamColor is authoritative when both sides expose it.
    local ltc, ptc = LocalPlayer.TeamColor, plr.TeamColor
    local ldef = ltc == nil or DEFAULT_TEAM_COLORS[ltc.Name]
    local pdef = ptc == nil or DEFAULT_TEAM_COLORS[ptc.Name]
    if not ldef and not pdef then
        if ltc == ptc or normalizeTeamValue(ltc.Name) == normalizeTeamValue(ptc.Name) then return "teammate" end
        return "enemy"
    end
    -- 3. Shared keyed attributes / ValueBase objects, checked in priority order.
    local lt, lattrs = getLocalTeamData(now)
    local pt, pattrs = getPlayerTeamData(plr, now)
    for _, key in ipairs(TEAM_PRIORITY) do
        local lv, pv = lattrs[key], pattrs[key]
        if lv ~= nil and pv ~= nil then
            if lv == pv then return "teammate" else return "enemy" end
        end
    end
    -- 4. Token fallback for mixed sources (one side attribute, other token).
    if next(pt) == nil then return "neutral" end
    if next(lt) == nil then return "enemy" end
    for token in pairs(pt) do
        if lt[token] then return "teammate" end
    end
    return "enemy"
end

local function areTeammates(plr, now)
    return teamRelation(plr, now) == "teammate"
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
        teamCache[plr] = nil
        if Cfg.EspAutoReset then resetPlayerState(plr) end
    end))
    table.insert(list, plr.CharacterRemoving:Connect(function()
        teamCache[plr] = nil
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

    if dist <= env.maxDist and env.cam:WorldToViewportPoint(rootPos).Z > 0 then
        local camCF, cam, vp = env.camCF, env.cam, env.vp
        local anyFront = false
        local sMinX, sMinY, sMaxX, sMaxY = math.huge, math.huge, -math.huge, -math.huge
        -- Project every AABB corner that is in front of the camera. Corners
        -- behind the near plane are skipped instead of rejecting the whole box,
        -- so close-range players are not dropped when the box straddles the camera.
        for ix = 0, 1 do
            local x = ix == 0 and minX or maxX
            for iy = 0, 1 do
                local y = iy == 0 and minY or maxY
                for iz = 0, 1 do
                    local z = iz == 0 and minZ or maxZ
                    local world = Vector3.new(x, y, z)
                    local sp = cam:WorldToViewportPoint(world)
                    if sp.Z > 0 then
                        anyFront = true
                        if sp.X < sMinX then sMinX = sp.X end
                        if sp.Y < sMinY then sMinY = sp.Y end
                        if sp.X > sMaxX then sMaxX = sp.X end
                        if sp.Y > sMaxY then sMaxY = sp.Y end
                    end
                end
            end
        end
        if not anyFront then
            local center = Vector3.new((minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5)
            local sp = cam:WorldToViewportPoint(center)
            if sp.Z > 0 then
                anyFront = true
                sMinX, sMaxX = sp.X - 12, sp.X + 12
                sMinY, sMaxY = sp.Y - 12, sp.Y + 12
            end
        end

        local w, h = sMaxX - sMinX, sMaxY - sMinY
        if anyFront and w > 0.5 and h > 0.5 then
            local bx = math.floor(sMinX + 0.5)
            local by = math.floor(sMinY + 0.5)
            local bw = math.max(1, math.floor(w + 0.5))
            local bh = math.max(1, math.floor(h + 0.5))
            -- Clamp the drawn box to the viewport so near-plane boxes never draw
            -- from huge off-screen coordinates.
            local clx0 = math.max(0, bx)
            local cly0 = math.max(0, by)
            local clx1 = math.min(vp.X, bx + bw)
            local cly1 = math.min(vp.Y, by + bh)
            if clx1 > clx0 and cly1 > cly0 then
                local dbx, dby = clx0, cly0
                local dbw, dbh = clx1 - clx0, cly1 - cly0
                st.color = color
                local r = st.r
                local cx = dbx + math.floor(dbw * 0.5)

                if env.showBox then
                    r.setBox(color, dbx, dby, dbw, dbh, true)
                else
                    r.setBox(color, 0, 0, 0, 0, false)
                end

                if env.showHealth and showHealthBar then
                    r.setHealth(healthColor(frac), dbx - 6, dby, 3, dbh, frac, true)
                else
                    r.setHealth(color, 0, 0, 0, 0, 1, false)
                end

                if env.showName then
                    r.setName(label, cx, dby - 18, color, true)
                else
                    r.setName("", 0, 0, color, false)
                end

                if env.showDist then
                    local studs = math.floor(dist + 0.5)
                    if st.distInt ~= studs then
                        st.distInt = studs
                        st.distStr = studs .. " studs"
                    end
                    r.setDistance(st.distStr, cx, dby + dbh + 3, color, true)
                else
                    r.setDistance("", 0, 0, color, false)
                end

                if env.showTracer then
                    r.setTracer(Vector2.new(vp.X * 0.5, vp.Y), Vector2.new(cx, dby + dbh), color, true)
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

    if env.teamCheck and teamRelation(plr, env.now) ~= "enemy" then
        -- Teammates AND teamless/neutral players stay off the ESP.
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

    -- Spread the player loop across frames once the lobby gets crowded:
    -- >12 enemies = 2-frame stride, >28 = 3-frame stride. Each target still
    -- refreshes 20-30 times a second, but per-frame projection/Drawing work is
    -- bounded to roughly a dozen targets.
    local others = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr.UserId ~= LocalPlayer.UserId then
            others[#others + 1] = plr
        end
    end
    local count = #others
    local stride = 1
    if count > 28 then
        stride = 3
    elseif count > 12 then
        stride = 2
    end
    local slot = espFrame % stride
    for i = 1, count do
        if stride == 1 or (i % stride) == slot then
            processPlayer(others[i], env)
        end
    end

    if Cfg.EspBots then
        ensureNpcScan(now, env.camPos)
        local npcStride = 1
        if #npcHumanoids > 16 then npcStride = 2 end
        for i = 1, #npcHumanoids do
            if npcStride == 1 or (i % npcStride) == slot then
                processNPC(npcHumanoids[i], env)
            end
        end
        for i = 1, #npcProps do
            if npcStride == 1 or (i % npcStride) == slot then
                processNPC(npcProps[i], env)
            end
        end
    elseif next(npcStates) ~= nil then
        for _, st in pairs(npcStates) do hideAll(st) end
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

-- Scope-aware FOV: keeps the same angular cone hipfire vs ADS/scope. Base FOV
-- tracks the widest field the camera has shown (the unscoped value).
local baseFieldOfView = 70
local function effectiveFovPx(cam, basePx)
    local cur = (cam and tonumber(cam.FieldOfView)) or baseFieldOfView
    if cur > baseFieldOfView and cur <= 120 then baseFieldOfView = cur end
    if cur <= 0 or baseFieldOfView <= 0 then return basePx end
    local scale = math.tan(math.rad(cur) * 0.5) / math.tan(math.rad(baseFieldOfView) * 0.5)
    return basePx * math.clamp(scale, 0.12, 1.6)
end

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
    local fov = effectiveFovPx(cam, Cfg.AimFOV)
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
            local effRadius = effectiveFovPx(cam, Cfg.AimFOV)
            if fovLastRadius ~= effRadius then
                fovLastRadius = effRadius
                fovDrawing.Radius = effRadius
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
            local diameter = math.max(2, math.floor(effectiveFovPx(cam, Cfg.AimFOV) * 2))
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
    if Cfg.AimEngine == "Silent packet" then
        -- Packet engine reads the aim key/state itself (see mbIsActive); no camera motion.
        return
    end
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

-- Always drive the aimbot from RenderStepped (same loop ESP uses). BindToRenderStep
-- can be silently ignored by some executors or overridden by custom game cameras.
local usedBind = false
local aimFallbackConn = RunService.RenderStepped:Connect(aimRender)

-- Magic Bullet: target selection + hooks ------------------------------------------------------------------------------
local mouse = LocalPlayer:GetMouse()
local mbAimPos, mbAimPart, mbAimModel
local mbFrameHitOK = false

local MB_RAY_RADIUS = 6
local MB_ORIGIN_RADIUS = 15
local MB_ORIGIN_CHAR_RADIUS = 10
local MB_MAX_LEAD = 80
local MB_MAX_TABLE_DEPTH = 4

local function mbRollHit()
    return mbFrameHitOK == true
end

local mbVelCache = {}
local function mbEstimateVelocity(model, rootPos, now)
    local e = mbVelCache[model]
    if not e then
        mbVelCache[model] = { pos = rootPos, at = now, vel = Vector3.zero }
        return Vector3.zero
    end
    local dt = now - e.at
    if dt <= 0 or dt > 0.75 then
        e.pos = rootPos
        e.at = now
        e.vel = Vector3.zero
        return Vector3.zero
    end
    if dt >= 0.008 then
        local raw = (rootPos - e.pos) / dt
        local mag = raw.Magnitude
        if mag > 500 then raw = raw * (500 / mag) end
        e.vel = e.vel:Lerp(raw, 0.35)
        e.pos = rootPos
        e.at = now
    end
    if e.vel.Magnitude < 0.5 then return Vector3.zero end
    return e.vel
end

local function mbPickTarget(cam, now)
    local packetViaAim = Cfg.AimEnabled and Cfg.AimEngine == "Silent packet"
    local camPos = cam.CFrame.Position
    local vp = cam.ViewportSize
    local cx, cy = vp.X * 0.5, vp.Y * 0.5
    local fov = effectiveFovPx(cam, packetViaAim and Cfg.AimFOV or Cfg.MBFOV)
    local maxDist = packetViaAim and Cfg.AimMaxDistance or Cfg.MBMaxDistance
    local wantPart = packetViaAim and Cfg.AimTargetPart or Cfg.MBTargetPart
    local modeFov = (packetViaAim and Cfg.AimTargetMode or Cfg.MBTargetMode) == "FOV"
    local teamCheck = packetViaAim and Cfg.AimTeamCheck or Cfg.MBTeamCheck
    local npcTargets = packetViaAim and Cfg.AimTargetNPCs or Cfg.MBTargetNPCs
    local wallCheck = packetViaAim and Cfg.AimWallCheck or false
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
        for i = 1, #npcHumanoids do filter[#filter + 1] = npcHumanoids[i] end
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
    local bestScore, bestModel, bestPart, bestPos, bestRootPos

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
        bestModel, bestPart, bestPos = model, part, aimPos
        local root = model:FindFirstChild("HumanoidRootPart")
        if root and root:IsA("BasePart") then
            bestRootPos = root.Position
        else
            bestRootPos = aimPos
        end
    end

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr.UserId ~= LocalPlayer.UserId then
            local skip = teamCheck and areTeammates(plr, now)
            if not skip then
                local char = plr.Character
                if char then consider(char) end
            end
        end
    end

    if npcTargets then
        local limit = math.min(#npcHumanoids, MAX_AIM_NPCS)
        for i = 1, limit do
            local model = npcHumanoids[i]
            if model.Parent ~= nil then consider(model) end
        end
    end

    if not bestModel then return nil end

    local aimPos = bestPos
    if Cfg.MBLead and Cfg.MBLeadScale > 0 then
        local vel = mbEstimateVelocity(bestModel, bestRootPos, now)
        if vel.Magnitude > 0.5 then
            local dist = (bestPos - camPos).Magnitude
            local eta = dist / math.max(50, Cfg.MBBulletSpeed)
            local lead = vel * eta * (Cfg.MBLeadScale / 100)
            local lm = lead.Magnitude
            if lm > MB_MAX_LEAD then lead = lead * (MB_MAX_LEAD / lm) end
            aimPos = bestPos + lead
        end
    else
        mbVelCache[bestModel] = { pos = bestRootPos, at = now, vel = Vector3.zero }
    end

    return aimPos, bestPart, bestModel
end

-- Magic Bullet FOV circle ----------------------------------------------------------------------------------------------
local mbFovDrawing, mbFovFrame, mbFovFrameGui
local mbFovLastPos, mbFovLastRadius

local function mbEnsureFovVisual()
    if mbFovDrawing or mbFovFrame then return end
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
            mbFovDrawing = circle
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
    gui.Name = "Library_Universal_MBFOV"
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
    mbFovFrameGui = gui
    mbFovFrame = frame
end

local function mbUpdateFovVisual(cam)
    local packetViaAim = Cfg.AimEnabled and Cfg.AimEngine == "Silent packet"
    local show = cam ~= nil and Cfg.MBEnabled and not packetViaAim and Cfg.MBShowFOV and not Library.Unloaded
    if show then mbEnsureFovVisual() end
    if mbFovDrawing then
        if mbFovDrawing.Visible ~= show then mbFovDrawing.Visible = show end
        if show then
            local vp = cam.ViewportSize
            local cx, cy = vp.X * 0.5, vp.Y * 0.5
            if mbFovLastPos == nil or mbFovLastPos.X ~= cx or mbFovLastPos.Y ~= cy then
                mbFovLastPos = Vector2.new(cx, cy)
                mbFovDrawing.Position = mbFovLastPos
            end
            local effRadius = effectiveFovPx(cam, Cfg.MBFOV)
            if mbFovLastRadius ~= effRadius then
                mbFovLastRadius = effRadius
                mbFovDrawing.Radius = effRadius
            end
        end
    end
    if mbFovFrame then
        if mbFovFrameGui and mbFovFrameGui.Parent == nil then
            mbFovFrameGui = nil
            mbFovFrame = nil
            return
        end
        if mbFovFrame.Visible ~= show then mbFovFrame.Visible = show end
        if show then
            local vp = cam.ViewportSize
            local diameter = math.max(2, math.floor(effectiveFovPx(cam, Cfg.MBFOV) * 2))
            mbFovFrame.Position = UDim2.fromOffset(math.floor(vp.X * 0.5), math.floor(vp.Y * 0.5))
            mbFovFrame.Size = UDim2.fromOffset(diameter, diameter)
        end
    end
end

-- Magic Bullet hooks ---------------------------------------------------------------------------------------------------
local rawHookMethod = hookmetamethod
local rawGetNamecallMethod = getnamecallmethod
local rawNewCclosure = newcclosure
local rawGetRawMetatable = getrawmetatable
local rawSetReadonly = setreadonly

local function mbWrap(fn)
    if type(rawNewCclosure) == "function" then
        local ok, res = pcall(rawNewCclosure, fn)
        if ok and type(res) == "function" then return res end
    end
    return fn
end

local mbOldNamecall, mbOldIndex
local mbHookStatus = "hooks: none"

local MB_WEAPON_WORDS = {
    "fire", "shoot", "shot", "bullet", "projectile", "attack", "hit", "damage",
    "ray", "beam", "arrow", "cast", "throw", "blast", "gun", "weapon", "punch",
    "swing", "strike", "slash", "combat", "sword", "melee", "trigger",
    "snipe", "launch", "knife", "stab", "slice", "aim", "target",
}
local MB_BLOCK_WORDS = {
    "teleport", "move", "walk", "sprint", "jump", "dash", "position", "cframe",
    "vel", "speed", "cam", "view", "chat", "buy", "sell", "trade", "purchase",
    "claim", "inventory", "equip", "shop", "coin", "cash", "gem", "admin",
    "kick", "ban", "report", "friend", "party", "team", "join", "leave",
    "gamepass", "prompt", "music", "sound", "emote", "dance", "anim",
    "respawn", "checkpoint", "stage", "level", "mouse", "hitscan",
    "render", "rotate", "rotation", "place", "build", "delete", "destroy",
    "remove", "drag", "drop", "grab", "carry", "interact", "select", "vote",
    "map", "round", "timer", "ready", "start", "lobby", "queue", "spectate",
    "door", "key", "code", "spin", "wave", "tool", "number", "slot", "price",
}

local function mbHasWord(s, list)
    s = string.lower(s)
    for i = 1, #list do
        if string.find(s, list[i], 1, true) then return true end
    end
    return false
end

local function mbRemoteIsWeapon(name)
    if mbHasWord(name, MB_BLOCK_WORDS) and not mbHasWord(name, MB_WEAPON_WORDS) then return false end
    return mbHasWord(name, MB_WEAPON_WORDS)
end

local function mbArgsLookLikeFire(packed)
    local n = math.min(packed.n, 3)
    for i = 1, n do
        local v = packed[i]
        if typeof(v) == "string" and mbRemoteIsWeapon(v) then
            return true
        end
    end
    return false
end

local function mbShouldRewrite(remote, packed)
    if Cfg.MBRemoteMode == "All remotes" then return true end
    local ok, name = pcall(function() return remote.Name end)
    name = (ok and type(name) == "string") and name or ""
    if Cfg.MBRemoteMode == "Weapon names" then
        if mbRemoteIsWeapon(name) then return true end
        return mbArgsLookLikeFire(packed)
    end
    -- Smart: every remote not clearly belonging to movement / UI / economy.
    -- Pure string/number remotes pass through untouched because nothing in
    -- them is rewriteable.
    if mbHasWord(name, MB_BLOCK_WORDS) and not mbHasWord(name, MB_WEAPON_WORDS) then
        return false
    end
    return true
end

local function mbNearLocalCharacter(pos, radius)
    local ch = LocalPlayer.Character
    if not ch then return false end
    local n = 0
    for _, d in ipairs(ch:GetChildren()) do
        if d:IsA("BasePart") then
            n += 1
            if n > 30 then break end
            if (d.Position - pos).Magnitude <= radius then
                return true
            end
        end
    end
    return false
end

local function mbRewriteInstance(inst, aimPart, aimModel)
    if inst == nil or aimModel == nil then return nil end
    local lpChar = LocalPlayer.Character
    if lpChar then
        if inst == lpChar then return nil end
        local okd, desc = pcall(function() return inst:IsDescendantOf(lpChar) end)
        if okd and desc then return nil end
    end
    local isModelChar = inst:IsA("Model") and inst:FindFirstChildOfClass("Humanoid") ~= nil
    if inst == aimModel or isModelChar or inst:IsA("Humanoid") then
        if inst:IsA("Model") then return aimModel end
        if inst:IsA("Humanoid") then return aimModel:FindFirstChildOfClass("Humanoid") or inst end
        if inst:IsA("BasePart") then return aimPart end
        return nil
    end
    if inst:IsA("BasePart") or inst:IsA("Accessory") or inst:IsA("Accoutrement") then
        if inst:IsDescendantOf(aimModel) then return aimPart end
        local cur = inst
        for _ = 1, 10 do
            cur = cur.Parent
            if cur == nil or cur == Workspace then return nil end
            if cur:IsA("Model") and cur:FindFirstChildOfClass("Humanoid") then
                return aimPart
            end
        end
    end
    return nil
end

local function mbRewriteValue(v, ctx, depth)
    if depth > MB_MAX_TABLE_DEPTH then return v, false end
    local tv = typeof(v)
    if tv == "Vector3" then
        local mag = v.Magnitude
        if mag <= 0.001 then return v, false end
        if mag <= 3 then
            local dir = ctx.aimPos - ctx.camPos
            if dir.Magnitude > 0.01 then
                return dir.Unit * mag, true
            end
            return v, false
        end
        if (v - ctx.camPos).Magnitude > MB_ORIGIN_RADIUS
            and not (ctx.nearChar and ctx.nearChar(v, MB_ORIGIN_CHAR_RADIUS)) then
            return ctx.aimPos, true
        end
        return v, false
    elseif tv == "CFrame" then
        return CFrame.new(ctx.aimPos) * (v - v.Position), true
    elseif tv == "Vector2" then
        local spAim = ctx.spAim
        if spAim.Z > 0 and v.X >= 0 and v.Y >= 0 and v.X <= ctx.vp.X and v.Y <= ctx.vp.Y then
            return Vector2.new(spAim.X, spAim.Y), true
        end
        return v, false
    elseif tv == "Ray" then
        if (v.Origin - ctx.camPos).Magnitude <= MB_RAY_RADIUS
            or (ctx.nearChar and ctx.nearChar(v.Origin, MB_ORIGIN_CHAR_RADIUS)) then
            local dir = ctx.aimPos - v.Origin
            if dir.Magnitude > 0.1 then
                local range = math.max(v.Direction.Magnitude, dir.Magnitude + 1)
                return Ray.new(v.Origin, dir.Unit * range), true
            end
        end
        return v, false
    elseif tv == "Instance" and Cfg.MBRewriteInstances then
        local r = mbRewriteInstance(v, ctx.aimPart, ctx.aimModel)
        if r then return r, true end
        return v, false
    elseif tv == "table" then
        if ctx.seen[v] then return v, false end
        ctx.seen[v] = true
        local changed = false
        local copy = nil
        for k, item in pairs(v) do
            local nv, ch = mbRewriteValue(item, ctx, depth + 1)
            if ch then
                if not copy then
                    copy = {}
                    for k2, v2 in pairs(v) do copy[k2] = v2 end
                end
                copy[k] = nv
                changed = true
            end
        end
        ctx.seen[v] = nil
        if changed then return copy, true end
        return v, false
    end
    return v, false
end

local function mbRewriteFireArgs(origin, camPos, aimPos, aimPart, aimModel)
    local cam = Workspace.CurrentCamera
    if not cam then return nil end
    local ctx = {
        camPos = camPos,
        aimPos = aimPos,
        aimPart = aimPart,
        aimModel = aimModel,
        vp = cam.ViewportSize,
        spAim = cam:WorldToViewportPoint(aimPos),
        seen = {},
        nearChar = mbNearLocalCharacter,
    }
    local out, any = {}, false
    for i = 1, origin.n do
        local nv, ch = mbRewriteValue(origin[i], ctx, 1)
        out[i] = nv
        if ch then any = true end
    end
    if not any then return nil end
    out.n = origin.n
    return out
end

local function mbRewriteRaycall(method, self, ...)
    if self ~= Workspace then return nil end
    local cam = Workspace.CurrentCamera
    if not cam or not mbAimPos then return nil end
    local camPos = cam.CFrame.Position
    local args = table.pack(...)
    local origin, dirIndex
    if method == "Raycast" then
        origin = args[1]
        dirIndex = 2
    elseif method == "Spherecast" then
        origin = args[1]
        dirIndex = 3
    elseif method == "Blockcast" then
        origin = args[1]
        dirIndex = 3
    elseif method == "FindPartOnRay" or method == "FindPartOnRayWithIgnoreList" or method == "FindPartOnRayWithWhitelist" then
        local ray = args[1]
        if typeof(ray) ~= "Ray" then return nil end
        if (ray.Origin - camPos).Magnitude > MB_RAY_RADIUS
            and not mbNearLocalCharacter(ray.Origin, MB_ORIGIN_CHAR_RADIUS) then return nil end
        local dir = mbAimPos - ray.Origin
        if dir.Magnitude < 0.1 then return nil end
        local range = math.max(ray.Direction.Magnitude, dir.Magnitude + 1)
        args[1] = Ray.new(ray.Origin, dir.Unit * range)
        return args
    else
        return nil
    end
    if typeof(origin) ~= "Vector3" then return nil end
    local direction = args[dirIndex]
    if typeof(direction) ~= "Vector3" then return nil end
    if (origin - camPos).Magnitude > MB_RAY_RADIUS
        and not mbNearLocalCharacter(origin, MB_ORIGIN_CHAR_RADIUS) then return nil end
    local dir = mbAimPos - origin
    if dir.Magnitude < 0.1 then return nil end
    local range = math.max(direction.Magnitude, dir.Magnitude + 1)
    args[dirIndex] = dir.Unit * range
    return args
end

local function mbMouseRedirect(key, fallback)
    if mbIsActive() and Cfg.MBSilentAim and mbAimPos and mbRollHit() then
        local cam = Workspace.CurrentCamera
        if cam then
            local camPos = cam.CFrame.Position
            if key == "Hit" then
                local look = mbAimPos - camPos
                if look.Magnitude > 0.01 then
                    local cf = CFrame.lookAt(camPos, mbAimPos)
                    return cf - cf.Position + mbAimPos
                end
            elseif key == "Target" then
                if mbAimPart then return mbAimPart end
            elseif key == "TargetSurface" then
                return Enum.NormalId.Front
            elseif key == "UnitRay" then
                local dir = mbAimPos - camPos
                if dir.Magnitude > 0.05 then
                    return Ray.new(camPos, dir.Unit * 1000)
                end
            end
        end
    end
    return fallback(key)
end

local function mbIsRayMethod(method)
    return method == "Raycast" or method == "Spherecast" or method == "Blockcast"
        or method == "FindPartOnRay" or method == "FindPartOnRayWithIgnoreList"
        or method == "FindPartOnRayWithWhitelist"
end

local function mbNamecallHook(self, ...)
    if not mbIsActive() then
        return mbOldNamecall(self, ...)
    end
    local method = rawGetNamecallMethod()
    if method == "FireServer" or method == "InvokeServer" then
        if Cfg.MBMagicBullet and mbAimPos and mbRollHit() then
            local args = table.pack(...)
            if mbShouldRewrite(self, args) then
                local cam = Workspace.CurrentCamera
                if cam then
                    local ok, rewritten = pcall(mbRewriteFireArgs, args, cam.CFrame.Position, mbAimPos, mbAimPart, mbAimModel)
                    if ok and rewritten then
                        return mbOldNamecall(self, table.unpack(rewritten, 1, rewritten.n))
                    end
                end
            end
        end
        return mbOldNamecall(self, ...)
    elseif mbIsRayMethod(method) then
        if Cfg.MBSilentAim and mbAimPos and mbRollHit() then
            local ok, rewritten = pcall(mbRewriteRaycall, method, self, ...)
            if ok and rewritten then
                return mbOldNamecall(self, table.unpack(rewritten, 1, rewritten.n))
            end
        end
        return mbOldNamecall(self, ...)
    elseif method == "ViewportPointToRay" or method == "ScreenPointToRay" then
        if Cfg.MBSilentAim and mbAimPos and mbRollHit() then
            local cam = Workspace.CurrentCamera
            if cam and self == cam then
                local camPos = cam.CFrame.Position
                local dir = mbAimPos - camPos
                if dir.Magnitude > 0.05 then
                    return Ray.new(camPos, dir.Unit * 1000)
                end
            end
        end
        return mbOldNamecall(self, ...)
    end
    return mbOldNamecall(self, ...)
end

local function mbIndexHook(self, key)
    if self == mouse and (key == "Hit" or key == "Target" or key == "TargetSurface" or key == "UnitRay") then
        return mbMouseRedirect(key, function(k) return mbOldIndex(self, k) end)
    end
    return mbOldIndex(self, key)
end

local function mbInstallHooks()
    local namecallOn, indexOn, mouseOn = false, false, false
    if type(rawHookMethod) == "function" then
        if type(rawGetNamecallMethod) == "function" then
            pcall(function()
                mbOldNamecall = rawHookMethod(game, "__namecall", mbWrap(mbNamecallHook))
                namecallOn = mbOldNamecall ~= nil
            end)
        end
        pcall(function()
            mbOldIndex = rawHookMethod(game, "__index", mbWrap(mbIndexHook))
            indexOn = mbOldIndex ~= nil
        end)
    end
    if type(rawGetRawMetatable) == "function" and type(rawSetReadonly) == "function" then
        pcall(function()
            local mmt = rawGetRawMetatable(mouse)
            if mmt == nil then return end
            local gameMt = rawGetRawMetatable(game)
            if gameMt ~= nil and rawequal(mmt, gameMt) then
                mouseOn = true
                return
            end
            local oldMouseIndex = rawget(mmt, "__index")
            if type(oldMouseIndex) ~= "function" then return end
            rawSetReadonly(mmt, false)
            mmt.__index = mbWrap(function(self, key)
                return mbMouseRedirect(key, function(k) return oldMouseIndex(self, k) end)
            end)
            rawSetReadonly(mmt, true)
            mouseOn = true
        end)
    end
    if not mouseOn and type(rawHookMethod) == "function" then
        pcall(function()
            local oldMouseHook = rawHookMethod(mouse, "__index", mbWrap(function(self, key)
                return mbMouseRedirect(key, function(k) return oldMouseHook(self, k) end)
            end))
            mouseOn = oldMouseHook ~= nil
        end)
    end
    local function yn(b) return b and "on" or "off" end
    mbHookStatus = "hooks: namecall " .. yn(namecallOn) .. " | index " .. yn(indexOn) .. " | mouse " .. yn(mouseOn)
end
mbInstallHooks()
pcall(function()
    Library:Notify({ Title = "Magic Bullet", Description = mbHookStatus })
end)


-- Magic Bullet: projectile tracking ------------------------------------------------------------------------------------
local MB_MAX_PART_SIZE = 12
local MB_TRACK_LIFETIME = 4
local MB_MAX_TRACKED = 128
local MB_RENDER_NAME = "Universal_MB_Render"

local mbTrackedBullets = {}
local mbWatched = {}
local mbPending = {}
local mbTrackedCount = 0

local function mbIsBodyPartName(name)
    return name == "HumanoidRootPart" or name == "Head" or BODY_NAMES[name] == true
end

local function mbExcludedPart(part)
    if not part:IsA("BasePart") then return true end
    if part:FindFirstAncestorWhichIsA("Tool") ~= nil then return true end
    if part:FindFirstAncestorWhichIsA("Accoutrement") ~= nil then return true end
    if part:FindFirstAncestorWhichIsA("Accessory") ~= nil then return true end
    local cam = Workspace.CurrentCamera
    if cam and part:IsDescendantOf(cam) then return true end
    if mbIsBodyPartName(part.Name) then return true end
    -- Any player character (including local player) is off limits.
    for _, p in ipairs(Players:GetPlayers()) do
        local ch = p.Character
        if ch and part:IsDescendantOf(ch) then return true end
    end
    -- Never touch character rigs that are not yet attached to Player.Character:
    -- walk ancestors and bail on any Model carrying a Humanoid or root part.
    local anc = part.Parent
    local depth = 0
    while anc ~= nil and anc ~= Workspace and depth < 8 do
        depth += 1
        if anc:IsA("Model") then
            local hum = anc:FindFirstChildOfClass("Humanoid")
            local root = anc:FindFirstChild("HumanoidRootPart")
            if hum ~= nil or root ~= nil then return true end
        end
        anc = anc.Parent
    end
    -- If the part is welded/constrained to a character part, skip it too.
    local okRoot, rootPart = pcall(function() return part.AssemblyRootPart end)
    if okRoot and rootPart ~= nil and rootPart ~= part then
        if mbIsBodyPartName(rootPart.Name) then return true end
        local rootAnc = rootPart.Parent
        local d2 = 0
        while rootAnc ~= nil and rootAnc ~= Workspace and d2 < 8 do
            d2 += 1
            if rootAnc:IsA("Model") and rootAnc:FindFirstChildOfClass("Humanoid") ~= nil then
                return true
            end
            rootAnc = rootAnc.Parent
        end
    end
    return false
end

local function mbOnDescendantAdded(inst)
    local packetViaAim = Cfg.AimEnabled and Cfg.AimEngine == "Silent packet"
    if (not Cfg.MBEnabled and not packetViaAim) or not Cfg.MBBulletTrack or Library.Unloaded then return end
    if not inst:IsA("BasePart") then return end
    if mbIsBodyPartName(inst.Name) then return end
    if #mbPending >= 300 then return end
    mbPending[#mbPending + 1] = inst
end

local function mbUpdateBullets(now, cam, aimPos, dt)
    local camPos = cam.CFrame.Position
    local radius = Cfg.MBTrackRadius

    if #mbPending > 0 then
        local batch = mbPending
        mbPending = {}
        for i = 1, #batch do
            local part = batch[i]
            if part.Parent ~= nil and mbTrackedBullets[part] == nil and mbWatched[part] == nil and not mbExcludedPart(part) then
                local sz = part.Size
                local maxDim = math.max(sz.X, sz.Y, sz.Z)
                if maxDim <= MB_MAX_PART_SIZE and not (part.Anchored and maxDim > 4) then
                    local dist = (part.Position - camPos).Magnitude
                    if dist <= radius then
                        if part.Anchored then
                            mbWatched[part] = { pos = part.Position, at = now }
                        elseif mbTrackedCount < MB_MAX_TRACKED then
                            mbTrackedBullets[part] = { expires = now + MB_TRACK_LIFETIME, origin = part.Position, born = now }
                            mbTrackedCount += 1
                        end
                    end
                end
            end
        end
    end

    for part, w in pairs(mbWatched) do
        if part.Parent == nil or now - w.at > 1.2 or mbExcludedPart(part) then
            mbWatched[part] = nil
        elseif (part.Position - w.pos).Magnitude > 0.25 then
            mbWatched[part] = nil
            if mbTrackedCount < MB_MAX_TRACKED then
                mbTrackedBullets[part] = { expires = now + MB_TRACK_LIFETIME, origin = part.Position, born = now }
                mbTrackedCount += 1
            end
        end
    end

    for part, tb in pairs(mbTrackedBullets) do
        local pos = part.Position
        local dead = part.Parent == nil or now > tb.expires or (pos - camPos).Magnitude > radius * 2.5
        if not dead and mbExcludedPart(part) then dead = true end
        if dead then
            mbTrackedBullets[part] = nil
            mbTrackedCount -= 1
        elseif aimPos then
            local dir = aimPos - pos
            local d = dir.Magnitude
            if d > 0.05 then
                local unit = dir / d
                local speed = Cfg.MBBulletSpeed
                if part.Anchored then
                    part.CFrame = part.CFrame + unit * math.min(d, speed * dt)
                else
                    local cur = part.AssemblyLinearVelocity.Magnitude
                    if cur > speed then speed = cur end
                    part.AssemblyLinearVelocity = unit * speed
                    part.CFrame = part.CFrame + unit * math.min(d, speed * dt)
                end
            end
        end
    end
end

local function mbClearBullets()
    mbTrackedBullets = {}
    mbWatched = {}
    mbPending = {}
    mbTrackedCount = 0
end

-- Magic Bullet main loop -----------------------------------------------------------------------------------------------
local function mbRender(dt)
    if Library.Unloaded then return end
    local now = os.clock()
    local cam = Workspace.CurrentCamera
    local packetViaAim = Cfg.AimEnabled and Cfg.AimEngine == "Silent packet"
    if (not Cfg.MBEnabled and not packetViaAim) or not cam then
        mbAimPos, mbAimPart, mbAimModel = nil, nil, nil
        mbFrameHitOK = false
        mbUpdateFovVisual(nil)
        if mbTrackedCount > 0 or next(mbWatched) ~= nil or #mbPending > 0 then mbClearBullets() end
        return
    end
    mbUpdateFovVisual(cam)
    ensureNpcScan(now, cam.CFrame.Position)

    local steeringPos
    if mbIsActive() then
        mbFrameHitOK = Cfg.MBHitChance >= 100 or (math.random() * 100 <= Cfg.MBHitChance)
        local aimPos, part, model = mbPickTarget(cam, now)
        mbAimPos, mbAimPart, mbAimModel = aimPos, part, model
        steeringPos = aimPos
    else
        mbFrameHitOK = false
        mbAimPos, mbAimPart, mbAimModel = nil, nil, nil
    end

    if Cfg.MBBulletTrack then
        local step = math.clamp(tonumber(dt) or 0.016, 0, 0.1)
        mbUpdateBullets(now, cam, steeringPos, step)
    elseif mbTrackedCount > 0 or next(mbWatched) ~= nil or #mbPending > 0 then
        mbClearBullets()
    end
end

-- Trigger bot engine (block-scoped: keeps main chunk local count under Luau's 200-register cap) ------------------------
do
local TRIG_FIRE_COOLDOWN = 0.12
local TRIG_MAX_FOV = 300
local trigLastShot = 0
local trigAcquiredAt = nil
local trigLocked = nil
local trigFovDrawing, trigFovLastR
local trigRayParams

local function trigBindKeyName()
    local el = Library.Options["Trig_Key"]
    local v = el and el.Value
    if typeof(v) == "EnumItem" then return v.Name end
    return v
end

local function trigActive()
    if not Cfg.TrigEnabled or Library.Unloaded then return false end
    if Cfg.TrigActivation == "Always" then return true end
    if Cfg.TrigActivation == "Toggle key" then return Cfg.TrigToggled end
    return Cfg.TrigHolding
end

local function trigGetRayParams()
    if trigRayParams then return trigRayParams end
    local rp = RaycastParams.new()
    local ok = pcall(function() rp.FilterType = Enum.RaycastFilterType.Exclude end)
    if not ok then pcall(function() rp.FilterType = Enum.RaycastFilterType.Blacklist end) end
    rp.IgnoreWater = true
    trigRayParams = rp
    return rp
end

local function trigFilterList(extra)
    local filter = {}
    local char = LocalPlayer.Character
    if char then filter[#filter + 1] = char end
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then filter[#filter + 1] = p.Character end
    end
    for i = 1, #npcHumanoids do filter[#filter + 1] = npcHumanoids[i] end
    if extra then filter[#filter + 1] = extra end
    return filter
end

local function trigFire()
    if type(mouse1click) == "function" then
        local ok = pcall(mouse1click)
        if ok then return true end
    end
    local char = LocalPlayer.Character
    local tool = char and char:FindFirstChildOfClass("Tool")
    if tool then
        local ok = pcall(function() tool:Activate() end)
        if ok then return true end
    end
    return false
end

local function trigResolveTarget(inst)
    local node = inst
    local depth = 0
    while node ~= nil and node ~= Workspace and depth < 8 do
        depth += 1
        if node:IsA("Model") then
            local hum = node:FindFirstChildOfClass("Humanoid")
            if hum then
                if hum.Health > 0 then return node end
                return nil
            end
        end
        node = node.Parent
    end
    return nil
end

local function trigTargetAllowed(model, now)
    local plr = Players:GetPlayerFromCharacter(model)
    if plr then
        if plr == LocalPlayer then return false end
        if Cfg.TrigTeamCheck and areTeammates(plr, now) then return false end
        return true
    end
    return Cfg.TrigBots == true
end

-- Picks the nearest-to-crosshair visible enemy inside Trigger FOV.
local function trigPickTarget(cam, now, origin, range, fovPx)
    local vp = cam.ViewportSize
    local cx, cy = vp.X * 0.5, vp.Y * 0.5
    local bestModel, bestScore, bestPart
    local params = trigGetRayParams()

    local function consider(model)
        if model == nil or model.Parent == nil then return end
        local hum = model:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return end
        if not trigTargetAllowed(model, now) then return end
        local part = model:FindFirstChild("Head")
        if not (part and part:IsA("BasePart")) then
            part = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
        end
        if not (part and part:IsA("BasePart")) then return end
        local pos = part.Position
        local dist = (pos - origin).Magnitude
        if dist < 1 or dist > range then return end
        local sp = cam:WorldToViewportPoint(pos)
        if sp.Z <= 0 then return end
        local dx, dy = sp.X - cx, sp.Y - cy
        local screenDist = math.sqrt(dx * dx + dy * dy)
        if fovPx > 0 and screenDist > fovPx then return end
        if bestScore and screenDist >= bestScore then return end
        if Cfg.TrigWallCheck then
            params.FilterDescendantsInstances = trigFilterList(model)
            local okR, res = pcall(function() return Workspace:Raycast(origin, pos - origin, params) end)
            if okR and res ~= nil and not res.Instance:IsDescendantOf(model) then return end
        end
        bestScore, bestModel, bestPart = screenDist, model, part
    end

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr.UserId ~= LocalPlayer.UserId then
            consider(plr.Character)
        end
    end
    if Cfg.TrigBots then
        local limit = math.min(#npcHumanoids, MAX_AIM_NPCS)
        for i = 1, limit do consider(npcHumanoids[i]) end
    end
    return bestModel, bestScore, bestPart
end

-- Strict crosshair path: single centre ray (used when Trigger FOV = 0).
local function trigCrosshairTarget(cam, now, origin, range)
    local params = trigGetRayParams()
    local filter = {}
    local char = LocalPlayer.Character
    if char then filter[1] = char end
    params.FilterDescendantsInstances = filter
    local ok, res = pcall(function() return Workspace:Raycast(origin, cam.CFrame.LookVector * range, params) end)
    if not ok or not res or not res.Instance then return nil end
    local model = trigResolveTarget(res.Instance)
    if not model then return nil end
    if not trigTargetAllowed(model, now) then return nil end
    return model
end

local function trigEnsureFovVisual()
    if trigFovDrawing then return end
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
        if ok and circle then trigFovDrawing = circle end
    end
end

local function trigUpdateFovVisual(cam)
    local show = cam ~= nil and trigActive() and Cfg.TrigShowFOV and (tonumber(Cfg.TrigFOV) or 0) > 0 and not Library.Unloaded
    if show then trigEnsureFovVisual() end
    if not trigFovDrawing then return end
    if trigFovDrawing.Visible ~= show then trigFovDrawing.Visible = show end
    if not show then return end
    local vp = cam.ViewportSize
    trigFovDrawing.Position = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
    local r = math.clamp(effectiveFovPx(cam, tonumber(Cfg.TrigFOV) or 0), 1, TRIG_MAX_FOV * 1.6)
    if trigFovLastR ~= r then
        trigFovLastR = r
        trigFovDrawing.Radius = r
    end
end

local function trigRender()
    local cam = Workspace.CurrentCamera
    if not trigActive() then
        trigAcquiredAt = nil
        trigLocked = nil
        if trigFovDrawing and trigFovDrawing.Visible then trigFovDrawing.Visible = false end
        return
    end
    trigUpdateFovVisual(cam)
    if UIS:GetFocusedTextBox() then
        trigAcquiredAt = nil
        return
    end
    if not cam then return end
    local now = os.clock()
    if now - trigLastShot < TRIG_FIRE_COOLDOWN then return end

    local origin = cam.CFrame.Position
    local range = math.clamp(tonumber(Cfg.TrigRange) or 500, 20, 1000)
    local fovPx = math.clamp(tonumber(Cfg.TrigFOV) or 0, 0, TRIG_MAX_FOV)

    local targetModel
    if fovPx <= 0 then
        targetModel = trigCrosshairTarget(cam, now, origin, range)
    else
        targetModel = trigPickTarget(cam, now, origin, range, effectiveFovPx(cam, fovPx))
    end

    if not targetModel then
        trigAcquiredAt = nil
        trigLocked = nil
        return
    end

    if targetModel ~= trigLocked then
        trigLocked = targetModel
        trigAcquiredAt = now
        return
    end
    local delay = math.clamp(tonumber(Cfg.TrigDelay) or 70, 20, 250) / 1000
    if trigAcquiredAt and (now - trigAcquiredAt) >= delay then
        local chance = math.clamp(tonumber(Cfg.TrigHitChance) or 100, 1, 100)
        if chance >= 100 or (math.random() * 100 <= chance) then
            if trigFire() then trigLastShot = now end
        end
    end
end

Cfg._TrigBindKeyName = trigBindKeyName
Cfg._TrigRender = trigRender
Cfg._TrigCleanup = function()
    trigRayParams = nil
    trigAcquiredAt = nil
    trigLocked = nil
    if trigFovDrawing then
        pcall(function() trigFovDrawing:Remove() end)
        trigFovDrawing = nil
    end
end
end

-- Misc: Anti-AFK, Grass off, Crates off, Potato mode -------------------------------------------------------------------
do
local miscHidden = {}
local miscScanAt = 0
local MISC_SCAN_INTERVAL = 1.5
local MISC_SCAN_BUDGET = 8000
local MISC_GRASS_WORDS = { "grass", "foliage", "weed" }
local MISC_CRATE_WORDS = { "crate" }

local function miscNameMatches(name, words)
    local ln = string.lower(name)
    for _, w in ipairs(words) do
        if string.find(ln, w, 1, true) then return true end
    end
    return false
end

local function miscShouldHide(inst)
    if not inst:IsA("BasePart") then return false end
    if Cfg.MiscGrassOff and miscNameMatches(inst.Name, MISC_GRASS_WORDS) then return true end
    if Cfg.MiscCratesOff and miscNameMatches(inst.Name, MISC_CRATE_WORDS) then return true end
    return false
end

local function miscRestore()
    for part, orig in pairs(miscHidden) do
        pcall(function() part.Transparency = orig end)
    end
    miscHidden = {}
end

local function miscApply(now)
    local anyOn = Cfg.MiscGrassOff or Cfg.MiscCratesOff
    if not anyOn then
        if next(miscHidden) ~= nil then miscRestore() end
        return
    end
    if now - miscScanAt < MISC_SCAN_INTERVAL then return end
    miscScanAt = now

    local ok, list = pcall(function() return Workspace:GetDescendants() end)
    if ok and type(list) == "table" then
        local limit = math.min(#list, MISC_SCAN_BUDGET)
        for i = 1, limit do
            local inst = list[i]
            if inst:IsA("BasePart") and miscHidden[inst] == nil and miscShouldHide(inst) then
                local tr = inst.Transparency
                if tr < 1 then
                    miscHidden[inst] = tr
                    pcall(function() inst.Transparency = 1 end)
                end
            end
        end
    end
    -- Restore parts that no longer match or left the workspace.
    for part, orig in pairs(miscHidden) do
        if part.Parent == nil then
            miscHidden[part] = nil
        elseif not miscShouldHide(part) then
            pcall(function() part.Transparency = orig end)
            miscHidden[part] = nil
        end
    end
end

local function miscGetQuality()
    local ok, s = pcall(settings)
    if not ok or s == nil then return nil, nil end
    local okQ, q = pcall(function() return s.Rendering.QualityLevel end)
    if okQ then return s, q end
    return nil, nil
end

local miscQualitySaved = nil
local miscQualitySet = false
local function miscPotatoApply()
    if Cfg.MiscPotato then
        if not miscQualitySet then
            local s, q = miscGetQuality()
            if s then
                miscQualitySaved = q
                pcall(function() s.Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
                miscQualitySet = true
            end
        end
    elseif miscQualitySet then
        local s = miscGetQuality()
        if s then
            pcall(function() s.Rendering.QualityLevel = miscQualitySaved or Enum.QualityLevel.Automatic end)
        end
        miscQualitySet = false
    end
end

local function miscRender()
    if Library.Unloaded then return end
    miscPotatoApply()
    miscApply(os.clock())
end

local function miscAntiAFK()
    if not Cfg.MiscAntiAFK or Library.Unloaded then return end
    local ok, vu = pcall(function() return game:GetService("VirtualUser") end)
    if not ok or not vu then return end
    pcall(function()
        vu:CaptureController()
        vu:ClickButton2(Vector2.new())
    end)
end

Cfg._MiscRender = miscRender
Cfg._MiscAntiAFK = miscAntiAFK
Cfg._Cleanup = function()
    miscRestore()
    if miscQualitySet then
        Cfg.MiscPotato = false
        miscPotatoApply()
    end
end
end

-- Wiring ---------------------------------------------------------------------------------------------------------------
local conns = {}
local mbUsedBind = false
table.insert(conns, RunService.RenderStepped:Connect(mbRender))
table.insert(conns, RunService.RenderStepped:Connect(Cfg._TrigRender))
table.insert(conns, RunService.RenderStepped:Connect(Cfg._MiscRender))
table.insert(conns, Workspace.DescendantAdded:Connect(mbOnDescendantAdded))
table.insert(conns, RunService.RenderStepped:Connect(espRender))
table.insert(conns, LocalPlayer.Idled:Connect(Cfg._MiscAntiAFK))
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
table.insert(conns, UIS.InputBegan:Connect(function(input)
    if Library.Unloaded then return end
    if UIS:GetFocusedTextBox() then return end
    if inputMatchesKey(input, mbBindKeyName()) then
        mbHoldingKey = true
        if Cfg.MBActivation == "Toggle key" then
            mbToggledOn = not mbToggledOn
        end
    end
end))
table.insert(conns, UIS.InputEnded:Connect(function(input)
    if inputMatchesKey(input, mbBindKeyName()) then
        mbHoldingKey = false
    end
end))
table.insert(conns, UIS.InputBegan:Connect(function(input)
    if Library.Unloaded then return end
    if UIS:GetFocusedTextBox() then return end
    if inputMatchesKey(input, Cfg._TrigBindKeyName()) then
        Cfg.TrigHolding = true
        if Cfg.TrigActivation == "Toggle key" then
            Cfg.TrigToggled = not Cfg.TrigToggled
        end
    end
end))
table.insert(conns, UIS.InputEnded:Connect(function(input)
    if inputMatchesKey(input, Cfg._TrigBindKeyName()) then
        Cfg.TrigHolding = false
    end
end))
-- Direct mouse button fallbacks: games that lock the cursor / swallow UIS input
-- still fire Mouse.Button1Down/Button2Down.
table.insert(conns, mouse.Button1Down:Connect(function()
    if Library.Unloaded or UIS:GetFocusedTextBox() then return end
    local k = bindKeyName()
    if k == "MB1" then holdingKey = true end
    local mk = mbBindKeyName()
    if mk == "MB1" then mbHoldingKey = true end
    if Cfg._TrigBindKeyName() == "MB1" then
        Cfg.TrigHolding = true
        if Cfg.TrigActivation == "Toggle key" then Cfg.TrigToggled = not Cfg.TrigToggled end
    end
end))
table.insert(conns, mouse.Button1Up:Connect(function()
    if bindKeyName() == "MB1" then holdingKey = false end
    if mbBindKeyName() == "MB1" then mbHoldingKey = false end
    if Cfg._TrigBindKeyName() == "MB1" then Cfg.TrigHolding = false end
end))
table.insert(conns, mouse.Button2Down:Connect(function()
    if Library.Unloaded or UIS:GetFocusedTextBox() then return end
    local k = bindKeyName()
    if k == "MB2" then holdingKey = true end
    local mk = mbBindKeyName()
    if mk == "MB2" then mbHoldingKey = true end
    if Cfg._TrigBindKeyName() == "MB2" then
        Cfg.TrigHolding = true
        if Cfg.TrigActivation == "Toggle key" then Cfg.TrigToggled = not Cfg.TrigToggled end
    end
end))
table.insert(conns, mouse.Button2Up:Connect(function()
    if bindKeyName() == "MB2" then holdingKey = false end
    if mbBindKeyName() == "MB2" then mbHoldingKey = false end
    if Cfg._TrigBindKeyName() == "MB2" then Cfg.TrigHolding = false end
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
    if mbUsedBind then
        pcall(function() RunService:UnbindFromRenderStep(MB_RENDER_NAME) end)
    end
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
    mbClearBullets()
    mbVelCache = {}
    mbAimPos, mbAimPart, mbAimModel = nil, nil, nil
    if Cfg._TrigCleanup then pcall(Cfg._TrigCleanup) end
    if Cfg._Cleanup then pcall(Cfg._Cleanup) end
    if mbFovDrawing then
        pcall(function() mbFovDrawing:Remove() end)
        mbFovDrawing = nil
    end
    if mbFovFrameGui then
        pcall(function() mbFovFrameGui:Destroy() end)
        mbFovFrameGui = nil
        mbFovFrame = nil
    end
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
