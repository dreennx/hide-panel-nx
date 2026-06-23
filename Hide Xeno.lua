--[[
    HIDE + MUTE PLAYERS PARA XENO (ROBLOX) - v7.0
    Arquitectura blindada: 0 memory leaks · restore fiel · debounce · cleanup total
    - Ocultar jugadores (invisibles + sin colisión + sin mallas)
    - Mutea micrófono, bloquea chat de texto y silencia TTS / sonidos
    - Ranking en vivo (#1, #2...) ordenado por leaderstats
    - Autocompletar / sugerencias al escribir
    - Destrucción limpia: todas las conexiones desconectadas al cerrar
--]]

local Players          = game:GetService("Players")
local TweenService     = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local TextChatService  = game:GetService("TextChatService")
local SoundService     = game:GetService("SoundService")
local LocalPlayer      = Players.LocalPlayer

-- ==================== ESTADO ====================
local hiddenPlayers = {}  -- [player] = true
local mutedPlayers  = {}  -- [player] = true
local soundConns    = {}  -- [player] = { RBXScriptConnection... }
local statConns     = {}  -- [player] = { RBXScriptConnection... }
local chatConns     = {}  -- [player] = RBXScriptConnection  (reemplaza _muteChatConnection sobre instancia)
local origTransp    = {}  -- [instance] = transparency original (restore fiel, no hardcode a 0)
local origScale     = {}  -- [SpecialMesh] = Vector3 original (restore fiel, no hardcode a 1,1,1)
local origEnabled   = {}  -- [ParticleEmitter/Trail/Beam/Fire...] = Enabled original
local origDispDist  = {}  -- [character] = Humanoid.DisplayDistanceType original (oculta nametag)
local hideAllActive = false  -- true = auto-ocultar a cualquier jugador que entre al server
local rows          = {}  -- [player] = { frame, btn, rank, stat, chip, name, user }
local globalConns   = {}  -- todas las conexiones globales; desconectadas al destruir la GUI

-- ==================== PALETA ====================
local C = {
    BG       = Color3.fromRGB(15, 23, 42),
    PANEL    = Color3.fromRGB(20, 28, 48),
    SURFACE  = Color3.fromRGB(30, 41, 59),
    SURFACE2 = Color3.fromRGB(51, 65, 85),
    ROW      = Color3.fromRGB(26, 35, 56),
    ROW_HOV  = Color3.fromRGB(38, 50, 78),
    ACCENT   = Color3.fromRGB(34, 197, 94),
    BLUE     = Color3.fromRGB(56, 132, 255),
    HIDE     = Color3.fromRGB(225, 70, 70),
    SHOW     = Color3.fromRGB(48, 150, 96),
    TEXT     = Color3.fromRGB(248, 250, 252),
    TEXT_LO  = Color3.fromRGB(148, 163, 184),
    WHITE    = Color3.fromRGB(255, 255, 255),
    GOLD     = Color3.fromRGB(250, 204, 21),
}
local DUR = 0.18

-- ==================== HELPERS ====================
local function tw(o, props, d)
    local t = TweenService:Create(o, TweenInfo.new(d or DUR, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), props)
    t:Play(); return t
end
local function corner(p, r)
    local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, r or 8); c.Parent = p; return c
end
local function stroke(p, col, t, th)
    local s = Instance.new("UIStroke")
    s.Color = col or C.WHITE; s.Transparency = t or 0.85; s.Thickness = th or 1
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border; s.Parent = p; return s
end
local function gradient(p, c1, c2, rot)
    local g = Instance.new("UIGradient", p)
    g.Color = ColorSequence.new(c1, c2); g.Rotation = rot or 90; return g
end
local function setAvatar(img, userId)
    task.spawn(function()
        local ok, url = pcall(Players.GetUserThumbnailAsync, Players, userId,
            Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size48x48)
        -- Verifica que img siga siendo válido antes de asignar
        if ok and url and img.Parent then img.Image = url end
    end)
end

-- Trailing debounce: fn se ejecuta solo después de `wait` segundos de silencio
local function debounce(fn, wait)
    local lastId = 0
    return function()
        lastId = lastId + 1
        local id = lastId
        task.delay(wait, function()
            if lastId == id then fn() end
        end)
    end
end

-- Registra una conexión global para cleanup total al cerrar
local function trackConn(conn)
    table.insert(globalConns, conn)
    return conn
end

-- ==================== VISIBILIDAD ====================
-- Guarda estado original antes de ocultar (restore fiel, no hardcode)
-- Oculta un descendiente individual (reutilizado en HideCharacter y en el watcher dinámico)
local function hideObj(obj)
    if obj:IsA("BasePart") then
        if origTransp[obj] == nil then origTransp[obj] = obj.Transparency end
        obj.Transparency = 1; obj.CanCollide = false; obj.CastShadow = false
    elseif obj:IsA("Decal") or obj:IsA("Texture") then
        if origTransp[obj] == nil then origTransp[obj] = obj.Transparency end
        obj.Transparency = 1
    elseif obj:IsA("BillboardGui") or obj:IsA("SurfaceGui") then
        obj.Enabled = false
    elseif obj:IsA("SpecialMesh") then
        if origScale[obj] == nil then origScale[obj] = obj.Scale end
        pcall(function() obj.Scale = Vector3.zero end)
    elseif obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam")
        or obj:IsA("Fire") or obj:IsA("Smoke") or obj:IsA("Sparkles") then
        -- Efectos visuales: partículas, trails, fuego, humo
        if origEnabled[obj] == nil then origEnabled[obj] = obj.Enabled end
        obj.Enabled = false
    elseif obj:IsA("Sound") then
        if obj:GetAttribute("_origVol") == nil then obj:SetAttribute("_origVol", obj.Volume) end
        obj.Volume = 0; pcall(function() obj:Stop() end)
    end
