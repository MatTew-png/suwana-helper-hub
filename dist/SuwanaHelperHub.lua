--[[
	Suwana Helper Hub — Standalone Single-File Bundle
	Combines modular AutoConsume + OreESP inside Slot #18 ("หน้าถัดไป") of MainMenu (6x3 grid).
	Source modules:
		- src/modules/AutoConsume.luau
		- src/modules/OreESP.luau
		- src/modules/HorseStamina.luau
		- src/modules/AutoMiner.luau
		- src/ui/MenuHub.luau
		- src/init.client.luau
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local ThaiUI = require(ReplicatedStorage:WaitForChild("ThaiUI"))
local Color = ThaiUI.Color

local BagAction = ReplicatedStorage:WaitForChild("ThaiBag")
	:WaitForChild("Remotes")
	:WaitForChild("Action")

local MiningSystem = ReplicatedStorage:WaitForChild("MiningSystem")
local OreConfig = require(MiningSystem:WaitForChild("OreConfig"))
local PickaxeConfig = require(MiningSystem:WaitForChild("PickaxeConfig"))
local SwingRequest = MiningSystem:WaitForChild("Remotes"):WaitForChild("SwingRequest")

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
-- [MODULE 5] MenuHub UI — หน้าต่างรวมแบบแท็บ + ปุ่มหน้าถัดไป (ช่อง 18)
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
	if menuTile and menuTile.Parent then
		menuTile:Destroy()
	end
	if gui and gui.Parent then
		gui:Destroy()
	end
end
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
	Size = UDim2.fromOffset(344, 460),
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
	Text = "เมนูเสริม (หน้า 2)",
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
		TextSize = 12,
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

local autoPage = createTab("auto", 1, "🍚 กิน", 4)
local espPage = createTab("esp", 2, "💎 แร่", 4)
local horsePage = createTab("horse", 3, "🐎 ม้า", 4)
local minerPage = createTab("miner", 4, "⛏️ ขุด", 4)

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
	Text = "➜",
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

	local activeCount = (AUTO_CFG.ENABLED and 1 or 0)
		+ (ESP_CFG.ENABLED and 1 or 0)
		+ (HORSE_CFG.ENABLED and 1 or 0)
		+ (MINER_CFG.ENABLED and 1 or 0)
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
