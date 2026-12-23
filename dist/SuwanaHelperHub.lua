--[[
	Suwana Helper Hub — Standalone Single-File Bundle
	Combines modular AutoConsume + OreESP inside Slot #18 ("หน้าถัดไป") of MainMenu (6x3 grid).
	Source modules:
		- src/modules/AutoConsume.luau
		- src/modules/OreESP.luau
		- src/modules/HorseStamina.luau
		- src/modules/AutoMiner.luau
		- src/modules/AutoCultivation.luau
		- src/modules/AutoFishing.luau
		- src/ui/MenuHub.luau
		- src/init.client.luau
]]

-- =========================================================
-- KILL PREVIOUS INSTANCE (รันซ้ำเมื่อไหร่ ล้างตัวเก่าทิ้งทันทีก่อนเริ่มใหม่)
-- =========================================================
local CLEANUP_KEY = "__SUWANA_HELPER_HUB_STOP__"
local function killPreviousInstance()
	local okGenv, genv = pcall(function()
		return getgenv()
	end)
	if okGenv and type(genv) == "table" and type(genv[CLEANUP_KEY]) == "function" then
		pcall(genv[CLEANUP_KEY])
		genv[CLEANUP_KEY] = nil
	end
	if type(_G[CLEANUP_KEY]) == "function" then
		pcall(_G[CLEANUP_KEY])
		_G[CLEANUP_KEY] = nil
	end
end
killPreviousInstance()

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local ThaiUI = require(ReplicatedStorage:WaitForChild("ThaiUI"))
local Color = ThaiUI.Color

local BagRemotes = ReplicatedStorage:WaitForChild("ThaiBag"):WaitForChild("Remotes")
local BagAction = BagRemotes:WaitForChild("Action")
local BagSync = BagRemotes:WaitForChild("Sync")

local FishingFolder = ReplicatedStorage:WaitForChild("Fishing")
local FishingAnimator = require(FishingFolder:WaitForChild("Animation"):WaitForChild("FishingAnimator"))
local FishDB = require(FishingFolder:WaitForChild("FishDB"))

local FishBuyerFolder = ReplicatedStorage:WaitForChild("FishBuyer")
local FishBuyerOpen = FishBuyerFolder:WaitForChild("Open")
local FishBuyerTrade = FishBuyerFolder:WaitForChild("Trade")
local FishBuyerConfig = require(FishBuyerFolder:WaitForChild("BuyerConfig"))
local okBranches, ShopBranches = pcall(function()
	return require(ReplicatedStorage:WaitForChild("ShopBranches", 5))
end)
if not okBranches then
	ShopBranches = nil
end

local MiningSystem = ReplicatedStorage:WaitForChild("MiningSystem")
local OreConfig = require(MiningSystem:WaitForChild("OreConfig"))
local PickaxeConfig = require(MiningSystem:WaitForChild("PickaxeConfig"))
local SwingRequest = MiningSystem:WaitForChild("Remotes"):WaitForChild("SwingRequest")

local CultFolder = ReplicatedStorage:WaitForChild("PhysicalCultivation")
local CultConfig = require(CultFolder:WaitForChild("Config"))
local CultRemotes = CultFolder:WaitForChild("Remotes")
local CultRequest = CultRemotes:WaitForChild("Request")
local CultEvent = CultRemotes:WaitForChild("Event")

local CombatFolder = ReplicatedStorage:WaitForChild("Combat")
local CombatInput = CombatFolder:WaitForChild("Remotes"):WaitForChild("CombatInput")
local okCC, CombatController = pcall(function()
	return require(CombatFolder:WaitForChild("Client"):WaitForChild("CombatController"))
end)
if not okCC then
	CombatController = nil
end

local MenuCommand = LocalPlayer:WaitForChild("MenuCommand", 10)
local MainMenuGui = PlayerGui:WaitForChild("MainMenu")
local MenuGrid = MainMenuGui:WaitForChild("DrawerFade")
	:WaitForChild("Drawer")
	:WaitForChild("Grid")

-- =========================================================
-- CONFIG
-- =========================================================
local MENU_KEY = "nextpage"
local MENU_TITLE = "หน้าถัดไป"
local GUI_TOGGLE_KEY = Enum.KeyCode.F6

local AUTO_CFG = {
	ENABLED = true,
	MAX_VALUE = 100,
	HUNGER_THRESHOLD = 50,
	THIRST_THRESHOLD = 50,
	FOOD_SLOT = 1,
	WATER_SLOT = 2,
	EAT_COOLDOWN = 3.5,
	DRINK_COOLDOWN = 3.0,
	POLL_INTERVAL = 1.0,
	MAX_FAILS = 2,
	EMPTY_BACKOFF = 15,
	NOTIFY = true,
}

local ESP_CFG = {
	ENABLED = false,
	THROUGH_WALLS = true,
	SHOW_LABELS = true,
	MAX_DISTANCE = 150,
	MAX_HIGHLIGHTS = 26,
	REFRESH_INTERVAL = 0.35,
}

local HORSE_CFG = {
	ENABLED = true,
	TARGET_MULT = 10, -- 10 * 100 = 1,000 แรงม้า (เพดานของ HorseRideClient)
	MIN_MULT = 5,
	MAX_MULT = 10,
}

local MINER_CFG = {
	ENABLED = false,
	WALK_TO_ORE = true,
	PRIORITY_MODE = "RareFirst", -- "RareFirst" | "Nearest"
	REGION_FILTER = "RedCliff", -- "RedCliff" | "Cave" | "All"
	SEARCH_RADIUS = 180,
	MAX_Y_DIFF = 26,
	REACH_MARGIN = 0.5,
	STAND_OFFSET = 2.6,
	STUCK_CHECK_SEC = 0.65,
	STUCK_MIN_MOVE = 1.15,
	BLACKLIST_SEC = 30,
	JUMP_COOLDOWN = 1.6,
}

local CULT_CFG = {
	ENABLED = false,
	MODE = "Strength", -- "Strength" | "Durability" | "TrackRun" | "FreeRun"
	AUTO_REST = true,
	REST_AT_PCT = 65,
	RESUME_AT_PCT = 15,
	AUTO_PROMOTE = true,
	PUNCH_INTERVAL = 0.36,
	SPRINT_SPEED = 25,
}

local FISH_CFG = {
	ENABLED = false,
	ROD_SLOT = 3,              -- ช่อง Hotbar เบ็ด (ค่าเริ่มต้นช่อง 3 สำหรับเบ็ดพญานาค)
	CAST_POWER = 75,           -- แรงเหวี่ยงเบ็ด 20-100 (%)
	AUTO_SELL = true,          -- ขายปลาออโต้เมื่อกระเป๋าเต็ม
	FAST_SELL = true,          -- ขายทันทีผ่าน Trade Remote เมื่อเดินถึงหน้าร้าน (พับจอได้/ไม่รอ UI)
	SELL_RESERVE_SLOTS = 0,    -- 0 = เต็มเป๊ะค่อยไปขาย
	WAIT_BITE_TIMEOUT = 22,
	REEL_TIMEOUT = 46,
}

local function make(className, props, parent)
	local obj = Instance.new(className)
	for k, v in pairs(props) do
		obj[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

local function sendNotify(title, text)
	if not AUTO_CFG.NOTIFY then
		return
	end
	pcall(function()
		StarterGui:SetCore("SendNotification", {
			Title = title,
			Text = text,
			Duration = 3,
		})
	end)
end

-- Clean up previous tiles & GUIs on re-run
for _, oldTileName in ipairs({ "Item_autoconsume", "Item_oreesp", "Item_" .. MENU_KEY }) do
	local t = MenuGrid:FindFirstChild(oldTileName)
	if t then
		t:Destroy()
	end
end
for _, oldGuiName in ipairs({ "AutoConsumeGui", "OreEspGui", "SuwanaHelperGui" }) do
	local g = PlayerGui:FindFirstChild(oldGuiName)
	if g then
		g:Destroy()
	end
end

local running = true
local connections = {}
local threads = {}
local menuTile = nil

local gui = make("ScreenGui", {
	Name = "SuwanaHelperGui",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 55,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})

-- =========================================================
-- [MODULE 1] AutoConsume — ออโต้กินข้าว (ช่อง 1) & น้ำ (ช่อง 2)
-- =========================================================
local AutoConsume = {}
AutoConsume.statState = {
	Hunger = { failedAttempts = 0, lastAttemptPct = nil, backoffUntil = 0 },
	Thirst = { failedAttempts = 0, lastAttemptPct = nil, backoffUntil = 0 },
}
AutoConsume.busyUntil = 0

function AutoConsume.isAlive()
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.Health > 0
end

function AutoConsume.readPercent(attrName)
	local raw = tonumber(LocalPlayer:GetAttribute(attrName))
	if not raw or raw ~= raw then
		raw = AUTO_CFG.MAX_VALUE
	end
	return math.clamp((raw / AUTO_CFG.MAX_VALUE) * 100, 0, 100)
end

function AutoConsume.isFoodOnCooldown()
	local readyAt = LocalPlayer:GetAttribute("FoodEatReadyAt")
	return type(readyAt) == "number" and workspace:GetServerTimeNow() < readyAt
end

function AutoConsume.useSlot(slot)
	BagAction:FireServer("hot", slot)
end

function AutoConsume.tryUseStat(attrName, labelTh, threshold, slot, cooldown)
	local pct = AutoConsume.readPercent(attrName)
	local state = AutoConsume.statState[attrName]

	if pct >= threshold then
		state.failedAttempts = 0
		state.lastAttemptPct = nil
		state.backoffUntil = 0
		return false
	end

	local now = os.clock()
	if now < state.backoffUntil then
		return false
	end
	if attrName == "Hunger" and AutoConsume.isFoodOnCooldown() then
		return false
	end

	if state.lastAttemptPct ~= nil then
		if pct > state.lastAttemptPct then
			state.failedAttempts = 0
		else
			state.failedAttempts += 1
			if state.failedAttempts >= AUTO_CFG.MAX_FAILS then
				state.backoffUntil = now + AUTO_CFG.EMPTY_BACKOFF
				state.failedAttempts = 0
				state.lastAttemptPct = nil
				sendNotify(
					"ของหมดหรือใช้ไม่ได้",
					string.format("%s เหลือ %d%% แต่ช่อง %d ไม่ตอบสนอง (พัก %d วิ)", labelTh, math.floor(pct + 0.5), slot, AUTO_CFG.EMPTY_BACKOFF)
				)
				return false
			end
		end
	end

	state.lastAttemptPct = pct
	AutoConsume.busyUntil = now + cooldown
	AutoConsume.useSlot(slot)

	sendNotify(
		"ออโต้เติมพลัง",
		string.format("%s เหลือ %d%% → กดช่อง %d อัตโนมัติ", labelTh, math.floor(pct + 0.5), slot)
	)
	return true
end

function AutoConsume.evaluateAndConsume()
	if not AUTO_CFG.ENABLED or not AutoConsume.isAlive() then
		return
	end
	if os.clock() < AutoConsume.busyUntil then
		return
	end

	local h = AutoConsume.readPercent("Hunger")
	local t = AutoConsume.readPercent("Thirst")

	if h <= t then
		if not AutoConsume.tryUseStat("Hunger", "ค่าอาหาร", AUTO_CFG.HUNGER_THRESHOLD, AUTO_CFG.FOOD_SLOT, AUTO_CFG.EAT_COOLDOWN) then
			AutoConsume.tryUseStat("Thirst", "ค่าน้ำ", AUTO_CFG.THIRST_THRESHOLD, AUTO_CFG.WATER_SLOT, AUTO_CFG.DRINK_COOLDOWN)
		end
	else
		if not AutoConsume.tryUseStat("Thirst", "ค่าน้ำ", AUTO_CFG.THIRST_THRESHOLD, AUTO_CFG.WATER_SLOT, AUTO_CFG.DRINK_COOLDOWN) then
			AutoConsume.tryUseStat("Hunger", "ค่าอาหาร", AUTO_CFG.HUNGER_THRESHOLD, AUTO_CFG.FOOD_SLOT, AUTO_CFG.EAT_COOLDOWN)
		end
	end
end

-- =========================================================
-- [MODULE 2] OreESP — ส่องแร่ในถ้ำ (Highlight Pool 26 ตัว)
-- =========================================================
local OreESP = {}
OreESP.oreOrder = OreConfig.Order or {}
if #OreESP.oreOrder == 0 then
	for id in pairs(OreConfig.Ores) do
		table.insert(OreESP.oreOrder, id)
	end
	table.sort(OreESP.oreOrder)
end

OreESP.selectedOres = {}
for _, id in ipairs(OreESP.oreOrder) do
	OreESP.selectedOres[id] = true
end

OreESP.espFolder = make("Folder", { Name = "OreEspContainer" }, gui)
OreESP.highlightPool = {}
for i = 1, ESP_CFG.MAX_HIGHLIGHTS do
	OreESP.highlightPool[i] = make("Highlight", {
		Name = "OreHL_" .. i,
		Enabled = false,
		FillTransparency = 0.45,
		OutlineTransparency = 0,
		DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
	}, OreESP.espFolder)
end

OreESP.billboards = {}
OreESP.trackedNodes = {}

function OreESP.isRareOre(oreId)
	local info = OreConfig.Ores[oreId]
	if not info then
		return false
	end
	return info.rarity ~= "common" or info.tier ~= nil
end

function OreESP.getOreColor(oreId)
	local info = OreConfig.Ores[oreId]
	if not info then
		return Color.GoldBright
	end
	if info.tier and OreConfig.Tiers and OreConfig.Tiers[info.tier] then
		return OreConfig.Tiers[info.tier].color
	end
	local pal = info.palette
	if pal and pal.light and pal.light.color then
		return pal.light.color
	end
	if pal and pal.glint and pal.glint.colors and pal.glint.colors[1] then
		return pal.glint.colors[1]
	end
	if pal and pal.vein and pal.vein.colors and pal.vein.colors[1] then
		return pal.vein.colors[1]
	end
	return Color.GoldBright
end

function OreESP.clearAll()
	for _, hl in ipairs(OreESP.highlightPool) do
		hl.Enabled = false
		hl.Adornee = nil
	end
	for node, entry in pairs(OreESP.billboards) do
		if entry.gui and entry.gui.Parent then
			entry.gui:Destroy()
		end
		OreESP.billboards[node] = nil
	end
end

function OreESP.getViewerPosition()
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if hrp then
		return hrp.Position
	end
	local cam = workspace.CurrentCamera
	return cam and cam.CFrame.Position or nil
end

function OreESP.ensureBillboard(node, part, color)
	local existing = OreESP.billboards[node]
	if existing and existing.gui and existing.gui.Parent then
		existing.gui.Adornee = part
		existing.label.TextColor3 = color
		return existing
	end

	local bb = make("BillboardGui", {
		Name = "OreLabel",
		Adornee = part,
		AlwaysOnTop = true,
		LightInfluence = 0,
		Size = UDim2.fromOffset(150, 24),
		StudsOffsetWorldSpace = Vector3.new(0, 2.2, 0),
		MaxDistance = ESP_CFG.MAX_DISTANCE + 20,
		ResetOnSpawn = false,
	}, OreESP.espFolder)

	local lbl = make("TextLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 13,
		TextColor3 = color,
		TextStrokeTransparency = 0.2,
		TextStrokeColor3 = Color.WoodBlack,
	}, bb)

	local entry = { gui = bb, label = lbl }
	OreESP.billboards[node] = entry
	return entry
end