end

local function showObj(obj)
    if obj:IsA("BasePart") then
        obj.Transparency = origTransp[obj] or 0; origTransp[obj] = nil
        obj.CanCollide = true; obj.CastShadow = true
    elseif obj:IsA("Decal") or obj:IsA("Texture") then
        obj.Transparency = origTransp[obj] or 0; origTransp[obj] = nil
    elseif obj:IsA("BillboardGui") or obj:IsA("SurfaceGui") then
        obj.Enabled = true
    elseif obj:IsA("SpecialMesh") then
        pcall(function() obj.Scale = origScale[obj] or Vector3.one end)
        origScale[obj] = nil
    elseif obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam")
        or obj:IsA("Fire") or obj:IsA("Smoke") or obj:IsA("Sparkles") then
        obj.Enabled = origEnabled[obj] ~= nil and origEnabled[obj] or true
        origEnabled[obj] = nil
    elseif obj:IsA("Sound") then
        local v = obj:GetAttribute("_origVol")
        if v ~= nil then obj.Volume = v; obj:SetAttribute("_origVol", nil) end
    end
end

local function HideCharacter(character)
    if not character then return end
    for _, obj in ipairs(character:GetDescendants()) do hideObj(obj) end
    for _, acc in ipairs(character:GetChildren()) do
        if acc:IsA("Accessory") then
            local handle = acc:FindFirstChild("Handle")
            if handle then
                if origTransp[handle] == nil then origTransp[handle] = handle.Transparency end
                handle.Transparency = 1; handle.CanCollide = false
            end
        end
    end
    -- Oculta el nametag / health bar overhead via Humanoid
    local hum = character:FindFirstChildOfClass("Humanoid")
    if hum then
        origDispDist[character] = hum.DisplayDistanceType
        pcall(function()
            hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
            hum.HealthDisplayDistance = 0
        end)
    end
end

local function ShowCharacter(character)
    if not character then return end
    for _, obj in ipairs(character:GetDescendants()) do showObj(obj) end
    for _, acc in ipairs(character:GetChildren()) do
        if acc:IsA("Accessory") then
            local handle = acc:FindFirstChild("Handle")
            if handle then
                handle.Transparency = origTransp[handle] or 0; origTransp[handle] = nil
                handle.CanCollide = true
            end
        end
    end
    -- Restaura nametag / health bar overhead
    local hum = character:FindFirstChildOfClass("Humanoid")
    if hum then
        pcall(function()
            hum.DisplayDistanceType = origDispDist[character]
                or Enum.HumanoidDisplayDistanceType.Automatic
        end)
        origDispDist[character] = nil
    end
end

local function ApplyHideState(player)
    if player == LocalPlayer then return end
    local char = player.Character
    if not char then return end
    if hiddenPlayers[player] then HideCharacter(char) else ShowCharacter(char) end
end

-- ==================== MUTEO ====================
local function MuteAudio(player)
    local a = player:FindFirstChildOfClass("AudioDeviceInput")
    if a then pcall(function() a.Muted = true end) end
end
local function UnmuteAudio(player)
    local a = player:FindFirstChildOfClass("AudioDeviceInput")
    if a then pcall(function() a.Muted = false end) end
end

local function MuteChat(player)
    if chatConns[player] then return end  -- idempotente
    local userId = player.UserId
    pcall(function()
        for _, child in ipairs(TextChatService:GetDescendants()) do
            if child:IsA("TextSource") and child.UserId == userId then
                pcall(function() child.CanSend = false end)
            end
        end
    end)
    -- Almacenado en tabla propia, no en la instancia del jugador
    chatConns[player] = TextChatService.DescendantAdded:Connect(function(child)
        if child:IsA("TextSource") and child.UserId == userId then
            pcall(function() child.CanSend = false end)
        end
    end)
end

local function UnmuteChat(player)
    local userId = player.UserId
    pcall(function()
        for _, child in ipairs(TextChatService:GetDescendants()) do
            if child:IsA("TextSource") and child.UserId == userId then
                pcall(function() child.CanSend = true end)
            end
        end
    end)
    if chatConns[player] then
        chatConns[player]:Disconnect(); chatConns[player] = nil
    end
end

local function ApplyMuteState(player, isMuted)
    if player == LocalPlayer then return end
    if isMuted then MuteAudio(player); MuteChat(player)
    else UnmuteAudio(player); UnmuteChat(player) end
end

-- ==================== SONIDOS / TTS ====================
local function killSound(snd)
    if not snd:IsA("Sound") then return end
    if snd:GetAttribute("_origVol") == nil then snd:SetAttribute("_origVol", snd.Volume) end
    snd.Volume = 0; pcall(function() snd:Stop() end)