function OreESP.update()
	if not ESP_CFG.ENABLED then
		OreESP.clearAll()
		return
	end

	local origin = OreESP.getViewerPosition()
	if not origin then
		return
	end

	local matches = {}
	local activeSet = {}

	for node in pairs(OreESP.trackedNodes) do
		if node.Parent and node:IsDescendantOf(workspace) then
			local oreId = node:GetAttribute("OreId")
			if oreId and OreESP.selectedOres[oreId] then
				local part = node.PrimaryPart or node:FindFirstChildWhichIsA("BasePart")
				if part then
					local dist = (part.Position - origin).Magnitude
					if dist <= ESP_CFG.MAX_DISTANCE then
						local info = OreConfig.Ores[oreId]
						table.insert(matches, {
							node = node,
							part = part,
							dist = dist,
							color = OreESP.getOreColor(oreId),
							icon = (info and info.icon) or "⛏️",
							name = (info and info.name) or oreId,
						})
						activeSet[node] = true
					end
				end
			end
		else
			OreESP.trackedNodes[node] = nil
		end
	end

	table.sort(matches, function(a, b)
		return a.dist < b.dist
	end)

	local depthMode = ESP_CFG.THROUGH_WALLS
		and Enum.HighlightDepthMode.AlwaysOnTop
		or Enum.HighlightDepthMode.Occluded

	local hlCount = math.min(#matches, ESP_CFG.MAX_HIGHLIGHTS)
	for i = 1, hlCount do
		local m = matches[i]
		local hl = OreESP.highlightPool[i]
		hl.Adornee = m.node
		hl.FillColor = m.color
		hl.OutlineColor = Color3.new(1, 1, 1):Lerp(m.color, 0.35)
		hl.DepthMode = depthMode
		hl.Enabled = true
	end
	for i = hlCount + 1, ESP_CFG.MAX_HIGHLIGHTS do
		local hl = OreESP.highlightPool[i]
		hl.Enabled = false
		hl.Adornee = nil
	end

	if ESP_CFG.SHOW_LABELS then
		for _, m in ipairs(matches) do
			local bb = OreESP.ensureBillboard(m.node, m.part, m.color)
			bb.gui.MaxDistance = ESP_CFG.MAX_DISTANCE + 20
			bb.label.Text = string.format("%s %s (%dm)", m.icon, m.name, math.floor(m.dist + 0.5))
		end
	end

	for node, entry in pairs(OreESP.billboards) do
		if (not ESP_CFG.SHOW_LABELS) or (not activeSet[node]) then
			if entry.gui and entry.gui.Parent then
				entry.gui:Destroy()
			end
			OreESP.billboards[node] = nil
		end
	end
end

for _, inst in ipairs(CollectionService:GetTagged("MiningOre")) do
	OreESP.trackedNodes[inst] = true
end
table.insert(connections, CollectionService:GetInstanceAddedSignal("MiningOre"):Connect(function(inst)
	OreESP.trackedNodes[inst] = true
end))
table.insert(connections, CollectionService:GetInstanceRemovedSignal("MiningOre"):Connect(function(inst)
	OreESP.trackedNodes[inst] = nil
	local bb = OreESP.billboards[inst]
	if bb then
		if bb.gui and bb.gui.Parent then
			bb.gui:Destroy()
		end
		OreESP.billboards[inst] = nil
	end
end))

-- =========================================================
-- [MODULE 3] HorseStamina — แรงม้า 1,000 ทุกตัว (RideableHorse)
-- =========================================================
local HorseStamina = {}
HorseStamina.horseConns = {}
HorseStamina.originalMults = {}

function HorseStamina.getTrackedCount()
	local n = 0
	for horse in pairs(HorseStamina.horseConns) do
		if horse.Parent then
			n += 1
		end
	end
	return n
end

function HorseStamina.enforce(horse)
	if not HORSE_CFG.ENABLED then
		return
	end
	local target = math.clamp(HORSE_CFG.TARGET_MULT, HORSE_CFG.MIN_MULT, HORSE_CFG.MAX_MULT)
	if horse:GetAttribute("StaminaMultiplier") ~= target then
		horse:SetAttribute("StaminaMultiplier", target)
	end
end

function HorseStamina.applyAll()
	local target = math.clamp(HORSE_CFG.TARGET_MULT, HORSE_CFG.MIN_MULT, HORSE_CFG.MAX_MULT)
	for horse in pairs(HorseStamina.horseConns) do
		if horse.Parent then
			if HORSE_CFG.ENABLED then
				if horse:GetAttribute("StaminaMultiplier") ~= target then
					horse:SetAttribute("StaminaMultiplier", target)
				end
			else
				local orig = HorseStamina.originalMults[horse]
				if orig ~= nil and horse:GetAttribute("StaminaMultiplier") ~= orig then
					horse:SetAttribute("StaminaMultiplier", orig)
				end
			end
		end
	end
end

local refreshUI = nil

function HorseStamina.trackHorse(horse)
	if not horse:IsA("Model") or HorseStamina.horseConns[horse] then
		return
	end
	local current = horse:GetAttribute("StaminaMultiplier")
	if type(current) == "number" then
		HorseStamina.originalMults[horse] = current
	end
	if HORSE_CFG.ENABLED then
		HorseStamina.enforce(horse)
	end
	HorseStamina.horseConns[horse] = horse:GetAttributeChangedSignal("StaminaMultiplier"):Connect(function()
		if HORSE_CFG.ENABLED then
			HorseStamina.enforce(horse)
		end
	end)
	if refreshUI then
		refreshUI()
	end
end

function HorseStamina.untrackHorse(horse)
	local conn = HorseStamina.horseConns[horse]
	if conn then
		conn:Disconnect()
		HorseStamina.horseConns[horse] = nil
	end
	HorseStamina.originalMults[horse] = nil
	if refreshUI then
		refreshUI()
	end
end

function HorseStamina.clearAll()
	for horse, conn in pairs(HorseStamina.horseConns) do
		conn:Disconnect()
		HorseStamina.horseConns[horse] = nil
	end
	table.clear(HorseStamina.originalMults)
end

-- =========================================================
-- [MODULE 4] AutoMiner — ออโต้ขุดผาแดง/ถ้ำหลัก (Smart Path กันติด)
-- =========================================================
local AutoMiner = {}
AutoMiner.trackedNodes = {}
AutoMiner.blacklist = {}
AutoMiner.statusText = "ปิดอยู่"
AutoMiner.lastSwingAt = 0
AutoMiner.lastJumpAt = 0
local MINER_ANGLES = { 0, 45, 90, 135, 180, 225, 270, 315 }
local MINER_RARITY_RANK = { common = 1, uncommon = 2, rare = 3, epic = 4 }
local MINER_TIER_RANK = { legendary = 5, mythic = 6 }

function AutoMiner.getOrePriority(oreId)
	if type(oreId) ~= "string" then
		return 0
	end
	local info = OreConfig.Ores[oreId]
	if not info then
		return 0
	end
	local rank = (info.tier and MINER_TIER_RANK[info.tier]) or (info.rarity and MINER_RARITY_RANK[info.rarity]) or 1
	local value = tonumber(info.value) or 0
	return rank * 100000 + value
end

function AutoMiner.setStatus(text)
	if AutoMiner.statusText ~= text then
		AutoMiner.statusText = text
		if refreshUI then
			refreshUI()
		end
	end
end

function AutoMiner.getCharParts()
	local char = LocalPlayer.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if not hum or not hrp or hum.Health <= 0 then
		return nil, nil, nil
	end
	return char, hum, hrp
end

function AutoMiner.getHeldPickaxe()
	local char = LocalPlayer.Character
	if not char then
		return nil, 0
	end
	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Tool") and (child:GetAttribute("IsPickaxe") or child.Name == "Pickaxe") then
			return child, PickaxeConfig.LevelOfTool(child.Name) or 1
		end
	end
	return nil, 0
end

function AutoMiner.distToNode(node, pos)
	local cf, size = node:GetBoundingBox()
	local lp = cf:PointToObjectSpace(pos)
	local half = size / 2
	local clamped = Vector3.new(
		math.clamp(lp.X, -half.X, half.X),
		math.clamp(lp.Y, -half.Y, half.Y),
		math.clamp(lp.Z, -half.Z, half.Z)
	)
	return (lp - clamped).Magnitude, cf.Position, size
end

function AutoMiner.getSwingReach()
	local reach = (OreConfig.Settings and OreConfig.Settings.SwingReach) or 7
	return math.max(3, reach - MINER_CFG.REACH_MARGIN)
end

function AutoMiner.isNodeMineable(node, pickLv)
	if not node:IsA("Model") or not node.Parent or not node:IsDescendantOf(workspace) then
		return false
	end
	local exp = AutoMiner.blacklist[node]
	if exp then
		if os.clock() < exp then
			return false
		end
		AutoMiner.blacklist[node] = nil
	end
	local oreId = node:GetAttribute("OreId")
	if type(oreId) ~= "string" then
		return false
	end
	local info = OreConfig.Ores[oreId]
	if not info then
		return false
	end
	if MINER_CFG.REGION_FILTER ~= "All" then
		if (info.region or "Cave") ~= MINER_CFG.REGION_FILTER then
			return false
		end
	end
	if info.minPickaxe and pickLv < info.minPickaxe then
		return false
	end
	return true
end

function AutoMiner.findStandPoint(node, origin, char)
	local _, center, size = AutoMiner.distToNode(node, origin)
	local halfXZ = math.max(size.X, size.Z) * 0.5
	local maxReach = AutoMiner.getSwingReach()
	local ringRadius = math.clamp(halfXZ + MINER_CFG.STAND_OFFSET, 3.2, maxReach - 0.6)

	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = { char, node }

	local bestPt = nil
	local bestScore = math.huge
	for _, deg in ipairs(MINER_ANGLES) do
		local rad = math.rad(deg)
		local ox = math.cos(rad) * ringRadius
		local oz = math.sin(rad) * ringRadius
		local top = Vector3.new(center.X + ox, center.Y + math.max(4, size.Y * 0.5 + 2.5), center.Z + oz)
		local floorHit = workspace:Raycast(top, Vector3.new(0, -18, 0), rp)
		if floorHit and floorHit.Normal.Y >= 0.65 then
			local standPos = floorHit.Position + Vector3.new(0, 2.5, 0)
			if AutoMiner.distToNode(node, standPos) <= maxReach then
				local headHit = workspace:Raycast(floorHit.Position + Vector3.new(0, 0.5, 0), Vector3.new(0, 5.2, 0), rp)
				if not headHit then
					local score = (standPos - origin).Magnitude + math.abs(standPos.Y - origin.Y) * 1.4
					if score < bestScore then
						bestScore = score
						bestPt = floorHit.Position
					end
				end
			end
		end
	end
	return bestPt
end

function AutoMiner.hasClearLine(fromPos, toPos, char, node)
	if math.abs(toPos.Y - fromPos.Y) > 3.2 then
		return false
	end
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = { char, node }
	local dir = Vector3.new(toPos.X - fromPos.X, 0, toPos.Z - fromPos.Z)
	if dir.Magnitude < 0.5 then
		return true
	end
	return workspace:Raycast(fromPos + Vector3.new(0, 0.5, 0), dir, rp) == nil
end

function AutoMiner.computeSmartPath(fromPos, toPos)
	local walkPath = PathfindingService:CreatePath({
		AgentRadius = 3.2,
		AgentHeight = 5.5,
		AgentCanJump = false,
		AgentCanClimb = false,
		WaypointSpacing = 4,
		Costs = { Water = 20 },
	})
	local ok = pcall(function()
		walkPath:ComputeAsync(fromPos, toPos)
	end)
	if ok and walkPath.Status == Enum.PathStatus.Success then
		return walkPath:GetWaypoints()
	end

	local jumpPath = PathfindingService:CreatePath({
		AgentRadius = 2.6,
		AgentHeight = 5.5,
		AgentCanJump = true,
		AgentCanClimb = false,
		WaypointSpacing = 4,
		Costs = { Water = 20 },
	})
	local ok2 = pcall(function()
		jumpPath:ComputeAsync(fromPos, toPos)
	end)
	if ok2 and jumpPath.Status == Enum.PathStatus.Success then
		return jumpPath:GetWaypoints()
	end
	return nil
end

function AutoMiner.sidestepUnstuck(char, hum, hrp)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = { char }

	local cf = hrp.CFrame
	local dirs = {
		cf.RightVector,
		-cf.RightVector,
		-cf.LookVector,
		(cf.RightVector - cf.LookVector).Unit,
		(-cf.RightVector - cf.LookVector).Unit,
	}
	local bestDir = -cf.LookVector
	local bestClear = 0
	for _, d in ipairs(dirs) do
		local flat = Vector3.new(d.X, 0, d.Z)
		if flat.Magnitude > 0.01 then
			flat = flat.Unit
			local hit = workspace:Raycast(hrp.Position, flat * 5.5, rp)
			local clearDist = hit and hit.Distance or 5.5
			if clearDist > bestClear then
				bestClear = clearDist
				bestDir = flat
			end
		end
	end
	hum:MoveTo(hrp.Position + bestDir * math.min(3.5, math.max(2, bestClear - 1)))
	task.wait(0.35)
end

function AutoMiner.findNearestCandidate(origin, pickLv, maxDist)
	local bestNode = nil
	local bestPriority = -1
	local bestScore = math.huge
	local rareFirst = (MINER_CFG.PRIORITY_MODE == "RareFirst")
	for inst in pairs(AutoMiner.trackedNodes) do
		if AutoMiner.isNodeMineable(inst, pickLv) then
			local dist, center = AutoMiner.distToNode(inst, origin)
			local dy = math.abs(center.Y - origin.Y)
			if dist <= maxDist and dy <= MINER_CFG.MAX_Y_DIFF then
				local score = dist + dy * 1.5
				if rareFirst then
					local prio = AutoMiner.getOrePriority(inst:GetAttribute("OreId"))
					if prio > bestPriority or (prio == bestPriority and score < bestScore) then
						bestPriority = prio
						bestScore = score
						bestNode = inst
					end
				elseif score < bestScore then
					bestScore = score
					bestNode = inst
				end
			end
		end
	end
	return bestNode
end

function AutoMiner.hasRarerTarget(origin, pickLv, currentNode)
	if MINER_CFG.PRIORITY_MODE ~= "RareFirst" then
		return false
	end
	local curPrio = AutoMiner.getOrePriority(currentNode:GetAttribute("OreId"))
	local best = AutoMiner.findNearestCandidate(origin, pickLv, MINER_CFG.SEARCH_RADIUS)
	if best and best ~= currentNode then
		return AutoMiner.getOrePriority(best:GetAttribute("OreId")) > curPrio
	end
	return false
end

function AutoMiner.faceNode(hrp, node)
	local _, center = AutoMiner.distToNode(node, hrp.Position)
	local lookTarget = Vector3.new(center.X, hrp.Position.Y, center.Z)
	if (lookTarget - hrp.Position).Magnitude > 0.3 then
		hrp.CFrame = CFrame.lookAt(hrp.Position, lookTarget)
	end
end

function AutoMiner.mineNodeInReach(node)
	local oreId = node:GetAttribute("OreId")
	local info = type(oreId) == "string" and OreConfig.Ores[oreId] or nil
	local oreName = (info and info.name) or tostring(oreId)
	local mineTime = (info and info.mineTime) or (OreConfig.Settings and OreConfig.Settings.AirSwingTime) or 1.0

	AutoMiner.setStatus("กำลังขุด: " .. oreName)
	while running and MINER_CFG.ENABLED do
		local _, hum, hrp = AutoMiner.getCharParts()
		local tool, lv = AutoMiner.getHeldPickaxe()
		if not hum or not hrp or not tool then
			return
		end
		if not AutoMiner.isNodeMineable(node, lv) then
			return
		end
		if AutoMiner.distToNode(node, hrp.Position) > AutoMiner.getSwingReach() + 0.4 then
			return
		end
		hum:MoveTo(hrp.Position)
		AutoMiner.faceNode(hrp, node)

		local now = os.clock()
		local waitLeft = (AutoMiner.lastSwingAt + mineTime + 0.05) - now
		if waitLeft <= 0 then
			AutoMiner.lastSwingAt = now
			SwingRequest:FireServer(node)
			task.wait(0.08)
		else
			task.wait(math.min(waitLeft, 0.15))
		end
	end
end

function AutoMiner.walkToNode(node)
	local char, hum, hrp = AutoMiner.getCharParts()
	if not char or not hum or not hrp then
		return false
	end
	local standPos = AutoMiner.findStandPoint(node, hrp.Position, char)
	if not standPos then
		AutoMiner.blacklist[node] = os.clock() + MINER_CFG.BLACKLIST_SEC
		return false
	end

	local oreId = node:GetAttribute("OreId")
	local info = type(oreId) == "string" and OreConfig.Ores[oreId] or nil
	AutoMiner.setStatus("กำลังเดินไป: " .. ((info and info.name) or tostring(oreId)))

	local repathAttempts = 0
	local stuckStrikes = 0
	while running and MINER_CFG.ENABLED do
		char, hum, hrp = AutoMiner.getCharParts()
		local tool, lv = AutoMiner.getHeldPickaxe()
		if not char or not hum or not hrp or not tool or not AutoMiner.isNodeMineable(node, lv) then
			return false
		end
		if AutoMiner.hasRarerTarget(hrp.Position, lv, node) then
			hum:MoveTo(hrp.Position)
			return false
		end
		if AutoMiner.distToNode(node, hrp.Position) <= AutoMiner.getSwingReach() then
			hum:MoveTo(hrp.Position)
			return true
		end

		if (standPos - hrp.Position).Magnitude <= 14 and AutoMiner.hasClearLine(hrp.Position, standPos, char, node) then
			hum:MoveTo(standPos)
			local startPos = hrp.Position
			task.wait(MINER_CFG.STUCK_CHECK_SEC)
			if not running or not MINER_CFG.ENABLED then
				return false
			end
			if AutoMiner.distToNode(node, hrp.Position) <= AutoMiner.getSwingReach() then
				return true
			end
			local movedXZ = Vector3.new(hrp.Position.X - startPos.X, 0, hrp.Position.Z - startPos.Z).Magnitude
			if movedXZ < MINER_CFG.STUCK_MIN_MOVE then
				stuckStrikes += 1
				if stuckStrikes == 1 then
					AutoMiner.sidestepUnstuck(char, hum, hrp)
				else
					AutoMiner.blacklist[node] = os.clock() + MINER_CFG.BLACKLIST_SEC
					return false
				end
			else
				stuckStrikes = 0
			end
		else
			local waypoints = AutoMiner.computeSmartPath(hrp.Position, standPos)
			if not waypoints or #waypoints < 2 then
				AutoMiner.blacklist[node] = os.clock() + MINER_CFG.BLACKLIST_SEC
				return false
			end

			local needRepath = false
			for i = 2, #waypoints do
				if not running or not MINER_CFG.ENABLED then
					return false
				end
				char, hum, hrp = AutoMiner.getCharParts()
				tool, lv = AutoMiner.getHeldPickaxe()
				if not char or not hum or not hrp or not tool or not AutoMiner.isNodeMineable(node, lv) then
					return false
				end
				if AutoMiner.distToNode(node, hrp.Position) <= AutoMiner.getSwingReach() then
					hum:MoveTo(hrp.Position)
					return true
				end

				local wp = waypoints[i]
				if wp.Action == Enum.PathWaypointAction.Jump then
					local now = os.clock()
					if (now - AutoMiner.lastJumpAt) >= MINER_CFG.JUMP_COOLDOWN and hum.FloorMaterial ~= Enum.Material.Air then
						AutoMiner.lastJumpAt = now
						hum.Jump = true
					end
				end

				hum:MoveTo(wp.Position)
				local wpStart = os.clock()
				local lastCheckPos = hrp.Position
				local lastCheckTime = wpStart

				while running and MINER_CFG.ENABLED do
					if not node.Parent or not node:IsDescendantOf(workspace) then
						return false
					end
					if AutoMiner.distToNode(node, hrp.Position) <= AutoMiner.getSwingReach() then
						hum:MoveTo(hrp.Position)
						return true
					end
					local wpDistXZ = Vector3.new(wp.Position.X - hrp.Position.X, 0, wp.Position.Z - hrp.Position.Z).Magnitude
					if wpDistXZ <= 3.2 then
						stuckStrikes = 0
						break
					end
					local now = os.clock()
					if (now - lastCheckTime) >= MINER_CFG.STUCK_CHECK_SEC then
						local movedXZ = Vector3.new(hrp.Position.X - lastCheckPos.X, 0, hrp.Position.Z - lastCheckPos.Z).Magnitude
						lastCheckPos = hrp.Position
						lastCheckTime = now
						if movedXZ < MINER_CFG.STUCK_MIN_MOVE then
							stuckStrikes += 1
							if stuckStrikes == 1 then
								AutoMiner.sidestepUnstuck(char, hum, hrp)
								needRepath = true
								break
							elseif stuckStrikes == 2 then
								needRepath = true
								break
							else
								AutoMiner.blacklist[node] = os.clock() + MINER_CFG.BLACKLIST_SEC
								return false
							end
						else
							stuckStrikes = 0
						end
					end
					if (now - wpStart) > 4.0 then
						needRepath = true
						break
					end
					task.wait(0.1)
				end
				if needRepath then
					break
				end
			end

			repathAttempts += 1
			if repathAttempts >= 3 then
				AutoMiner.blacklist[node] = os.clock() + MINER_CFG.BLACKLIST_SEC
				return false
			end
		end
	end
	return false
end

function AutoMiner.stepLoop()
	if not MINER_CFG.ENABLED then
		AutoMiner.setStatus("ปิดอยู่")
		task.wait(0.35)
		return
	end
	local _, hum, hrp = AutoMiner.getCharParts()
	if not hum or not hrp then
		AutoMiner.setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end
	local tool, pickLv = AutoMiner.getHeldPickaxe()
	if not tool then
		AutoMiner.setStatus("กรุณาถืออีเต้อก่อน")
		task.wait(0.5)
		return
	end
	if not MINER_CFG.WALK_TO_ORE then
		local nearNode = AutoMiner.findNearestCandidate(hrp.Position, pickLv, AutoMiner.getSwingReach())
		if nearNode then
			AutoMiner.mineNodeInReach(nearNode)
		else
			AutoMiner.setStatus("พร้อมขุด (เดินเข้าใกล้แร่)")
			task.wait(0.2)
		end
		return
	end

	local target = AutoMiner.findNearestCandidate(hrp.Position, pickLv, MINER_CFG.SEARCH_RADIUS)
	if not target then
		AutoMiner.setStatus(string.format("ไม่พบแร่ที่ขุดได้ (อีเต้อ Lv.%d)", pickLv))
		task.wait(0.6)
		return
	end
	if AutoMiner.distToNode(target, hrp.Position) <= AutoMiner.getSwingReach() then
		AutoMiner.mineNodeInReach(target)
	else
		local arrived = AutoMiner.walkToNode(target)
		if arrived and running and MINER_CFG.ENABLED then
			AutoMiner.mineNodeInReach(target)
		end
	end
end

-- =========================================================
-- [MODULE 5] AutoCultivation — ออโต้ฝึกวิชากาย (4 สาย + พักกันสลบ)
-- =========================================================
local AutoCultivation = {}
AutoCultivation.state = nil
AutoCultivation.isResting = false
AutoCultivation.isBracing = false
AutoCultivation.statusText = "ปิดอยู่"
AutoCultivation.sprintingNow = false
AutoCultivation.lastPunchAt = 0
AutoCultivation.lastStatePollAt = 0
AutoCultivation.lastPromoteCheckAt = 0
AutoCultivation.trackIndex = 1
AutoCultivation.freeOrigin = nil
AutoCultivation.freeAngle = 0

local function buildTrackWaypoints(tr)
	local cx, cy, cz = tr.Center.X, tr.Center.Y, tr.Center.Z
	local ix, iz, r = tr.HalfX - tr.Corner, tr.HalfZ - tr.Corner, tr.Corner
	local pts = {}
	for _, c in ipairs({
		{ x = cx + ix, z = cz + iz, a0 = 0, a1 = math.pi * 0.5 },
		{ x = cx - ix, z = cz + iz, a0 = math.pi * 0.5, a1 = math.pi },
		{ x = cx - ix, z = cz - iz, a0 = math.pi, a1 = math.pi * 1.5 },
		{ x = cx + ix, z = cz - iz, a0 = math.pi * 1.5, a1 = math.pi * 2.0 },
	}) do
		for step = 0, 4 do
			local a = c.a0 + (c.a1 - c.a0) * (step / 4)
			table.insert(pts, Vector3.new(c.x + math.cos(a) * r, cy, c.z + math.sin(a) * r))
		end
	end
	return pts
end
AutoCultivation.trackWaypoints = buildTrackWaypoints(CultConfig.TRACK)

function AutoCultivation.setStatus(text)
	if AutoCultivation.statusText ~= text then
		AutoCultivation.statusText = text
		if refreshUI then
			refreshUI()
		end
	end
end

function AutoCultivation.fetchState()
	local ok, res = pcall(CultRequest.InvokeServer, CultRequest, "get")
	if ok and type(res) == "table" and res.state then
		AutoCultivation.state = res.state
		if refreshUI then
			refreshUI()
		end
	end
end

function AutoCultivation.getNearestTagged(tagName, origin)
	local bestInst, bestPos, bestDist = nil, nil, math.huge
	for _, inst in ipairs(CollectionService:GetTagged(tagName)) do
		if inst:IsDescendantOf(workspace) then
			local pos = nil
			if inst:IsA("BasePart") then
				pos = inst.Position
			elseif inst:IsA("Model") then
				pos = inst:GetBoundingBox().Position
			end
			if pos then
				local d = (pos - origin).Magnitude
				if d < bestDist then
					bestDist = d
					bestInst = inst
					bestPos = pos
				end
			end
		end
	end
	return bestInst, bestPos, bestDist
end

function AutoCultivation.tryAutoPromote()
	if not CULT_CFG.AUTO_PROMOTE or not AutoCultivation.state then
		return
	end
	local now = os.clock()
	if (now - AutoCultivation.lastPromoteCheckAt) < 4 then
		return
	end
	AutoCultivation.lastPromoteCheckAt = now

	local linesToCheck = if CULT_CFG.MODE == "TrackRun"
		then { "Stamina", "Agility" }
		elseif CULT_CFG.MODE == "FreeRun" then { "Stamina" }
		else { CULT_CFG.MODE }

	for _, line in ipairs(linesToCheck) do
		local rank = (AutoCultivation.state.ranks and AutoCultivation.state.ranks[line]) or 1
		local nextSpec = CultConfig.PROMOTE[line] and CultConfig.PROMOTE[line][rank + 1]
		if nextSpec then
			local statsMet = true
			for _, req in ipairs(nextSpec.need) do
				local cur = (AutoCultivation.state.stats and AutoCultivation.state.stats[req[1]]) or 0
				if cur < req[2] then
					statsMet = false
					break
				end
			end
			local questMet = (not nextSpec.quest) or (AutoCultivation.state.quests and AutoCultivation.state.quests[line .. "_" .. (rank + 1)] ~= nil)
			if statsMet and questMet then
				local ok, res = pcall(CultRequest.InvokeServer, CultRequest, "promote", line)
				if ok and type(res) == "table" and res.state then
					AutoCultivation.state = res.state
					if refreshUI then
						refreshUI()
					end
				end
			end
		end
	end
end

function AutoCultivation.shouldRest()
	if not CULT_CFG.AUTO_REST or not AutoCultivation.state then
		return false
	end
	local fat = tonumber(AutoCultivation.state.fatigue) or 0
	local inj = tonumber(AutoCultivation.state.injury) or 0
	local rec = tonumber(AutoCultivation.state.recover) or 0
	if rec > 0 then
		AutoCultivation.isResting = true
		return true
	end
	if AutoCultivation.isResting then
		if fat <= CULT_CFG.RESUME_AT_PCT and inj <= CULT_CFG.RESUME_AT_PCT then
			AutoCultivation.isResting = false
			return false
		end
		return true
	end
	if fat >= CULT_CFG.REST_AT_PCT or inj >= CULT_CFG.REST_AT_PCT then
		AutoCultivation.isResting = true
		return true
	end
	return false
end

function AutoCultivation.stepLoop()
	if not CULT_CFG.ENABLED then
		AutoCultivation.sprintingNow = false
		AutoCultivation.setStatus("ปิดอยู่")
		task.wait(0.35)
		return
	end
	local now = os.clock()
	if (not AutoCultivation.state) or (now - AutoCultivation.lastStatePollAt) >= 8 then
		AutoCultivation.lastStatePollAt = now
		AutoCultivation.fetchState()
	end
	local char, hum, hrp = AutoMiner.getCharParts()
	if not char or not hum or not hrp then
		AutoCultivation.sprintingNow = false
		AutoCultivation.setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	AutoCultivation.tryAutoPromote()

	if AutoCultivation.shouldRest() then
		AutoCultivation.sprintingNow = false
		local _, restPos, dist = AutoCultivation.getNearestTagged(CultConfig.TAG.Rest, hrp.Position)
		if restPos and dist > 4.5 and dist < 160 then
			AutoCultivation.setStatus("ความล้าสูง → เดินไปจุดพักฟื้น")
			hum:MoveTo(restPos)
		else
			hum:MoveTo(hrp.Position)
			local fat = math.floor((AutoCultivation.state and AutoCultivation.state.fatigue) or 0)
			local inj = math.floor((AutoCultivation.state and AutoCultivation.state.injury) or 0)
			AutoCultivation.setStatus(string.format("กำลังพักฟื้น (ล้า %d%% / บาดเจ็บ %d%%)", fat, inj))
		end
		task.wait(0.6)
		return
	end

	local mode = CULT_CFG.MODE
	if mode == "Strength" then
		AutoCultivation.sprintingNow = false
		local _, bagPos, dist = AutoCultivation.getNearestTagged(CultConfig.TAG.Punch, hrp.Position)
		if not bagPos then
			AutoCultivation.setStatus("ไม่พบกระสอบทราย (ไปที่โรงฝึกวิชากาย)")
			task.wait(0.8)
			return
		end
		if char:FindFirstChildOfClass("Tool") then
			hum:UnequipTools()
			task.wait(0.15)
		end
		if char:GetAttribute("FistsEquipped") ~= true then
			CombatInput:FireServer("ToggleFists")
			task.wait(0.35)
			return
		end
		if dist > 4.4 then
			AutoCultivation.setStatus(string.format("เดินไปกระสอบทราย (%dm)", math.floor(dist + 0.5)))
			local dir = Vector3.new(hrp.Position.X - bagPos.X, 0, hrp.Position.Z - bagPos.Z)
			local off = (dir.Magnitude > 0.1) and (dir.Unit * 3.0) or Vector3.new(0, 0, 3.0)
			hum:MoveTo(Vector3.new(bagPos.X + off.X, bagPos.Y, bagPos.Z + off.Z))
			task.wait(0.25)
			return
		end
		hum:MoveTo(hrp.Position)
		local lookTarget = Vector3.new(bagPos.X, hrp.Position.Y, bagPos.Z)
		if (lookTarget - hrp.Position).Magnitude > 0.25 then
			hrp.CFrame = CFrame.lookAt(hrp.Position, lookTarget)
		end
		AutoCultivation.setStatus("กำลังฝึกพลังหมัด (ต่อยเป้า)")
		if (os.clock() - AutoCultivation.lastPunchAt) >= CULT_CFG.PUNCH_INTERVAL then
			AutoCultivation.lastPunchAt = os.clock()
			if CombatController and CombatController.Press then
				pcall(function()
					CombatController.Press("M1")
					task.delay(0.08, function()
						if CombatController.Release then
							CombatController.Release("M1")
						end
					end)
				end)
			else
				CombatInput:FireServer("M1", "Light")
			end
		end
		task.wait(0.1)
	elseif mode == "Durability" then
		AutoCultivation.sprintingNow = false
		if AutoCultivation.isBracing then
			AutoCultivation.setStatus("กำลังตั้งรับซุงอัตโนมัติ (ตรงจังหวะ)")
			task.wait(0.25)
			return
		end
		local station, pos, dist = AutoCultivation.getNearestTagged(CultConfig.TAG.Brace, hrp.Position)
		if not station or not pos then
			AutoCultivation.setStatus("ไม่พบซุงทดสอบ (ไปที่โรงฝึกวิชากาย)")
			task.wait(0.8)
			return
		end
		if dist > 6 then
			AutoCultivation.setStatus(string.format("เดินไปซุงทดสอบ (%dm)", math.floor(dist + 0.5)))
			hum:MoveTo(pos)
			task.wait(0.3)
			return
		end
		hum:MoveTo(hrp.Position)
		AutoCultivation.setStatus("พร้อมตั้งรับอัตโนมัติ (กด E ที่ซุงเพื่อเริ่ม)")
		task.wait(0.4)
	elseif mode == "TrackRun" then
		if hum.Sit or hum.SeatPart then
			AutoCultivation.sprintingNow = false
			AutoCultivation.setStatus("ลงจากพาหนะก่อน (ขี่ม้าไม่นับวิ่ง)")
			task.wait(0.5)
			return
		end
		if (hrp.Position - CultConfig.TRACK.Center).Magnitude > 130 then
			AutoCultivation.sprintingNow = false
			AutoCultivation.setStatus("อยู่นอกโรงฝึก (ไปที่ลู่วิ่ง หรือเลือก วิ่งทุกที่)")
			task.wait(0.8)
			return
		end
		local wps = AutoCultivation.trackWaypoints
		local wp = wps[AutoCultivation.trackIndex]
		local wpDistXZ = Vector3.new(wp.X - hrp.Position.X, 0, wp.Z - hrp.Position.Z).Magnitude
		if wpDistXZ > 35 then
			local bestIdx, bestD = 1, math.huge
			for idx, p in ipairs(wps) do
				local d = Vector3.new(p.X - hrp.Position.X, 0, p.Z - hrp.Position.Z).Magnitude
				if d < bestD then
					bestD = d
					bestIdx = idx
				end
			end
			AutoCultivation.trackIndex = bestIdx
			wp = wps[bestIdx]
			wpDistXZ = bestD
		end
		if wpDistXZ <= 5.5 then
			AutoCultivation.trackIndex = (AutoCultivation.trackIndex % #wps) + 1
			wp = wps[AutoCultivation.trackIndex]
		end
		AutoCultivation.sprintingNow = true
		hum:MoveTo(Vector3.new(wp.X, hrp.Position.Y, wp.Z))
		AutoCultivation.setStatus(CultConfig.onTrack(hrp.Position) and "วิ่งลู่วิ่ง (พละกำลัง + ว่องไว)" or "กำลังวิ่งเข้าสู่ลู่วิ่ง...")
		task.wait(0.15)
	else
		if hum.Sit or hum.SeatPart then
			AutoCultivation.sprintingNow = false
			AutoCultivation.setStatus("ลงจากพาหนะก่อน (ขี่ม้าไม่นับวิ่ง)")
			task.wait(0.5)
			return
		end
		if not AutoCultivation.freeOrigin or (hrp.Position - AutoCultivation.freeOrigin).Magnitude > 45 then
			AutoCultivation.freeOrigin = hrp.Position
			AutoCultivation.freeAngle = 0
		end
		local orig = AutoCultivation.freeOrigin
		local target = Vector3.new(orig.X + math.cos(AutoCultivation.freeAngle) * 14, hrp.Position.Y, orig.Z + math.sin(AutoCultivation.freeAngle) * 14)
		if Vector3.new(target.X - hrp.Position.X, 0, target.Z - hrp.Position.Z).Magnitude <= 4.5 then
			AutoCultivation.freeAngle = (AutoCultivation.freeAngle + math.pi / 4) % (math.pi * 2)
			target = Vector3.new(orig.X + math.cos(AutoCultivation.freeAngle) * 14, hrp.Position.Y, orig.Z + math.sin(AutoCultivation.freeAngle) * 14)
		end
		AutoCultivation.sprintingNow = true
		hum:MoveTo(target)
		AutoCultivation.setStatus("กำลังวิ่งวนสะสมระยะ (พละกำลัง)")
		task.wait(0.15)
	end
end

-- =========================================================
-- [MODULE 6] AutoFishing v6.5 — ตกปลา + มินิเกมเกาะปลาแน่น ~3-4 วิ + พับจอได้ + ขายทันที
-- =========================================================
local AutoFishing = {}
AutoFishing.bridge = FishingAnimator.Bridge
AutoFishing.fishingSpot = nil
AutoFishing.sellSpot = nil
AutoFishing.bagUsed = 0
AutoFishing.bagCap = tonumber(LocalPlayer:GetAttribute("BagSlots")) or 20
AutoFishing.fishInBag = 0
AutoFishing.hasBagSynced = false
AutoFishing.lastBuyerData = nil
AutoFishing.lastBuyerAt = 0
AutoFishing.mouseHeld = false
AutoFishing.lastClickX = 320
AutoFishing.lastClickY = 320
AutoFishing.cursorX = 320
AutoFishing.cursorY = 320
AutoFishing.uiClickOffsetY = 0
AutoFishing.statusText = "ปิดอยู่ (ตั้งจุดตกและจุดขายก่อน)"
local closePanelFn = nil

local function randRange(minV, maxV)
	return minV + math.random() * (maxV - minV)
end

local function smoothFace(hrp, lookVec, duration)
	local flat = Vector3.new(lookVec.X, 0, lookVec.Z)
	if flat.Magnitude < 0.01 then
		return
	end
	local targetCF = CFrame.lookAt(hrp.Position, hrp.Position + flat.Unit)
	local startRot = hrp.CFrame.Rotation
	local endRot = targetCF.Rotation
	local t0 = os.clock()
	while (os.clock() - t0) < duration do
		if not hrp.Parent then
			return
		end
		local alpha = math.clamp((os.clock() - t0) / duration, 0, 1)
		local eased = alpha * alpha * (3 - 2 * alpha)
		hrp.CFrame = CFrame.new(hrp.Position) * startRot:Lerp(endRot, eased)
		RunService.Heartbeat:Wait()
	end
	if hrp.Parent then
		hrp.CFrame = CFrame.new(hrp.Position) * endRot
	end
end

local function isEffectivelyVisible(obj)
	local cur = obj
	while cur and cur ~= PlayerGui do
		if cur:IsA("ScreenGui") then
			if not cur.Enabled then
				return false
			end
			break
		elseif cur:IsA("GuiObject") then
			if not cur.Visible then
				return false
			end
		end
		cur = cur.Parent
	end
	return true
end

function AutoFishing.setStatus(text)
	if AutoFishing.statusText ~= text then
		AutoFishing.statusText = text
		if refreshUI then
			refreshUI()
		end
	end
end

function AutoFishing.getSafeClickPoint()
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	local candidates = {
		{ 0.26, 0.42 },
		{ 0.20, 0.30 },
		{ 0.38, 0.26 },
		{ 0.50, 0.24 },
		{ 0.16, 0.52 },
	}
	for _, pt in ipairs(candidates) do
		local x = math.floor(vp.X * pt[1])
		local y = math.floor(vp.Y * pt[2])
		local blocked = false
		local okHits, hits = pcall(function()
			return PlayerGui:GetGuiObjectsAtPosition(x, y)
		end)
		if okHits and type(hits) == "table" then
			for _, obj in ipairs(hits) do
				if obj:IsA("GuiObject") and isEffectivelyVisible(obj) and (obj:IsA("GuiButton") or obj.Active) then
					blocked = true
					break
				end
			end
		end
		if not blocked then
			return x, y
		end
	end
	return math.floor(vp.X * 0.26), math.floor(vp.Y * 0.42)
end

function AutoFishing.setMouseHeld(isDown)
	if AutoFishing.mouseHeld == isDown then
		return
	end
	AutoFishing.mouseHeld = isDown

	if isDown then
		local x, y = AutoFishing.getSafeClickPoint()
		AutoFishing.lastClickX = x
		AutoFishing.lastClickY = y
	end

	local x = AutoFishing.lastClickX
	local y = AutoFishing.lastClickY

	local ok = pcall(function()
		VirtualInputManager:SendMouseButtonEvent(x, y, 0, isDown, game, 1)
	end)
	if not ok and UserInputService.WindowFocused then
		pcall(function()
			local fn = isDown and mouse1press or mouse1release
			if type(fn) == "function" then
				fn()
			end
		end)
	end
end

function AutoFishing.clickOnce()
	AutoFishing.setMouseHeld(true)
	task.wait(randRange(0.045, 0.065))
	AutoFishing.setMouseHeld(false)
end

function AutoFishing.clickGuiButton(btn, extraOffsetY)
	if not btn or not btn.Parent or not isEffectivelyVisible(btn) then
		return false
	end
	local insetY = 0
	local screenGui = btn:FindFirstAncestorWhichIsA("ScreenGui")
	if screenGui and not screenGui.IgnoreGuiInset then
		local okInset, topLeft = pcall(function()
			return GuiService:GetGuiInset()
		end)
		if okInset and typeof(topLeft) == "Vector2" then
			insetY = topLeft.Y
		end
	end

	local tx = math.floor(btn.AbsolutePosition.X + btn.AbsoluteSize.X * 0.5 + randRange(-4, 4))
	local ty = math.floor(btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5 + insetY + (extraOffsetY or 0) + randRange(-2, 2))

	local sx, sy = AutoFishing.cursorX, AutoFishing.cursorY
	local steps = 6
	for i = 1, steps do
		local a = i / steps
		local eased = a * a * (3 - 2 * a)
		local mx = math.floor(sx + (tx - sx) * eased)
		local my = math.floor(sy + (ty - sy) * eased)
		pcall(function()
			VirtualInputManager:SendMouseMoveEvent(mx, my, game)
		end)
		RunService.Heartbeat:Wait()
	end
	AutoFishing.cursorX = tx
	AutoFishing.cursorY = ty
	task.wait(randRange(0.04, 0.08))

	local okClick = pcall(function()
		VirtualInputManager:SendMouseButtonEvent(tx, ty, 0, true, game, 1)
		task.wait(randRange(0.05, 0.08))
		VirtualInputManager:SendMouseButtonEvent(tx, ty, 0, false, game, 1)
	end)
	return okClick
end

function AutoFishing.isHoldingRod()
	local char = LocalPlayer.Character
	if not char then
		return false
	end
	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Tool") and string.sub(child.Name, 1, 10) == "FishingRod" then
			return true
		end
	end
	return false
end

function AutoFishing.ensureRodEquipped()
	if AutoFishing.isHoldingRod() then
		return true
	end
	BagAction:FireServer("hot", FISH_CFG.ROD_SLOT)
	local t0 = os.clock()
	while (os.clock() - t0) < 1.2 do
		if AutoFishing.isHoldingRod() then
			return true
		end
		task.wait(0.1)
	end
	return AutoFishing.isHoldingRod()
end

function AutoFishing.isBagFull()
	if not FISH_CFG.AUTO_SELL then
		return false
	end
	local cap = math.max(1, AutoFishing.bagCap)
	return AutoFishing.bagUsed >= math.max(1, cap - FISH_CFG.SELL_RESERVE_SLOTS)
end

function AutoFishing.setFishingSpotHere()
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return false
	end
	AutoFishing.fishingSpot = hrp.CFrame
	AutoFishing.setStatus("บันทึกจุดตกปลาแล้ว")
	return true
end

function AutoFishing.setSellSpotHere()
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return false
	end
	AutoFishing.sellSpot = hrp.CFrame
	AutoFishing.setStatus("บันทึกจุดขายปลาแล้ว")
	return true
end

function AutoFishing.getSellDestination()
	if AutoFishing.sellSpot then
		return AutoFishing.sellSpot.Position
	end
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return nil
	end
	local npc = workspace:FindFirstChild(FishBuyerConfig.NpcName)
	local npcRoot = npc and npc:FindFirstChild("HumanoidRootPart")
	if ShopBranches and ShopBranches.NearestRoot then
		local nearest = ShopBranches.NearestRoot("FishBuyer", npcRoot, hrp.Position)
		if nearest then
			return nearest.Position
		end
	end
	return npcRoot and npcRoot.Position or nil
end

function AutoFishing.walkToPoint(targetPos, arriveRadius, statusLabel)
	local _, hum, hrp = AutoMiner.getCharParts()
	if not hum or not hrp then
		return false
	end
	if (hrp.Position - targetPos).Magnitude <= arriveRadius then
		return true
	end

	AutoFishing.setStatus(statusLabel)
	for attempt = 1, 2 do
		if not running then
			return false
		end
		_, hum, hrp = AutoMiner.getCharParts()
		if not hum or not hrp then
			return false
		end
		if (hrp.Position - targetPos).Magnitude <= arriveRadius then
			hum:MoveTo(hrp.Position)
			return true
		end

		local path = PathfindingService:CreatePath({
			AgentRadius = 2.8,
			AgentHeight = 5.5,
			AgentCanJump = true,
			WaypointSpacing = 4,
		})
		local ok = pcall(function()
			path:ComputeAsync(hrp.Position, targetPos)
		end)

		local waypoints = (ok and path.Status == Enum.PathStatus.Success) and path:GetWaypoints() or nil
		if not waypoints or #waypoints < 2 then
			hum:MoveTo(targetPos)
			local t0 = os.clock()
			local lastCheckAt = t0
			local lastPos = hrp.Position
			while running and (os.clock() - t0) < 8 do
				_, hum, hrp = AutoMiner.getCharParts()
				if not hum or not hrp then
					return false
				end
				if (hrp.Position - targetPos).Magnitude <= arriveRadius then
					hum:MoveTo(hrp.Position)
					return true
				end
				if (os.clock() - lastCheckAt) >= 0.85 then
					local moved = Vector3.new(hrp.Position.X - lastPos.X, 0, hrp.Position.Z - lastPos.Z).Magnitude
					if moved < 0.6 and hum.FloorMaterial ~= Enum.Material.Air then
						hum.Jump = true
						local side = hrp.CFrame.RightVector * ((attempt == 1) and 4 or -4)
						hum:MoveTo(hrp.Position + side)
						task.wait(0.32)
						hum:MoveTo(targetPos)
					end
					lastPos = hrp.Position
					lastCheckAt = os.clock()
				end
				task.wait(0.12)
			end
		else
			local stuckRepath = false
			for i = 2, #waypoints do
				if not running then
					return false
				end
				_, hum, hrp = AutoMiner.getCharParts()
				if not hum or not hrp then
					return false
				end
				if (hrp.Position - targetPos).Magnitude <= arriveRadius then
					hum:MoveTo(hrp.Position)
					return true
				end

				local wp = waypoints[i]
				if wp.Action == Enum.PathWaypointAction.Jump and hum.FloorMaterial ~= Enum.Material.Air then
					hum.Jump = true
				end
				hum:MoveTo(wp.Position)

				local wpStart = os.clock()
				local lastCheckAt = wpStart
				local lastPos = hrp.Position
				while running and (os.clock() - wpStart) < 3.6 do
					_, hum, hrp = AutoMiner.getCharParts()
					if not hum or not hrp then
						return false
					end
					local dx = wp.Position.X - hrp.Position.X
					local dz = wp.Position.Z - hrp.Position.Z
					if math.sqrt(dx * dx + dz * dz) <= 3.5 then
						break
					end
					if (os.clock() - lastCheckAt) >= 0.85 then
						local moved = Vector3.new(hrp.Position.X - lastPos.X, 0, hrp.Position.Z - lastPos.Z).Magnitude
						if moved < 0.55 then
							if hum.FloorMaterial ~= Enum.Material.Air then
								hum.Jump = true
							end
							local side = hrp.CFrame.RightVector * ((i % 2 == 0) and 3.5 or -3.5)
							hum:MoveTo(hrp.Position + side)
							task.wait(0.3)
							stuckRepath = true
							break
						end
						lastPos = hrp.Position
						lastCheckAt = os.clock()
					end
					task.wait(0.1)
				end
				if stuckRepath then
					break
				end
			end
		end

		_, hum, hrp = AutoMiner.getCharParts()
		if hum and hrp and (hrp.Position - targetPos).Magnitude <= arriveRadius + 2.5 then
			hum:MoveTo(hrp.Position)
			return true
		end
	end

	_, hum, hrp = AutoMiner.getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
		return (hrp.Position - targetPos).Magnitude <= arriveRadius + 3
	end
	return false
end

function AutoFishing.findNearestBuyerPrompt(origin)
	local bestPrompt = nil
	local bestDist = FishBuyerConfig.MaxDistance + 8
	for _, inst in ipairs(workspace:GetDescendants()) do
		if inst:IsA("ProximityPrompt") and inst.Enabled then
			local parent = inst.Parent
			local pos = nil
			if parent and parent:IsA("BasePart") then
				pos = parent.Position
			elseif parent and parent:IsA("Attachment") then
				pos = parent.WorldPosition
			end
			if pos then
				local d = (pos - origin).Magnitude
				if d < bestDist then
					local act = string.lower(inst.ActionText or "")
					local obj = string.lower(inst.ObjectText or "")
					if string.find(act, "ปลา") or string.find(obj, "ปลา") or string.find(act, "fish") or string.find(act, "sell") then
						bestDist = d
						bestPrompt = inst
					end
				end
			end
		end
	end
	return bestPrompt
end

function AutoFishing.triggerNearestBuyerPrompt(origin, allowDirectFire)
	local bestPrompt = AutoFishing.findNearestBuyerPrompt(origin)
	if not bestPrompt then
		return false
	end

	if not allowDirectFire then
		local key = (bestPrompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown) and bestPrompt.KeyboardKeyCode or Enum.KeyCode.E
		local holdTime = math.max(0.14, (bestPrompt.HoldDuration or 0) + 0.22)
		local okKey = pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(holdTime)
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
		if okKey then
			return true
		end
	end

	local okFire = pcall(function()
		if type(fireproximityprompt) == "function" then
			fireproximityprompt(bestPrompt)
		else
			error("no fireproximityprompt")
		end
	end)
	if not okFire then
		local key = (bestPrompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown) and bestPrompt.KeyboardKeyCode or Enum.KeyCode.E
		local holdTime = math.max(0.18, (bestPrompt.HoldDuration or 0) + 0.35)
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(holdTime)
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
	end
	return true
end

function AutoFishing.findBuyerButton(buyerGui, matcher)
	for _, desc in ipairs(buyerGui:GetDescendants()) do
		if desc:IsA("TextButton") and isEffectivelyVisible(desc) and matcher(desc) then
			return desc
		end
	end
	return nil
end

function AutoFishing.sellAllFishNow()
	AutoFishing.setMouseHeld(false)
	if closePanelFn then
		closePanelFn()
	end
	local dest = AutoFishing.getSellDestination()
	if not dest then
		AutoFishing.setStatus("ยังไม่ได้ตั้งจุดขายปลา (และไม่พบ NPC)")
		task.wait(1)
		return false
	end

	local arrived = AutoFishing.walkToPoint(dest, 7, "กระเป๋าเต็ม → เดินไปจุดขายปลา")
	if not arrived then
		AutoFishing.setStatus("เดินไปจุดขายปลาไม่ถึง ลอง Set จุดขายใหม่")
		task.wait(1)
		return false
	end

	local _, _, hrp = AutoMiner.getCharParts()
	if hrp and AutoFishing.sellSpot then
		smoothFace(hrp, AutoFishing.sellSpot.LookVector, 0.18)
	end

	-- Fast Sell mode (default): invoke FishBuyer.Trade("SellAll") directly with zero UI delay (100% Alt-Tab safe)
	if FISH_CFG.FAST_SELL then
		local fastPayload = { count = math.max(1, AutoFishing.fishInBag), total = 0 }
		AutoFishing.setStatus(string.format("ขายปลาทันที (%d ตัว)...", fastPayload.count))
		local okFast, fastOk, fastMsg, _, fastEarned = pcall(function()
			return FishBuyerTrade:InvokeServer("SellAll", fastPayload)
		end)
		if okFast and fastOk == true then
			local earnedNum = math.floor(tonumber(fastEarned) or 0)
			if earnedNum > 0 then
				AutoFishing.setStatus(string.format("ขายทันทีสำเร็จ +%d เหรียญ!", earnedNum))
			else
				AutoFishing.setStatus("ขายปลาทันทีเรียบร้อย!")
			end
			BagAction:FireServer("ready")
			task.wait(0.28)
			return true
		end
		-- Fallback if server expects FishBuyer.Open exact total
		local prevAt = AutoFishing.lastBuyerAt
		if hrp then
			AutoFishing.triggerNearestBuyerPrompt(hrp.Position, true)
		end
		local wt = os.clock()
		while (os.clock() - wt) < 1.2 and AutoFishing.lastBuyerAt == prevAt do
			task.wait(0.05)
		end
		if AutoFishing.lastBuyerData and type(AutoFishing.lastBuyerData.fish) == "table" and #AutoFishing.lastBuyerData.fish > 0 then
			local exactPayload = {
				count = #AutoFishing.lastBuyerData.fish,
				total = tonumber(AutoFishing.lastBuyerData.total) or 0,
			}
			local okExact, exOk, exMsg, _, exEarned = pcall(function()
				return FishBuyerTrade:InvokeServer("SellAll", exactPayload)
			end)
			if okExact and exOk == true then
				local earnedNum = math.floor(tonumber(exEarned) or 0)
				AutoFishing.setStatus(earnedNum > 0 and string.format("ขายทันทีสำเร็จ +%d เหรียญ!", earnedNum) or "ขายปลาทันทีเรียบร้อย!")
			elseif okExact and type(exMsg) == "string" and #exMsg > 0 then
				AutoFishing.setStatus("ขายปลา: " .. exMsg)
			elseif okFast and type(fastMsg) == "string" and #fastMsg > 0 then
				AutoFishing.setStatus("ขายปลา: " .. fastMsg)
			end
			local bg = PlayerGui:FindFirstChild("FishBuyerGui")
			if bg and bg.Enabled then
				local closeBtn = AutoFishing.findBuyerButton(bg, function(b)
					return b.Text == "✕" or b.Text == "×" or b.Text == "X"
				end)
				if closeBtn then
					AutoFishing.clickGuiButton(closeBtn, AutoFishing.uiClickOffsetY)
				end
			end
			BagAction:FireServer("ready")
			task.wait(0.30)
			return true
		end
	end

	task.wait(randRange(0.30, 0.50))
	AutoFishing.setStatus("เปิดหน้าร้านรับซื้อปลา...")

	local buyerGui = PlayerGui:FindFirstChild("FishBuyerGui")
	local prevOpenAt = AutoFishing.lastBuyerAt

	for attempt = 1, 2 do
		if buyerGui and buyerGui.Enabled and AutoFishing.lastBuyerAt > prevOpenAt then
			break
		end
		if hrp then
			AutoFishing.triggerNearestBuyerPrompt(hrp.Position, attempt == 2)
		end
		local t0 = os.clock()
		while (os.clock() - t0) < 1.35 do
			buyerGui = PlayerGui:FindFirstChild("FishBuyerGui")
			if (buyerGui and buyerGui.Enabled) or AutoFishing.lastBuyerAt > prevOpenAt then
				break
			end
			task.wait(0.06)
		end
	end

	task.wait(randRange(0.45, 0.68))
	buyerGui = PlayerGui:FindFirstChild("FishBuyerGui")

	local soldViaUI = false
	if buyerGui and buyerGui.Enabled then
		local sellAllBtn = AutoFishing.findBuyerButton(buyerGui, function(b)
			return b.Active and string.find(b.Text, "ขายปลาทั้งหมด", 1, true) ~= nil
		end)

		if sellAllBtn then
			AutoFishing.setStatus("กดปุ่มขายปลาทั้งหมด...")
			local confirmBtn = nil

			local offsetsToTry = { AutoFishing.uiClickOffsetY }
			local okInset, topLeft = pcall(function()
				return GuiService:GetGuiInset()
			end)
			local insetY = (okInset and typeof(topLeft) == "Vector2") and topLeft.Y or 36
			if AutoFishing.uiClickOffsetY == 0 then
				table.insert(offsetsToTry, insetY)
			else
				table.insert(offsetsToTry, 0)
			end

			for _, offY in ipairs(offsetsToTry) do
				AutoFishing.clickGuiButton(sellAllBtn, offY)
				local wt = os.clock()
				while (os.clock() - wt) < 0.45 do
					confirmBtn = AutoFishing.findBuyerButton(buyerGui, function(b)
						return b.Active and (string.find(b.Text, "ขาย ·", 1, true) ~= nil or b.Text == "ขายทั้งหมด")
					end)
					if confirmBtn then
						AutoFishing.uiClickOffsetY = offY
						break
					end
					task.wait(0.05)
				end
				if confirmBtn then
					break
				end
			end

			if confirmBtn then
				task.wait(randRange(0.32, 0.52))
				AutoFishing.setStatus("ยืนยันการขายปลา...")
				AutoFishing.clickGuiButton(confirmBtn, AutoFishing.uiClickOffsetY)

				local wt = os.clock()
				while (os.clock() - wt) < 2.2 do
					local stillActive = sellAllBtn.Parent ~= nil and sellAllBtn.Active
					if not stillActive or not buyerGui.Enabled then
						soldViaUI = true
						break
					end
					task.wait(0.08)
				end
			end
		end
	end

	if not soldViaUI then
		local payload = nil
		if AutoFishing.lastBuyerData and type(AutoFishing.lastBuyerData.fish) == "table" and #AutoFishing.lastBuyerData.fish > 0 then
			payload = { count = #AutoFishing.lastBuyerData.fish, total = tonumber(AutoFishing.lastBuyerData.total) or 0 }
		elseif AutoFishing.fishInBag > 0 then
			payload = { count = AutoFishing.fishInBag, total = 0 }
		end

		if payload then
			AutoFishing.setStatus(string.format("กำลังขายปลา %d ตัว...", payload.count))
			local okInvoke, resOk, resMsg, _, earned = pcall(function()
				return FishBuyerTrade:InvokeServer("SellAll", payload)
			end)
			if okInvoke and resOk == true then
				if tonumber(earned) and tonumber(earned) > 0 then
					AutoFishing.setStatus(string.format("ขายสำเร็จ +%d เหรียญ", math.floor(tonumber(earned) or 0)))
				end
			elseif okInvoke and type(resMsg) == "string" and #resMsg > 0 then
				AutoFishing.setStatus("ขายปลา: " .. resMsg)
			end
		end
	end

	task.wait(randRange(0.60, 0.85))
	buyerGui = PlayerGui:FindFirstChild("FishBuyerGui")
	if buyerGui and buyerGui.Enabled then
		local closeBtn = AutoFishing.findBuyerButton(buyerGui, function(b)
			return b.Text == "✕" or b.Text == "×" or b.Text == "X"
		end)
		if closeBtn then
			AutoFishing.clickGuiButton(closeBtn, AutoFishing.uiClickOffsetY)
			local wt = os.clock()
			while (os.clock() - wt) < 0.55 and buyerGui.Enabled do
				task.wait(0.05)
			end
		end
		if buyerGui.Enabled then
			local dim = buyerGui:FindFirstChild("Dim")
			if dim and dim:IsA("GuiObject") then
				AutoFishing.clickGuiButton(dim, AutoFishing.uiClickOffsetY)
				task.wait(0.25)
			end
		end
	end

	BagAction:FireServer("ready")
	task.wait(randRange(0.45, 0.68))
	AutoFishing.setStatus("ขายปลาเรียบร้อย → เดินกลับจุดตกปลา")
	return true
end

function AutoFishing.findReelElements(blacklist)
	local bestTrack, bestZone, bestFish = nil, nil, nil
	local bestTrackX = math.huge

	for _, gui in ipairs(PlayerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Name == "FishingGui" and gui.Enabled then
			for _, desc in ipairs(gui:GetDescendants()) do
				if desc:IsA("GuiObject") and isEffectivelyVisible(desc) then
					local sz = desc.AbsoluteSize
					if sz.Y >= 90 and sz.X >= 14 and sz.X <= 135 and sz.Y >= sz.X * 2.1 then
						local candidates = {}
						for _, child in ipairs(desc:GetChildren()) do
							if child:IsA("GuiObject") and child.Visible then
								local csz = child.AbsoluteSize
								if csz.Y >= 8 and csz.Y < sz.Y * 0.92 and csz.X >= 8 then
									table.insert(candidates, child)
								end
							end
						end
						if #candidates < 2 then
							for _, child in ipairs(desc:GetDescendants()) do
								if child:IsA("GuiObject") and isEffectivelyVisible(child) then
									local csz = child.AbsoluteSize
									if csz.Y >= 8 and csz.Y < sz.Y * 0.92 and csz.X >= 8 and csz.X <= sz.X * 1.15 then
										table.insert(candidates, child)
									end
								end
							end
						end

						if #candidates >= 2 then
							local zone, fish = nil, nil
							local bestZoneScore, bestFishScore = -1, -1

							for _, child in ipairs(candidates) do
								if not (blacklist and blacklist[child]) then
									local csz = child.AbsoluteSize
									local lname = string.lower(child.Name)
									local zScore = 0
									if string.find(lname, "zone") or string.find(lname, "catch") or string.find(lname, "bar") or string.find(lname, "green") or string.find(lname, "slider") then
										zScore += 80
									end
									if csz.Y >= sz.Y * 0.12 and csz.Y <= sz.Y * 0.85 and csz.X >= sz.X * 0.40 then
										zScore += 45 + (csz.Y / sz.Y) * 28
									end
									if zScore > bestZoneScore then
										bestZoneScore = zScore
										zone = child
									end
								end
							end

							if zone and bestZoneScore >= 40 then
								for _, child in ipairs(candidates) do
									if child ~= zone and not child:IsDescendantOf(zone) and not zone:IsDescendantOf(child) and not (blacklist and blacklist[child]) then
										local csz = child.AbsoluteSize
										if csz.Y <= sz.Y * 0.34 and csz.Y < zone.AbsoluteSize.Y * 0.96 then
											local lname = string.lower(child.Name)
											local fScore = 10
											if string.find(lname, "fish") or string.find(lname, "target") or string.find(lname, "marker") or string.find(lname, "icon") or string.find(lname, "bobber") then
												fScore += 100
											end
											if child:IsA("ImageLabel") or child:FindFirstChildWhichIsA("ImageLabel") then
												fScore += 45
											elseif child:IsA("TextLabel") or child:FindFirstChildWhichIsA("TextLabel") then
												fScore += 35
											end
											local aspect = csz.X / math.max(1, csz.Y)
											if aspect >= 0.40 and aspect <= 2.3 then
												fScore += 25
											end
											if fScore > bestFishScore then
												bestFishScore = fScore
												fish = child
											end
										end
									end
								end
							end

							if zone and fish and desc.AbsolutePosition.X < bestTrackX then
								bestTrackX = desc.AbsolutePosition.X
								bestTrack = desc
								bestZone = zone
								bestFish = fish
							end
						end
					end
				end
			end
		end
	end

	return bestTrack, bestZone, bestFish
end

function AutoFishing.playReelMinigame()
	local startAt = os.clock()
	local prevFishN, prevZoneN = nil, nil
	local smoothFishV, smoothZoneV = 0, 0
	local prevTime = startAt
	local lastToggleAt = 0
	local nextMinHold = 0.08
	local trackObj, zoneBar, fishMarker = nil, nil, nil
	local lockedReported = false
	local blacklist = {}
	local lockStartAt = 0
	local minZoneY, maxZoneY = math.huge, -math.huge
	local minFishY, maxFishY = math.huge, -math.huge
	local outOfZoneSec = 0
	local fallbackOutSince = 0
	local fallbackDir = true

	while running and FISH_CFG.ENABLED and AutoFishing.bridge.state == "reel" do
		local now = os.clock()
		if (now - startAt) > FISH_CFG.REEL_TIMEOUT then
			break
		end

		if not trackObj or not trackObj.Parent or not zoneBar or not zoneBar.Parent or not fishMarker or not fishMarker.Parent then
			trackObj, zoneBar, fishMarker = AutoFishing.findReelElements(blacklist)
			prevFishN, prevZoneN = nil, nil
			smoothFishV, smoothZoneV = 0, 0
			lockedReported = false
			lockStartAt = now
			minZoneY, maxZoneY = math.huge, -math.huge
			minFishY, maxFishY = math.huge, -math.huge
			outOfZoneSec = 0
		end

		local dt = math.clamp(now - prevTime, 0.004, 0.05)
		prevTime = now

		if trackObj and zoneBar and fishMarker and isEffectivelyVisible(zoneBar) and isEffectivelyVisible(fishMarker) and trackObj.AbsoluteSize.Y > 40 then
			if not lockedReported then
				lockedReported = true
				AutoFishing.setStatus("กำลังดึงปลา (ล็อกโซน ✓)")
			end

			local zY = zoneBar.AbsolutePosition.Y
			local fY = fishMarker.AbsolutePosition.Y
			if zY < minZoneY then minZoneY = zY end
			if zY > maxZoneY then maxZoneY = zY end
			if fY < minFishY then minFishY = fY end
			if fY > maxFishY then maxFishY = fY end

			if AutoFishing.bridge.inZone then
				outOfZoneSec = 0
			else
				outOfZoneSec += dt
			end

			local lockAge = now - lockStartAt
			if (lockAge > 0.85 and (maxZoneY - minZoneY) < 1.5) or (outOfZoneSec > 1.0 and (maxFishY - minFishY) < 1.0) then
				if (maxZoneY - minZoneY) < 1.5 then
					blacklist[zoneBar] = true
				end
				if (maxFishY - minFishY) < 1.0 then
					blacklist[fishMarker] = true
				end
				trackObj, zoneBar, fishMarker = nil, nil, nil
				lockedReported = false
				RunService.Heartbeat:Wait()
				continue
			end

			local trackTop = trackObj.AbsolutePosition.Y
			local trackH = trackObj.AbsoluteSize.Y
			local zoneN = (zY + zoneBar.AbsoluteSize.Y * 0.5 - trackTop) / trackH
			local fishN = (fY + fishMarker.AbsoluteSize.Y * 0.5 - trackTop) / trackH

			local alpha = 1 - math.exp(-dt * 48)
			if prevFishN ~= nil and prevZoneN ~= nil then
				local rawFishV = math.clamp((fishN - prevFishN) / dt, -5.5, 5.5)
				local rawZoneV = math.clamp((zoneN - prevZoneN) / dt, -5.5, 5.5)
				smoothFishV = smoothFishV + (rawFishV - smoothFishV) * alpha
				smoothZoneV = smoothZoneV + (rawZoneV - smoothZoneV) * alpha
			end
			prevFishN, prevZoneN = fishN, zoneN

			local halfZoneN = (zoneBar.AbsoluteSize.Y * 0.5) / trackH
			local minCenter = halfZoneN + 0.01
			local maxCenter = 1 - halfZoneN - 0.01

			local distFromCenter = math.abs(fishN - zoneN)
			local chasing = (not AutoFishing.bridge.inZone) or (distFromCenter > halfZoneN * 0.38) or (math.abs(smoothFishV) > 0.22)

			local targetN, predZoneN, deadband
			if chasing then
				targetN = math.clamp(fishN + smoothFishV * 0.068, minCenter, maxCenter)
				predZoneN = zoneN + smoothZoneV * 0.095 + (smoothZoneV * math.abs(smoothZoneV)) * 0.052
				deadband = math.clamp(halfZoneN * 0.055, 0.006, 0.018)
			else
				targetN = math.clamp(fishN + smoothFishV * 0.035, minCenter, maxCenter)
				predZoneN = zoneN + smoothZoneV * 0.105 + (smoothZoneV * math.abs(smoothZoneV)) * 0.058
				deadband = math.clamp(halfZoneN * 0.09, 0.010, 0.026)
			end

			local err = predZoneN - targetN
			local desiredHold = nil
			if fishN <= minCenter + 0.020 then
				desiredHold = true
			elseif fishN >= maxCenter - 0.020 and zoneN >= maxCenter - 0.030 and smoothZoneV >= -0.06 then
				desiredHold = false
			elseif err > deadband then
				desiredHold = true
			elseif err < -deadband then
				desiredHold = false
			end

			if desiredHold ~= nil and desiredHold ~= AutoFishing.mouseHeld then
				local minGap = chasing and randRange(0.018, 0.028) or nextMinHold
				if (now - lastToggleAt) >= minGap then
					AutoFishing.setMouseHeld(desiredHold)
					lastToggleAt = now
					nextMinHold = randRange(0.038, 0.055)
				end
			end
		else
			AutoFishing.setStatus("กำลังดึงปลา (โหมดสำรอง)")
			if AutoFishing.bridge.inZone then
				fallbackOutSince = 0
				if (now - lastToggleAt) >= 0.085 then
					AutoFishing.setMouseHeld(not AutoFishing.mouseHeld)
					lastToggleAt = now
				end
			else
				if fallbackOutSince == 0 then
					fallbackOutSince = now
					fallbackDir = not AutoFishing.mouseHeld
					AutoFishing.setMouseHeld(fallbackDir)
					lastToggleAt = now
				elseif (now - fallbackOutSince) >= 0.35 then
					fallbackDir = not fallbackDir
					fallbackOutSince = now
					AutoFishing.setMouseHeld(fallbackDir)
					lastToggleAt = now
				end
			end
		end

		RunService.Heartbeat:Wait()
	end

	AutoFishing.setMouseHeld(false)
end

function AutoFishing.hookBiteAndReel()
	AutoFishing.setStatus("ปลากินเบ็ด! กดดึง...")
	task.wait(randRange(0.05, 0.10))
	AutoFishing.clickOnce()

	local waitReelT0 = os.clock()
	while running and FISH_CFG.ENABLED and (os.clock() - waitReelT0) < 1.0 do
		if AutoFishing.bridge.state == "reel" then
			AutoFishing.playReelMinigame()
			task.wait(randRange(0.35, 0.52))
			return
		elseif AutoFishing.bridge.state == "idle" and (os.clock() - waitReelT0) > 0.45 then
			return
		end
		RunService.Heartbeat:Wait()
	end
end

function AutoFishing.stepLoop()
	if not FISH_CFG.ENABLED then
		AutoFishing.setMouseHeld(false)
		task.wait(0.35)
		return
	end

	local _, hum, hrp = AutoMiner.getCharParts()
	if not hum or not hrp then
		AutoFishing.setMouseHeld(false)
		AutoFishing.setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	if AutoFishing.isBagFull() and AutoFishing.bridge.state ~= "reel" then
		if AutoFishing.fishInBag > 0 or not AutoFishing.hasBagSynced then
			AutoFishing.sellAllFishNow()
			return
		else
			AutoFishing.setStatus("กระเป๋าเต็มแต่ไม่มีปลาให้ขาย (เคลียร์ของก่อน)")
			task.wait(2.0)
			return
		end
	end

	if AutoFishing.fishingSpot then
		if (hrp.Position - AutoFishing.fishingSpot.Position).Magnitude > 4.5 then
			local okWalk = AutoFishing.walkToPoint(AutoFishing.fishingSpot.Position, 3.5, "เดินกลับจุดตกปลา...")
			if not okWalk then
				task.wait(0.5)
				return
			end
		end
		local curLook = hrp.CFrame.LookVector
		local targetLook = AutoFishing.fishingSpot.LookVector
		local flatCur = Vector3.new(curLook.X, 0, curLook.Z)
		local flatTgt = Vector3.new(targetLook.X, 0, targetLook.Z)
		if flatCur.Magnitude > 0.01 and flatTgt.Magnitude > 0.01 and flatCur.Unit:Dot(flatTgt.Unit) < 0.96 then
			smoothFace(hrp, flatTgt, 0.24)
			task.wait(randRange(0.18, 0.30))
		end
	end

	if not AutoFishing.ensureRodEquipped() then
		AutoFishing.setStatus(string.format("ไม่พบเบ็ดในช่อง %d (เช็กช่อง Hotbar)", FISH_CFG.ROD_SLOT))
		task.wait(0.8)
		return
	end

	local state = AutoFishing.bridge.state
	if state == "reel" then
		AutoFishing.playReelMinigame()
		task.wait(randRange(0.35, 0.52))
		return
	end

	if state == "bite" then
		AutoFishing.hookBiteAndReel()
		return
	end

	if not state or state == "idle" or state == "catching" then
		if state == "catching" then
			AutoFishing.setStatus("จับปลาสำเร็จ!")
			task.wait(randRange(0.45, 0.65))
			return
		end
		if closePanelFn then
			closePanelFn()
			task.wait(0.14)
		end

		local jitteredPower = FISH_CFG.CAST_POWER + randRange(-3, 3)
		local targetPower = math.clamp(jitteredPower / 100, 0.2, 0.98)
		AutoFishing.setStatus(string.format("ง้างเบ็ด (%d%%)...", math.floor(targetPower * 100 + 0.5)))
		AutoFishing.setMouseHeld(true)

		local castT0 = os.clock()
		local chargeStarted = false
		while running and FISH_CFG.ENABLED and (os.clock() - castT0) < 1.5 do
			local st = AutoFishing.bridge.state
			local p = tonumber(AutoFishing.bridge.power) or 0
			if st == "charging" then
				chargeStarted = true
				if p >= targetPower then
					break
				end
			elseif st == "waiting" or st == "bite" or st == "reel" then
				chargeStarted = true
				break
			elseif (os.clock() - castT0) > 0.5 and not chargeStarted then
				break
			end
			task.wait(0.03)
		end
		AutoFishing.setMouseHeld(false)

		if not chargeStarted then
			task.wait(0.45)
			return
		end

		task.wait(randRange(0.45, 0.65))

		AutoFishing.setStatus("รอปลากินเบ็ด...")
		local waitT0 = os.clock()
		while running and FISH_CFG.ENABLED and (os.clock() - waitT0) < FISH_CFG.WAIT_BITE_TIMEOUT do
			local s = AutoFishing.bridge.state
			if s == "bite" then
				AutoFishing.hookBiteAndReel()
				return
			elseif s == "reel" then
				AutoFishing.playReelMinigame()
				task.wait(randRange(0.35, 0.52))
				return
			elseif s == "idle" and (os.clock() - waitT0) > 1.8 then
				break
			end
			task.wait(0.04)
		end
		return
	end

	AutoFishing.setStatus("รอปลากินเบ็ด...")
	task.wait(0.08)
end

-- =========================================================
-- [MODULE 7] MenuHub UI — หน้าต่างรวมแบบแท็บ + ปุ่มหน้าถัดไป (ช่อง 18)
-- =========================================================
local function stopAll()
	if not running then
		return
	end
	running = false
	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)
	for _, th in ipairs(threads) do
		pcall(task.cancel, th)
	end
	table.clear(threads)
	OreESP.clearAll()
	HorseStamina.clearAll()
	AutoCultivation.sprintingNow = false
	AutoFishing.setMouseHeld(false)
	local _, hum, hrp = AutoMiner.getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
		hum.WalkSpeed = 16
	end
	if _G[CLEANUP_KEY] == stopAll then
		_G[CLEANUP_KEY] = nil
	end
	pcall(function()
		local genv = getgenv()
		if type(genv) == "table" and genv[CLEANUP_KEY] == stopAll then
			genv[CLEANUP_KEY] = nil
		end
	end)
	if menuTile and menuTile.Parent then
		menuTile:Destroy()
	end
	if gui and gui.Parent then
		gui:Destroy()
	end
end
_G[CLEANUP_KEY] = stopAll
pcall(function()
	local genv = getgenv()
	if type(genv) == "table" then
		genv[CLEANUP_KEY] = stopAll
	end
end)
table.insert(connections, gui.Destroying:Connect(stopAll))

local backdrop = make("TextButton", {
	Name = "Backdrop",
	Text = "",
	AutoButtonColor = false,
	BackgroundColor3 = Color.WoodBlack,
	BackgroundTransparency = 0.45,
	BorderSizePixel = 0,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 1,
}, gui)

local panel = make("Frame", {
	Name = "MainPanel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(386, 480),
	BackgroundColor3 = Color.WoodDeep,
	BorderSizePixel = 0,
	Visible = false,
	ZIndex = 2,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0, 14) }, panel)
ThaiUI.stroke(panel, Color.Gold, 2)
make("UIGradient", {
	Rotation = 90,
	Color = ColorSequence.new(Color.WoodDark, Color.WoodBlack),
}, panel)

local header = make("Frame", {
	Size = UDim2.new(1, 0, 0, 40),
	BackgroundTransparency = 1,
	ZIndex = 3,
}, panel)

make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(14, 0),
	Size = UDim2.new(1, -54, 1, 0),
	FontFace = ThaiUI.Font.Title,
	Text = "เมนูเสริม v6.5 (หน้า 2)",
	TextSize = 18,
	TextColor3 = Color.GoldBright,
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 4,
}, header)