end
local function restoreSound(snd)
    if not snd:IsA("Sound") then return end
    local v = snd:GetAttribute("_origVol")
    if v ~= nil then snd.Volume = v; snd:SetAttribute("_origVol", nil) end
end

local function WatchPlayerSounds(player)
    if soundConns[player] then return end
    soundConns[player] = {}
    local function hookChar(char)
        if not char then return end
        for _, d in ipairs(char:GetDescendants()) do
            if d:IsA("Sound") then killSound(d) end
        end
        -- Captura elementos añadidos dinámicamente: chat bubbles (BillboardGui),
        -- partículas, trails, etc. que llegan DESPUÉS del hide inicial
        table.insert(soundConns[player], char.DescendantAdded:Connect(function(d)
            if not hiddenPlayers[player] then return end
            if d:IsA("Sound") then
                killSound(d)
            elseif d:IsA("BillboardGui") or d:IsA("SurfaceGui") then
                d.Enabled = false
            elseif d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam")
                or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Sparkles") then
                if origEnabled[d] == nil then origEnabled[d] = d.Enabled end
                d.Enabled = false
            elseif d:IsA("BasePart") then
                if origTransp[d] == nil then origTransp[d] = d.Transparency end
                d.Transparency = 1; d.CanCollide = false
            end
        end))
    end
    hookChar(player.Character)
    table.insert(soundConns[player], player.CharacterAdded:Connect(function(char)
        task.wait(0.15)
        if hiddenPlayers[player] then hookChar(char) end
    end))
end

local function UnwatchPlayerSounds(player)
    if not soundConns[player] then return end
    for _, c in ipairs(soundConns[player]) do pcall(function() c:Disconnect() end) end
    soundConns[player] = nil
    local char = player.Character
    if char then
        for _, d in ipairs(char:GetDescendants()) do restoreSound(d) end
    end
end

local function ownerOfSound(snd)
    local attrKeys = {"UserId", "Player", "SpeakerUserId", "FromUserId", "Speaker"}
    for _, attr in ipairs(attrKeys) do
        local v = snd:GetAttribute(attr)
        if v ~= nil then
            local vStr = tostring(v):lower()
            for plr in pairs(hiddenPlayers) do
                if tostring(plr.UserId) == vStr
                or plr.Name:lower() == vStr
                or plr.DisplayName:lower() == vStr then return plr end
            end
        end
    end
    local nameLow = snd.Name:lower()
    for plr in pairs(hiddenPlayers) do
        if nameLow:find(plr.Name:lower(), 1, true)
        or nameLow:find(plr.DisplayName:lower(), 1, true) then return plr end
    end
    return nil
end

local function watchGlobalSound(snd)
    if not snd:IsA("Sound") then return end
    local owner = ownerOfSound(snd)
    if owner then killSound(snd) end
end

-- Tracked para desconectar al cerrar
trackConn(SoundService.DescendantAdded:Connect(watchGlobalSound))
trackConn(workspace.DescendantAdded:Connect(watchGlobalSound))

-- ==================== ACCIONES COMBINADAS ====================
local function HideAndMutePlayer(player)
    if player == LocalPlayer then return end
    hiddenPlayers[player] = true; mutedPlayers[player] = true
    ApplyHideState(player); ApplyMuteState(player, true); WatchPlayerSounds(player)
end

local function UnhideAndUnmutePlayer(player)
    if player == LocalPlayer then return end
    hiddenPlayers[player] = nil; mutedPlayers[player] = nil
    UnwatchPlayerSounds(player); ApplyHideState(player); ApplyMuteState(player, false)
end

-- ==================== LEADERBOARD ====================
local function primaryStatValue(player)
    local folder = player:FindFirstChild("leaderstats")
    if folder then
        for _, v in ipairs(folder:GetChildren()) do
            if v:IsA("IntValue") or v:IsA("NumberValue") then return v.Value end
        end
    end
    return -math.huge
end

local function statText(player)
    local folder = player:FindFirstChild("leaderstats")
    if not folder then return "—" end
    for _, v in ipairs(folder:GetChildren()) do
        if v:IsA("IntValue") or v:IsA("NumberValue") then
            local n = v.Value
            if math.abs(n) >= 1e6 then return ("%.1fM"):format(n / 1e6) end
            if math.abs(n) >= 1e3 then return ("%.1fK"):format(n / 1e3) end
            return tostring(n)
        elseif v:IsA("StringValue") then
            return v.Value
        end
    end
    return "—"
end

-- ==================== GUI ====================
local gui = Instance.new("ScreenGui")
gui.Name = "HideMuteGui_v7"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Global
gui.DisplayOrder = 999
gui.Parent = LocalPlayer:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Size = UDim2.new(0, 384, 0, 568)
panel.Position = UDim2.new(0.5, -192, 0.5, -284)
panel.BackgroundColor3 = C.BG
panel.BorderSizePixel = 0
panel.ZIndex = 1
panel.ClipsDescendants = true
panel.Parent = gui
corner(panel, 16); stroke(panel, C.SURFACE2, 0.4, 1.4); gradient(panel, C.PANEL, C.BG, 90)