local closeBtn = make("TextButton", {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -10, 0.5, 0),
	Size = UDim2.fromOffset(28, 28),
	BackgroundColor3 = Color.Oxblood,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "✕",
	TextSize = 14,
	TextColor3 = Color.Ivory,
	ZIndex = 4,
}, header)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, closeBtn)
ThaiUI.stroke(closeBtn, Color.Gold, 1, 0.5)

local divider = make("Frame", {
	Position = UDim2.fromOffset(14, 40),
	Size = UDim2.new(1, -28, 0, 1),
	BackgroundColor3 = Color.Gold,
	BackgroundTransparency = 0.55,
	BorderSizePixel = 0,
	ZIndex = 3,
}, panel)
make("UIGradient", {
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(1, 1),
	}),
}, divider)

local tabBar = make("Frame", {
	Position = UDim2.fromOffset(14, 48),
	Size = UDim2.new(1, -28, 0, 34),
	BackgroundColor3 = Color.WoodBlack,
	BorderSizePixel = 0,
	ZIndex = 3,
}, panel)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, tabBar)
make("UIPadding", {
	PaddingTop = UDim.new(0, 3),
	PaddingBottom = UDim.new(0, 3),
	PaddingLeft = UDim.new(0, 3),
	PaddingRight = UDim.new(0, 3),
}, tabBar)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, tabBar)

local tabRoot = make("Frame", {
	Position = UDim2.fromOffset(0, 88),
	Size = UDim2.new(1, 0, 1, -112),
	BackgroundTransparency = 1,
	ZIndex = 3,
}, panel)

make("TextLabel", {
	Position = UDim2.new(0, 0, 1, -22),
	Size = UDim2.new(1, 0, 0, 18),
	BackgroundTransparency = 1,
	FontFace = ThaiUI.Font.Body,
	Text = "เปิดจากเมนู ☰ → หน้าถัดไป หรือกด F6",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
	ZIndex = 3,
}, panel)

local tabs = {}
local function createTab(id, order, labelText, tabCount)
	local gapAdjust = math.ceil((4 * (tabCount - 1)) / tabCount)
	local btn = make("TextButton", {
		LayoutOrder = order,
		Size = UDim2.new(1 / tabCount, -gapAdjust, 1, 0),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		Text = labelText,
		TextSize = 11,
		TextColor3 = Color.Ivory,
		ZIndex = 4,
	}, tabBar)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
	local st = ThaiUI.stroke(btn, Color.Gold, 1, 1)

	local page = make("Frame", {
		Name = "Page_" .. id,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 3,
	}, tabRoot)
	make("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 14),
		PaddingRight = UDim.new(0, 14),
	}, page)
	make("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 8),
	}, page)

	tabs[id] = { btn = btn, stroke = st, page = page }
	return page