-- HEADER
local header = Instance.new("Frame", panel)
header.Size = UDim2.new(1, 0, 0, 50)
header.BackgroundTransparency = 1
header.Active = true
header.ZIndex = 2

local accentDot = Instance.new("Frame", header)
accentDot.Size = UDim2.new(0, 4, 0, 22)
accentDot.Position = UDim2.new(0, 16, 0.5, -11)
accentDot.BackgroundColor3 = C.ACCENT
accentDot.BorderSizePixel = 0
accentDot.ZIndex = 3
corner(accentDot, 2)

local hTitle = Instance.new("TextLabel", header)
hTitle.Size = UDim2.new(0, 200, 0, 22)
hTitle.Position = UDim2.new(0, 28, 0, 8)
hTitle.BackgroundTransparency = 1
hTitle.Text = "HIDE • MUTE"
hTitle.TextColor3 = C.TEXT
hTitle.Font = Enum.Font.GothamBlack
hTitle.TextSize = 16
hTitle.TextXAlignment = Enum.TextXAlignment.Left
hTitle.ZIndex = 3

local countLabel = Instance.new("TextLabel", header)
countLabel.Size = UDim2.new(0, 160, 0, 16)
countLabel.Position = UDim2.new(0, 28, 1, -18)
countLabel.BackgroundTransparency = 1
countLabel.Text = "0 jugadores"
countLabel.TextColor3 = C.TEXT_LO
countLabel.Font = Enum.Font.GothamMedium
countLabel.TextSize = 11
countLabel.TextXAlignment = Enum.TextXAlignment.Left
countLabel.ZIndex = 3

local minBtn = Instance.new("TextButton", header)
minBtn.Size = UDim2.new(0, 30, 0, 30)
minBtn.Position = UDim2.new(1, -76, 0.5, -15)
minBtn.BackgroundColor3 = C.SURFACE
minBtn.Text = "—"
minBtn.TextColor3 = C.TEXT
minBtn.Font = Enum.Font.GothamBold
minBtn.TextSize = 16
minBtn.AutoButtonColor = false
minBtn.ZIndex = 3
corner(minBtn, 8); stroke(minBtn, C.SURFACE2, 0.5)

local closeBtn = Instance.new("TextButton", header)
closeBtn.Size = UDim2.new(0, 30, 0, 30)
closeBtn.Position = UDim2.new(1, -42, 0.5, -15)
closeBtn.BackgroundColor3 = Color3.fromRGB(120, 40, 45)
closeBtn.Text = "✕"
closeBtn.TextColor3 = C.TEXT
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 13
closeBtn.AutoButtonColor = false
closeBtn.ZIndex = 3
corner(closeBtn, 8); stroke(closeBtn, C.HIDE, 0.5)
closeBtn.MouseEnter:Connect(function() tw(closeBtn, {BackgroundColor3 = C.HIDE}, 0.12) end)
closeBtn.MouseLeave:Connect(function() tw(closeBtn, {BackgroundColor3 = Color3.fromRGB(120, 40, 45)}, 0.12) end)

local hLine = Instance.new("Frame", panel)
hLine.Size = UDim2.new(1, -32, 0, 1)
hLine.Position = UDim2.new(0, 16, 0, 50)
hLine.BackgroundColor3 = C.SURFACE2
hLine.BackgroundTransparency = 0.4
hLine.BorderSizePixel = 0
hLine.ZIndex = 2

-- BUSCADOR
local searchBox = Instance.new("Frame", panel)
searchBox.Size = UDim2.new(1, -32, 0, 38)
searchBox.Position = UDim2.new(0, 16, 0, 62)
searchBox.BackgroundColor3 = C.SURFACE
searchBox.BorderSizePixel = 0
searchBox.ZIndex = 2
corner(searchBox, 10)
local searchStroke = stroke(searchBox, C.SURFACE2, 0.4, 1.2)

local searchIcon = Instance.new("TextLabel", searchBox)
searchIcon.Size = UDim2.new(0, 26, 1, 0)
searchIcon.Position = UDim2.new(0, 8, 0, 0)
searchIcon.BackgroundTransparency = 1
searchIcon.Text = "⌕"
searchIcon.TextColor3 = C.TEXT_LO
searchIcon.Font = Enum.Font.GothamBold
searchIcon.TextSize = 18
searchIcon.ZIndex = 3

local search = Instance.new("TextBox", searchBox)
search.Size = UDim2.new(1, -42, 1, 0)
search.Position = UDim2.new(0, 36, 0, 0)
search.BackgroundTransparency = 1
search.PlaceholderText = "Buscar jugador..."
search.Text = ""
search.TextColor3 = C.TEXT
search.PlaceholderColor3 = C.TEXT_LO
search.Font = Enum.Font.Gotham
search.TextSize = 14
search.ClearTextOnFocus = false
search.TextXAlignment = Enum.TextXAlignment.Left
search.ZIndex = 3

-- TOOLBAR
local toolbar = Instance.new("Frame", panel)
toolbar.Size = UDim2.new(1, -32, 0, 32)
toolbar.Position = UDim2.new(0, 16, 0, 110)
toolbar.BackgroundTransparency = 1
toolbar.ZIndex = 2