end

local autoPage = createTab("auto", 1, "🍚กิน", 6)
local espPage = createTab("esp", 2, "💎แร่", 6)
local horsePage = createTab("horse", 3, "🐎ม้า", 6)
local minerPage = createTab("miner", 4, "⛏️ขุด", 6)
local cultPage = createTab("cult", 5, "🥋ฝึก", 6)
local fishPage = createTab("fish", 6, "🎣ปลา", 6)

local function selectTab(id)
	for tid, t in pairs(tabs) do
		local isSel = (tid == id)
		t.page.Visible = isSel
		t.btn.BackgroundColor3 = isSel and Color.WoodLight or Color.WoodBlack
		t.btn.TextColor3 = isSel and Color.GoldBright or Color.IvoryDim
		t.stroke.Transparency = isSel and 0.25 or 1
	end
end

for tid, t in pairs(tabs) do
	table.insert(connections, t.btn.Activated:Connect(function()
		selectTab(tid)
	end))
end

local function makeStepperRow(parent, order, labelText, unit, minV, maxV, step, getVal, setVal, onChange)
	local row = make("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, row)
	ThaiUI.stroke(row, Color.WoodLine, 1, 0.35)

	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -130, 1, 0),
		FontFace = ThaiUI.Font.Body,
		Text = labelText,
		TextSize = 13,
		TextColor3 = Color.Ivory,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, row)

	local minusBtn = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -86, 0.5, 0),
		Size = UDim2.fromOffset(26, 24),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "-",
		TextSize = 16,
		TextColor3 = Color.Ivory,
	}, row)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, minusBtn)

	local valLbl = make("TextLabel", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -36, 0.5, 0),
		Size = UDim2.fromOffset(48, 24),
		BackgroundTransparency = 1,
		FontFace = ThaiUI.Font.Number,
		Text = tostring(getVal()) .. unit,
		TextSize = 13,
		TextColor3 = Color.GoldBright,
	}, row)

	local plusBtn = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -6, 0.5, 0),
		Size = UDim2.fromOffset(26, 24),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "+",
		TextSize = 16,
		TextColor3 = Color.Ivory,
	}, row)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, plusBtn)

	local function adjust(delta)
		local nextVal = math.clamp(getVal() + delta, minV, maxV)
		setVal(nextVal)
		valLbl.Text = tostring(nextVal) .. unit
		if onChange then
			onChange()
		end
	end

	table.insert(connections, minusBtn.Activated:Connect(function()
		adjust(-step)
	end))
	table.insert(connections, plusBtn.Activated:Connect(function()
		adjust(step)
	end))
end

-- Tab 1 UI: AutoConsume
local statsRow = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 56),
	BackgroundTransparency = 1,
}, autoPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, statsRow)

local function makeStatCard(order, title, barColor)
	local card = make("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(0.5, -4, 1, 0),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, statsRow)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, card)
	ThaiUI.stroke(card, Color.WoodLine, 1, 0.25)

	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(9, 6),
		Size = UDim2.new(1, -18, 0, 16),
		FontFace = ThaiUI.Font.BodyBold,
		Text = title,
		TextSize = 12,
		TextColor3 = Color.IvoryDim,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, card)

	local val = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(9, 22),
		Size = UDim2.new(1, -18, 0, 18),
		FontFace = ThaiUI.Font.Number,
		Text = "100%",
		TextSize = 15,
		TextColor3 = Color.Ivory,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, card)

	local track = make("Frame", {
		Position = UDim2.new(0, 9, 1, -10),
		Size = UDim2.new(1, -18, 0, 5),
		BackgroundColor3 = Color.WoodBlack,
		BorderSizePixel = 0,
	}, card)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, track)

	local fill = make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = barColor,
		BorderSizePixel = 0,
	}, track)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, fill)

	return { valueLabel = val, fill = fill }
end

local hungerCard = makeStatCard(1, "ข้าว (ช่อง 1)", Color.Ember)
local thirstCard = makeStatCard(2, "น้ำ (ช่อง 2)", Color.IndigoBright)

local toggleAutoBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 40),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 15,
	TextColor3 = Color.Ivory,
}, autoPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleAutoBtn)
local autoStroke = ThaiUI.stroke(toggleAutoBtn, Color.Gold, 1.2, 0.35)

makeStepperRow(autoPage, 3, "กินข้าวเมื่อต่ำกว่า", "%", 5, 95, 5,
	function() return AUTO_CFG.HUNGER_THRESHOLD end,
	function(v) AUTO_CFG.HUNGER_THRESHOLD = v end,
	AutoConsume.evaluateAndConsume
)
makeStepperRow(autoPage, 4, "กินน้ำเมื่อต่ำกว่า", "%", 5, 95, 5,
	function() return AUTO_CFG.THIRST_THRESHOLD end,
	function(v) AUTO_CFG.THIRST_THRESHOLD = v end,
	AutoConsume.evaluateAndConsume
)

local testRow = make("Frame", {
	LayoutOrder = 5,
	Size = UDim2.new(1, 0, 0, 32),
	BackgroundTransparency = 1,
}, autoPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, testRow)

local testFoodBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.5, -4, 1, 0),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "ลองกิน (ช่อง 1)",
	TextSize = 12,
	TextColor3 = Color.GoldPale,
}, testRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, testFoodBtn)
ThaiUI.stroke(testFoodBtn, Color.GoldDim, 1, 0.3)

local testWaterBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.5, -4, 1, 0),
	BackgroundColor3 = Color.Indigo,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "ลองดื่ม (ช่อง 2)",
	TextSize = 12,
	TextColor3 = Color.Ivory,
}, testRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, testWaterBtn)
ThaiUI.stroke(testWaterBtn, Color.IndigoBright, 1, 0.3)

make("TextLabel", {
	LayoutOrder = 6,
	Size = UDim2.new(1, 0, 0, 26),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "วางข้าวไว้แถบด่วนช่อง 1 และน้ำไว้ช่อง 2",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
}, autoPage)

-- Tab 2 UI: OreESP
local toggleEspBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 38),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 15,
	TextColor3 = Color.Ivory,
}, espPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleEspBtn)
local espStroke = ThaiUI.stroke(toggleEspBtn, Color.Gold, 1.2, 0.35)

local modeRow = make("Frame", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundTransparency = 1,
}, espPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, modeRow)

local wallBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.5, -4, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 12,
	TextColor3 = Color.Ivory,
}, modeRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, wallBtn)

local labelBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.5, -4, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 12,
	TextColor3 = Color.Ivory,
}, modeRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, labelBtn)

makeStepperRow(espPage, 3, "ระยะส่องแร่", "m", 50, 400, 25,
	function() return ESP_CFG.MAX_DISTANCE end,
	function(v) ESP_CFG.MAX_DISTANCE = v end,
	OreESP.update
)

local presetRow = make("Frame", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
}, espPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, presetRow)

local function makePresetBtn(order, text)
	local b = make("TextButton", {
		LayoutOrder = order,
		Size = UDim2.new(1 / 3, -4, 1, 0),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = text,
		TextSize = 11,
		TextColor3 = Color.GoldPale,
	}, presetRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
	return b
end

local btnAll = makePresetBtn(1, "เลือกทั้งหมด")
local btnRare = makePresetBtn(2, "เฉพาะหายาก+")
local btnNone = makePresetBtn(3, "ล้างทั้งหมด")

local oreList = make("ScrollingFrame", {
	LayoutOrder = 5,
	Size = UDim2.new(1, 0, 0, 160),
	BackgroundColor3 = Color.Wood,
	BorderSizePixel = 0,
	ScrollBarThickness = 3,
	ScrollBarImageColor3 = Color.Gold,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, espPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, oreList)
ThaiUI.stroke(oreList, Color.WoodLine, 1, 0.35)
make("UIPadding", {
	PaddingTop = UDim.new(0, 6),
	PaddingBottom = UDim.new(0, 6),
	PaddingLeft = UDim.new(0, 6),
	PaddingRight = UDim.new(0, 6),
}, oreList)
make("UIGridLayout", {
	CellSize = UDim2.new(0.5, -4, 0, 28),
	CellPadding = UDim2.fromOffset(6, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, oreList)

local oreButtons = {}
for idx, oreId in ipairs(OreESP.oreOrder) do
	local info = OreConfig.Ores[oreId]
	local col = OreESP.getOreColor(oreId)

	local b = make("TextButton", {
		LayoutOrder = idx,
		BackgroundColor3 = Color.WoodDark,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
	}, oreList)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
	local st = ThaiUI.stroke(b, col, 1, 0.4)

	local dot = make("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 7, 0.5, 0),
		Size = UDim2.fromOffset(8, 8),
		BackgroundColor3 = col,
		BorderSizePixel = 0,
	}, b)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)

	local lbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.new(1, -24, 1, 0),
		FontFace = ThaiUI.Font.BodyBold,
		Text = (info and info.name) or oreId,
		TextSize = 11,
		TextColor3 = Color.Ivory,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, b)

	oreButtons[oreId] = { btn = b, stroke = st, dot = dot, label = lbl }
end

-- Tab 3 UI: HorseStamina
local horseInfoCard = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 56),
	BackgroundColor3 = Color.Wood,
	BorderSizePixel = 0,
}, horsePage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, horseInfoCard)
ThaiUI.stroke(horseInfoCard, Color.WoodLine, 1, 0.25)