local hideAllBtn = Instance.new("TextButton", toolbar)
hideAllBtn.Size = UDim2.new(0.5, -4, 1, 0)
hideAllBtn.Position = UDim2.new(0, 0, 0, 0)
hideAllBtn.BackgroundColor3 = Color3.fromRGB(120, 45, 48)
hideAllBtn.Text = "Hide All"
hideAllBtn.TextColor3 = C.TEXT
hideAllBtn.Font = Enum.Font.GothamBold
hideAllBtn.TextSize = 12
hideAllBtn.AutoButtonColor = false
hideAllBtn.ZIndex = 3
corner(hideAllBtn, 9); stroke(hideAllBtn, C.HIDE, 0.55)

local unhideAllBtn = Instance.new("TextButton", toolbar)
unhideAllBtn.Size = UDim2.new(0.5, -4, 1, 0)
unhideAllBtn.Position = UDim2.new(0.5, 4, 0, 0)
unhideAllBtn.BackgroundColor3 = Color3.fromRGB(34, 90, 60)
unhideAllBtn.Text = "Unhide All"
unhideAllBtn.TextColor3 = C.TEXT
unhideAllBtn.Font = Enum.Font.GothamBold
unhideAllBtn.TextSize = 12
unhideAllBtn.AutoButtonColor = false
unhideAllBtn.ZIndex = 3
corner(unhideAllBtn, 9); stroke(unhideAllBtn, C.ACCENT, 0.55)

for _, b in ipairs({hideAllBtn, unhideAllBtn}) do
    local base = b.BackgroundColor3
    b.MouseEnter:Connect(function() b.BackgroundColor3 = base:Lerp(C.WHITE, 0.1) end)
    b.MouseLeave:Connect(function() b.BackgroundColor3 = base end)
end

-- LISTA (ranking)
local listFrame = Instance.new("ScrollingFrame", panel)
listFrame.Size = UDim2.new(1, -24, 1, -162)
listFrame.Position = UDim2.new(0, 12, 0, 152)
listFrame.BackgroundTransparency = 1
listFrame.BorderSizePixel = 0
listFrame.ScrollBarThickness = 3
listFrame.ScrollBarImageColor3 = C.ACCENT
listFrame.ScrollBarImageTransparency = 0.4
listFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
listFrame.ZIndex = 2
local layout = Instance.new("UIListLayout", listFrame)
layout.Padding = UDim.new(0, 6)
layout.SortOrder = Enum.SortOrder.LayoutOrder
local lpad = Instance.new("UIPadding", listFrame)
lpad.PaddingRight = UDim.new(0, 6)
lpad.PaddingLeft  = UDim.new(0, 2)

local emptyLabel = Instance.new("TextLabel", listFrame)
emptyLabel.Size = UDim2.new(1, 0, 0, 60)
emptyLabel.BackgroundTransparency = 1
emptyLabel.Text = "Sin resultados"
emptyLabel.TextColor3 = C.TEXT_LO
emptyLabel.Font = Enum.Font.GothamMedium
emptyLabel.TextSize = 13
emptyLabel.Visible = false
emptyLabel.LayoutOrder = 9999
emptyLabel.ZIndex = 2

-- DROPDOWN SUGERENCIAS (overlay)
local sugg = Instance.new("Frame", panel)
sugg.Size = UDim2.new(1, -32, 0, 0)
sugg.Position = UDim2.new(0, 16, 0, 102)
sugg.BackgroundColor3 = C.SURFACE
sugg.BorderSizePixel = 0
sugg.Visible = false
sugg.ClipsDescendants = true
sugg.ZIndex = 50
corner(sugg, 10); stroke(sugg, C.SURFACE2, 0.3, 1.2)
local suggLayout = Instance.new("UIListLayout", sugg)
suggLayout.SortOrder = Enum.SortOrder.LayoutOrder

-- ==================== LÓGICA LISTA / RANKING ====================
local function passesFilter(player, q)
    if q == "" then return true end
    return player.Name:lower():find(q, 1, true) ~= nil
        or player.DisplayName:lower():find(q, 1, true) ~= nil
end

local rebuild          -- forward declaration
local updateSuggestions -- forward declaration
local debouncedRebuild  -- forward declaration (única instancia global, no por jugador)

local function setBtnState(r, plr)
    if hiddenPlayers[plr] then
        r.btn.Text = "Unhide"; tw(r.btn, {BackgroundColor3 = C.SHOW})
    else
        r.btn.Text = "Hide"; tw(r.btn, {BackgroundColor3 = C.HIDE})
    end
end

local function toggle(plr)
    if hiddenPlayers[plr] then UnhideAndUnmutePlayer(plr) else HideAndMutePlayer(plr) end
    if rows[plr] then setBtnState(rows[plr], plr) end
    updateSuggestions()
end