make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 6),
	Size = UDim2.new(1, -20, 0, 16),
	FontFace = ThaiUI.Font.BodyBold,
	Text = "แรงม้าสูงสุด (RideableHorse)",
	TextSize = 12,
	TextColor3 = Color.IvoryDim,
	TextXAlignment = Enum.TextXAlignment.Left,
}, horseInfoCard)

local horseSummaryLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 24),
	Size = UDim2.new(1, -20, 0, 22),
	FontFace = ThaiUI.Font.Number,
	Text = "1000 แรงม้า · พบม้า 0 ตัว",
	TextSize = 15,
	TextColor3 = Color.GoldBright,
	TextXAlignment = Enum.TextXAlignment.Left,
}, horseInfoCard)

local toggleHorseBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 40),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 15,
	TextColor3 = Color.Ivory,
}, horsePage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleHorseBtn)
local horseStroke = ThaiUI.stroke(toggleHorseBtn, Color.Gold, 1.2, 0.35)

makeStepperRow(horsePage, 3, "ตัวคูณแรงม้า (x100)", "x", HORSE_CFG.MIN_MULT, HORSE_CFG.MAX_MULT, 1,
	function() return HORSE_CFG.TARGET_MULT end,
	function(v) HORSE_CFG.TARGET_MULT = v end,
	function()
		HorseStamina.applyAll()
		if refreshUI then
			refreshUI()
		end
	end
)

local applyHorseBtn = make("TextButton", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 32),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "บังคับอัปเดตม้าทุกตัวตอนนี้",
	TextSize = 12,
	TextColor3 = Color.GoldPale,
}, horsePage)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, applyHorseBtn)
ThaiUI.stroke(applyHorseBtn, Color.GoldDim, 1, 0.3)

make("TextLabel", {
	LayoutOrder = 5,
	Size = UDim2.new(1, 0, 0, 40),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "ตั้ง StaminaMultiplier = 10 (1,000 แรงม้าสูงสุดของเกม)\nหากกำลังขี่ม้าอยู่ ให้ลงแล้วขึ้นใหม่ 1 รอบเพื่อให้หลอดอัปเดต",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
}, horsePage)

-- Tab 4 UI: AutoMiner
local minerStatusCard = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 52),
	BackgroundColor3 = Color.Wood,
	BorderSizePixel = 0,
}, minerPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, minerStatusCard)
ThaiUI.stroke(minerStatusCard, Color.WoodLine, 1, 0.25)

make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 6),
	Size = UDim2.new(1, -20, 0, 15),
	FontFace = ThaiUI.Font.BodyBold,
	Text = "สถานะออโต้ขุดเหมือง",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
	TextXAlignment = Enum.TextXAlignment.Left,
}, minerStatusCard)

local minerStatusLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 23),
	Size = UDim2.new(1, -20, 0, 22),
	FontFace = ThaiUI.Font.BodyBold,
	Text = AutoMiner.statusText,
	TextSize = 13,
	TextColor3 = Color.GoldBright,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, minerStatusCard)

local toggleMinerBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 38),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 15,
	TextColor3 = Color.Ivory,
}, minerPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleMinerBtn)
local minerStroke = ThaiUI.stroke(toggleMinerBtn, Color.Gold, 1.2, 0.35)

local minerModeRow = make("Frame", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 32),
	BackgroundTransparency = 1,
}, minerPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, minerModeRow)

local minerModeBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.5, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 11,
	TextColor3 = Color.Ivory,
}, minerModeRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, minerModeBtn)

local minerPrioBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.5, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 11,
	TextColor3 = Color.Ivory,
}, minerModeRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, minerPrioBtn)

local regionRow = make("Frame", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
}, minerPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, regionRow)

local regionBtns = {}
for idx, entry in ipairs({
	{ id = "RedCliff", label = "ผาแดง" },
	{ id = "Cave", label = "ถ้ำหลัก" },
	{ id = "All", label = "ทุกโซน" },
}) do
	local b = make("TextButton", {
		LayoutOrder = idx,
		Size = UDim2.new(1 / 3, -4, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		Text = entry.label,
		TextSize = 12,
		TextColor3 = Color.Ivory,
	}, regionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
	regionBtns[entry.id] = b
end

makeStepperRow(minerPage, 5, "รัศมีค้นหาแร่", "m", 40, 350, 20,
	function() return MINER_CFG.SEARCH_RADIUS end,
	function(v) MINER_CFG.SEARCH_RADIUS = v end
)

local clearMinerBlBtn = make("TextButton", {
	LayoutOrder = 6,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "รีเซ็ตก้อนแร่ที่ข้ามไว้",
	TextSize = 11,
	TextColor3 = Color.GoldPale,
}, minerPage)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, clearMinerBlBtn)

make("TextLabel", {
	LayoutOrder = 7,
	Size = UDim2.new(1, 0, 0, 36),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "คัดแร่ตามเลเวลอีเต้ออัตโนมัติ + เดินราบไม่กระโดดมั่ว\nถ้าติดหินจะเบี่ยงออกและข้ามก้อนนั้น 30 วิ",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
}, minerPage)

-- Tab 5 UI: AutoCultivation
local cultStatusCard = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 56),
	BackgroundColor3 = Color.Wood,
	BorderSizePixel = 0,
}, cultPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, cultStatusCard)
ThaiUI.stroke(cultStatusCard, Color.WoodLine, 1, 0.25)

local cultStrainLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 6),
	Size = UDim2.new(1, -20, 0, 15),
	FontFace = ThaiUI.Font.BodyBold,
	Text = "ความล้า 0% · บาดเจ็บ 0%",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
	TextXAlignment = Enum.TextXAlignment.Left,
}, cultStatusCard)

local cultStatusLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 24),
	Size = UDim2.new(1, -20, 0, 22),
	FontFace = ThaiUI.Font.BodyBold,
	Text = AutoCultivation.statusText,
	TextSize = 13,
	TextColor3 = Color.GoldBright,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, cultStatusCard)

local toggleCultBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 38),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 15,
	TextColor3 = Color.Ivory,
}, cultPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleCultBtn)
local cultStroke = ThaiUI.stroke(toggleCultBtn, Color.Gold, 1.2, 0.35)

local cultModeGrid = make("Frame", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 62),
	BackgroundTransparency = 1,
}, cultPage)
make("UIGridLayout", {
	CellSize = UDim2.new(0.5, -3, 0, 28),
	CellPadding = UDim2.fromOffset(6, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, cultModeGrid)

local cultModeBtns = {}
for idx, entry in ipairs({
	{ id = "Strength", label = "💪 พลังหมัด (ต่อย)" },
	{ id = "Durability", label = "🛡️ ความทนทาน (ซุง)" },
	{ id = "TrackRun", label = "🏃 วิ่งลู่ (แรง+ไว)" },
	{ id = "FreeRun", label = "💨 วิ่งทุกที่ (พละกำลัง)" },
}) do
	local b = make("TextButton", {
		LayoutOrder = idx,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		Text = entry.label,
		TextSize = 11,
		TextColor3 = Color.Ivory,
	}, cultModeGrid)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
	cultModeBtns[entry.id] = b
end

local cultOptRow = make("Frame", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundTransparency = 1,
}, cultPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, cultOptRow)

local cultRestBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.5, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 11,
	TextColor3 = Color.Ivory,
}, cultOptRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, cultRestBtn)

local cultPromoteBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.5, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 11,
	TextColor3 = Color.Ivory,
}, cultOptRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, cultPromoteBtn)

makeStepperRow(cultPage, 5, "พักอัตโนมัติเมื่อล้าถึง", "%", 40, 90, 5,
	function() return CULT_CFG.REST_AT_PCT end,
	function(v) CULT_CFG.REST_AT_PCT = v end
)

local cultNavBtn = make("TextButton", {
	LayoutOrder = 6,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "📍 นำทางไปโรงฝึกวิชากาย",
	TextSize = 11,
	TextColor3 = Color.GoldPale,
}, cultPage)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, cultNavBtn)

make("TextLabel", {
	LayoutOrder = 7,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "พักอัตโนมัติที่จุดพักฟื้นกันสลบ 3 นาที · วิ่งลู่ได้ทั้งพละกำลัง+ว่องไว",
	TextSize = 10,
	TextColor3 = Color.IvoryDim,
}, cultPage)

-- Tab 6 UI: AutoFishing
local fishStatusCard = make("Frame", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 50),
	BackgroundColor3 = Color.Wood,
	BorderSizePixel = 0,
}, fishPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, fishStatusCard)
ThaiUI.stroke(fishStatusCard, Color.WoodLine, 1, 0.25)

local fishBagLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 5),
	Size = UDim2.new(1, -20, 0, 15),
	FontFace = ThaiUI.Font.BodyBold,
	Text = "กระเป๋า 0/20 · เบ็ดช่อง 3",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, fishStatusCard)

local fishStatusLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 22),
	Size = UDim2.new(1, -20, 0, 22),
	FontFace = ThaiUI.Font.BodyBold,
	Text = AutoFishing.statusText,
	TextSize = 13,
	TextColor3 = Color.GoldBright,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, fishStatusCard)

local toggleFishBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 36),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 15,
	TextColor3 = Color.Ivory,
}, fishPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleFishBtn)
local fishStroke = ThaiUI.stroke(toggleFishBtn, Color.Gold, 1.2, 0.35)

local fishSpotRow = make("Frame", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundTransparency = 1,
}, fishPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, fishSpotRow)

local setFishSpotBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.5, -3, 1, 0),
	BackgroundColor3 = Color.Indigo,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "📍 Set จุดตกปลา",
	TextSize = 11,
	TextColor3 = Color.Ivory,
}, fishSpotRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, setFishSpotBtn)

local setSellSpotBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.5, -3, 1, 0),
	BackgroundColor3 = Color.GoldDim,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "💰 Set จุดขายปลา",
	TextSize = 11,
	TextColor3 = Color.Ivory,
}, fishSpotRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, setSellSpotBtn)

local fishActRow = make("Frame", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
}, fishPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, fishActRow)

local fishAutoSellBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.38, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, fishActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fishAutoSellBtn)

local fishFastSellBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.34, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, fishActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fishFastSellBtn)

local fishSellNowBtn = make("TextButton", {
	LayoutOrder = 3,
	Size = UDim2.new(0.28, -2, 1, 0),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "ขายตอนนี้",
	TextSize = 10,
	TextColor3 = Color.GoldPale,
}, fishActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fishSellNowBtn)

makeStepperRow(fishPage, 5, "ช่อง Hotbar เบ็ดตกปลา", "", 1, 5, 1,
	function() return FISH_CFG.ROD_SLOT end,
	function(v) FISH_CFG.ROD_SLOT = v end,
	function()
		if refreshUI then
			refreshUI()
		end
	end
)
makeStepperRow(fishPage, 6, "แรงเหวี่ยงเบ็ด", "%", 20, 100, 5,
	function() return FISH_CFG.CAST_POWER end,
	function(v) FISH_CFG.CAST_POWER = v end
)

make("TextLabel", {
	LayoutOrder = 7,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "ยืนหันหน้าลงน้ำแล้วกด Set จุดตก · ยืนหน้าป้ายรับซื้อปลาแล้วกด Set จุดขาย",
	TextSize = 10,
	TextColor3 = Color.IvoryDim,
}, fishPage)

-- Slot #18 tile in MainMenu
menuTile = make("TextButton", {
	Name = "Item_" .. MENU_KEY,
	Text = "",
	AutoButtonColor = false,
	ZIndex = 3,
	LayoutOrder = 99,
	BackgroundColor3 = Color.WoodDark,
}, MenuGrid)
make("UICorner", { CornerRadius = UDim.new(0, 12) }, menuTile)
local tileStroke = ThaiUI.stroke(menuTile, Color.Gold, 1, 0.55)
tileStroke:SetAttribute("ThaiUI_Skinned", true)

local iconHolder = make("Frame", {
	ZIndex = 4,
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 9),
	Size = UDim2.fromOffset(44, 44),
}, menuTile)

make("TextLabel", {
	BackgroundTransparency = 1,
	TextSize = 28,
	ZIndex = 5,
	Size = UDim2.fromScale(1, 1),
	FontFace = ThaiUI.Font.Title,
	TextColor3 = Color.Ivory,
	Text = ">>",
}, iconHolder)

local tileHoverScale = make("UIScale", { Name = "HoverScale", Scale = 1 }, iconHolder)

local tileLabel = make("TextLabel", {
	BackgroundTransparency = 1,
	TextSize = 13,
	TextWrapped = true,
	TextScaled = true,
	ZIndex = 4,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -5),
	Size = UDim2.new(1, -8, 0, 30),
	Text = MENU_TITLE,
	FontFace = ThaiUI.Font.BodyBold,
	TextColor3 = Color.Ivory,
	TextYAlignment = Enum.TextYAlignment.Center,
}, menuTile)
make("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 9 }, tileLabel)

local tileBadge = make("TextLabel", {
	Name = "StatusBadge",
	Text = "",
	TextSize = 9,
	Visible = false,
	ZIndex = 8,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -3, 0, 3),
	Size = UDim2.fromOffset(30, 15),
	BackgroundColor3 = Color.Jade,
	TextColor3 = Color.Ivory,
	FontFace = ThaiUI.Font.BodyBold,
}, menuTile)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, tileBadge)