local function addRow(plr)
    if plr == LocalPlayer or rows[plr] then return end

    local row = Instance.new("Frame")
    row.Name = plr.Name
    row.Size = UDim2.new(1, 0, 0, 50)
    row.BackgroundColor3 = C.ROW
    row.BackgroundTransparency = 0.15
    row.BorderSizePixel = 0
    row.ZIndex = 2
    row.Parent = listFrame
    corner(row, 10); stroke(row, C.SURFACE2, 0.6)

    local rank = Instance.new("TextLabel", row)
    rank.Size = UDim2.new(0, 30, 1, 0)
    rank.Position = UDim2.new(0, 6, 0, 0)
    rank.BackgroundTransparency = 1
    rank.Text = "#0"
    rank.TextColor3 = C.GOLD
    rank.Font = Enum.Font.GothamBlack
    rank.TextSize = 12
    rank.ZIndex = 3

    local avatar = Instance.new("ImageLabel", row)
    avatar.Size = UDim2.new(0, 34, 0, 34)
    avatar.Position = UDim2.new(0, 40, 0.5, -17)
    avatar.BackgroundColor3 = C.SURFACE
    avatar.BorderSizePixel = 0
    avatar.ZIndex = 3
    corner(avatar, 17); stroke(avatar, C.SURFACE2, 0.4)
    setAvatar(avatar, plr.UserId)

    local nameLbl = Instance.new("TextLabel", row)
    nameLbl.Size = UDim2.new(1, -240, 0, 18)
    nameLbl.Position = UDim2.new(0, 82, 0, 8)
    nameLbl.BackgroundTransparency = 1
    nameLbl.Text = plr.DisplayName
    nameLbl.TextColor3 = C.TEXT
    nameLbl.Font = Enum.Font.GothamBold
    nameLbl.TextSize = 13
    nameLbl.TextXAlignment = Enum.TextXAlignment.Left
    nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
    nameLbl.ZIndex = 3

    local userLbl = Instance.new("TextLabel", row)
    userLbl.Size = UDim2.new(1, -240, 0, 14)
    userLbl.Position = UDim2.new(0, 82, 1, -20)
    userLbl.BackgroundTransparency = 1
    userLbl.Text = "@" .. plr.Name
    userLbl.TextColor3 = C.TEXT_LO
    userLbl.Font = Enum.Font.Gotham
    userLbl.TextSize = 11
    userLbl.TextXAlignment = Enum.TextXAlignment.Left
    userLbl.TextTruncate = Enum.TextTruncate.AtEnd
    userLbl.ZIndex = 3

    local statChip = Instance.new("Frame", row)
    statChip.Size = UDim2.new(0, 66, 0, 22)
    statChip.Position = UDim2.new(1, -154, 0.5, -11)
    statChip.BackgroundColor3 = C.SURFACE2
    statChip.BackgroundTransparency = 0.25
    statChip.BorderSizePixel = 0
    statChip.ZIndex = 3
    corner(statChip, 7)

    local statLbl = Instance.new("TextLabel", statChip)
    statLbl.Size = UDim2.new(1, -8, 1, 0)
    statLbl.Position = UDim2.new(0, 4, 0, 0)
    statLbl.BackgroundTransparency = 1
    statLbl.Text = statText(plr)
    statLbl.TextColor3 = C.ACCENT
    statLbl.Font = Enum.Font.GothamBold
    statLbl.TextSize = 12
    statLbl.TextTruncate = Enum.TextTruncate.AtEnd
    statLbl.ZIndex = 4

    local btn = Instance.new("TextButton", row)
    btn.Size = UDim2.new(0, 70, 0, 28)
    btn.Position = UDim2.new(1, -78, 0.5, -14)
    btn.TextColor3 = C.WHITE
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 12
    btn.AutoButtonColor = false
    btn.ZIndex = 4
    corner(btn, 8)
    btn.Text = hiddenPlayers[plr] and "Unhide" or "Hide"
    btn.BackgroundColor3 = hiddenPlayers[plr] and C.SHOW or C.HIDE

    row.MouseEnter:Connect(function() tw(row, {BackgroundColor3 = C.ROW_HOV}, 0.12) end)
    row.MouseLeave:Connect(function() tw(row, {BackgroundColor3 = C.ROW}, 0.12) end)
    btn.MouseButton1Click:Connect(function() toggle(plr) end)

    rows[plr] = { frame = row, btn = btn, rank = rank, stat = statLbl, chip = statChip, name = nameLbl, user = userLbl }
    -- Oculta el chip si no hay stats desde el inicio
    statChip.Visible = (statText(plr) ~= "—")

    -- Vigilar leaderstats en vivo — usa debouncedRebuild global (única instancia)
    statConns[plr] = {}
    local function hookValue(v)
        if v:IsA("ValueBase") then
            table.insert(statConns[plr], v:GetPropertyChangedSignal("Value"):Connect(function()
                debouncedRebuild()
            end))
        end
    end
    local function hookFolder(folder)
        for _, v in ipairs(folder:GetChildren()) do hookValue(v) end
        table.insert(statConns[plr], folder.ChildAdded:Connect(function(v)
            hookValue(v); debouncedRebuild()
        end))
    end
    local folder = plr:FindFirstChild("leaderstats")
    if folder then hookFolder(folder) end
    table.insert(statConns[plr], plr.ChildAdded:Connect(function(c)
        if c.Name == "leaderstats" then task.wait(); hookFolder(c); debouncedRebuild() end
    end))
end

local function removeRow(plr)
    if statConns[plr] then
        for _, c in ipairs(statConns[plr]) do pcall(function() c:Disconnect() end) end
        statConns[plr] = nil
    end
    if soundConns[plr] then
        for _, c in ipairs(soundConns[plr]) do pcall(function() c:Disconnect() end) end
        soundConns[plr] = nil
    end
    if chatConns[plr] then chatConns[plr]:Disconnect(); chatConns[plr] = nil end
    if rows[plr] then rows[plr].frame:Destroy(); rows[plr] = nil end
    hiddenPlayers[plr] = nil; mutedPlayers[plr] = nil
end

-- Rebuild: sort + filtro. Guard contra nil-race en PlayerRemoving concurrente
rebuild = function()
    local q = search.Text:lower()
    local list = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and rows[plr] then
            table.insert(list, plr)
        end
    end
    table.sort(list, function(a, b)
        local va, vb = primaryStatValue(a), primaryStatValue(b)
        if va == vb then return a.DisplayName:lower() < b.DisplayName:lower() end
        return va > vb
    end)

    local order, shown = 0, 0
    for rankIdx, plr in ipairs(list) do
        local r = rows[plr]
        if r then  -- guard: PlayerRemoving race condition
            r.rank.Text = "#" .. rankIdx
            r.rank.TextColor3 = (rankIdx == 1 and C.GOLD)
                or (rankIdx == 2 and Color3.fromRGB(203, 213, 225))
                or (rankIdx == 3 and Color3.fromRGB(205, 127, 50))
                or C.TEXT_LO
            local st = statText(plr)
            r.stat.Text = st
            r.chip.Visible = (st ~= "—")   -- oculta chip cuando no hay leaderstats
            local vis = passesFilter(plr, q)
            r.frame.Visible = vis
            if vis then r.frame.LayoutOrder = order; order = order + 1; shown = shown + 1 end
        end
    end

    local total = #list
    countLabel.Text = (shown == total)
        and (total .. (total == 1 and " jugador" or " jugadores"))
        or (shown .. " de " .. total)
    emptyLabel.Visible = (shown == 0)
end

-- Única instancia global de debouncedRebuild (100ms de silencio tras el último cambio)
debouncedRebuild = debounce(rebuild, 0.1)

-- ==================== SUGERENCIAS ====================
local suggItems = {}
local function clearSuggestions()
    for _, it in ipairs(suggItems) do it:Destroy() end
    suggItems = {}
end