local hoverTweenInfo = TweenInfo.new(0.16, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
table.insert(connections, menuTile.MouseEnter:Connect(function()
	tileStroke.Transparency = 0.25
	TweenService:Create(tileHoverScale, hoverTweenInfo, { Scale = 1.12 }):Play()
end))
table.insert(connections, menuTile.MouseLeave:Connect(function()
	tileStroke.Transparency = 0.55
	TweenService:Create(tileHoverScale, hoverTweenInfo, { Scale = 1 }):Play()
end))

refreshUI = function()
	local h = AutoConsume.readPercent("Hunger")
	local t = AutoConsume.readPercent("Thirst")
	hungerCard.valueLabel.Text = math.floor(h + 0.5) .. "%"
	hungerCard.fill.Size = UDim2.fromScale(h / 100, 1)
	thirstCard.valueLabel.Text = math.floor(t + 0.5) .. "%"
	thirstCard.fill.Size = UDim2.fromScale(t / 100, 1)

	if AUTO_CFG.ENABLED then
		toggleAutoBtn.BackgroundColor3 = Color.Jade
		autoStroke.Color = Color.JadeBright
		toggleAutoBtn.Text = "● ออโต้กิน: เปิดใช้งาน"
	else
		toggleAutoBtn.BackgroundColor3 = Color.Oxblood
		autoStroke.Color = Color.OxbloodBright
		toggleAutoBtn.Text = "○ ออโต้กิน: ปิดอยู่"
	end

	if ESP_CFG.ENABLED then
		toggleEspBtn.BackgroundColor3 = Color.Jade
		espStroke.Color = Color.JadeBright
		toggleEspBtn.Text = "● ส่องแร่: เปิดใช้งาน"
	else
		toggleEspBtn.BackgroundColor3 = Color.Oxblood
		espStroke.Color = Color.OxbloodBright
		toggleEspBtn.Text = "○ ส่องแร่: ปิดอยู่"
	end

	wallBtn.BackgroundColor3 = ESP_CFG.THROUGH_WALLS and Color.Indigo or Color.WoodLight
	wallBtn.Text = ESP_CFG.THROUGH_WALLS and "ทะลุกำแพง: เปิด" or "ทะลุกำแพง: ปิด"
	labelBtn.BackgroundColor3 = ESP_CFG.SHOW_LABELS and Color.Indigo or Color.WoodLight
	labelBtn.Text = ESP_CFG.SHOW_LABELS and "ป้ายชื่อแร่: เปิด" or "ป้ายชื่อแร่: ปิด"

	for oreId, ui in pairs(oreButtons) do
		local on = OreESP.selectedOres[oreId] == true
		ui.btn.BackgroundColor3 = on and Color.WoodLight or Color.WoodDeep
		ui.stroke.Transparency = on and 0.15 or 0.78
		ui.dot.BackgroundTransparency = on and 0 or 0.7
		ui.label.TextColor3 = on and Color.Ivory or Color.IvoryMute
	end

	local staminaVal = math.floor(HORSE_CFG.TARGET_MULT * 100 + 0.5)
	horseSummaryLbl.Text = string.format("%d แรงม้า · พบม้า %d ตัว", staminaVal, HorseStamina.getTrackedCount())
	if HORSE_CFG.ENABLED then
		toggleHorseBtn.BackgroundColor3 = Color.Jade
		horseStroke.Color = Color.JadeBright
		toggleHorseBtn.Text = "● แรงม้า 1,000: เปิดใช้งาน"
	else
		toggleHorseBtn.BackgroundColor3 = Color.Oxblood
		horseStroke.Color = Color.OxbloodBright
		toggleHorseBtn.Text = "○ แรงม้า 1,000: ปิดอยู่"
	end

	minerStatusLbl.Text = AutoMiner.statusText
	if MINER_CFG.ENABLED then
		toggleMinerBtn.BackgroundColor3 = Color.Jade
		minerStroke.Color = Color.JadeBright
		toggleMinerBtn.Text = "● ออโต้ขุด: เปิดใช้งาน"
	else
		toggleMinerBtn.BackgroundColor3 = Color.Oxblood
		minerStroke.Color = Color.OxbloodBright
		toggleMinerBtn.Text = "○ ออโต้ขุด: ปิดอยู่"
	end
	if MINER_CFG.WALK_TO_ORE then
		minerModeBtn.BackgroundColor3 = Color.Indigo
		minerModeBtn.Text = "โหมด: เดินหาแร่"
	else
		minerModeBtn.BackgroundColor3 = Color.WoodLight
		minerModeBtn.Text = "โหมด: ขุดใกล้ตัว"
	end
	if MINER_CFG.PRIORITY_MODE == "RareFirst" then
		minerPrioBtn.BackgroundColor3 = Color.GoldDim
		minerPrioBtn.Text = "ลำดับ: หายากก่อน"
	else
		minerPrioBtn.BackgroundColor3 = Color.WoodLight
		minerPrioBtn.Text = "ลำดับ: ใกล้สุดก่อน"
	end
	for rid, b in pairs(regionBtns) do
		local active = (MINER_CFG.REGION_FILTER == rid)
		b.BackgroundColor3 = active and Color.GoldDim or Color.Wood
		b.TextColor3 = active and Color.Ivory or Color.IvoryDim
	end

	local fat = math.floor((AutoCultivation.state and AutoCultivation.state.fatigue) or 0)
	local inj = math.floor((AutoCultivation.state and AutoCultivation.state.injury) or 0)
	cultStrainLbl.Text = string.format("ความล้า %d%% · บาดเจ็บ %d%%", fat, inj)
	cultStatusLbl.Text = AutoCultivation.statusText
	if CULT_CFG.ENABLED then
		toggleCultBtn.BackgroundColor3 = Color.Jade
		cultStroke.Color = Color.JadeBright
		toggleCultBtn.Text = "● ออโต้ฝึกวิชากาย: เปิดใช้งาน"
	else
		toggleCultBtn.BackgroundColor3 = Color.Oxblood
		cultStroke.Color = Color.OxbloodBright
		toggleCultBtn.Text = "○ ออโต้ฝึกวิชากาย: ปิดอยู่"
	end
	for mid, b in pairs(cultModeBtns) do
		local active = (CULT_CFG.MODE == mid)
		b.BackgroundColor3 = active and Color.GoldDim or Color.Wood
		b.TextColor3 = active and Color.Ivory or Color.IvoryDim
	end
	cultRestBtn.BackgroundColor3 = CULT_CFG.AUTO_REST and Color.Indigo or Color.WoodLight
	cultRestBtn.Text = CULT_CFG.AUTO_REST and "พักกันสลบ: เปิด" or "พักกันสลบ: ปิด"
	cultPromoteBtn.BackgroundColor3 = CULT_CFG.AUTO_PROMOTE and Color.Indigo or Color.WoodLight
	cultPromoteBtn.Text = CULT_CFG.AUTO_PROMOTE and "ออโต้เลื่อนขั้น: เปิด" or "ออโต้เลื่อนขั้น: ปิด"

	local fTag = AutoFishing.fishingSpot and "✓" or "✗"
	local sTag = AutoFishing.sellSpot and "✓" or "Auto"
	fishBagLbl.Text = string.format("กระเป๋า %d/%d (ปลา %d) · ช่อง %d · ตก:%s ขาย:%s", AutoFishing.bagUsed, AutoFishing.bagCap, AutoFishing.fishInBag, FISH_CFG.ROD_SLOT, fTag, sTag)
	fishStatusLbl.Text = AutoFishing.statusText
	if FISH_CFG.ENABLED then
		toggleFishBtn.BackgroundColor3 = Color.Jade
		fishStroke.Color = Color.JadeBright
		toggleFishBtn.Text = "● ออโต้ตกปลา: เปิดใช้งาน"
	else
		toggleFishBtn.BackgroundColor3 = Color.Oxblood
		fishStroke.Color = Color.OxbloodBright
		toggleFishBtn.Text = "○ ออโต้ตกปลา: ปิดอยู่"
	end
	fishAutoSellBtn.BackgroundColor3 = FISH_CFG.AUTO_SELL and Color.Indigo or Color.WoodLight
	fishAutoSellBtn.Text = FISH_CFG.AUTO_SELL and "เต็ม→ขาย: เปิด" or "เต็ม→ขาย: ปิด"
	fishFastSellBtn.BackgroundColor3 = FISH_CFG.FAST_SELL and Color.Jade or Color.WoodLight
	fishFastSellBtn.Text = FISH_CFG.FAST_SELL and "ขายทันที ⚡" or "กด UI จริง"

	local activeCount = (AUTO_CFG.ENABLED and 1 or 0)
		+ (ESP_CFG.ENABLED and 1 or 0)
		+ (HORSE_CFG.ENABLED and 1 or 0)
		+ (MINER_CFG.ENABLED and 1 or 0)
		+ (CULT_CFG.ENABLED and 1 or 0)
		+ (FISH_CFG.ENABLED and 1 or 0)
	tileBadge.Visible = activeCount > 0
	tileBadge.Text = activeCount .. " ON"
end

local function setPanelOpen(isOpen)
	panel.Visible = isOpen
	backdrop.Visible = isOpen
	if isOpen then
		refreshUI()
	end
end
closePanelFn = function()
	setPanelOpen(false)
end

table.insert(connections, menuTile.Activated:Connect(function()
	if MenuCommand then
		MenuCommand:Fire(MENU_KEY)
	else
		setPanelOpen(not panel.Visible)
	end
end))
if MenuCommand then
	table.insert(connections, MenuCommand.Event:Connect(function(cmd)
		if cmd == MENU_KEY then
			setPanelOpen(not panel.Visible)
		end
	end))
end
table.insert(connections, closeBtn.Activated:Connect(function()
	setPanelOpen(false)
end))
table.insert(connections, backdrop.Activated:Connect(function()
	setPanelOpen(false)
end))

table.insert(connections, toggleAutoBtn.Activated:Connect(function()
	AUTO_CFG.ENABLED = not AUTO_CFG.ENABLED
	if AUTO_CFG.ENABLED then
		AutoConsume.statState.Hunger.backoffUntil = 0
		AutoConsume.statState.Thirst.backoffUntil = 0
		AutoConsume.statState.Hunger.failedAttempts = 0
		AutoConsume.statState.Thirst.failedAttempts = 0
		AutoConsume.evaluateAndConsume()
	end
	refreshUI()
end))
table.insert(connections, testFoodBtn.Activated:Connect(function()
	AutoConsume.useSlot(AUTO_CFG.FOOD_SLOT)
end))
table.insert(connections, testWaterBtn.Activated:Connect(function()
	AutoConsume.useSlot(AUTO_CFG.WATER_SLOT)
end))

table.insert(connections, toggleEspBtn.Activated:Connect(function()
	ESP_CFG.ENABLED = not ESP_CFG.ENABLED
	refreshUI()
	OreESP.update()
end))
table.insert(connections, wallBtn.Activated:Connect(function()
	ESP_CFG.THROUGH_WALLS = not ESP_CFG.THROUGH_WALLS
	refreshUI()
	OreESP.update()
end))
table.insert(connections, labelBtn.Activated:Connect(function()
	ESP_CFG.SHOW_LABELS = not ESP_CFG.SHOW_LABELS
	refreshUI()
	OreESP.update()
end))
table.insert(connections, btnAll.Activated:Connect(function()
	for _, id in ipairs(OreESP.oreOrder) do
		OreESP.selectedOres[id] = true
	end
	refreshUI()
	OreESP.update()
end))
table.insert(connections, btnRare.Activated:Connect(function()
	for _, id in ipairs(OreESP.oreOrder) do
		OreESP.selectedOres[id] = OreESP.isRareOre(id)
	end
	refreshUI()
	OreESP.update()
end))
table.insert(connections, btnNone.Activated:Connect(function()
	for _, id in ipairs(OreESP.oreOrder) do
		OreESP.selectedOres[id] = false
	end
	refreshUI()
	OreESP.update()
end))
for oreId, ui in pairs(oreButtons) do
	table.insert(connections, ui.btn.Activated:Connect(function()
		OreESP.selectedOres[oreId] = not OreESP.selectedOres[oreId]
		refreshUI()
		OreESP.update()
	end))
end

table.insert(connections, toggleHorseBtn.Activated:Connect(function()
	HORSE_CFG.ENABLED = not HORSE_CFG.ENABLED
	HorseStamina.applyAll()
	refreshUI()
end))
table.insert(connections, applyHorseBtn.Activated:Connect(function()
	HorseStamina.applyAll()
	refreshUI()
end))

for _, horse in ipairs(CollectionService:GetTagged("RideableHorse")) do
	HorseStamina.trackHorse(horse)
end
table.insert(connections, CollectionService:GetInstanceAddedSignal("RideableHorse"):Connect(HorseStamina.trackHorse))
table.insert(connections, CollectionService:GetInstanceRemovedSignal("RideableHorse"):Connect(HorseStamina.untrackHorse))

-- AutoMiner connections & node tracking
for _, inst in ipairs(CollectionService:GetTagged("MiningOre")) do
	AutoMiner.trackedNodes[inst] = true
end
table.insert(connections, CollectionService:GetInstanceAddedSignal("MiningOre"):Connect(function(inst)
	AutoMiner.trackedNodes[inst] = true
end))
table.insert(connections, CollectionService:GetInstanceRemovedSignal("MiningOre"):Connect(function(inst)
	AutoMiner.trackedNodes[inst] = nil
	AutoMiner.blacklist[inst] = nil
end))

table.insert(connections, toggleMinerBtn.Activated:Connect(function()
	MINER_CFG.ENABLED = not MINER_CFG.ENABLED
	if MINER_CFG.ENABLED then
		table.clear(AutoMiner.blacklist)
	else
		local _, hum, hrp = AutoMiner.getCharParts()
		if hum and hrp then
			hum:MoveTo(hrp.Position)
		end
		AutoMiner.statusText = "ปิดอยู่"
	end
	refreshUI()
end))
table.insert(connections, minerModeBtn.Activated:Connect(function()
	MINER_CFG.WALK_TO_ORE = not MINER_CFG.WALK_TO_ORE
	refreshUI()
end))
table.insert(connections, minerPrioBtn.Activated:Connect(function()
	MINER_CFG.PRIORITY_MODE = (MINER_CFG.PRIORITY_MODE == "RareFirst") and "Nearest" or "RareFirst"
	refreshUI()
end))
for rid, b in pairs(regionBtns) do
	table.insert(connections, b.Activated:Connect(function()
		MINER_CFG.REGION_FILTER = rid
		table.clear(AutoMiner.blacklist)
		refreshUI()
	end))
end
table.insert(connections, clearMinerBlBtn.Activated:Connect(function()
	table.clear(AutoMiner.blacklist)
	AutoMiner.setStatus("รีเซ็ตรายการข้ามแล้ว")
end))

-- AutoCultivation connections & listeners
table.insert(connections, toggleCultBtn.Activated:Connect(function()
	CULT_CFG.ENABLED = not CULT_CFG.ENABLED
	AutoCultivation.freeOrigin = nil
	if CULT_CFG.ENABLED then
		AutoCultivation.fetchState()
	else
		AutoCultivation.sprintingNow = false
		AutoCultivation.isResting = false
		local _, hum, hrp = AutoMiner.getCharParts()
		if hum and hrp then
			hum:MoveTo(hrp.Position)
			hum.WalkSpeed = 16
		end
		AutoCultivation.statusText = "ปิดอยู่"
	end
	refreshUI()
end))
for mid, b in pairs(cultModeBtns) do
	table.insert(connections, b.Activated:Connect(function()
		CULT_CFG.MODE = mid
		AutoCultivation.freeOrigin = nil
		refreshUI()
	end))
end
table.insert(connections, cultRestBtn.Activated:Connect(function()
	CULT_CFG.AUTO_REST = not CULT_CFG.AUTO_REST
	if not CULT_CFG.AUTO_REST then
		AutoCultivation.isResting = false
	end
	refreshUI()
end))
table.insert(connections, cultPromoteBtn.Activated:Connect(function()
	CULT_CFG.AUTO_PROMOTE = not CULT_CFG.AUTO_PROMOTE
	refreshUI()
end))
table.insert(connections, cultNavBtn.Activated:Connect(function()
	if MenuCommand then
		MenuCommand:Fire("nav:" .. CultConfig.POI_ID)
	end
end))
table.insert(connections, CultEvent.OnClientEvent:Connect(function(kind, data)
	if kind == "state" and type(data) == "table" then
		AutoCultivation.state = data
		refreshUI()
	elseif kind == "brace_begin" then
		AutoCultivation.isBracing = true
	elseif kind == "brace_end" then
		AutoCultivation.isBracing = false
	elseif kind == "ram" and type(data) == "table" and data.who == LocalPlayer then
		if CULT_CFG.ENABLED and CULT_CFG.MODE == "Durability" and type(data.at) == "number" then
			local delaySec = math.max(0, data.at - workspace:GetServerTimeNow())
			task.delay(delaySec, function()
				if running and CULT_CFG.ENABLED and CULT_CFG.MODE == "Durability" then
					CultEvent:FireServer("brace")
				end
			end)
		end
	end
end))
table.insert(connections, RunService.Heartbeat:Connect(function()
	if not running or not CULT_CFG.ENABLED or not AutoCultivation.sprintingNow then
		return
	end
	local _, hum = AutoMiner.getCharParts()
	if hum and not hum.Sit and not hum.SeatPart then
		hum.WalkSpeed = CULT_CFG.SPRINT_SPEED
	end
end))

-- AutoFishing connections & bag/buyer sync listeners
table.insert(connections, toggleFishBtn.Activated:Connect(function()
	FISH_CFG.ENABLED = not FISH_CFG.ENABLED
	if not FISH_CFG.ENABLED then
		AutoFishing.setMouseHeld(false)
		local _, hum, hrp = AutoMiner.getCharParts()
		if hum and hrp then
			hum:MoveTo(hrp.Position)
		end
		AutoFishing.statusText = "ปิดอยู่"
	else
		BagAction:FireServer("ready")
		setPanelOpen(false)
	end
	refreshUI()
end))
table.insert(connections, setFishSpotBtn.Activated:Connect(function()
	AutoFishing.setFishingSpotHere()
end))
table.insert(connections, setSellSpotBtn.Activated:Connect(function()
	AutoFishing.setSellSpotHere()
end))
table.insert(connections, fishAutoSellBtn.Activated:Connect(function()
	FISH_CFG.AUTO_SELL = not FISH_CFG.AUTO_SELL
	refreshUI()
end))
table.insert(connections, fishFastSellBtn.Activated:Connect(function()
	FISH_CFG.FAST_SELL = not FISH_CFG.FAST_SELL
	refreshUI()
end))
table.insert(connections, fishSellNowBtn.Activated:Connect(function()
	task.spawn(AutoFishing.sellAllFishNow)
end))
table.insert(connections, UserInputService.WindowFocusReleased:Connect(function()
	AutoFishing.mouseHeld = false
end))
table.insert(connections, BagSync.OnClientEvent:Connect(function(data)
	if type(data) ~= "table" then
		return
	end
	if type(data.cap) == "number" then
		AutoFishing.bagCap = math.max(1, math.floor(data.cap))
	end
	if type(data.bag) == "table" then
		local used, fishCount = 0, 0
		for i = 1, AutoFishing.bagCap do
			local slotItem = data.bag[i]
			if slotItem and slotItem ~= false then
				used += 1
				if type(slotItem) == "table" then
					local id = slotItem.id or slotItem.key
					if (type(id) == "string" and FishDB.Fish and FishDB.Fish[id]) or slotItem.w ~= nil then
						fishCount += 1
					end
				end
			end
		end
		AutoFishing.bagUsed = used
		AutoFishing.fishInBag = fishCount
		AutoFishing.hasBagSynced = true
		refreshUI()
	end
end))
table.insert(connections, FishBuyerOpen.OnClientEvent:Connect(function(data)
	if type(data) == "table" then
		AutoFishing.lastBuyerData = data
		AutoFishing.lastBuyerAt = os.clock()
	end
end))
pcall(function()
	BagAction:FireServer("ready")
end)

local function onStatChanged()
	refreshUI()
	AutoConsume.evaluateAndConsume()
end
table.insert(connections, LocalPlayer:GetAttributeChangedSignal("Hunger"):Connect(onStatChanged))
table.insert(connections, LocalPlayer:GetAttributeChangedSignal("Thirst"):Connect(onStatChanged))

if GUI_TOGGLE_KEY then
	table.insert(connections, UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.KeyCode == GUI_TOGGLE_KEY then
			setPanelOpen(not panel.Visible)
		end
	end))
end

gui.Parent = PlayerGui
selectTab("auto")
refreshUI()

table.insert(threads, task.spawn(function()
	while running do
		AutoConsume.evaluateAndConsume()
		task.wait(AUTO_CFG.POLL_INTERVAL)
	end
end))

table.insert(threads, task.spawn(function()
	while running do
		OreESP.update()
		task.wait(ESP_CFG.REFRESH_INTERVAL)
	end
end))

table.insert(threads, task.spawn(function()
	while running do
		AutoMiner.stepLoop()
	end
end))

table.insert(threads, task.spawn(function()
	while running do
		AutoCultivation.stepLoop()
	end
end))

table.insert(threads, task.spawn(function()
	while running do
		AutoFishing.stepLoop()
	end
end))