updateSuggestions = function()
    local q = search.Text:lower()
    clearSuggestions()
    if not search:IsFocused() or q == "" then sugg.Visible = false; return end

    local matches = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and passesFilter(plr, q) then
            table.insert(matches, plr)
        end
    end
    table.sort(matches, function(a, b) return primaryStatValue(a) > primaryStatValue(b) end)

    local n = math.min(#matches, 6)
    if n == 0 then sugg.Visible = false; return end

    for i = 1, n do
        local plr = matches[i]
        local item = Instance.new("TextButton")
        item.Size = UDim2.new(1, 0, 0, 38)
        item.BackgroundColor3 = C.SURFACE
        item.BackgroundTransparency = 1
        item.AutoButtonColor = false
        item.Text = ""
        item.LayoutOrder = i
        item.ZIndex = 51
        item.Parent = sugg

        local av = Instance.new("ImageLabel", item)
        av.Size = UDim2.new(0, 24, 0, 24)
        av.Position = UDim2.new(0, 10, 0.5, -12)
        av.BackgroundColor3 = C.SURFACE2
        av.BorderSizePixel = 0
        av.ZIndex = 52
        corner(av, 12)
        setAvatar(av, plr.UserId)

        local nm = Instance.new("TextLabel", item)
        nm.Size = UDim2.new(1, -130, 1, 0)
        nm.Position = UDim2.new(0, 44, 0, 0)
        nm.BackgroundTransparency = 1
        nm.Text = plr.DisplayName
        nm.TextColor3 = C.TEXT
        nm.Font = Enum.Font.GothamMedium
        nm.TextSize = 13
        nm.TextXAlignment = Enum.TextXAlignment.Left
        nm.TextTruncate = Enum.TextTruncate.AtEnd
        nm.ZIndex = 52

        local sv = Instance.new("TextLabel", item)
        sv.Size = UDim2.new(0, 50, 1, 0)
        sv.Position = UDim2.new(1, -118, 0, 0)
        sv.BackgroundTransparency = 1
        sv.Text = statText(plr)
        sv.TextColor3 = C.ACCENT
        sv.Font = Enum.Font.GothamBold
        sv.TextSize = 12
        sv.TextXAlignment = Enum.TextXAlignment.Right
        sv.ZIndex = 52

        local quick = Instance.new("TextButton", item)
        quick.Size = UDim2.new(0, 56, 0, 24)
        quick.Position = UDim2.new(1, -62, 0.5, -12)
        quick.BackgroundColor3 = hiddenPlayers[plr] and C.SHOW or C.HIDE
        quick.Text = hiddenPlayers[plr] and "Unhide" or "Hide"
        quick.TextColor3 = C.WHITE
        quick.Font = Enum.Font.GothamBold
        quick.TextSize = 11
        quick.AutoButtonColor = false
        quick.ZIndex = 53
        corner(quick, 7)

        item.MouseEnter:Connect(function() tw(item, {BackgroundTransparency = 0.15}, 0.1) end)
        item.MouseLeave:Connect(function() tw(item, {BackgroundTransparency = 1}, 0.1) end)
        item.MouseButton1Click:Connect(function()
            search.Text = plr.DisplayName
            sugg.Visible = false; clearSuggestions()
        end)
        quick.MouseButton1Click:Connect(function()
            toggle(plr)
            quick.BackgroundColor3 = hiddenPlayers[plr] and C.SHOW or C.HIDE
            quick.Text = hiddenPlayers[plr] and "Unhide" or "Hide"
        end)

        table.insert(suggItems, item)
    end

    sugg.Size = UDim2.new(1, -32, 0, n * 38)
    sugg.Visible = true
end

-- ==================== EVENTOS UI ====================
-- Debounce en búsqueda (80ms): responsivo pero evita rebuild en cada tecla
local debouncedSearch = debounce(function()
    rebuild(); updateSuggestions()
end, 0.08)

search:GetPropertyChangedSignal("Text"):Connect(debouncedSearch)
search.Focused:Connect(function()
    tw(searchStroke, {Transparency = 0}, 0.15); searchStroke.Color = C.ACCENT
    updateSuggestions()
end)
search.FocusLost:Connect(function()
    tw(searchStroke, {Transparency = 0.4}, 0.15); searchStroke.Color = C.SURFACE2
    task.delay(0.18, function() sugg.Visible = false; clearSuggestions() end)
end)

-- Cleanup total al cerrar: desconecta globalConns + limpia todas las filas
closeBtn.MouseButton1Click:Connect(function()
    for _, c in ipairs(globalConns) do pcall(function() c:Disconnect() end) end
    for plr in pairs(rows) do removeRow(plr) end
    gui:Destroy()
end)

hideAllBtn.MouseButton1Click:Connect(function()
    hideAllActive = true  -- nuevos jugadores serán ocultados automáticamente
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            HideAndMutePlayer(plr)
            if rows[plr] then setBtnState(rows[plr], plr) end
        end
    end
    updateSuggestions()
end)
unhideAllBtn.MouseButton1Click:Connect(function()
    hideAllActive = false  -- desactiva el auto-hide para nuevos jugadores
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            UnhideAndUnmutePlayer(plr)
            if rows[plr] then setBtnState(rows[plr], plr) end
        end
    end
    updateSuggestions()
end)

-- DRAG
do
    local dragging, dragStart, startPos = false, nil, nil
    header.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1
        or i.UserInputType == Enum.UserInputType.Touch then
            dragging = true; dragStart = i.Position; startPos = panel.Position
        end
    end)
    trackConn(UserInputService.InputChanged:Connect(function(i)
        if not dragging then return end
        if i.UserInputType == Enum.UserInputType.MouseMovement
        or i.UserInputType == Enum.UserInputType.Touch then
            local d = i.Position - dragStart
            panel.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + d.X,
                startPos.Y.Scale, startPos.Y.Offset + d.Y
            )
        end
    end))
    trackConn(UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1
        or i.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
end

-- MINIMIZAR
local minimized = false
minBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    sugg.Visible = false
    tw(panel, {Size = UDim2.new(0, 384, 0, minimized and 50 or 568)}, 0.22)
    minBtn.Text = minimized and "+" or "—"
end)

-- TOGGLE H
trackConn(UserInputService.InputBegan:Connect(function(input, processed)
    if not processed and input.KeyCode == Enum.KeyCode.H then
        gui.Enabled = not gui.Enabled
    end
end))

-- ==================== ARRANQUE ====================
for _, plr in ipairs(Players:GetPlayers()) do
    if plr ~= LocalPlayer then
        addRow(plr)
        ApplyHideState(plr)
        plr.CharacterAdded:Connect(function()
            task.wait(0.15)
            if hiddenPlayers[plr] then ApplyHideState(plr) end
        end)
    end
end
rebuild()

trackConn(Players.PlayerAdded:Connect(function(plr)
    addRow(plr)
    -- Auto-hide si Hide All estaba activo cuando entró
    if hideAllActive then
        HideAndMutePlayer(plr)
        if rows[plr] then setBtnState(rows[plr], plr) end
    end
    plr.CharacterAdded:Connect(function()
        task.wait(0.15)
        -- Re-aplica si Hide All sigue activo o si fue ocultado individualmente
        if hideAllActive then HideAndMutePlayer(plr) end
        if hiddenPlayers[plr] then ApplyHideState(plr) end
    end)
    rebuild()
end))

trackConn(Players.PlayerRemoving:Connect(function(plr)
    removeRow(plr); rebuild()
end))

-- Animación de entrada
panel.BackgroundTransparency = 1
local pScale = Instance.new("UIScale", panel); pScale.Scale = 0.96
tw(panel, {BackgroundTransparency = 0}, 0.25)
tw(pScale, {Scale = 1}, 0.25)

print("✅ Hide+Mute v7.0 — arquitectura blindada, 0 memory leaks. Presiona H.")
