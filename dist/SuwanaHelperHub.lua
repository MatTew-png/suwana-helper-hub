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

local ThaiBagFolder = ReplicatedStorage:WaitForChild("ThaiBag")
local BagRemotes = ThaiBagFolder:WaitForChild("Remotes")
local BagAction = BagRemotes:WaitForChild("Action")
local BagSync = BagRemotes:WaitForChild("Sync")
local ItemDB = require(ThaiBagFolder:WaitForChild("ItemDB"))
local BagConfig = require(ThaiBagFolder:WaitForChild("BagConfig"))

local FishingFolder = ReplicatedStorage:WaitForChild("Fishing")
local FishingAnimator = require(FishingFolder:WaitForChild("Animation"):WaitForChild("FishingAnimator"))
local FishDB = require(FishingFolder:WaitForChild("FishDB"))
local RodDB = require(FishingFolder:WaitForChild("RodDB"))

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
	AUTO_WEATHER_FOOD = true,
	AUTO_WEATHER_WEAR = true,
	AUTO_MEDITATE_EAT = false,
	TEMP_HOT_THRESHOLD = 75,
	TEMP_COLD_THRESHOLD = 25,
	WEATHER_FOOD_COOLDOWN = 4.0,
	WEAR_RETRY_INTERVAL = 8.0,
	POLL_INTERVAL = 1.0,
	MAX_FAILS = 2,
	EMPTY_BACKOFF = 15,
	NOTIFY = true,
}

local COOLER_ITEMS = { "shaved_ice", "coconut", "watermelon" }
local WARMER_ITEMS = { "ginger_tea", "khao_lam", "sweet_potato" }
local WEATHER_ITEM_LABELS = {
	shaved_ice = "น้ำแข็งไส",
	coconut = "น้ำมะพร้าว",
	watermelon = "แตงโม",
	ginger_tea = "น้ำขิงร้อน",
	khao_lam = "ข้าวหลาม",
	sweet_potato = "มันเผา",
	straw_hat = "หมวกสาน",
	blanket = "ผ้าห่ม",
}
local WEAR_TARGETS = {
	{ slot = "head", id = "straw_hat", label = "หมวกสาน" },
	{ slot = "body", id = "blanket", label = "ผ้าห่ม" },
}
local DAY_TYPE_LABELS = {
	hot = "🔥 ร้อนมาก",
	normal = "🍃 ปกติ",
	cold = "🌬️ หนาวมาก",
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
	ENABLED = false,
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
	AVOID_OTHER_PLAYERS = true,
	AVOID_PREDATORS = true,
	ROADMAP_ENABLED = false,
	RETURN_MODE = "respawn",
}

local CLAIM_FILE = "suwana_ore_claims.json"
local CLAIM_TTL = 18
local OTHER_PLAYER_RADIUS = 12
local PREDATOR_RADIUS = 45
local PREDATOR_FOLDERS = { "Crocodiles", "ForestTigers", "Snakes" }
local NEVER_SELL_ORES = { ore_leklai = true, ore_nagagem = true }
local FORGE_TARGETS = {
	{ level = 1, coins = 2000, mats = { ore_chad = 20 } },
	{ level = 2, coins = 5000, mats = { ore_chad = 30, ore_ruby = 5 } },
	{ level = 3, coins = 12000, mats = { ore_ruby = 10, ore_sapphire = 5 } },
}
local SELLABLE_ORES = {
	"ore_copper", "ore_iron", "ore_gold", "ore_diamond", "ore_emerald",
	"ore_chad", "ore_ruby", "ore_sapphire",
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
	AUTO_RESTOCK = true,       -- เติมเสบียงจากพ่อค้าร้านชำข้างๆ หลังขายปลาเสร็จ (หมวก+ผ้า+ข้าว+น้ำ+น้ำแข็งไส+น้ำขิง)
	AUTO_RESUME = false,       -- เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub (ถ้าเคยตั้งจุดตกไว้แล้ว)
	SELL_RESERVE_SLOTS = 0,    -- 0 = เต็มเป๊ะค่อยไปขาย
	WAIT_BITE_TIMEOUT = 22,
	REEL_TIMEOUT = 46,
}

local RESTOCK_PLAN = {
	{ id = "straw_hat", label = "หมวกสาน", price = 150, minQty = 1, targetQty = 1, wearSlot = "head" },
	{ id = "blanket", label = "ผ้าห่ม", price = 250, minQty = 1, targetQty = 1, wearSlot = "body" },
	{ id = "sticky", label = "ข้าวเหนียวมะม่วง", price = 25, minQty = 5, targetQty = 20, wearSlot = nil },
	{ id = "water", label = "น้ำดื่ม", price = 8, minQty = 5, targetQty = 20, wearSlot = nil },
	{ id = "shaved_ice", label = "น้ำแข็งไส", price = 30, minQty = 4, targetQty = 12, wearSlot = nil },
	{ id = "ginger_tea", label = "น้ำขิงร้อน", price = 30, minQty = 4, targetQty = 12, wearSlot = nil },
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
	DisplayOrder = 120,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})

local RADAR_CFG = {
	ENABLED = true,
	MAP_PINS = true,
	WORLD_MARKERS = true,
	NOTIFY = true,
	POLL_INTERVAL = 1.0,
}

-- =========================================================
-- [MODULE 1] AutoConsume — ออโต้กินข้าว (ช่อง 1) & น้ำ (ช่อง 2)
-- =========================================================
local AutoConsume = {}
AutoConsume.statState = {
	Hunger = { failedAttempts = 0, lastAttemptPct = nil, backoffUntil = 0 },
	Thirst = { failedAttempts = 0, lastAttemptPct = nil, backoffUntil = 0 },
}
AutoConsume.busyUntil = 0
AutoConsume.meditateCycleActive = false
AutoConsume.meditateRetryAfter = 0
AutoConsume.meditateSatAt = 0
AutoConsume.wasMeditating = false
AutoConsume.lastMedType = nil
AutoConsume.onChangeCallback = nil
AutoConsume.bagItems = {}
AutoConsume.eqState = {}
AutoConsume.bagHb0 = 55
AutoConsume.hasBagSynced = false
AutoConsume.lastWearTry = {}
AutoConsume.weatherBackoff = { hot = 0, cold = 0 }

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

function AutoConsume.readBodyTemp()
	local raw = tonumber(LocalPlayer:GetAttribute("BodyTemp"))
	if not raw or raw ~= raw then
		return 50
	end
	return math.clamp(raw, 0, 100)
end

function AutoConsume.readDayTypeLabel()
	local sys = ReplicatedStorage:FindFirstChild("DayTypeSystem")
	local t = sys and sys:GetAttribute("Type")
	if type(t) == "string" and DAY_TYPE_LABELS[t] then
		return DAY_TYPE_LABELS[t]
	end
	return "🍃 ปกติ"
end

function AutoConsume.isWearing(eqSlot, targetId)
	local cur = AutoConsume.eqState[eqSlot]
	if cur == nil or cur == false then
		return false
	end
	if type(cur) == "string" then
		return cur == targetId
	elseif type(cur) == "table" then
		return (cur.id or cur.key) == targetId
	end
	return false
end

function AutoConsume.findBagItemSlot(priorityIds)
	if not AutoConsume.hasBagSynced then
		return nil, nil
	end
	local scanMax = AutoConsume.bagHb0 + 5
	for _, wantId in ipairs(priorityIds) do
		for i = 1, scanMax do
			local item = AutoConsume.bagItems[i]
			if type(item) == "table" then
				local id = item.id or item.key
				if id == wantId then
					return i, wantId
				end
			end
		end
	end
	return nil, nil
end

function AutoConsume.countBagItems(ids)
	if not AutoConsume.hasBagSynced then
		return 0
	end
	local want = {}
	for _, id in ipairs(ids) do
		want[id] = true
	end
	local total = 0
	local scanMax = AutoConsume.bagHb0 + 5
	for i = 1, scanMax do
		local item = AutoConsume.bagItems[i]
		if type(item) == "table" then
			local id = item.id or item.key
			if type(id) == "string" and want[id] then
				total += tonumber(item.q or item.qty or item.count or item.n) or 1
			end
		end
	end
	return total
end

function AutoConsume.ensureWeatherWear(forceNow)
	if not AutoConsume.hasBagSynced or not AutoConsume.isAlive() then
		return 0
	end
	local now = os.clock()
	local equippedCount = 0
	for _, target in ipairs(WEAR_TARGETS) do
		local cur = AutoConsume.eqState[target.slot]
		local slotOccupied = cur ~= nil and cur ~= false
		if not AutoConsume.isWearing(target.slot, target.id) and (forceNow or not slotOccupied) then
			local lastAt = AutoConsume.lastWearTry[target.id] or 0
			if forceNow or (now - lastAt) >= AUTO_CFG.WEAR_RETRY_INTERVAL then
				local slotIdx = AutoConsume.findBagItemSlot({ target.id })
				if slotIdx then
					AutoConsume.lastWearTry[target.id] = now
					BagAction:FireServer("equip", slotIdx, target.id)
					equippedCount += 1
					sendNotify("ใส่ชุดกันอากาศ", "สวม" .. target.label .. " อัตโนมัติแล้ว")
					task.wait(0.15)
				elseif forceNow then
					sendNotify("ไม่พบ" .. target.label, "ยังไม่มี" .. target.label .. " ในกระเป๋า (ซื้อที่ร้านชำ)")
				end
			end
		end
	end
	return equippedCount
end

function AutoConsume.tryUseWeatherFood()
	if not AUTO_CFG.AUTO_WEATHER_FOOD or not AutoConsume.hasBagSynced then
		return false
	end
	if AutoConsume.isFoodOnCooldown() then
		return false
	end

	local temp = AutoConsume.readBodyTemp()
	local side, candidates, label = nil, nil, ""
	if temp >= AUTO_CFG.TEMP_HOT_THRESHOLD then
		side, candidates, label = "hot", COOLER_ITEMS, "แก้ร้อน"
	elseif temp <= AUTO_CFG.TEMP_COLD_THRESHOLD then
		side, candidates, label = "cold", WARMER_ITEMS, "แก้หนาว"
	else
		AutoConsume.weatherBackoff.hot = 0
		AutoConsume.weatherBackoff.cold = 0
		return false
	end

	local now = os.clock()
	if now < AutoConsume.weatherBackoff[side] then
		return false
	end

	local slotIdx, itemId = AutoConsume.findBagItemSlot(candidates)
	if not slotIdx or not itemId then
		AutoConsume.weatherBackoff[side] = now + AUTO_CFG.EMPTY_BACKOFF
		sendNotify(
			"ของ" .. label .. "หมด",
			string.format("อุณหภูมิ %d — ไม่มีของ%sในกระเป๋า (พัก %d วิ)", math.floor(temp + 0.5), label, AUTO_CFG.EMPTY_BACKOFF)
		)
		return false
	end

	AutoConsume.busyUntil = now + AUTO_CFG.WEATHER_FOOD_COOLDOWN
	local locLabel
	if slotIdx > AutoConsume.bagHb0 then
		local hotSlot = slotIdx - AutoConsume.bagHb0
		BagAction:FireServer("hot", hotSlot)
		locLabel = "แถบด่วน " .. tostring(hotSlot)
	else
		BagAction:FireServer("use", slotIdx, itemId)
		locLabel = "ช่องกระเป๋า " .. tostring(slotIdx)
	end
	local itemName = WEATHER_ITEM_LABELS[itemId] or itemId
	sendNotify(
		"ออโต้" .. label,
		string.format("อุณหภูมิ %d → กิน%s (%s)", math.floor(temp + 0.5), itemName, locLabel)
	)
	return true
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

function AutoConsume.isMeditating()
	local char = LocalPlayer.Character
	return char ~= nil and char:GetAttribute("TempleMeditating") == true
end

function AutoConsume.getMeditateType()
	local char = LocalPlayer.Character
	if char and char:GetAttribute("MeditateTier") ~= nil then
		return "mystery"
	end
	return "temple"
end

function AutoConsume.getMeditateRemote(medType)
	if medType == "mystery" then
		local folder = ReplicatedStorage:FindFirstChild("MysteryMeditation")
		local rem = folder and folder:FindFirstChild("Action")
		if rem and rem:IsA("RemoteEvent") then
			return rem
		end
	else
		local rem = ReplicatedStorage:FindFirstChild("TempleMeditationRemote")
		if rem and rem:IsA("RemoteEvent") then
			return rem
		end
	end
	return nil
end

function AutoConsume.shouldInterruptMeditation()
	if not AUTO_CFG.AUTO_MEDITATE_EAT or not AUTO_CFG.ENABLED then
		return false
	end
	local now = os.clock()
	if AutoConsume.meditateCycleActive or now < AutoConsume.meditateRetryAfter then
		return false
	end
	if (now - AutoConsume.meditateSatAt) < 1.8 then
		return false
	end
	local foodReady = not AutoConsume.isFoodOnCooldown()
	if AutoConsume.readPercent("Thirst") < AUTO_CFG.THIRST_THRESHOLD and now >= AutoConsume.statState.Thirst.backoffUntil then
		return true
	end
	if foodReady and AutoConsume.readPercent("Hunger") < AUTO_CFG.HUNGER_THRESHOLD and now >= AutoConsume.statState.Hunger.backoffUntil then
		return true
	end
	if foodReady and AUTO_CFG.AUTO_WEATHER_FOOD then
		local temp = AutoConsume.readBodyTemp()
		if temp >= AUTO_CFG.TEMP_HOT_THRESHOLD and now >= AutoConsume.weatherBackoff.hot then
			return true
		end
		if temp <= AUTO_CFG.TEMP_COLD_THRESHOLD and now >= AutoConsume.weatherBackoff.cold then
			return true
		end
	end
	return false
end

function AutoConsume.runMeditateEatCycle()
	if AutoConsume.meditateCycleActive then
		return
	end
	AutoConsume.meditateCycleActive = true
	if AutoConsume.onChangeCallback then
		AutoConsume.onChangeCallback()
	end

	task.spawn(function()
		local ok, err = pcall(function()
			local medType = AutoConsume.getMeditateType()
			AutoConsume.lastMedType = medType
			local rem = AutoConsume.getMeditateRemote(medType)
			if not rem then
				AutoConsume.meditateRetryAfter = os.clock() + 8
				sendNotify("🧘 ไม่พบระบบสมาธิ", "ไม่พบรีโมทนั่งสมาธิ (" .. medType .. ")")
				return
			end

			sendNotify("🧘 โหมดสมาธิ", "หิว/กระหาย/ร้อนหนาว — ลุกกินแป๊บ เดี๋ยวนั่งต่อ")
			rem:FireServer("Stand")

			local standDeadline = os.clock() + 2.5
			while running and AutoConsume.isAlive() and AutoConsume.isMeditating() and os.clock() < standDeadline do
				task.wait(0.15)
			end
			if AutoConsume.isMeditating() then
				AutoConsume.meditateRetryAfter = os.clock() + 5
				sendNotify("🧘 ลุกไม่สำเร็จ", "ลองรอสักครู่แล้วจะลองใหม่อีกครั้ง")
				return
			end

			task.wait(0.35)

			if running and AutoConsume.isAlive() and AUTO_CFG.AUTO_WEATHER_FOOD then
				local temp = AutoConsume.readBodyTemp()
				local needCool = temp >= AUTO_CFG.TEMP_HOT_THRESHOLD and os.clock() >= AutoConsume.weatherBackoff.hot
				local needWarm = temp <= AUTO_CFG.TEMP_COLD_THRESHOLD and os.clock() >= AutoConsume.weatherBackoff.cold
				if needCool or needWarm then
					local cdWait = os.clock() + 3.5
					while running and AutoConsume.isAlive() and AutoConsume.isFoodOnCooldown() and os.clock() < cdWait do
						task.wait(0.2)
					end
					if AutoConsume.tryUseWeatherFood() then
						task.wait(1.0)
					end
				end
			end

			local hTries = 0
			while running and AutoConsume.isAlive() and hTries < 3 and AutoConsume.readPercent("Hunger") < AUTO_CFG.HUNGER_THRESHOLD do
				local cdWait = os.clock() + 4.5
				while running and AutoConsume.isAlive() and AutoConsume.isFoodOnCooldown() and os.clock() < cdWait do
					task.wait(0.2)
				end
				if not running or not AutoConsume.isAlive() then
					break
				end
				local beforeH = AutoConsume.readPercent("Hunger")
				AutoConsume.useSlot(AUTO_CFG.FOOD_SLOT)
				hTries += 1
				local pollEnd = os.clock() + 2.2
				while running and os.clock() < pollEnd and AutoConsume.readPercent("Hunger") <= beforeH do
					task.wait(0.15)
				end
				if AutoConsume.readPercent("Hunger") <= beforeH then
					AutoConsume.statState.Hunger.backoffUntil = os.clock() + AUTO_CFG.EMPTY_BACKOFF
					sendNotify("ของหมดหรือใช้ไม่ได้", string.format("ค่าอาหาร ช่อง %d ไม่เพิ่ม (พัก %d วิ)", AUTO_CFG.FOOD_SLOT, AUTO_CFG.EMPTY_BACKOFF))
					break
				end
			end

			local tTries = 0
			while running and AutoConsume.isAlive() and tTries < 3 and AutoConsume.readPercent("Thirst") < AUTO_CFG.THIRST_THRESHOLD do
				if not running or not AutoConsume.isAlive() then
					break
				end
				local beforeT = AutoConsume.readPercent("Thirst")
				AutoConsume.useSlot(AUTO_CFG.WATER_SLOT)
				tTries += 1
				local pollEnd = os.clock() + 2.2
				while running and os.clock() < pollEnd and AutoConsume.readPercent("Thirst") <= beforeT do
					task.wait(0.15)
				end
				if AutoConsume.readPercent("Thirst") <= beforeT then
					AutoConsume.statState.Thirst.backoffUntil = os.clock() + AUTO_CFG.EMPTY_BACKOFF
					sendNotify("ของหมดหรือใช้ไม่ได้", string.format("ค่าน้ำ ช่อง %d ไม่เพิ่ม (พัก %d วิ)", AUTO_CFG.WATER_SLOT, AUTO_CFG.EMPTY_BACKOFF))
					break
				end
			end

			task.wait(0.35)
			if running and AutoConsume.isAlive() and AUTO_CFG.AUTO_MEDITATE_EAT and AUTO_CFG.ENABLED and not AutoConsume.isMeditating() then
				local sat = false
				for _ = 1, 2 do
					rem:FireServer("Sit")
					local sitDeadline = os.clock() + 2.5
					while running and AutoConsume.isAlive() and not AutoConsume.isMeditating() and os.clock() < sitDeadline do
						task.wait(0.15)
					end
					if AutoConsume.isMeditating() then
						sat = true
						break
					end
					task.wait(0.4)
				end
				if sat then
					AutoConsume.meditateSatAt = os.clock()
					AutoConsume.wasMeditating = true
					AutoConsume.meditateRetryAfter = os.clock() + 2.0
					sendNotify("🧘 กลับมานั่งสมาธิ", "เติมพลังแล้ว นั่งสมาธิต่ออัตโนมัติ")
				else
					AutoConsume.meditateRetryAfter = os.clock() + 5.0
					sendNotify("🧘 นั่งต่อไม่สำเร็จ", "ตรวจสอบว่ายืนอยู่ในเขตแดนสมาธิ/เสื่อวัด")
				end
			end
		end)

		AutoConsume.meditateCycleActive = false
		if not ok then
			AutoConsume.meditateRetryAfter = os.clock() + 5.0
			warn("[SuwanaHelper] meditateCycle error:", err)
		end
		if AutoConsume.onChangeCallback then
			AutoConsume.onChangeCallback()
		end
	end)
end

function AutoConsume.evaluateAndConsume()
	if not AutoConsume.isAlive() then
		return
	end

	if AUTO_CFG.AUTO_WEATHER_WEAR then
		AutoConsume.ensureWeatherWear(false)
	end

	if not AUTO_CFG.ENABLED then
		return
	end

	local meditatingNow = AutoConsume.isMeditating()
	if meditatingNow and not AutoConsume.wasMeditating then
		AutoConsume.meditateSatAt = os.clock()
		AutoConsume.lastMedType = AutoConsume.getMeditateType()
	end
	AutoConsume.wasMeditating = meditatingNow

	if AutoConsume.meditateCycleActive then
		return
	end

	if meditatingNow then
		AutoConsume.statState.Hunger.failedAttempts = 0
		AutoConsume.statState.Hunger.lastAttemptPct = nil
		AutoConsume.statState.Thirst.failedAttempts = 0
		AutoConsume.statState.Thirst.lastAttemptPct = nil
		if AutoConsume.shouldInterruptMeditation() then
			AutoConsume.runMeditateEatCycle()
		end
		return
	end
	if os.clock() < AutoConsume.busyUntil then
		return
	end

	local temp = AutoConsume.readBodyTemp()
	if AUTO_CFG.AUTO_WEATHER_FOOD and (temp >= 85 or temp <= 15) then
		if AutoConsume.tryUseWeatherFood() then
			return
		end
	end

	local h = AutoConsume.readPercent("Hunger")
	local t = AutoConsume.readPercent("Thirst")
	local usedNormal = false

	if h <= t then
		usedNormal = AutoConsume.tryUseStat("Hunger", "ค่าอาหาร", AUTO_CFG.HUNGER_THRESHOLD, AUTO_CFG.FOOD_SLOT, AUTO_CFG.EAT_COOLDOWN)
		if not usedNormal then
			usedNormal = AutoConsume.tryUseStat("Thirst", "ค่าน้ำ", AUTO_CFG.THIRST_THRESHOLD, AUTO_CFG.WATER_SLOT, AUTO_CFG.DRINK_COOLDOWN)
		end
	else
		usedNormal = AutoConsume.tryUseStat("Thirst", "ค่าน้ำ", AUTO_CFG.THIRST_THRESHOLD, AUTO_CFG.WATER_SLOT, AUTO_CFG.DRINK_COOLDOWN)
		if not usedNormal then
			usedNormal = AutoConsume.tryUseStat("Hunger", "ค่าอาหาร", AUTO_CFG.HUNGER_THRESHOLD, AUTO_CFG.FOOD_SLOT, AUTO_CFG.EAT_COOLDOWN)
		end
	end

	if not usedNormal and AUTO_CFG.AUTO_WEATHER_FOOD then
		AutoConsume.tryUseWeatherFood()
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
local AutoFishing = nil
local AutoMiner = {}
AutoMiner.trackedNodes = {}
AutoMiner.blacklist = {}
AutoMiner.statusText = "ปิดอยู่"
AutoMiner.lastSwingAt = 0
AutoMiner.swingSeq = 0
AutoMiner.claimedKey = nil
AutoMiner.forgeLevel = 0
AutoMiner.carriageOwned = false
AutoMiner.lastRoadmapTownAt = 0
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

function AutoMiner.getNodeKey(node)
	local _, c = AutoMiner.distToNode(node, Vector3.zero)
	return string.format("%d_%d_%d", math.floor(c.X + 0.5), math.floor(c.Y + 0.5), math.floor(c.Z + 0.5))
end

function AutoMiner.readClaims()
	local out = {}
	pcall(function()
		local rf, isf = readfile, isfile
		if type(rf) == "function" and (type(isf) ~= "function" or isf(CLAIM_FILE)) then
			local raw = rf(CLAIM_FILE)
			if type(raw) == "string" and #raw > 2 then
				local decoded = game:GetService("HttpService"):JSONDecode(raw)
				if type(decoded) == "table" then
					local now = os.time()
					for k, v in pairs(decoded) do
						if type(v) == "table" and tonumber(v.t) and tonumber(v.t) > now then
							out[tostring(k)] = { uid = tonumber(v.uid) or 0, t = tonumber(v.t) or 0 }
						end
					end
				end
			end
		end
	end)
	return out
end

function AutoMiner.writeClaims(claims)
	pcall(function()
		local wf = writefile
		if type(wf) == "function" then
			wf(CLAIM_FILE, game:GetService("HttpService"):JSONEncode(claims))
		end
	end)
end

function AutoMiner.claimNode(node)
	if not MINER_CFG.AVOID_OTHER_PLAYERS then
		return
	end
	local key = AutoMiner.getNodeKey(node)
	local claims = AutoMiner.readClaims()
	if AutoMiner.claimedKey and AutoMiner.claimedKey ~= key then
		claims[AutoMiner.claimedKey] = nil
	end
	claims[key] = { uid = LocalPlayer.UserId, t = os.time() + CLAIM_TTL }
	AutoMiner.claimedKey = key
	AutoMiner.writeClaims(claims)
end

function AutoMiner.releaseClaim()
	if not AutoMiner.claimedKey then
		return
	end
	local claims = AutoMiner.readClaims()
	local entry = claims[AutoMiner.claimedKey]
	if entry and entry.uid == LocalPlayer.UserId then
		claims[AutoMiner.claimedKey] = nil
		AutoMiner.writeClaims(claims)
	end
	AutoMiner.claimedKey = nil
end

function AutoMiner.isNodeClaimedOrOccupied(node, center, claims)
	if not MINER_CFG.AVOID_OTHER_PLAYERS then
		return false
	end
	local key = AutoMiner.getNodeKey(node)
	local c = claims[key]
	if c and c.uid ~= LocalPlayer.UserId and c.t > os.time() then
		return true
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and plr.Character then
			local pr = plr.Character:FindFirstChild("HumanoidRootPart")
			if pr and (pr.Position - center).Magnitude <= OTHER_PLAYER_RADIUS then
				return true
			end
		end
	end
	return false
end

function AutoMiner.isNearPredator(pos)
	if not MINER_CFG.AVOID_PREDATORS then
		return false
	end
	for _, folderName in ipairs(PREDATOR_FOLDERS) do
		local folder = workspace:FindFirstChild(folderName)
		if folder then
			for _, mob in ipairs(folder:GetChildren()) do
				local root = nil
				if mob:IsA("BasePart") then
					root = mob
				elseif mob:IsA("Model") then
					root = mob:FindFirstChild("HumanoidRootPart") or mob.PrimaryPart or mob:FindFirstChildWhichIsA("BasePart", true)
				end
				if root and (root.Position - pos).Magnitude <= PREDATOR_RADIUS then
					return true
				end
			end
		end
	end
	return false
end

function AutoMiner.findNearestCandidate(origin, pickLv, maxDist)
	local bestNode = nil
	local bestPriority = -1
	local bestScore = math.huge
	local rareFirst = (MINER_CFG.PRIORITY_MODE == "RareFirst")
	local claims = MINER_CFG.AVOID_OTHER_PLAYERS and AutoMiner.readClaims() or {}
	for inst in pairs(AutoMiner.trackedNodes) do
		if AutoMiner.isNodeMineable(inst, pickLv) then
			local dist, center = AutoMiner.distToNode(inst, origin)
			local dy = math.abs(center.Y - origin.Y)
			if dist <= maxDist and dy <= MINER_CFG.MAX_Y_DIFF then
				if AutoMiner.isNodeClaimedOrOccupied(inst, center, claims) then
					continue
				end
				if AutoMiner.isNearPredator(center) then
					continue
				end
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
	local oreHp = (info and tonumber(info.hp)) or 200
	local startAt = os.clock()
	local swingCount = 0

	AutoMiner.setStatus("กำลังขุด: " .. oreName)
	while running and MINER_CFG.ENABLED do
		local char, hum, hrp = AutoMiner.getCharParts()
		local tool, lv = AutoMiner.getHeldPickaxe()
		if not char or not hum or not hrp or not tool then
			return
		end
		if not AutoMiner.isNodeMineable(node, lv) then
			return
		end
		local dist, center = AutoMiner.distToNode(node, hrp.Position)
		if dist > AutoMiner.getSwingReach() + 0.4 then
			return
		end
		if not AutoMiner.hasClearLine(hrp.Position, center, char, node) then
			AutoMiner.blacklist[node] = os.clock() + 45
			AutoMiner.setStatus("มีกำแพงบัง " .. oreName .. " → ข้าม 45 วิ")
			return
		end
		local pickInfo = PickaxeConfig.Get(lv)
		local pickPower = (pickInfo and tonumber(pickInfo.power)) or 20
		local maxSwings = math.max(12, math.ceil(oreHp / math.max(1, pickPower)) + 6)
		if swingCount >= maxSwings or (os.clock() - startAt) > (mineTime * maxSwings + 3.0) then
			AutoMiner.blacklist[node] = os.clock() + 45
			AutoMiner.setStatus("ขุดไม่เข้า/ติดบั๊ก → ข้าม " .. oreName .. " 45 วิ")
			return
		end
		hum:MoveTo(hrp.Position)
		AutoMiner.faceNode(hrp, node)

		local now = os.clock()
		local waitLeft = (AutoMiner.lastSwingAt + mineTime + 0.05) - now
		if waitLeft <= 0 then
			AutoMiner.lastSwingAt = now
			swingCount += 1
			AutoMiner.swingSeq = (AutoMiner.swingSeq or 0) + 1
			SwingRequest:FireServer(node, AutoMiner.swingSeq)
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

function AutoMiner.getOwnedPickaxeMaxLevel()
	local ownedStr = tostring(LocalPlayer:GetAttribute("PickaxeOwned") or "")
	local best = 0
	for lv = 1, 10 do
		if string.find(ownedStr, "," .. lv .. ",", 1, true) then
			best = lv
		end
	end
	return best
end

function AutoMiner.reservedForgeQty(oreId)
	if AutoMiner.forgeLevel >= 3 then
		return 0
	end
	local need = 0
	for _, stage in ipairs(FORGE_TARGETS) do
		if stage.level > AutoMiner.forgeLevel and stage.mats[oreId] then
			need += stage.mats[oreId]
		end
	end
	return need
end

function AutoMiner.walkSimple(targetPos, arriveRadius, label)
	AutoMiner.setStatus(label)
	local char, hum, hrp = AutoMiner.getCharParts()
	if not char or not hum or not hrp then
		return false
	end
	if (hrp.Position - targetPos).Magnitude <= arriveRadius then
		return true
	end
	local wps = AutoMiner.computePath(hrp.Position, targetPos)
	if wps and #wps >= 2 then
		for i = 2, #wps do
			if not running or not MINER_CFG.ENABLED then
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
			hum:MoveTo(wps[i].Position)
			local t0 = os.clock()
			while running and MINER_CFG.ENABLED and (os.clock() - t0) < 3.0 do
				_, hum, hrp = AutoMiner.getCharParts()
				if not hum or not hrp then
					return false
				end
				if (Vector3.new(wps[i].Position.X - hrp.Position.X, 0, wps[i].Position.Z - hrp.Position.Z)).Magnitude <= 3.5 then
					break
				end
				task.wait(0.1)
			end
		end
	else
		hum:MoveTo(targetPos)
		local t0 = os.clock()
		while running and MINER_CFG.ENABLED and (os.clock() - t0) < 6.0 do
			_, hum, hrp = AutoMiner.getCharParts()
			if not hum or not hrp then
				return false
			end
			if (hrp.Position - targetPos).Magnitude <= arriveRadius then
				hum:MoveTo(hrp.Position)
				return true
			end
			task.wait(0.12)
		end
	end
	_, hum, hrp = AutoMiner.getCharParts()
	return hum ~= nil and hrp ~= nil and (hrp.Position - targetPos).Magnitude <= (arriveRadius + 4)
end

function AutoMiner.findNearestStationMaster(origin)
	local folder = workspace:FindFirstChild("SUWANA_CarriageStations")
	if not folder then
		return nil, nil
	end
	local bestRoot, bestPrompt, bestDist = nil, nil, math.huge
	for _, st in ipairs(folder:GetChildren()) do
		local npc = st:FindFirstChild("StationMaster")
		local root = npc and npc:FindFirstChild("HumanoidRootPart")
		if root then
			local d = (root.Position - origin).Magnitude
			if d < bestDist then
				bestDist = d
				bestRoot = root
				local pr = npc:FindFirstChild("CarriagePrompt", true)
				bestPrompt = (pr and pr:IsA("ProximityPrompt")) and pr or nil
			end
		end
	end
	return bestRoot, bestPrompt
end

function AutoMiner.rideCarriage(destId)
	local cs = ReplicatedStorage:FindFirstChild("CarriageSystem")
	local req = cs and cs:FindFirstChild("Remotes") and cs.Remotes:FindFirstChild("Request")
	if not req then
		return false
	end
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return false
	end
	local stationRoot, stationPrompt = AutoMiner.findNearestStationMaster(hrp.Position)
	if not stationRoot then
		AutoMiner.setStatus("ไม่พบสถานีเกวียนในระยะ")
		return false
	end
	if (hrp.Position - stationRoot.Position).Magnitude > 14 then
		if not AutoMiner.walkSimple(stationRoot.Position, 10, "เดินไปสถานีเกวียน...") then
			return false
		end
	end
	if stationPrompt and stationPrompt.Enabled then
		local key = (stationPrompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown) and stationPrompt.KeyboardKeyCode or Enum.KeyCode.E
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(math.max(0.14, (stationPrompt.HoldDuration or 0) + 0.18))
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
		task.wait(0.3)
	end
	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	if not AutoMiner.carriageOwned and money >= 30000 then
		AutoMiner.setStatus("กำลังซื้อเกวียนเดี่ยว (30,000)...")
		local okBuy, resBuy = pcall(function()
			return req:InvokeServer("Buy", { level = 1 })
		end)
		if okBuy and type(resBuy) == "table" and resBuy.ok then
			AutoMiner.carriageOwned = true
		end
	end
	AutoMiner.setStatus("เรียกเกวียนเดินทาง → " .. destId)
	local okTr, resTr = pcall(function()
		return req:InvokeServer("Travel", { dest = destId })
	end)
	if not okTr or type(resTr) ~= "table" or not resTr.ok then
		return false
	end
	AutoMiner.carriageOwned = true
	pcall(function()
		req:InvokeServer("Depart")
	end)
	local goal = (destId == "mine") and Vector3.new(-5244, 20, -3810) or Vector3.new(-96, 20, -125)
	local t0 = os.clock()
	while running and MINER_CFG.ENABLED and (os.clock() - t0) < 260 do
		local _, _, curHrp = AutoMiner.getCharParts()
		if curHrp and (Vector3.new(curHrp.Position.X - goal.X, 0, curHrp.Position.Z - goal.Z)).Magnitude <= 350 then
			AutoMiner.setStatus("ถึงสถานีเกวียนแล้ว!")
			return true
		end
		task.wait(1.0)
	end
	return false
end

function AutoMiner.runRoadmapTownCycle()
	local now = os.clock()
	if (now - AutoMiner.lastRoadmapTownAt) < 15 then
		return
	end
	AutoMiner.lastRoadmapTownAt = now
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return
	end

	local distFromHub = (Vector3.new(hrp.Position.X + 96, 0, hrp.Position.Z + 125)).Magnitude
	if distFromHub > 900 then
		if MINER_CFG.RETURN_MODE == "respawn" then
			AutoMiner.setStatus("Respawn ⚡ กลับเมือง...")
			local _, hum = AutoMiner.getCharParts()
			if hum then
				hum.Health = 0
			end
			task.wait(5.0)
		else
			AutoMiner.rideCarriage("suwanna_west")
		end
	end

	local ibFolder = ReplicatedStorage:FindFirstChild("ItemBuyer")
	local ibTrade = ibFolder and ibFolder:FindFirstChild("Trade")
	if ibTrade and ShopBranches and ShopBranches.NearestRoot then
		_, _, hrp = AutoMiner.getCharParts()
		local npc = workspace:FindFirstChild("คนรับขายของ")
		local npcRoot = ShopBranches.NearestRoot("ItemBuyer", npc and npc:FindFirstChild("HumanoidRootPart"), hrp and hrp.Position or Vector3.zero)
		if npcRoot and hrp and AutoMiner.walkSimple(npcRoot.Position, 8, "เดินขายแร่ (เว้นเหล็กไหล+แก้วมณี)...") then
			for _, oreId in ipairs(SELLABLE_ORES) do
				if not NEVER_SELL_ORES[oreId] then
					local owned = AutoFishing.countOwnedItem(oreId, nil)
					local keep = AutoMiner.reservedForgeQty(oreId)
					local sellQty = owned - keep
					if sellQty > 0 then
						pcall(function()
							ibTrade:InvokeServer("Sell", oreId, sellQty)
						end)
						task.wait(0.2)
					end
				end
			end
		end
	end

	local grFolder = ReplicatedStorage:FindFirstChild("GrocerySalesman")
	local grBuy = grFolder and grFolder:FindFirstChild("Buy")
	local grPick = grFolder and grFolder:FindFirstChild("BuyPickaxe")
	local grBag = grFolder and grFolder:FindFirstChild("BuyBag")
	if grFolder and ShopBranches and ShopBranches.NearestRoot then
		_, _, hrp = AutoMiner.getCharParts()
		local fallbackShop = workspace:FindFirstChild("ThaiGroceryShop_1800")
		local fallbackNpc = fallbackShop and fallbackShop:FindFirstChild("พ่อค้าร้านชำ")
		local grRoot = ShopBranches.NearestRoot("Grocery", fallbackNpc and fallbackNpc:FindFirstChild("HumanoidRootPart"), hrp and hrp.Position or Vector3.zero)
		if grRoot and hrp and AutoMiner.walkSimple(grRoot.Position, 9, "แวะร้านชำ: อัปเกรด + เติมเสบียง...") then
			if grBuy then
				for _, plan in ipairs(RESTOCK_PLAN) do
					local owned = AutoFishing.countOwnedItem(plan.id, plan.wearSlot)
					local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
					if owned < plan.minQty and money >= plan.price then
						local qty = math.min(plan.targetQty - owned, math.floor(money / plan.price))
						if qty >= 1 then
							pcall(function()
								grBuy:InvokeServer(plan.id, qty)
							end)
							task.wait(0.2)
						end
					end
				end
			end
			local maxPick = AutoMiner.getOwnedPickaxeMaxLevel()
			if grPick and maxPick < 10 then
				local nxt = PickaxeConfig.Get(maxPick + 1)
				local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
				if nxt and money >= (tonumber(nxt.price) or math.huge) then
					AutoMiner.setStatus(string.format("ซื้ออีเต้อ Lv.%d (%s)...", maxPick + 1, tostring(nxt.nameTh or "")))
					pcall(function()
						grPick:InvokeServer(maxPick + 1)
					end)
					task.wait(0.3)
				end
			end
			local bagLv = tonumber(LocalPlayer:GetAttribute("BagLevel")) or 0
			if grBag and bagLv < (BagConfig.MaxLevel or 5) then
				local nxtBag = BagConfig.Get(bagLv + 1)
				local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
				if nxtBag and money >= (tonumber(nxtBag.price) or math.huge) then
					AutoMiner.setStatus(string.format("อัปกระเป๋า Lv.%d...", bagLv + 1))
					pcall(function()
						grBag:InvokeServer(bagLv + 1)
					end)
					task.wait(0.3)
				end
			end
		end
	end

	if AutoMiner.getOwnedPickaxeMaxLevel() >= 10 and AutoMiner.forgeLevel < 3 then
		local pfFolder = ReplicatedStorage:FindFirstChild("PickaxeForge")
		local pfUp = pfFolder and pfFolder:FindFirstChild("Upgrade")
		local target = FORGE_TARGETS[AutoMiner.forgeLevel + 1]
		if pfUp and target then
			local canForge = (tonumber(LocalPlayer:GetAttribute("Money")) or 0) >= target.coins
			for oid, needQty in pairs(target.mats) do
				if AutoFishing.countOwnedItem(oid, nil) < needQty then
					canForge = false
				end
			end
			if canForge then
				local forgeModel = workspace:FindFirstChild("RedCliffForge")
				local anvil = forgeModel and forgeModel:FindFirstChild("AnvilTop")
				if anvil and AutoMiner.walkSimple(anvil.Position, 9, "เดินไปทั่งตีเหล็ก...") then
					AutoMiner.setStatus(string.format("ตีบวกอีเต้อ Lv.10 +%d...", target.level))
					local okUp, resOk = pcall(function()
						return pfUp:InvokeServer(target.level)
					end)
					if okUp and resOk == true then
						AutoMiner.forgeLevel = target.level
					end
				end
			end
		end
	end

	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	if AutoMiner.carriageOwned or money >= 30000 then
		MINER_CFG.REGION_FILTER = "RedCliff"
		AutoMiner.rideCarriage("mine")
	else
		MINER_CFG.REGION_FILTER = "Cave"
	end
end

function AutoMiner.stepLoop()
	if not MINER_CFG.ENABLED then
		AutoMiner.releaseClaim()
		AutoMiner.setStatus("ปิดอยู่")
		task.wait(0.35)
		return
	end
	if MINER_CFG.ROADMAP_ENABLED and AutoFishing.hasBagSynced then
		if AutoFishing.bagOverflow > 0 or AutoFishing.bagUsed >= math.max(1, AutoFishing.bagCap) then
			AutoMiner.releaseClaim()
			AutoMiner.runRoadmapTownCycle()
			return
		end
	end
	local char, hum, hrp = AutoMiner.getCharParts()
	if not char or not hum or not hrp then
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
	AutoMiner.claimNode(target)
	local distNow, centerNow = AutoMiner.distToNode(target, hrp.Position)
	if distNow <= AutoMiner.getSwingReach() and AutoMiner.hasClearLine(hrp.Position, centerNow, char, target) then
		AutoMiner.mineNodeInReach(target)
	else
		local arrived = AutoMiner.walkToNode(target)
		if arrived and running and MINER_CFG.ENABLED then
			AutoMiner.mineNodeInReach(target)
		end
	end
	AutoMiner.releaseClaim()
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
-- [MODULE 6] AutoFishing v7.2 — Clean Client Protocol + สมการจริง FishingClient + ขายทันที
-- =========================================================
AutoFishing = {}
AutoFishing.bridge = FishingAnimator.Bridge
AutoFishing.fishingSpot = nil
AutoFishing.fishingAimDir = nil
AutoFishing.sellSpot = nil
AutoFishing.bagUsed = 0
AutoFishing.bagCap = tonumber(LocalPlayer:GetAttribute("BagSlots")) or (ItemDB.Capacity or 20)
AutoFishing.bagHb0 = math.max(ItemDB.Capacity or 20, (BagConfig.StorageSlots or BagConfig.MaxSlots or 60)) - (ItemDB.HotbarSize or 5)
AutoFishing.bagOverflow = 0
AutoFishing.fishInBag = 0
AutoFishing.fishTotalValue = 0
AutoFishing.hasBagSynced = false
AutoFishing.lastBagSyncAt = 0
AutoFishing.lastRestockAt = 0
AutoFishing.selling = false
AutoFishing.groceryFolder = ReplicatedStorage:FindFirstChild("GrocerySalesman")
AutoFishing.groceryBuy = AutoFishing.groceryFolder and AutoFishing.groceryFolder:FindFirstChild("Buy")
AutoFishing.groceryConfig = { NpcName = "พ่อค้าร้านชำ", MaxDistance = 18 }
pcall(function()
	if AutoFishing.groceryFolder then
		local mod = AutoFishing.groceryFolder:FindFirstChild("ShopConfig")
		if mod and mod:IsA("ModuleScript") then
			AutoFishing.groceryConfig = require(mod)
		end
	end
end)
AutoFishing.lastBuyerData = nil
AutoFishing.lastBuyerAt = 0
AutoFishing.suppressBuyerUntil = 0
AutoFishing.sellRetryAfter = 0
AutoFishing.lastCloseBuyerAt = 0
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

function AutoFishing.getEquippedRod()
	local char = LocalPlayer.Character
	if not char then
		return nil
	end
	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Tool") and string.sub(child.Name, 1, 10) == "FishingRod" then
			return child
		end
	end
	return nil
end

function AutoFishing.getRodAgility()
	local tool = AutoFishing.getEquippedRod()
	local ok, agility = pcall(function()
		local stats = RodDB.Stats(tool or "FishingRod")
		local applied = RodDB.ApplyToReel({
			zone = 0.25,
			speed = 1,
			dart = 0.2,
			gain = 0.2,
			loss = 0.1,
			rarity = "common",
		}, stats)
		return tonumber(applied.agility) or 1.0
	end)
	if ok and type(agility) == "number" and agility > 0.3 then
		return agility
	end
	return 1.35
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

function AutoFishing.sendMouseState(isDown, moveCursorFirst)
	if isDown then
		local bg = PlayerGui:FindFirstChild("FishBuyerGui")
		if bg and bg.Enabled then
			return
		end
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
		if moveCursorFirst then
			VirtualInputManager:SendMouseMoveEvent(x, y, game)
		end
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

function AutoFishing.setMouseHeld(isDown)
	if AutoFishing.mouseHeld == isDown then
		return
	end
	AutoFishing.sendMouseState(isDown, false)
end

function AutoFishing.clickOnce()
	AutoFishing.sendMouseState(true, true)
	task.wait(randRange(0.045, 0.065))
	AutoFishing.sendMouseState(false, false)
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
	return AutoFishing.getEquippedRod() ~= nil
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
	if AutoFishing.bagOverflow > 0 then
		return true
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
	local cam = workspace.CurrentCamera
	local look = cam and cam.CFrame.LookVector or hrp.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.05 then
		flat = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
	end
	AutoFishing.fishingAimDir = (flat.Magnitude >= 0.05) and flat.Unit or Vector3.new(0, 0, -1)
	AutoFishing.setStatus("บันทึกจุดตกปลา + ทิศเล็งน้ำลง config แล้ว")
	return true
end

function AutoFishing.setSellSpotHere()
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return false
	end
	AutoFishing.sellSpot = hrp.CFrame
	AutoFishing.setStatus("บันทึกจุดขายปลาลง config แล้ว")
	return true
end

function AutoFishing.alignCameraToWater(hrp)
	local targetDir = AutoFishing.fishingAimDir
	if not targetDir and AutoFishing.fishingSpot then
		local lv = AutoFishing.fishingSpot.LookVector
		local flat = Vector3.new(lv.X, 0, lv.Z)
		if flat.Magnitude >= 0.05 then
			targetDir = flat.Unit
		end
	end
	if not targetDir then
		return
	end
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camFlat = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
	if camFlat.Magnitude < 0.05 or camFlat.Unit:Dot(targetDir) < 0.92 then
		local dist = math.clamp((cam.CFrame.Position - hrp.Position).Magnitude, 10, 20)
		local focusPos = hrp.Position + Vector3.new(0, 2.5, 0)
		local camPos = focusPos - targetDir * dist + Vector3.new(0, 4.5, 0)
		cam.CFrame = CFrame.lookAt(camPos, focusPos + targetDir * 12)
	end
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
	local char, hum, hrp = AutoMiner.getCharParts()
	if not char or not hum or not hrp then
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

function AutoFishing.findBuyerCloseButton(bg)
	local byText = AutoFishing.findBuyerButton(bg, function(b)
		local t = string.gsub(b.Text or "", "%s+", "")
		return t == "✕" or t == "×" or t == "X" or t == "x" or t == "✖"
	end)
	if byText then
		return byText
	end
	local win = bg:FindFirstChild("Window")
	if win then
		local best = nil
		local bestScore = -math.huge
		for _, desc in ipairs(win:GetDescendants()) do
			if desc:IsA("TextButton") and isEffectivelyVisible(desc) then
				local sz = desc.AbsoluteSize
				if sz.X > 10 and sz.X <= 60 and sz.Y > 10 and sz.Y <= 60 then
					local score = desc.AbsolutePosition.X - desc.AbsolutePosition.Y
					if score > bestScore then
						bestScore = score
						best = desc
					end
				end
			end
		end
		return best
	end
	return nil
end

function AutoFishing.closeBuyerGui()
	local bg = PlayerGui:FindFirstChild("FishBuyerGui")
	if not bg or not bg.Enabled then
		return true
	end

	local function fireBtn(btn)
		if not btn then
			return
		end
		pcall(function()
			local fs = firesignal
			if type(fs) == "function" then
				fs(btn.Activated)
			end
		end)
		if bg.Enabled then
			pcall(function()
				local gc = getconnections
				if type(gc) == "function" then
					for _, conn in ipairs(gc(btn.Activated)) do
						if type(conn.Fire) == "function" then
							conn:Fire()
						elseif type(conn.Function) == "function" then
							task.spawn(conn.Function)
						end
					end
				end
			end)
		end
	end

	-- 1) Cleanest: ThaiUI.Closers["FishBuyerGui"]() (works when sharing game's module cache)
	pcall(function()
		local mod = ReplicatedStorage:FindFirstChild("ThaiUI")
		if mod and mod:IsA("ModuleScript") then
			local thaiUI = require(mod)
			if type(thaiUI) == "table" and type(thaiUI.Closers) == "table" and type(thaiUI.Closers["FishBuyerGui"]) == "function" then
				thaiUI.Closers["FishBuyerGui"]()
			end
		end
	end)
	local wt0 = os.clock()
	while (os.clock() - wt0) < 0.35 and bg.Enabled do
		task.wait(0.05)
	end
	if not bg.Enabled then
		return true
	end

	-- 2) Direct signal invoke on closeBtn (works even with isolated require cache & 3D OFF)
	local closeBtn = AutoFishing.findBuyerCloseButton(bg)
	if closeBtn then
		fireBtn(closeBtn)
		local wt = os.clock()
		while (os.clock() - wt) < 0.35 and bg.Enabled do
			task.wait(0.05)
		end
		if not bg.Enabled then
			return true
		end
	end

	-- 3) Direct signal invoke on Dim backdrop
	local dim = bg:FindFirstChild("Dim")
	if dim and dim:IsA("GuiButton") then
		fireBtn(dim)
		local wt = os.clock()
		while (os.clock() - wt) < 0.35 and bg.Enabled do
			task.wait(0.05)
		end
		if not bg.Enabled then
			return true
		end
	end

	-- 4) VIM click on actual closeBtn with both 0 and GuiInset Y offsets
	if bg.Enabled and closeBtn then
		local okInset, topLeft = pcall(function()
			return GuiService:GetGuiInset()
		end)
		local insetY = (okInset and typeof(topLeft) == "Vector2") and topLeft.Y or 36
		for _, offY in ipairs({ 0, insetY }) do
			AutoFishing.clickGuiButton(closeBtn, offY)
			local wt = os.clock()
			while (os.clock() - wt) < 0.35 and bg.Enabled do
				task.wait(0.05)
			end
			if not bg.Enabled then
				return true
			end
		end
	end

	-- 5) Final fallback: VIM click true outer corners of viewport (OUTSIDE the 24px-margined panel!)
	if bg.Enabled then
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(960, 540)
		local corners = {
			{ 5, math.floor(vp.Y * 0.5) },
			{ math.floor(vp.X - 5), math.floor(vp.Y * 0.5) },
			{ 5, 6 },
		}
		for _, pt in ipairs(corners) do
			pcall(function()
				VirtualInputManager:SendMouseMoveEvent(pt[1], pt[2], game)
				task.wait(0.04)
				VirtualInputManager:SendMouseButtonEvent(pt[1], pt[2], 0, true, game, 1)
				task.wait(0.05)
				VirtualInputManager:SendMouseButtonEvent(pt[1], pt[2], 0, false, game, 1)
			end)
			local wt = os.clock()
			while (os.clock() - wt) < 0.25 and bg.Enabled do
				task.wait(0.05)
			end
			if not bg.Enabled then
				return true
			end
		end
	end

	if bg.Enabled then
		AutoFishing.setStatus("ปิดหน้าต่างขายไม่ลง (กด X 1 ครั้ง)")
	end
	return not bg.Enabled
end

function AutoFishing.waitForBagSyncAfterSell(prevSyncAt, prevFishCount)
	local wt = os.clock()
	while running and (os.clock() - wt) < 1.5 do
		if AutoFishing.lastBagSyncAt > prevSyncAt or (AutoFishing.hasBagSynced and AutoFishing.fishInBag < prevFishCount) then
			return
		end
		task.wait(0.08)
	end
end

function AutoFishing.sellAllFishNow()
	if AutoFishing.selling then
		return false
	end
	AutoFishing.selling = true

	local function finish(ok)
		AutoFishing.selling = false
		return ok
	end

	AutoFishing.sendMouseState(false, false)
	if closePanelFn then
		closePanelFn()
	end
	local dest = AutoFishing.getSellDestination()
	if not dest then
		AutoFishing.setStatus("ยังไม่ได้ตั้งจุดขายปลา (และไม่พบ NPC)")
		task.wait(1)
		return finish(false)
	end

	local arrived = AutoFishing.walkToPoint(dest, 5, "กระเป๋าเต็ม → เดินไปจุดขายปลา")
	if not arrived then
		AutoFishing.setStatus("เดินไปจุดขายปลาไม่ถึง ลอง Set จุดขายใหม่")
		task.wait(1)
		return finish(false)
	end

	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		AutoFishing.setStatus("ตัวละครไม่พร้อมขายปลา")
		return finish(false)
	end

	local npc = workspace:FindFirstChild(FishBuyerConfig.NpcName)
	local npcRoot = npc and npc:FindFirstChild("HumanoidRootPart")
	if ShopBranches and ShopBranches.NearestRoot then
		local nearest = ShopBranches.NearestRoot("FishBuyer", npcRoot, hrp.Position)
		if nearest then
			npcRoot = nearest
		end
	end
	if npcRoot and (hrp.Position - npcRoot.Position).Magnitude > (FishBuyerConfig.MaxDistance - 2) then
		AutoFishing.walkToPoint(npcRoot.Position, 6, "ขยับเข้าใกล้ NPC รับซื้อปลา...")
		_, _, hrp = AutoMiner.getCharParts()
		if not hrp then
			return finish(false)
		end
	end

	if AutoFishing.sellSpot then
		smoothFace(hrp, AutoFishing.sellSpot.LookVector, 0.22)
	end

	local prevSyncAt = AutoFishing.lastBagSyncAt
	local prevFishCount = AutoFishing.fishInBag

	if FISH_CFG.FAST_SELL then
		local prevAt = AutoFishing.lastBuyerAt
		AutoFishing.setStatus("เปิดหน้าร้านรับซื้อปลา (ขอราคาจริง)...")
		for attempt = 1, 2 do
			if AutoFishing.lastBuyerAt > prevAt then
				break
			end
			AutoFishing.triggerNearestBuyerPrompt(hrp.Position, attempt == 2)
			local wt = os.clock()
			while (os.clock() - wt) < 2.2 and AutoFishing.lastBuyerAt == prevAt do
				task.wait(0.05)
			end
		end

		local payload = nil
		if AutoFishing.lastBuyerAt > prevAt and AutoFishing.lastBuyerData and type(AutoFishing.lastBuyerData.fish) == "table" then
			if #AutoFishing.lastBuyerData.fish == 0 then
				AutoFishing.setStatus("ไม่มีปลาให้ขายในกระเป๋า")
				AutoFishing.closeBuyerGui()
				task.wait(0.4)
				return finish(false)
			end
			payload = {
				count = #AutoFishing.lastBuyerData.fish,
				total = tonumber(AutoFishing.lastBuyerData.total) or 0,
			}
		elseif AutoFishing.fishInBag > 0 then
			payload = {
				count = AutoFishing.fishInBag,
				total = math.max(0, AutoFishing.fishTotalValue),
			}
		end

		if payload then
			task.wait(randRange(0.20, 0.35))
			AutoFishing.setStatus(string.format("ขายปลาทันที (%d ตัว)...", payload.count))
			local okFast, fastOk, fastMsg, _, fastEarned = pcall(function()
				return FishBuyerTrade:InvokeServer("SellAll", payload)
			end)
			AutoFishing.suppressBuyerUntil = os.clock() + 3.5
			AutoFishing.closeBuyerGui()
			if okFast and fastOk == true then
				AutoFishing.sellRetryAfter = os.clock() + 4.0
				local earnedNum = math.floor(tonumber(fastEarned) or 0)
				if earnedNum > 0 then
					AutoFishing.setStatus(string.format("ขายทันทีสำเร็จ +%d เหรียญ!", earnedNum))
				else
					AutoFishing.setStatus("ขายปลาทันทีเรียบร้อย!")
				end
				AutoFishing.waitForBagSyncAfterSell(prevSyncAt, prevFishCount)
				task.wait(randRange(0.35, 0.55))
				AutoFishing.closeBuyerGui()
				return finish(true)
			elseif okFast and type(fastMsg) == "string" and #fastMsg > 0 then
				AutoFishing.sellRetryAfter = os.clock() + 5.0
				AutoFishing.setStatus("ขายปลาไม่สำเร็จ: " .. fastMsg)
				task.wait(0.75)
				return finish(false)
			else
				AutoFishing.sellRetryAfter = os.clock() + 5.0
				AutoFishing.setStatus("ขายปลาไม่สำเร็จ ลองโหมดกด UI จริง")
				task.wait(0.75)
				return finish(false)
			end
		else
			AutoFishing.suppressBuyerUntil = os.clock() + 2.0
			AutoFishing.sellRetryAfter = os.clock() + 5.0
			AutoFishing.closeBuyerGui()
			AutoFishing.setStatus("ไม่พบข้อมูลปลาจากร้านรับซื้อ")
			task.wait(0.75)
			return finish(false)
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
		AutoFishing.triggerNearestBuyerPrompt(hrp.Position, attempt == 2)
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

	local soldOk = soldViaUI
	if not soldViaUI then
		local payload = nil
		if AutoFishing.lastBuyerData and type(AutoFishing.lastBuyerData.fish) == "table" and #AutoFishing.lastBuyerData.fish > 0 then
			payload = { count = #AutoFishing.lastBuyerData.fish, total = tonumber(AutoFishing.lastBuyerData.total) or 0 }
		elseif AutoFishing.fishInBag > 0 then
			payload = { count = AutoFishing.fishInBag, total = math.max(0, AutoFishing.fishTotalValue) }
		end

		if payload then
			AutoFishing.setStatus(string.format("กำลังขายปลา %d ตัว...", payload.count))
			local okInvoke, resOk, resMsg, _, earned = pcall(function()
				return FishBuyerTrade:InvokeServer("SellAll", payload)
			end)
			if okInvoke and resOk == true then
				soldOk = true
				if tonumber(earned) and tonumber(earned) > 0 then
					AutoFishing.setStatus(string.format("ขายสำเร็จ +%d เหรียญ", math.floor(tonumber(earned) or 0)))
				end
			elseif okInvoke and type(resMsg) == "string" and #resMsg > 0 then
				AutoFishing.setStatus("ขายปลา: " .. resMsg)
			end
		end
	end

	AutoFishing.suppressBuyerUntil = os.clock() + 3.0
	task.wait(randRange(0.45, 0.70))
	AutoFishing.closeBuyerGui()

	if soldOk then
		AutoFishing.sellRetryAfter = os.clock() + 4.0
		AutoFishing.waitForBagSyncAfterSell(prevSyncAt, prevFishCount)
		if FISH_CFG.AUTO_RESTOCK then
			AutoFishing.restockSuppliesIfNeeded()
		end
		task.wait(randRange(0.30, 0.50))
		AutoFishing.setStatus("ขายปลาเรียบร้อย → กลับจุดตกปลา")
	else
		AutoFishing.sellRetryAfter = os.clock() + 5.0
	end
	return finish(soldOk)
end

function AutoFishing.countOwnedItem(itemId, wearSlot)
	local total = 0
	if wearSlot then
		local eq = AutoConsume.eqState[wearSlot]
		if type(eq) == "string" and eq == itemId then
			total += 1
		elseif type(eq) == "table" and (eq.id or eq.key) == itemId then
			total += 1
		end
	end
	local scanMax = AutoFishing.bagHb0 + (ItemDB.HotbarSize or 5)
	for i = 1, scanMax do
		local item = AutoConsume.bagItems[i]
		if type(item) == "table" then
			local id = item.id or item.key
			if id == itemId then
				total += tonumber(item.q or item.qty or item.count or item.n) or 1
			end
		end
	end
	return total
end

function AutoFishing.findNearestGroceryPrompt(origin)
	local bestPrompt = nil
	local maxD = (tonumber(AutoFishing.groceryConfig and AutoFishing.groceryConfig.MaxDistance) or 18) + 6
	local bestDist = maxD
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
					if inst.Name == "GroceryPrompt" or string.find(act, "ร้านชำ", 1, true) or string.find(obj, "ร้านชำ", 1, true) or string.find(obj, "ของชำ", 1, true) then
						bestDist = d
						bestPrompt = inst
					end
				end
			end
		end
	end
	return bestPrompt
end

function AutoFishing.closeGroceryGui()
	for _, gui in ipairs(PlayerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Enabled and (string.find(gui.Name, "Grocery", 1, true) or string.find(gui.Name, "Shop", 1, true)) then
			if gui.Name ~= "FishBuyerGui" then
				local closeBtn = AutoFishing.findBuyerButton(gui, function(b)
					return b.Text == "✕" or b.Text == "×" or b.Text == "X" or b.Text == "ปิด"
				end)
				if closeBtn then
					AutoFishing.clickGuiButton(closeBtn, 0)
					task.wait(0.15)
				end
			end
		end
	end
end

function AutoFishing.restockSuppliesIfNeeded()
	if not FISH_CFG.AUTO_RESTOCK or not AutoFishing.hasBagSynced or not AutoFishing.groceryBuy then
		return false
	end
	local now = os.clock()
	if (now - AutoFishing.lastRestockAt) < 25 then
		return false
	end
	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	local shoppingList = {}
	for _, plan in ipairs(RESTOCK_PLAN) do
		local owned = AutoFishing.countOwnedItem(plan.id, plan.wearSlot)
		if owned < plan.minQty then
			local wantQty = plan.targetQty - owned
			if wantQty > 0 and money >= plan.price then
				table.insert(shoppingList, { id = plan.id, label = plan.label, price = plan.price, qty = wantQty })
			end
		end
	end
	if #shoppingList == 0 then
		return false
	end
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return false
	end
	local fallbackShop = workspace:FindFirstChild("ThaiGroceryShop_1800")
	local fallbackNpc = fallbackShop and fallbackShop:FindFirstChild(AutoFishing.groceryConfig.NpcName or "พ่อค้าร้านชำ")
	local fallbackRoot = fallbackNpc and fallbackNpc:FindFirstChild("HumanoidRootPart")
	local groceryRoot = (ShopBranches and ShopBranches.NearestRoot) and ShopBranches.NearestRoot("Grocery", fallbackRoot, hrp.Position) or fallbackRoot
	if not groceryRoot then
		return false
	end
	local dist = (hrp.Position - groceryRoot.Position).Magnitude
	if dist > 220 then
		return false
	end
	AutoFishing.lastRestockAt = now
	if dist > 10 then
		if not AutoFishing.walkToPoint(groceryRoot.Position, 8, "เดินไปร้านชำเติมเสบียง...") then
			return false
		end
	end
	_, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return false
	end
	local maxDist = tonumber(AutoFishing.groceryConfig.MaxDistance) or 18
	if (hrp.Position - groceryRoot.Position).Magnitude > (maxDist - 2) then
		return false
	end
	local prompt = AutoFishing.findNearestGroceryPrompt(hrp.Position)
	if prompt then
		local key = (prompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown) and prompt.KeyboardKeyCode or Enum.KeyCode.E
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(math.max(0.14, (prompt.HoldDuration or 0) + 0.18))
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
		task.wait(randRange(0.25, 0.40))
	end
	local boughtAny = false
	for _, entry in ipairs(shoppingList) do
		local curMoney = tonumber(LocalPlayer:GetAttribute("Money")) or money
		local affordable = math.floor(curMoney / entry.price)
		local buyQty = math.min(entry.qty, affordable)
		if buyQty >= 1 then
			AutoFishing.setStatus(string.format("ซื้อ%s ×%d...", entry.label, buyQty))
			local okCall, okBuy = pcall(function()
				return AutoFishing.groceryBuy:InvokeServer(entry.id, buyQty)
			end)
			if okCall and okBuy == true then
				boughtAny = true
				money = math.max(0, curMoney - entry.price * buyQty)
			end
			task.wait(randRange(0.22, 0.35))
		end
	end
	AutoFishing.closeGroceryGui()
	if boughtAny then
		task.wait(0.35)
		AutoFishing.setStatus("เติมเสบียงเสร็จ → กลับจุดตกปลา")
	end
	return boughtAny
end

function AutoFishing.getExactReelNodes()
	for _, gui in ipairs(PlayerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Name == "FishingGui" and gui.Enabled then
			local reel = gui:FindFirstChild("Reel")
			if reel and reel:IsA("GuiObject") and reel.Visible then
				local track = reel:FindFirstChild("Track")
				if track and track:IsA("GuiObject") then
					local zone = track:FindFirstChild("Zone")
					local fish = track:FindFirstChild("Fish")
					if zone and zone:IsA("GuiObject") and fish and fish:IsA("GuiObject") then
						return track, zone, fish
					end
				end
			end
		end
	end
	return nil, nil, nil
end

function AutoFishing.playReelMinigame()
	local startAt = os.clock()
	local agility = AutoFishing.getRodAgility()
	local prevZoneCenter, prevFishPos = nil, nil
	local vZone, vFish = 0, 0
	local prevTime = startAt
	local lastToggleAt = 0
	local lastRetryAt = 0
	local nextCalmGap = randRange(0.065, 0.095)
	local trackObj, zoneBar, fishMarker = nil, nil, nil
	local lockedReported = false

	local sx, sy = AutoFishing.getSafeClickPoint()
	AutoFishing.lastClickX = sx
	AutoFishing.lastClickY = sy
	pcall(function()
		VirtualInputManager:SendMouseMoveEvent(sx, sy, game)
	end)

	while running and FISH_CFG.ENABLED and AutoFishing.bridge.state == "reel" do
		local now = os.clock()
		if (now - startAt) > FISH_CFG.REEL_TIMEOUT then
			break
		end

		if not trackObj or not trackObj.Parent or not zoneBar or not zoneBar.Parent or not fishMarker or not fishMarker.Parent then
			trackObj, zoneBar, fishMarker = AutoFishing.getExactReelNodes()
			prevZoneCenter, prevFishPos = nil, nil
			vZone, vFish = 0, 0
			lockedReported = false
		end

		local dt = math.clamp(now - prevTime, 0.004, 0.05)
		prevTime = now

		if zoneBar and fishMarker then
			if not lockedReported then
				lockedReported = true
				AutoFishing.setStatus(string.format("ดึงปลา (ฟิสิกส์เป๊ะ ✓ · ag %.2f)", agility))
			end

			local zoneH = math.clamp(zoneBar.Size.Y.Scale, 0.06, 0.85)
			local zoneBottom = 1 - zoneBar.Position.Y.Scale - zoneH
			local zoneCenter = zoneBottom + zoneH * 0.5
			local fishPos = 1 - fishMarker.Position.Y.Scale

			if prevZoneCenter ~= nil and prevFishPos ~= nil then
				vZone = math.clamp((zoneCenter - prevZoneCenter) / dt, -2.5 * agility, 2.5 * agility)
				local rawVF = math.clamp((fishPos - prevFishPos) / dt, -4.0, 4.0)
				vFish = vFish + (rawVF - vFish) * (1 - math.exp(-dt * 26))
			end
			prevZoneCenter, prevFishPos = zoneCenter, fishPos

			local halfZ = zoneH * 0.5
			local minC = halfZ
			local maxC = 1 - halfZ
			local aimPos = math.clamp(fishPos + vFish * 0.055, minC, maxC)

			local rv = vZone - vFish * 0.65
			local stopPos
			if rv >= 0 then
				stopPos = zoneCenter + (rv * rv) / (2 * (2.4 * agility + 0.65 * math.max(0, vZone)))
			else
				stopPos = zoneCenter - (rv * rv) / (2 * (3.0 * agility + 0.65 * math.max(0, -vZone)))
			end

			local err = aimPos - stopPos
			local dist = math.abs(fishPos - zoneCenter)
			local inZone = (zoneBottom <= fishPos) and (fishPos <= zoneBottom + zoneH)
			local chasing = (not inZone) or (dist > halfZ * 0.48) or (math.abs(vFish) > 0.24)
			local deadband = chasing and 0.014 or 0.032
			local minGap = chasing and randRange(0.045, 0.065) or nextCalmGap

			local desiredHold = nil
			if fishPos <= minC + 0.015 and zoneCenter <= minC + 0.022 and vZone <= 0.06 then
				desiredHold = false
			elseif fishPos >= maxC - 0.015 then
				desiredHold = true
			elseif err > deadband then
				desiredHold = true
			elseif err < -deadband then
				desiredHold = false
			end

			local actualPulling = (AutoFishing.bridge.pulling == true)
			if desiredHold ~= nil and desiredHold ~= actualPulling then
				if (now - lastToggleAt) >= minGap or (now - lastRetryAt) >= 0.14 then
					local needMove = (now - lastToggleAt) < minGap
					AutoFishing.sendMouseState(desiredHold, needMove)
					lastToggleAt = now
					lastRetryAt = now
					nextCalmGap = randRange(0.065, 0.095)
				end
			end
		end

		RunService.RenderStepped:Wait()
	end

	AutoFishing.sendMouseState(false, false)
end

function AutoFishing.hookBiteAndReel()
	AutoFishing.setStatus("ปลากินเบ็ด! กดดึง...")
	task.wait(randRange(0.22, 0.42))
	AutoFishing.clickOnce()

	local waitReelT0 = os.clock()
	while running and FISH_CFG.ENABLED and (os.clock() - waitReelT0) < 1.2 do
		local st = AutoFishing.bridge.state
		if st == "reel" then
			AutoFishing.playReelMinigame()
			task.wait(randRange(1.5, 2.2))
			return
		elseif st == "idle" and (os.clock() - waitReelT0) > 0.55 then
			return
		end
		RunService.Heartbeat:Wait()
	end
end

function AutoFishing.stepLoop()
	if AutoFishing.selling then
		task.wait(0.15)
		return
	end
	if not FISH_CFG.ENABLED then
		AutoFishing.setMouseHeld(false)
		task.wait(0.35)
		return
	end

	-- Only auto-close FishBuyerGui during the brief post-sell grace window (late server Open echo);
	-- if the USER opened it manually, pause politely instead of slamming it shut!
	local strayBuyer = PlayerGui:FindFirstChild("FishBuyerGui")
	if strayBuyer and strayBuyer.Enabled then
		if os.clock() < AutoFishing.suppressBuyerUntil then
			if (os.clock() - AutoFishing.lastCloseBuyerAt) > 0.6 then
				AutoFishing.lastCloseBuyerAt = os.clock()
				AutoFishing.closeBuyerGui()
			end
		else
			AutoFishing.setMouseHeld(false)
			AutoFishing.setStatus("พักชั่วคราว (หน้าต่างขายปลาเปิดอยู่)")
			task.wait(0.4)
			return
		end
	end

	local char, hum, hrp = AutoMiner.getCharParts()
	if not char or not hum or not hrp then
		AutoFishing.setMouseHeld(false)
		AutoFishing.setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	if AutoFishing.isBagFull() and AutoFishing.bridge.state ~= "reel" and os.clock() >= AutoFishing.sellRetryAfter then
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
		local targetLook = AutoFishing.fishingAimDir or AutoFishing.fishingSpot.LookVector
		local flatCur = Vector3.new(curLook.X, 0, curLook.Z)
		local flatTgt = Vector3.new(targetLook.X, 0, targetLook.Z)
		if flatCur.Magnitude > 0.01 and flatTgt.Magnitude > 0.01 and flatCur.Unit:Dot(flatTgt.Unit) < 0.96 then
			smoothFace(hrp, flatTgt, 0.22)
		end
		AutoFishing.alignCameraToWater(hrp)
	end

	if not AutoFishing.ensureRodEquipped() then
		AutoFishing.setStatus(string.format("ไม่พบเบ็ดในช่อง %d (เช็กช่อง Hotbar)", FISH_CFG.ROD_SLOT))
		task.wait(0.8)
		return
	end

	local state = AutoFishing.bridge.state
	if state == "reel" then
		AutoFishing.playReelMinigame()
		task.wait(randRange(1.5, 2.2))
		return
	end

	if state == "bite" then
		AutoFishing.hookBiteAndReel()
		return
	end

	if not state or state == "idle" or state == "catching" then
		if state == "catching" then
			AutoFishing.setStatus("จับปลาสำเร็จ!")
			task.wait(randRange(1.4, 2.0))
			return
		end
		if closePanelFn then
			closePanelFn()
			task.wait(0.16)
		end

		local jitteredPower = FISH_CFG.CAST_POWER + randRange(-3, 3)
		local targetPower = math.clamp(jitteredPower / 100, 0.2, 0.98)
		AutoFishing.setStatus(string.format("ง้างเบ็ด (%d%%)...", math.floor(targetPower * 100 + 0.5)))
		AutoFishing.sendMouseState(true, true)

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
			elseif (os.clock() - castT0) > 0.55 and not chargeStarted then
				break
			end
			task.wait(0.03)
		end
		AutoFishing.sendMouseState(false, false)

		if not chargeStarted then
			task.wait(randRange(0.75, 1.05))
			return
		end

		task.wait(randRange(0.55, 0.75))

		AutoFishing.setStatus("รอปลากินเบ็ด...")
		local waitT0 = os.clock()
		while running and FISH_CFG.ENABLED and (os.clock() - waitT0) < FISH_CFG.WAIT_BITE_TIMEOUT do
			local s = AutoFishing.bridge.state
			if s == "bite" then
				AutoFishing.hookBiteAndReel()
				return
			elseif s == "reel" then
				AutoFishing.playReelMinigame()
				task.wait(randRange(1.5, 2.2))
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
-- [MODULE 7] SpecialRadar — เรดาร์พระธุดงค์ & บอสบนแผนที่
-- =========================================================
local SpecialRadar = {}
SpecialRadar.ENTITY_DEFS = {
	{ key = "monk", name = "หลวงพ่อธุดงค์", short = "พระ", icon = "🙏", color = Color3.fromRGB(255, 215, 64), tag = nil, modelName = "WanderingMonkNPC", defaultPos = nil, defaultZone = "สุ่มตามเมือง", defaultTTL = 780 },
	{ key = "garuda", name = "พญาครุฑ", short = "ครุฑ", icon = "🦅", color = Color3.fromRGB(255, 140, 50), tag = "GarudaWorldBoss", modelName = "GarudaWorldBoss", defaultPos = nil, defaultZone = "สุ่มทั่วแมพ", defaultTTL = 3600 },
	{ key = "naga", name = "พญานาค", short = "นาค", icon = "🐉", color = Color3.fromRGB(56, 228, 174), tag = "NagaKingBoss", modelName = nil, defaultPos = nil, defaultZone = "จุดอัญเชิญ", defaultTTL = 900 },
	{ key = "tiger", name = "เสือสมิง", short = "เสือ", icon = "🐯", color = Color3.fromRGB(255, 82, 82), tag = "TigerSpiritBoss", modelName = "เสือสมิงv2", defaultPos = nil, defaultZone = "แท่นบูชา", defaultTTL = 1800 },
	{ key = "preta", name = "ผีเปรต", short = "เปรต", icon = "👻", color = Color3.fromRGB(192, 132, 252), tag = "PretaBoss", modelName = nil, defaultPos = nil, defaultZone = "กลางคืน 19-05 น.", defaultTTL = 1200 },
	{ key = "jaradee", name = "จระเข้โบราณ", short = "จระเข้", icon = "🐊", color = Color3.fromRGB(74, 222, 128), tag = "JaradeeBoss", modelName = nil, defaultPos = Vector3.new(4340, 10, -965), defaultZone = "บ้านริมบึง", defaultTTL = 1800 },
	{ key = "boneking", name = "จอมราชันกระดูก", short = "กระดูก", icon = "💀", color = Color3.fromRGB(226, 232, 240), tag = "BoneKing", modelName = "BoneKing", defaultPos = Vector3.new(4815, 16, 7613), defaultZone = "เมืองร้างปล่องฟ้า", defaultTTL = 1800 },
}
SpecialRadar.DEF_BY_KEY = {}
for _, d in ipairs(SpecialRadar.ENTITY_DEFS) do
	SpecialRadar.DEF_BY_KEY[d.key] = d
end
SpecialRadar.worldBounds = { X0 = -11608, Z0 = -9800, Size = 23216 }
SpecialRadar.towns = {}
pcall(function()
	local mapTowns = require(ReplicatedStorage:WaitForChild("MapSystem"):WaitForChild("MapTowns"))
	if type(mapTowns.WorldBounds) == "table" then
		SpecialRadar.worldBounds = mapTowns.WorldBounds
	end
	if type(mapTowns.Towns) == "table" then
		for _, t in ipairs(mapTowns.Towns) do
			if type(t.name) == "string" and type(t.x) == "number" and type(t.z) == "number" then
				table.insert(SpecialRadar.towns, { id = tostring(t.id), name = t.name, pos = Vector3.new(t.x, 20, t.z) })
			end
		end
	end
end)
pcall(function()
	local wmFolder = ReplicatedStorage:FindFirstChild("WanderingMonk")
	local wmCfg = wmFolder and wmFolder:FindFirstChild("Config")
	if wmCfg and wmCfg:IsA("ModuleScript") then
		local cfgMod = require(wmCfg)
		if type(cfgMod.Towns) == "table" then
			for _, t in ipairs(cfgMod.Towns) do
				if type(t.name) == "string" and type(t.nodes) == "table" and #t.nodes > 0 then
					local sum = Vector3.zero
					for _, p in ipairs(t.nodes) do
						sum += p
					end
					table.insert(SpecialRadar.towns, { id = tostring(t.id), name = t.name, pos = sum / #t.nodes })
				end
			end
		end
	end
end)
SpecialRadar.active = {}
SpecialRadar.announcedAt = {}
SpecialRadar.pinContainer = nil
SpecialRadar.pins = {}
SpecialRadar.worldBillboards = {}
SpecialRadar.rowLabels = {}

function SpecialRadar.getModelPos(inst)
	if not inst then
		return nil
	end
	if inst:IsA("BasePart") then
		return inst.Position
	elseif inst:IsA("Model") then
		local root = inst:FindFirstChild("HumanoidRootPart") or inst.PrimaryPart
		if root and root:IsA("BasePart") then
			return root.Position
		end
		local ok, cf = pcall(function()
			return inst:GetPivot()
		end)
		if ok and typeof(cf) == "CFrame" then
			return cf.Position
		end
	end
	return nil
end

function SpecialRadar.matchTown(text)
	if type(text) ~= "string" or #text == 0 then
		return nil, nil
	end
	for _, t in ipairs(SpecialRadar.towns) do
		if string.find(text, t.name, 1, true) then
			return t.name, t.pos
		end
	end
	return nil, nil
end

function SpecialRadar.nearestTownName(pos)
	local bestName, bestDist = "", math.huge
	for _, t in ipairs(SpecialRadar.towns) do
		local d = (Vector3.new(t.pos.X, 0, t.pos.Z) - Vector3.new(pos.X, 0, pos.Z)).Magnitude
		if d < bestDist then
			bestDist = d
			bestName = t.name
		end
	end
	return bestName
end

function SpecialRadar.formatDistance(pos)
	if not pos then
		return "รอพิกัด"
	end
	local _, _, hrp = AutoMiner.getCharParts()
	if not hrp then
		return "พบแล้ว"
	end
	return math.floor((hrp.Position - pos).Magnitude / 3.57 + 0.5) .. " ม."
end

function SpecialRadar.reportSpawn(key, pos, zoneText, expiresAt, fromRemote)
	local def = SpecialRadar.DEF_BY_KEY[key]
	if not def then
		return
	end
	local now = os.clock()
	local prev = SpecialRadar.active[key]
	local finalPos = pos or (prev and prev.pos) or def.defaultPos
	local finalZone = zoneText or (finalPos and SpecialRadar.nearestTownName(finalPos) or (prev and prev.zone or def.defaultZone or ""))
	if finalZone == "" then
		finalZone = def.defaultZone or ""
	end
	SpecialRadar.active[key] = {
		pos = finalPos,
		zone = finalZone,
		expiresAt = expiresAt or (prev and prev.expiresAt or (now + def.defaultTTL)),
		model = prev and prev.model or nil,
		fromRemote = fromRemote or (prev ~= nil and prev.fromRemote),
		seenAt = now,
	}
	local lastAnn = SpecialRadar.announcedAt[key] or 0
	if not prev or (now - lastAnn) > 60 then
		SpecialRadar.announcedAt[key] = now
		if RADAR_CFG.NOTIFY then
			local distTxt = finalPos and (" · ห่าง " .. SpecialRadar.formatDistance(finalPos)) or ""
			pcall(function()
				StarterGui:SetCore("SendNotification", {
					Title = string.format("%s %s เกิดแล้ว!", def.icon, def.name),
					Text = string.format("%s%s (ปักหมุดบนแผนที่แล้ว)", finalZone, distTxt),
					Duration = 6,
				})
			end)
		end
	end
	if refreshUI then
		refreshUI()
	end
end

function SpecialRadar.clearEntity(key)
	SpecialRadar.active[key] = nil
	local pin = SpecialRadar.pins[key]
	if pin then
		pin.Visible = false
	end
	local bb = SpecialRadar.worldBillboards[key]
	if bb then
		bb:Destroy()
		SpecialRadar.worldBillboards[key] = nil
	end
	if refreshUI then
		refreshUI()
	end
end

function SpecialRadar.clearAll()
	if SpecialRadar.pinContainer then
		SpecialRadar.pinContainer:Destroy()
		SpecialRadar.pinContainer = nil
	end
	table.clear(SpecialRadar.pins)
	for k, bb in pairs(SpecialRadar.worldBillboards) do
		bb:Destroy()
		SpecialRadar.worldBillboards[k] = nil
	end
end

function SpecialRadar.ensurePinContainer()
	local mapUI = PlayerGui:FindFirstChild("MapUI")
	local canvas = mapUI and mapUI:FindFirstChild("Canvas", true)
	if not canvas or not canvas:IsA("Frame") then
		return nil
	end
	if SpecialRadar.pinContainer and SpecialRadar.pinContainer.Parent == canvas then
		return SpecialRadar.pinContainer
	end
	if SpecialRadar.pinContainer then
		SpecialRadar.pinContainer:Destroy()
		SpecialRadar.pinContainer = nil
		table.clear(SpecialRadar.pins)
	end
	local existing = canvas:FindFirstChild("SuwanaRadarPins")
	if existing then
		existing:Destroy()
	end
	local container = make("Frame", {
		Name = "SuwanaRadarPins",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 24,
	}, canvas)
	SpecialRadar.pinContainer = container
	return container
end

function SpecialRadar.getOrCreatePin(def, container)
	local existing = SpecialRadar.pins[def.key]
	if existing and existing.Parent == container then
		return existing
	end
	local pin = make("Frame", {
		Name = "RadarPin_" .. def.key,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = def.color,
		BorderSizePixel = 0,
		ZIndex = 25,
		Visible = false,
	}, container)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, pin)
	make("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2 }, pin)
	make("TextLabel", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Text = def.icon, TextSize = 13, ZIndex = 26 }, pin)
	local tag = make("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, -2),
		Size = UDim2.fromOffset(88, 16),
		BackgroundColor3 = Color3.fromRGB(16, 14, 12),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Text = def.short,
		TextColor3 = def.color,
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		ZIndex = 26,
	}, pin)
	make("UICorner", { CornerRadius = UDim.new(0, 4) }, tag)
	SpecialRadar.pins[def.key] = pin
	return pin
end

function SpecialRadar.updateWorldBillboard(def, model)
	local existing = SpecialRadar.worldBillboards[def.key]
	if not RADAR_CFG.ENABLED or not RADAR_CFG.WORLD_MARKERS or not model or not model.Parent then
		if existing then
			existing:Destroy()
			SpecialRadar.worldBillboards[def.key] = nil
		end
		return
	end
	local adornee = nil
	if model:IsA("BasePart") then
		adornee = model
	elseif model:IsA("Model") then
		adornee = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	end
	if not adornee then
		return
	end
	if not existing or existing.Parent ~= adornee then
		if existing then
			existing:Destroy()
		end
		local bb = make("BillboardGui", {
			Name = "SuwanaRadarBB_" .. def.key,
			Size = UDim2.fromOffset(140, 36),
			StudsOffset = Vector3.new(0, 9, 0),
			AlwaysOnTop = true,
			LightInfluence = 0,
			MaxDistance = 2500,
			Adornee = adornee,
		}, adornee)
		local pill = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Color3.fromRGB(16, 14, 12),
			BackgroundTransparency = 0.25,
			BorderSizePixel = 0,
		}, bb)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, pill)
		make("UIStroke", { Color = def.color, Thickness = 1.5 }, pill)
		make("TextLabel", {
			Name = "Lbl",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = def.color,
			Text = def.icon .. " " .. def.name,
		}, pill)
		SpecialRadar.worldBillboards[def.key] = bb
		existing = bb
	end
	local lbl = existing:FindFirstChild("Lbl", true)
	if lbl then
		lbl.Text = string.format("%s %s (%s)", def.icon, def.short, SpecialRadar.formatDistance(SpecialRadar.getModelPos(model)))
	end
end

function SpecialRadar.scanOnce()
	local now = os.clock()
	for _, def in ipairs(SpecialRadar.ENTITY_DEFS) do
		local foundInst = nil
		if def.tag then
			for _, inst in ipairs(CollectionService:GetTagged(def.tag)) do
				if inst:IsDescendantOf(workspace) then
					foundInst = inst
					break
				end
			end
		end
		if not foundInst and def.modelName then
			local m = workspace:FindFirstChild(def.modelName)
			if m then
				foundInst = m
			end
		end
		if foundInst then
			local pos = SpecialRadar.getModelPos(foundInst)
			local entry = SpecialRadar.active[def.key]
			if not entry then
				SpecialRadar.reportSpawn(def.key, pos, nil, now + def.defaultTTL, false)
				entry = SpecialRadar.active[def.key]
			else
				if pos then
					entry.pos = pos
					entry.zone = SpecialRadar.nearestTownName(pos)
				end
				entry.seenAt = now
			end
			if entry then
				entry.model = foundInst
			end
			SpecialRadar.updateWorldBillboard(def, foundInst)
		else
			local entry = SpecialRadar.active[def.key]
			if entry then
				if entry.model and not entry.model.Parent then
					SpecialRadar.clearEntity(def.key)
				elseif now >= entry.expiresAt then
					SpecialRadar.clearEntity(def.key)
				else
					SpecialRadar.updateWorldBillboard(def, nil)
				end
			end
		end
	end

	if RADAR_CFG.ENABLED and RADAR_CFG.MAP_PINS then
		local container = SpecialRadar.ensurePinContainer()
		if container then
			local wb = SpecialRadar.worldBounds
			for _, def in ipairs(SpecialRadar.ENTITY_DEFS) do
				local entry = SpecialRadar.active[def.key]
				local pin = SpecialRadar.pins[def.key]
				if entry and entry.pos then
					pin = SpecialRadar.getOrCreatePin(def, container)
					local u = math.clamp((entry.pos.X - wb.X0) / wb.Size, 0.01, 0.99)
					local v = math.clamp((entry.pos.Z - wb.Z0) / wb.Size, 0.01, 0.99)
					pin.Position = UDim2.fromScale(u, v)
					pin.Visible = true
				elseif pin then
					pin.Visible = false
				end
			end
		end
	elseif SpecialRadar.pinContainer then
		for _, pin in pairs(SpecialRadar.pins) do
			pin.Visible = false
		end
	end
	if refreshUI then
		refreshUI()
	end
end

-- =========================================================
-- [MODULE 8] MenuHub UI — หน้าต่างรวมแบบแท็บ + ปุ่มหน้าถัดไป (ช่อง 21)
-- =========================================================
	local function packCF(cf)
		if not cf then
			return nil
		end
		local p = cf.Position
		local lv = cf.LookVector
		return { x = p.X, y = p.Y, z = p.Z, lx = lv.X, ly = lv.Y, lz = lv.Z }
	end
	local function unpackCF(t)
		if type(t) ~= "table" or type(t.x) ~= "number" or type(t.y) ~= "number" or type(t.z) ~= "number" then
			return nil
		end
		local pos = Vector3.new(t.x, t.y, t.z)
		local lv = Vector3.new(tonumber(t.lx) or 0, tonumber(t.ly) or 0, tonumber(t.lz) or -1)
		if lv.Magnitude < 0.05 then
			lv = Vector3.new(0, 0, -1)
		end
		return CFrame.lookAt(pos, pos + lv.Unit)
	end
	local function packV3(v)
		if not v then
			return nil
		end
		return { x = v.X, y = v.Y, z = v.Z }
	end
	local function unpackV3(t)
		if type(t) ~= "table" or type(t.x) ~= "number" or type(t.y) ~= "number" or type(t.z) ~= "number" then
			return nil
		end
		local v = Vector3.new(t.x, t.y, t.z)
		return (v.Magnitude >= 0.05) and v.Unit or nil
	end
	local PERF_CFG = { FPS_CAP = 60, LOW_FX = false }
	local CFG_FILE = "suwana_cfg_" .. tostring(LocalPlayer.UserId) .. ".json"
	local function saveConfigNow()
		pcall(function()
			local wf = writefile
			if type(wf) ~= "function" then
				return
			end
			local data = {
				auto = {
					ENABLED = AUTO_CFG.ENABLED,
					FOOD_SLOT = AUTO_CFG.FOOD_SLOT,
					WATER_SLOT = AUTO_CFG.WATER_SLOT,
					HUNGER_THRESHOLD = AUTO_CFG.HUNGER_THRESHOLD,
					THIRST_THRESHOLD = AUTO_CFG.THIRST_THRESHOLD,
					AUTO_WEATHER_FOOD = AUTO_CFG.AUTO_WEATHER_FOOD,
					AUTO_WEATHER_WEAR = AUTO_CFG.AUTO_WEATHER_WEAR,
					AUTO_MEDITATE_EAT = AUTO_CFG.AUTO_MEDITATE_EAT,
					TEMP_HOT_THRESHOLD = AUTO_CFG.TEMP_HOT_THRESHOLD,
					TEMP_COLD_THRESHOLD = AUTO_CFG.TEMP_COLD_THRESHOLD,
				},
				fish = {
					ROD_SLOT = FISH_CFG.ROD_SLOT,
					CAST_POWER = FISH_CFG.CAST_POWER,
					AUTO_SELL = FISH_CFG.AUTO_SELL,
					FAST_SELL = FISH_CFG.FAST_SELL,
					AUTO_RESTOCK = FISH_CFG.AUTO_RESTOCK,
					AUTO_RESUME = FISH_CFG.AUTO_RESUME,
					fishingSpot = packCF(AutoFishing.fishingSpot),
					fishingAimDir = packV3(AutoFishing.fishingAimDir),
					sellSpot = packCF(AutoFishing.sellSpot),
				},
				miner = {
					WALK_TO_ORE = MINER_CFG.WALK_TO_ORE,
					PRIORITY_MODE = MINER_CFG.PRIORITY_MODE,
					REGION_FILTER = MINER_CFG.REGION_FILTER,
					SEARCH_RADIUS = MINER_CFG.SEARCH_RADIUS,
					ROADMAP_ENABLED = MINER_CFG.ROADMAP_ENABLED,
					RETURN_MODE = MINER_CFG.RETURN_MODE,
				},
				radar = {
					ENABLED = RADAR_CFG.ENABLED,
					MAP_PINS = RADAR_CFG.MAP_PINS,
					WORLD_MARKERS = RADAR_CFG.WORLD_MARKERS,
					NOTIFY = RADAR_CFG.NOTIFY,
				},
				perf = {
					FPS_CAP = PERF_CFG.FPS_CAP,
					LOW_FX = PERF_CFG.LOW_FX,
				},
			}
			wf(CFG_FILE, game:GetService("HttpService"):JSONEncode(data))
		end)
	end
	pcall(function()
		local rf, isf = readfile, isfile
		if type(rf) == "function" and (type(isf) ~= "function" or isf(CFG_FILE)) then
			local raw = rf(CFG_FILE)
			if type(raw) == "string" and #raw > 2 then
				local decoded = game:GetService("HttpService"):JSONDecode(raw)
				if type(decoded) == "table" then
					if type(decoded.auto) == "table" then
						for k, v in pairs(decoded.auto) do AUTO_CFG[k] = v end
					end
					if type(decoded.fish) == "table" then
						for k, v in pairs(decoded.fish) do
							if k == "fishingSpot" then
								local cf = unpackCF(v)
								if cf then AutoFishing.fishingSpot = cf end
							elseif k == "fishingAimDir" then
								local dir = unpackV3(v)
								if dir then AutoFishing.fishingAimDir = dir end
							elseif k == "sellSpot" then
								local cf = unpackCF(v)
								if cf then AutoFishing.sellSpot = cf end
							else
								FISH_CFG[k] = v
							end
						end
						if AutoFishing.fishingSpot then
							AutoFishing.setStatus("โหลดจุดตกปลาที่บันทึกไว้แล้ว")
						end
					end
					if type(decoded.miner) == "table" then
						for k, v in pairs(decoded.miner) do MINER_CFG[k] = v end
					end
					if type(decoded.radar) == "table" then
						for k, v in pairs(decoded.radar) do RADAR_CFG[k] = v end
					end
					if type(decoded.perf) == "table" then
						for k, v in pairs(decoded.perf) do PERF_CFG[k] = v end
					end
				end
			end
		end
	end)

	local prevMasterVolume = nil
	local function stopAll()
	if not running then
		return
	end
	running = false
	saveConfigNow()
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
	SpecialRadar.clearAll()
	AutoMiner.releaseClaim()
	pcall(function()
		RunService:Set3dRenderingEnabled(true)
	end)
	pcall(function()
		local fn = setfpscap
		if type(fn) == "function" then
			fn(60)
		end
	end)
	pcall(function()
		if prevMasterVolume ~= nil then
			UserSettings():GetService("UserGameSettings").MasterVolume = prevMasterVolume
			prevMasterVolume = nil
		end
	end)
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
	Size = UDim2.fromOffset(420, 540),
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
	local panelScale = make("UIScale", { Name = "PopScale", Scale = 1 }, panel)

	local miniPill = make("TextButton", {
		Name = "MiniHudPill",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(250, 32),
		BackgroundColor3 = Color.WoodDeep,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "● Suwana Hub · กดเพื่อเปิด",
		TextSize = 11,
		TextColor3 = Color.GoldBright,
		Visible = false,
		ZIndex = 20,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, miniPill)
	ThaiUI.stroke(miniPill, Color.Gold, 1.5, 0.2)

	local header = make("Frame", {
		Size = UDim2.new(1, 0, 0, 40),
		BackgroundTransparency = 1,
		Active = true,
		ZIndex = 3,
	}, panel)

	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.fromOffset(82, 40),
		FontFace = ThaiUI.Font.Title,
		Text = "เมนูเสริม",
		TextSize = 18,
		TextColor3 = Color.GoldBright,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 4,
	}, header)

	local verBadge = make("TextLabel", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromOffset(96, 20),
		Size = UDim2.fromOffset(48, 20),
		BackgroundColor3 = Color.GoldDim,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "v10.7",
		TextSize = 10,
		TextColor3 = Color.Ivory,
		ZIndex = 4,
	}, header)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, verBadge)

	local minBtn = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -44, 0.5, 0),
		Size = UDim2.fromOffset(28, 28),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "—",
		TextSize = 14,
		TextColor3 = Color.GoldPale,
		ZIndex = 4,
	}, header)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, minBtn)
	ThaiUI.stroke(minBtn, Color.GoldDim, 1, 0.4)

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
	Size = UDim2.new(1, 0, 1, -142),
	BackgroundTransparency = 1,
	ZIndex = 3,
}, panel)

local perfBar = make("Frame", {
	Name = "PerfBar",
	Position = UDim2.new(0, 14, 1, -52),
	Size = UDim2.new(1, -28, 0, 26),
	BackgroundTransparency = 1,
	ZIndex = 3,
}, panel)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, perfBar)

local curFpsCap = (tonumber(PERF_CFG.FPS_CAP) == 30 or tonumber(PERF_CFG.FPS_CAP) == 15) and tonumber(PERF_CFG.FPS_CAP) or 60
local render3dOn = true
local lowFxApplied = (PERF_CFG.LOW_FX == true)
local ultraAfkOn = false

local function applyFpsCap(n)
	curFpsCap = n
	PERF_CFG.FPS_CAP = n
	pcall(function()
		local fn = setfpscap
		if type(fn) == "function" then
			fn(n)
		end
	end)
end
local function applyLowFx()
	lowFxApplied = true
	PERF_CFG.LOW_FX = true
	pcall(function()
		local lighting = game:GetService("Lighting")
		lighting.GlobalShadows = false
		lighting.EnvironmentDiffuseScale = 0
		lighting.EnvironmentSpecularScale = 0
		for _, eff in ipairs(lighting:GetChildren()) do
			if eff:IsA("PostEffect") then
				eff.Enabled = false
			end
		end
	end)
	pcall(function()
		local terrain = workspace:FindFirstChildOfClass("Terrain")
		if terrain then
			terrain.WaterWaveSize = 0
			terrain.WaterWaveSpeed = 0
			terrain.WaterReflectance = 0
		end
	end)
	pcall(function()
		settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
	end)
	for _, inst in ipairs(workspace:GetDescendants()) do
		if inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam")
			or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles")
			or inst:IsA("PointLight") or inst:IsA("SpotLight") or inst:IsA("SurfaceLight") then
			inst.Enabled = false
		end
	end
end
local function setMuted(muted)
	pcall(function()
		local gs = UserSettings():GetService("UserGameSettings")
		if muted then
			if prevMasterVolume == nil then
				prevMasterVolume = gs.MasterVolume
			end
			gs.MasterVolume = 0
		else
			if prevMasterVolume ~= nil then
				gs.MasterVolume = prevMasterVolume
				prevMasterVolume = nil
			end
		end
	end)
end

local fpsBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.25, -3, 1, 0),
	BackgroundColor3 = Color.Wood,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "⚡ FPS: 60",
	TextSize = 10,
	TextColor3 = Color.GoldPale,
	ZIndex = 4,
}, perfBar)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fpsBtn)
ThaiUI.stroke(fpsBtn, Color.WoodLine, 1, 0.35)

local renderBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.25, -3, 1, 0),
	BackgroundColor3 = Color.Jade,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "3D: เปิด",
	TextSize = 10,
	TextColor3 = Color.Ivory,
	ZIndex = 4,
}, perfBar)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, renderBtn)

local fxBtn = make("TextButton", {
	LayoutOrder = 3,
	Size = UDim2.new(0.24, -3, 1, 0),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "ลดFX",
	TextSize = 10,
	TextColor3 = Color.Ivory,
	ZIndex = 4,
}, perfBar)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fxBtn)

local afkBtn = make("TextButton", {
	LayoutOrder = 4,
	Size = UDim2.new(0.26, -3, 1, 0),
	BackgroundColor3 = Color.Indigo,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "AFK 1คลิก",
	TextSize = 10,
	TextColor3 = Color.Ivory,
	ZIndex = 4,
}, perfBar)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, afkBtn)

local function refreshPerfButtons()
	fpsBtn.Text = "⚡ FPS: " .. tostring(curFpsCap)
	fpsBtn.BackgroundColor3 = (curFpsCap == 60) and Color.Wood or ((curFpsCap == 30) and Color.Indigo or Color.GoldDim)
	renderBtn.BackgroundColor3 = render3dOn and Color.Jade or Color.Oxblood
	renderBtn.Text = render3dOn and "3D: เปิด" or "3D: ปิด"
	fxBtn.BackgroundColor3 = lowFxApplied and Color.Jade or Color.WoodLight
	fxBtn.Text = lowFxApplied and "ลดFX ✓" or "ลดFX"
	afkBtn.BackgroundColor3 = ultraAfkOn and Color.GoldDim or Color.Indigo
	afkBtn.Text = ultraAfkOn and "AFK: เปิด ✓" or "AFK 1คลิก"
end

local function toggle3DRender()
	render3dOn = not render3dOn
	pcall(function()
		RunService:Set3dRenderingEnabled(render3dOn)
	end)
	if render3dOn and ultraAfkOn then
		ultraAfkOn = false
	end
	refreshPerfButtons()
end

local function toggleUltraAfk()
	ultraAfkOn = not ultraAfkOn
	if ultraAfkOn then
		applyLowFx()
		applyFpsCap(15)
		render3dOn = false
		pcall(function()
			RunService:Set3dRenderingEnabled(false)
		end)
		setMuted(true)
	else
		render3dOn = true
		pcall(function()
			RunService:Set3dRenderingEnabled(true)
		end)
		applyFpsCap(60)
		setMuted(false)
	end
	refreshPerfButtons()
	saveConfigNow()
end

-- Apply saved per-account FPS/LowFX automatically on startup (3D stays safely ON until toggled)
if curFpsCap ~= 60 then
	applyFpsCap(curFpsCap)
end
if lowFxApplied then
	task.defer(applyLowFx)
end
refreshPerfButtons()

table.insert(connections, fpsBtn.Activated:Connect(function()
	local nextCap = (curFpsCap == 60) and 30 or ((curFpsCap == 30) and 15 or 60)
	applyFpsCap(nextCap)
	refreshPerfButtons()
	saveConfigNow()
end))
table.insert(connections, renderBtn.Activated:Connect(toggle3DRender))
table.insert(connections, fxBtn.Activated:Connect(function()
	applyLowFx()
	refreshPerfButtons()
	saveConfigNow()
end))
table.insert(connections, afkBtn.Activated:Connect(toggleUltraAfk))
table.insert(connections, UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed or UserInputService:GetFocusedTextBox() then
		return
	end
	if input.KeyCode == Enum.KeyCode.F7 then
		toggle3DRender()
	end
end))

make("TextLabel", {
	Position = UDim2.new(0, 0, 1, -22),
	Size = UDim2.new(1, 0, 0, 18),
	BackgroundTransparency = 1,
	FontFace = ThaiUI.Font.Body,
	Text = "เปิดจากเมนู ☰ → หน้าถัดไป · F6 เปิด/ปิดเมนู · F7 เปิด/ปิดภาพ 3D",
	TextSize = 10,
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
		TextSize = 10,
		TextColor3 = Color.Ivory,
		ZIndex = 4,
	}, tabBar)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
	local st = ThaiUI.stroke(btn, Color.Gold, 1, 1)
	local dot = make("Frame", {
		Name = "ActiveDot",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -2, 0, 2),
		Size = UDim2.fromOffset(6, 6),
		BackgroundColor3 = Color.JadeBright,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
	}, btn)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)

	local page = make("ScrollingFrame", {
		Name = "Page_" .. id,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = Color.Gold,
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

	tabs[id] = { btn = btn, stroke = st, page = page, dot = dot }
	return page
end

local autoPage = createTab("auto", 1, "🍚กิน", 7)
local espPage = createTab("esp", 2, "💎แร่", 7)
local horsePage = createTab("horse", 3, "🐎ม้า", 7)
local minerPage = createTab("miner", 4, "⛏️ขุด", 7)
local cultPage = createTab("cult", 5, "🥋ฝึก", 7)
local fishPage = createTab("fish", 6, "🎣ปลา", 7)
local radarPage = createTab("radar", 7, "📡บอส", 7)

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

	local titleLbl = make("TextLabel", {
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

	return { titleLabel = titleLbl, valueLabel = val, fill = fill }
end

local hungerCard = makeStatCard(1, "ข้าว (ช่อง 1)", Color.Ember)
local thirstCard = makeStatCard(2, "น้ำ (ช่อง 2)", Color.IndigoBright)

local weatherCard = make("Frame", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 34),
	BackgroundColor3 = Color.Wood,
	BorderSizePixel = 0,
}, autoPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, weatherCard)
ThaiUI.stroke(weatherCard, Color.WoodLine, 1, 0.25)

local weatherLbl = make("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(10, 0),
	Size = UDim2.new(1, -20, 1, 0),
	FontFace = ThaiUI.Font.BodyBold,
	Text = "🌡 50 · ปกติ · 👒✗ 🧣✗ · เย็น:0 อุ่น:0",
	TextSize = 11,
	TextColor3 = Color.IvoryDim,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, weatherCard)

local toggleAutoBtn = make("TextButton", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 36),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 15,
	TextColor3 = Color.Ivory,
}, autoPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleAutoBtn)
local autoStroke = ThaiUI.stroke(toggleAutoBtn, Color.Gold, 1.2, 0.35)

local weatherRow = make("Frame", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
}, autoPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, weatherRow)

local weatherFoodBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.37, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, weatherRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, weatherFoodBtn)

local weatherWearBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.37, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, weatherRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, weatherWearBtn)

local equipNowBtn = make("TextButton", {
	LayoutOrder = 3,
	Size = UDim2.new(0.26, -2, 1, 0),
	BackgroundColor3 = Color.GoldDim,
	BorderSizePixel = 0,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "ใส่หมวก+ผ้า",
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, weatherRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, equipNowBtn)

local medBtn = make("TextButton", {
	LayoutOrder = 5,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "🧘 โหมดสมาธิ (ลุกกิน+นั่งต่อ): ปิด",
	TextSize = 11,
	TextColor3 = Color.Ivory,
}, autoPage)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, medBtn)
ThaiUI.stroke(medBtn, Color.GoldDim, 1, 0.35)

makeStepperRow(autoPage, 6, "กินข้าวเมื่อต่ำกว่า", "%", 5, 95, 5,
	function() return AUTO_CFG.HUNGER_THRESHOLD end,
	function(v) AUTO_CFG.HUNGER_THRESHOLD = v end,
	AutoConsume.evaluateAndConsume
)
makeStepperRow(autoPage, 7, "กินน้ำเมื่อต่ำกว่า", "%", 5, 95, 5,
	function() return AUTO_CFG.THIRST_THRESHOLD end,
	function(v) AUTO_CFG.THIRST_THRESHOLD = v end,
	AutoConsume.evaluateAndConsume
)
makeStepperRow(autoPage, 8, "กินแก้ร้อนเมื่อ ≥", "°", 60, 95, 5,
	function() return AUTO_CFG.TEMP_HOT_THRESHOLD end,
	function(v) AUTO_CFG.TEMP_HOT_THRESHOLD = v end,
	AutoConsume.evaluateAndConsume
)
makeStepperRow(autoPage, 9, "กินแก้หนาวเมื่อ ≤", "°", 5, 40, 5,
	function() return AUTO_CFG.TEMP_COLD_THRESHOLD end,
	function(v) AUTO_CFG.TEMP_COLD_THRESHOLD = v end,
	AutoConsume.evaluateAndConsume
)

local slotRow = make("Frame", {
	LayoutOrder = 10,
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundTransparency = 1,
}, autoPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, slotRow)

local function makeSlotPicker(order, labelText, getSlot, setSlot, statKey)
	local box = make("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(0.5, -3, 1, 0),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, slotRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, box)
	ThaiUI.stroke(box, Color.WoodLine, 1, 0.35)

	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -82, 1, 0),
		FontFace = ThaiUI.Font.Body,
		Text = labelText,
		TextSize = 11,
		TextColor3 = Color.Ivory,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, box)

	local minus = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -54, 0.5, 0),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "-",
		TextSize = 13,
		TextColor3 = Color.GoldPale,
	}, box)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, minus)

	local valLbl = make("TextLabel", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -28, 0.5, 0),
		Size = UDim2.fromOffset(24, 22),
		BackgroundTransparency = 1,
		FontFace = ThaiUI.Font.Number,
		Text = tostring(getSlot()),
		TextSize = 12,
		TextColor3 = Color.GoldBright,
	}, box)

	local plus = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -4, 0.5, 0),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "+",
		TextSize = 13,
		TextColor3 = Color.GoldPale,
	}, box)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, plus)

	local function step(delta)
		local nxt = math.clamp(getSlot() + delta, 1, 5)
		setSlot(nxt)
		local st = AutoConsume.statState[statKey]
		if st then
			st.failedAttempts = 0
			st.lastAttemptPct = nil
			st.backoffUntil = 0
		end
		if refreshUI then
			refreshUI()
		end
	end
	table.insert(connections, minus.Activated:Connect(function() step(-1) end))
	table.insert(connections, plus.Activated:Connect(function() step(1) end))
	return valLbl
end

local foodSlotValLbl = makeSlotPicker(1, "ช่องข้าว", function() return AUTO_CFG.FOOD_SLOT end, function(v) AUTO_CFG.FOOD_SLOT = v end, "Hunger")
local waterSlotValLbl = makeSlotPicker(2, "ช่องน้ำ", function() return AUTO_CFG.WATER_SLOT end, function(v) AUTO_CFG.WATER_SLOT = v end, "Thirst")

local testRow = make("Frame", {
	LayoutOrder = 11,
	Size = UDim2.new(1, 0, 0, 30),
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
	LayoutOrder = 12,
	Size = UDim2.new(1, 0, 0, 26),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "ปรับช่องข้าว/น้ำด้านบนได้ (1–5) · น้ำแข็งไส/น้ำขิง/หมวก/ผ้าไว้ในกระเป๋าได้เลย",
	TextSize = 10,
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

local minerRoadRow = make("Frame", {
	LayoutOrder = 7,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
}, minerPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, minerRoadRow)

local minerRoadmapBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.56, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, minerRoadRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, minerRoadmapBtn)

local minerRetModeBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.44, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, minerRoadRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, minerRetModeBtn)

make("TextLabel", {
	LayoutOrder = 8,
	Size = UDim2.new(1, 0, 0, 40),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "กันแย่งแร่ 3 จอ + หลบจระเข้/เสือ/งู เปิดอยู่ตลอด\nRoadmap: เกวียน 30k→ผาแดง · ไม่ขายเหล็กไหล/แก้วมณี · เป้า Lv.10+3",
	TextSize = 10,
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
	Size = UDim2.new(0.26, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, fishActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fishAutoSellBtn)

local fishFastSellBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.25, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, fishActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fishFastSellBtn)

local fishRestockBtn = make("TextButton", {
	LayoutOrder = 3,
	Size = UDim2.new(0.26, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, fishActRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fishRestockBtn)

local fishSellNowBtn = make("TextButton", {
	LayoutOrder = 4,
	Size = UDim2.new(0.23, -1, 1, 0),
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

local fishAutoResumeBtn = make("TextButton", {
	LayoutOrder = 7,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundColor3 = Color.WoodLight,
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	Text = "🚀 เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub: ปิด",
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, fishPage)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, fishAutoResumeBtn)
ThaiUI.stroke(fishAutoResumeBtn, Color.GoldDim, 1, 0.35)

make("TextLabel", {
	LayoutOrder = 8,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "จุดตก/จุดขายบันทึกถาวรแยกตามไอดี · เปิดด้านบนเพื่อให้เริ่มตกเองทุกครั้งที่รัน Hub",
	TextSize = 10,
	TextColor3 = Color.IvoryDim,
}, fishPage)

-- Tab 7 UI: SpecialRadar
local toggleRadarBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 36),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.Heading,
	TextSize = 14,
	TextColor3 = Color.Ivory,
}, radarPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleRadarBtn)
local radarStroke = ThaiUI.stroke(toggleRadarBtn, Color.Gold, 1.2, 0.35)

local radarOptRow = make("Frame", {
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 28),
	BackgroundTransparency = 1,
}, radarPage)
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 4),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, radarOptRow)

local radarPinBtn = make("TextButton", {
	LayoutOrder = 1,
	Size = UDim2.new(0.34, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, radarOptRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, radarPinBtn)

local radarWorldBtn = make("TextButton", {
	LayoutOrder = 2,
	Size = UDim2.new(0.33, -3, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, radarOptRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, radarWorldBtn)

local radarNotifyBtn = make("TextButton", {
	LayoutOrder = 3,
	Size = UDim2.new(0.33, -2, 1, 0),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	FontFace = ThaiUI.Font.BodyBold,
	TextSize = 10,
	TextColor3 = Color.Ivory,
}, radarOptRow)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, radarNotifyBtn)

local radarListFrame = make("ScrollingFrame", {
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 260),
	BackgroundColor3 = Color.WoodBlack,
	BackgroundTransparency = 0.25,
	BorderSizePixel = 0,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 3,
	ScrollBarImageColor3 = Color.Gold,
}, radarPage)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, radarListFrame)
make("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, radarListFrame)
make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }, radarListFrame)

for idx, def in ipairs(SpecialRadar.ENTITY_DEFS) do
	local row = make("Frame", {
		LayoutOrder = idx,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, radarListFrame)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, row)
	ThaiUI.stroke(row, def.color, 1, 0.55)
	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(0.46, 0, 1, 0),
		FontFace = ThaiUI.Font.BodyBold,
		Text = def.icon .. " " .. def.name,
		TextSize = 11,
		TextColor3 = def.color,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, row)
	local sLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0.46, 0, 0, 0),
		Size = UDim2.new(0.54, -8, 1, 0),
		FontFace = ThaiUI.Font.Body,
		Text = "ยังไม่พบ",
		TextSize = 10,
		TextColor3 = Color.IvoryDim,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, row)
	SpecialRadar.rowLabels[def.key] = sLbl
end

make("TextLabel", {
	LayoutOrder = 4,
	Size = UDim2.new(1, 0, 0, 26),
	BackgroundTransparency = 1,
	TextWrapped = true,
	FontFace = ThaiUI.Font.Body,
	Text = "ปักหมุดอัตโนมัติทั้ง Minimap และแผนที่ใหญ่ (M) เมื่อตัวพิเศษเกิด",
	TextSize = 10,
	TextColor3 = Color.IvoryDim,
}, radarPage)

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
	local temp = AutoConsume.readBodyTemp()
	local tempInt = math.floor(temp + 0.5)
	local hatTag = AutoConsume.isWearing("head", "straw_hat") and "✓" or "✗"
	local blkTag = AutoConsume.isWearing("body", "blanket") and "✓" or "✗"
	local coolCnt = AutoConsume.countBagItems(COOLER_ITEMS)
	local warmCnt = AutoConsume.countBagItems(WARMER_ITEMS)

	hungerCard.titleLabel.Text = string.format("ข้าว (ช่อง %d)", AUTO_CFG.FOOD_SLOT)
	thirstCard.titleLabel.Text = string.format("น้ำ (ช่อง %d)", AUTO_CFG.WATER_SLOT)
	foodSlotValLbl.Text = tostring(AUTO_CFG.FOOD_SLOT)
	waterSlotValLbl.Text = tostring(AUTO_CFG.WATER_SLOT)
	testFoodBtn.Text = string.format("ลองกิน (ช่อง %d)", AUTO_CFG.FOOD_SLOT)
	testWaterBtn.Text = string.format("ลองดื่ม (ช่อง %d)", AUTO_CFG.WATER_SLOT)

	hungerCard.valueLabel.Text = math.floor(h + 0.5) .. "%"
	hungerCard.fill.Size = UDim2.fromScale(h / 100, 1)
	thirstCard.valueLabel.Text = math.floor(t + 0.5) .. "%"
	thirstCard.fill.Size = UDim2.fromScale(t / 100, 1)

	local medTag = AutoConsume.isMeditating() and " · 🧘สมาธิ" or ""
	weatherLbl.Text = string.format("🌡 %d · %s · 👒%s 🧣%s · เย็น:%d อุ่น:%d%s", tempInt, AutoConsume.readDayTypeLabel(), hatTag, blkTag, coolCnt, warmCnt, medTag)
	if temp >= AUTO_CFG.TEMP_HOT_THRESHOLD then
		weatherLbl.TextColor3 = Color.Ember
	elseif temp <= AUTO_CFG.TEMP_COLD_THRESHOLD then
		weatherLbl.TextColor3 = Color.IndigoBright
	else
		weatherLbl.TextColor3 = Color.IvoryDim
	end

	if AUTO_CFG.ENABLED then
		toggleAutoBtn.BackgroundColor3 = Color.Jade
		autoStroke.Color = Color.JadeBright
		toggleAutoBtn.Text = "● ออโต้กิน: เปิดใช้งาน"
	else
		toggleAutoBtn.BackgroundColor3 = Color.Oxblood
		autoStroke.Color = Color.OxbloodBright
		toggleAutoBtn.Text = "○ ออโต้กิน: ปิดอยู่"
	end

	weatherFoodBtn.BackgroundColor3 = AUTO_CFG.AUTO_WEATHER_FOOD and Color.Indigo or Color.WoodLight
	weatherFoodBtn.Text = AUTO_CFG.AUTO_WEATHER_FOOD and "แก้ร้อน/หนาว: เปิด" or "แก้ร้อน/หนาว: ปิด"
	weatherWearBtn.BackgroundColor3 = AUTO_CFG.AUTO_WEATHER_WEAR and Color.Jade or Color.WoodLight
	weatherWearBtn.Text = AUTO_CFG.AUTO_WEATHER_WEAR and "ออโต้หมวก+ผ้า: เปิด" or "ออโต้หมวก+ผ้า: ปิด"
	if AutoConsume.meditateCycleActive then
		medBtn.BackgroundColor3 = Color.GoldDim
		medBtn.Text = "🧘 โหมดสมาธิ: กำลังลุกกินข้าว/น้ำ..."
	elseif AUTO_CFG.AUTO_MEDITATE_EAT then
		medBtn.BackgroundColor3 = Color.Indigo
		medBtn.Text = "🧘 โหมดสมาธิ (ลุกกิน+นั่งต่อ): เปิด"
	else
		medBtn.BackgroundColor3 = Color.WoodLight
		medBtn.Text = "🧘 โหมดสมาธิ (ลุกกิน+นั่งต่อ): ปิด"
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
	minerRoadmapBtn.BackgroundColor3 = MINER_CFG.ROADMAP_ENABLED and Color.Jade or Color.WoodLight
	minerRoadmapBtn.Text = MINER_CFG.ROADMAP_ENABLED and "🚀 Roadmap Lv.10+3: เปิด" or "🚀 Roadmap Lv.10+3: ปิด"
	minerRetModeBtn.BackgroundColor3 = (MINER_CFG.RETURN_MODE == "respawn") and Color.Oxblood or Color.Indigo
	minerRetModeBtn.Text = (MINER_CFG.RETURN_MODE == "respawn") and "กลับเมือง: Respawn ⚡" or "กลับเมือง: เกวียน"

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
	fishAutoSellBtn.Text = FISH_CFG.AUTO_SELL and "เต็ม→ขาย: ✓" or "เต็ม→ขาย: ✗"
	fishFastSellBtn.BackgroundColor3 = FISH_CFG.FAST_SELL and Color.Jade or Color.WoodLight
	fishFastSellBtn.Text = FISH_CFG.FAST_SELL and "ขายทันที ⚡" or "กด UI จริง"
	fishRestockBtn.BackgroundColor3 = FISH_CFG.AUTO_RESTOCK and Color.GoldDim or Color.WoodLight
	fishRestockBtn.Text = FISH_CFG.AUTO_RESTOCK and "เติมเสบียง: ✓" or "เติมเสบียง: ✗"
	fishAutoResumeBtn.BackgroundColor3 = FISH_CFG.AUTO_RESUME and Color.Indigo or Color.WoodLight
	fishAutoResumeBtn.Text = FISH_CFG.AUTO_RESUME and "🚀 เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub: เปิด" or "🚀 เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub: ปิด"

	local radarActiveCnt = 0
	for _, def in ipairs(SpecialRadar.ENTITY_DEFS) do
		local entry = SpecialRadar.active[def.key]
		local lbl = SpecialRadar.rowLabels[def.key]
		if entry then
			radarActiveCnt += 1
			if lbl then
				lbl.Text = string.format("● %s (%s)", entry.zone, SpecialRadar.formatDistance(entry.pos))
				lbl.TextColor3 = Color.JadeBright
			end
		elseif lbl then
			lbl.Text = "ยังไม่พบ"
			lbl.TextColor3 = Color.IvoryDim
		end
	end
	if RADAR_CFG.ENABLED then
		toggleRadarBtn.BackgroundColor3 = Color.Jade
		radarStroke.Color = Color.JadeBright
		toggleRadarBtn.Text = string.format("● เรดาร์บอส/พระ: เปิด (พบ %d)", radarActiveCnt)
	else
		toggleRadarBtn.BackgroundColor3 = Color.Oxblood
		radarStroke.Color = Color.OxbloodBright
		toggleRadarBtn.Text = "○ เรดาร์บอส/พระ: ปิดอยู่"
	end
	radarPinBtn.BackgroundColor3 = RADAR_CFG.MAP_PINS and Color.Indigo or Color.WoodLight
	radarPinBtn.Text = RADAR_CFG.MAP_PINS and "หมุดแผนที่: เปิด" or "หมุดแผนที่: ปิด"
	radarWorldBtn.BackgroundColor3 = RADAR_CFG.WORLD_MARKERS and Color.Indigo or Color.WoodLight
	radarWorldBtn.Text = RADAR_CFG.WORLD_MARKERS and "ป้าย 3D: เปิด" or "ป้าย 3D: ปิด"
	radarNotifyBtn.BackgroundColor3 = RADAR_CFG.NOTIFY and Color.GoldDim or Color.WoodLight
	radarNotifyBtn.Text = RADAR_CFG.NOTIFY and "แจ้งเตือน: เปิด" or "แจ้งเตือน: ปิด"

	local tabStates = {
		auto = AUTO_CFG.ENABLED,
		esp = ESP_CFG.ENABLED,
		horse = HORSE_CFG.ENABLED,
		miner = MINER_CFG.ENABLED,
		cult = CULT_CFG.ENABLED,
		fish = FISH_CFG.ENABLED,
		radar = RADAR_CFG.ENABLED,
	}
	for tid, t in pairs(tabs) do
		if t.dot then
			t.dot.Visible = (tabStates[tid] == true)
		end
	end

	local activeCount = (AUTO_CFG.ENABLED and 1 or 0)
		+ (ESP_CFG.ENABLED and 1 or 0)
		+ (HORSE_CFG.ENABLED and 1 or 0)
		+ (MINER_CFG.ENABLED and 1 or 0)
		+ (CULT_CFG.ENABLED and 1 or 0)
		+ (FISH_CFG.ENABLED and 1 or 0)
		+ (RADAR_CFG.ENABLED and 1 or 0)
	tileBadge.Visible = activeCount > 0
	tileBadge.Text = activeCount .. " ON"
	local pillTemp = math.floor(AutoConsume.readBodyTemp() + 0.5)
	local pillH = math.floor(AutoConsume.readPercent("Hunger") + 0.5)
	local pillT = math.floor(AutoConsume.readPercent("Thirst") + 0.5)
	miniPill.Text = string.format("● %d ON · 🌡%d · ข้าว%d%% น้ำ%d%%", activeCount, pillTemp, pillH, pillT)
end

local function setPanelOpen(isOpen)
	if isOpen then
		miniPill.Visible = false
		panel.Visible = true
		backdrop.Visible = true
		panelScale.Scale = 0.94
		TweenService:Create(panelScale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		refreshUI()
	else
		panel.Visible = false
		backdrop.Visible = false
		saveConfigNow()
	end
end

local function makeDraggable(handle, target, onClickNoDrag)
	local dragging = false
	local moved = false
	local dragStart = Vector2.zero
	local startPos = UDim2.new()
	table.insert(connections, handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			moved = false
			dragStart = Vector2.new(input.Position.X, input.Position.Y)
			startPos = target.Position
		end
	end))
	table.insert(connections, UserInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStart
			if delta.Magnitude > 5 then
				moved = true
			end
			if moved then
				target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
			end
		end
	end))
	table.insert(connections, UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			if not moved and onClickNoDrag then
				onClickNoDrag()
			end
		end
	end))
end
makeDraggable(header, panel, nil)
makeDraggable(miniPill, miniPill, function()
	miniPill.Visible = false
	setPanelOpen(true)
end)
table.insert(connections, minBtn.Activated:Connect(function()
	setPanelOpen(false)
	miniPill.Visible = true
	refreshUI()
end))
closePanelFn = function()
	setPanelOpen(false)
end

local function closeMainMenu()
	local mmBackdrop = MainMenuGui:FindFirstChild("Backdrop")
	if mmBackdrop and mmBackdrop:IsA("GuiButton") then
		local okFire = pcall(function()
			local fn = firesignal
			if type(fn) == "function" then
				fn(mmBackdrop.Activated)
			else
				error("no firesignal")
			end
		end)
		if not okFire then
			pcall(function()
				VirtualInputManager:SendMouseButtonEvent(12, 12, 0, true, game, 1)
				task.wait(0.03)
				VirtualInputManager:SendMouseButtonEvent(12, 12, 0, false, game, 1)
			end)
		end
	end
end

table.insert(connections, menuTile.Activated:Connect(function()
	closeMainMenu()
	if MenuCommand then
		MenuCommand:Fire(MENU_KEY)
	else
		setPanelOpen(not panel.Visible)
	end
end))
if MenuCommand then
	table.insert(connections, MenuCommand.Event:Connect(function(cmd)
		if cmd == MENU_KEY then
			closeMainMenu()
			setPanelOpen(not panel.Visible)
		elseif cmd == "opened:menu" and panel.Visible then
			setPanelOpen(false)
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
table.insert(connections, weatherFoodBtn.Activated:Connect(function()
	AUTO_CFG.AUTO_WEATHER_FOOD = not AUTO_CFG.AUTO_WEATHER_FOOD
	AutoConsume.weatherBackoff.hot = 0
	AutoConsume.weatherBackoff.cold = 0
	if AUTO_CFG.AUTO_WEATHER_FOOD then
		AutoConsume.evaluateAndConsume()
	end
	refreshUI()
end))
table.insert(connections, weatherWearBtn.Activated:Connect(function()
	AUTO_CFG.AUTO_WEATHER_WEAR = not AUTO_CFG.AUTO_WEATHER_WEAR
	if AUTO_CFG.AUTO_WEATHER_WEAR then
		table.clear(AutoConsume.lastWearTry)
		task.spawn(function()
			AutoConsume.ensureWeatherWear(false)
		end)
	end
	refreshUI()
end))
table.insert(connections, equipNowBtn.Activated:Connect(function()
	task.spawn(function()
		AutoConsume.ensureWeatherWear(true)
		refreshUI()
	end)
end))
table.insert(connections, medBtn.Activated:Connect(function()
	AUTO_CFG.AUTO_MEDITATE_EAT = not AUTO_CFG.AUTO_MEDITATE_EAT
	if AUTO_CFG.AUTO_MEDITATE_EAT then
		AutoConsume.meditateRetryAfter = 0
		AutoConsume.statState.Hunger.backoffUntil = 0
		AutoConsume.statState.Thirst.backoffUntil = 0
		AutoConsume.weatherBackoff.hot = 0
		AutoConsume.weatherBackoff.cold = 0
		AutoConsume.evaluateAndConsume()
	end
	refreshUI()
end))
AutoConsume.onChangeCallback = refreshUI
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
table.insert(connections, minerRoadmapBtn.Activated:Connect(function()
	MINER_CFG.ROADMAP_ENABLED = not MINER_CFG.ROADMAP_ENABLED
	refreshUI()
end))
table.insert(connections, minerRetModeBtn.Activated:Connect(function()
	MINER_CFG.RETURN_MODE = (MINER_CFG.RETURN_MODE == "carriage") and "respawn" or "carriage"
	refreshUI()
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
		if not AutoFishing.hasBagSynced then
			pcall(function()
				BagAction:FireServer("ready")
			end)
		end
		setPanelOpen(false)
	end
	refreshUI()
end))
table.insert(connections, setFishSpotBtn.Activated:Connect(function()
	AutoFishing.setFishingSpotHere()
	saveConfigNow()
	refreshUI()
end))
table.insert(connections, setSellSpotBtn.Activated:Connect(function()
	AutoFishing.setSellSpotHere()
	saveConfigNow()
	refreshUI()
end))
table.insert(connections, fishAutoResumeBtn.Activated:Connect(function()
	FISH_CFG.AUTO_RESUME = not FISH_CFG.AUTO_RESUME
	if FISH_CFG.AUTO_RESUME and not AutoFishing.fishingSpot then
		AutoFishing.setStatus("เปิด Auto-Resume แล้ว (อย่าลืมกด Set จุดตกปลา)")
	elseif FISH_CFG.AUTO_RESUME then
		AutoFishing.setStatus("เปิด Auto-Resume แล้ว (เปิด Hub รอบหน้าจะเริ่มตกทันที)")
	end
	saveConfigNow()
	refreshUI()
end))
table.insert(connections, fishAutoSellBtn.Activated:Connect(function()
	FISH_CFG.AUTO_SELL = not FISH_CFG.AUTO_SELL
	refreshUI()
end))
table.insert(connections, fishFastSellBtn.Activated:Connect(function()
	FISH_CFG.FAST_SELL = not FISH_CFG.FAST_SELL
	refreshUI()
end))
table.insert(connections, fishRestockBtn.Activated:Connect(function()
	FISH_CFG.AUTO_RESTOCK = not FISH_CFG.AUTO_RESTOCK
	AutoFishing.lastRestockAt = 0
	refreshUI()
end))
table.insert(connections, fishSellNowBtn.Activated:Connect(function()
	task.spawn(AutoFishing.sellAllFishNow)
end))

-- SpecialRadar UI & remote listeners
table.insert(connections, toggleRadarBtn.Activated:Connect(function()
	RADAR_CFG.ENABLED = not RADAR_CFG.ENABLED
	if not RADAR_CFG.ENABLED then
		for _, pin in pairs(SpecialRadar.pins) do
			pin.Visible = false
		end
		for k, bb in pairs(SpecialRadar.worldBillboards) do
			bb:Destroy()
			SpecialRadar.worldBillboards[k] = nil
		end
	else
		SpecialRadar.scanOnce()
	end
	refreshUI()
end))
table.insert(connections, radarPinBtn.Activated:Connect(function()
	RADAR_CFG.MAP_PINS = not RADAR_CFG.MAP_PINS
	SpecialRadar.scanOnce()
end))
table.insert(connections, radarWorldBtn.Activated:Connect(function()
	RADAR_CFG.WORLD_MARKERS = not RADAR_CFG.WORLD_MARKERS
	SpecialRadar.scanOnce()
end))
table.insert(connections, radarNotifyBtn.Activated:Connect(function()
	RADAR_CFG.NOTIFY = not RADAR_CFG.NOTIFY
	refreshUI()
end))

do
	local wm = ReplicatedStorage:FindFirstChild("WanderingMonk")
	local wmEv = wm and wm:FindFirstChild("Remotes") and wm.Remotes:FindFirstChild("Event")
	if wmEv and wmEv:IsA("RemoteEvent") then
		table.insert(connections, wmEv.OnClientEvent:Connect(function(kind, payload)
			if not RADAR_CFG.ENABLED or type(payload) ~= "table" then return end
			if kind == "MonkFX" and typeof(payload.pos) == "Vector3" then
				SpecialRadar.reportSpawn("monk", payload.pos, SpecialRadar.nearestTownName(payload.pos), os.clock() + 660, true)
			elseif kind == "Notice" and type(payload.text) == "string" then
				if string.find(payload.text, "จากไป", 1, true) or string.find(payload.text, "ออกเดินทาง", 1, true) then
					SpecialRadar.clearEntity("monk")
				else
					local townName, townPos = SpecialRadar.matchTown(payload.text)
					if townName or string.find(payload.text, "ธุดงค์", 1, true) or string.find(payload.text, "หลวงพ่อ", 1, true) then
						SpecialRadar.reportSpawn("monk", townPos, townName or "สุ่มตามเมือง", os.clock() + 720, true)
					end
				end
			end
		end))
	end
	local gb = ReplicatedStorage:FindFirstChild("GarudaBoss")
	local gbEv = gb and gb:FindFirstChild("Remotes") and gb.Remotes:FindFirstChild("Event")
	if gbEv and gbEv:IsA("RemoteEvent") then
		table.insert(connections, gbEv.OnClientEvent:Connect(function(kind, payload)
			if not RADAR_CFG.ENABLED then return end
			if kind == "Appear" and type(payload) == "table" then
				local p = (typeof(payload.p) == "Vector3") and payload.p or nil
				local rem = math.max(60, (tonumber(payload.endsAt) or 0) - workspace:GetServerTimeNow())
				SpecialRadar.reportSpawn("garuda", p, p and SpecialRadar.nearestTownName(p) or "สุ่มทั่วแมพ", os.clock() + rem, true)
			elseif kind == "Defeat" or kind == "End" or kind == "Despawn" then
				SpecialRadar.clearEntity("garuda")
			end
		end))
	end
	local jr = ReplicatedStorage:FindFirstChild("Jaradee")
	local jrEv = jr and jr:FindFirstChild("Remotes") and jr.Remotes:FindFirstChild("Event")
	if jrEv and jrEv:IsA("RemoteEvent") then
		table.insert(connections, jrEv.OnClientEvent:Connect(function(_, sub, msg)
			if not RADAR_CFG.ENABLED then return end
			if sub == "spawn" then
				local def = SpecialRadar.DEF_BY_KEY["jaradee"]
				SpecialRadar.reportSpawn("jaradee", def.defaultPos, tostring(msg or "บ้านริมบึง"), os.clock() + def.defaultTTL, true)
			elseif sub == "dead" or sub == "despawn" or sub == "defeat" then
				SpecialRadar.clearEntity("jaradee")
			end
		end))
	end
	local pr = ReplicatedStorage:FindFirstChild("PretaBoss")
	local prEv = pr and pr:FindFirstChild("Remotes") and pr.Remotes:FindFirstChild("Event")
	if prEv and prEv:IsA("RemoteEvent") then
		table.insert(connections, prEv.OnClientEvent:Connect(function(kind, a2)
			if not RADAR_CFG.ENABLED then return end
			if kind == "Announce" and type(a2) == "string" then
				if string.find(a2, "ปราบ", 1, true) or string.find(a2, "หายไป", 1, true) or string.find(a2, "จากไป", 1, true) then
					SpecialRadar.clearEntity("preta")
				elseif string.find(a2, "ปรากฏ", 1, true) or string.find(a2, "โผล่", 1, true) or string.find(a2, "เปรต", 1, true) then
					local townName, townPos = SpecialRadar.matchTown(a2)
					SpecialRadar.reportSpawn("preta", townPos, townName or "กลางคืน 19-05 น.", os.clock() + 1200, true)
				end
			end
		end))
	end
	local tg = ReplicatedStorage:FindFirstChild("TigerSpiritBoss")
	local tgEv = tg and tg:FindFirstChild("Remotes") and tg.Remotes:FindFirstChild("Event")
	if tgEv and tgEv:IsA("RemoteEvent") then
		table.insert(connections, tgEv.OnClientEvent:Connect(function(kind, a2)
			if not RADAR_CFG.ENABLED then return end
			if kind == "Appeared" or kind == "BossSpawn" then
				local p = (typeof(a2) == "Vector3") and a2 or ((type(a2) == "table" and typeof(a2.pos) == "Vector3") and a2.pos or nil)
				SpecialRadar.reportSpawn("tiger", p, p and SpecialRadar.nearestTownName(p) or "แท่นบูชา", os.clock() + 1800, true)
			elseif kind == "Defeated" or kind == "Despawn" or kind == "BossEnd" then
				SpecialRadar.clearEntity("tiger")
			end
		end))
	end
	local bk = ReplicatedStorage:FindFirstChild("BoneKing")
	local bkEv = bk and bk:FindFirstChild("Remotes") and bk.Remotes:FindFirstChild("Event")
	if bkEv and bkEv:IsA("RemoteEvent") then
		table.insert(connections, bkEv.OnClientEvent:Connect(function(kind, sub)
			if not RADAR_CFG.ENABLED then return end
			if sub == "spawn" or kind == "Appear" then
				local def = SpecialRadar.DEF_BY_KEY["boneking"]
				SpecialRadar.reportSpawn("boneking", def.defaultPos, def.defaultZone, os.clock() + def.defaultTTL, true)
			elseif sub == "dead" or sub == "despawn" or kind == "End" then
				SpecialRadar.clearEntity("boneking")
			end
		end))
	end
	local ng = ReplicatedStorage:FindFirstChild("NagaBoss")
	local ngEv = ng and ng:FindFirstChild("Remotes") and ng.Remotes:FindFirstChild("Event")
	if ngEv and ngEv:IsA("RemoteEvent") then
		table.insert(connections, ngEv.OnClientEvent:Connect(function(kind, a2)
			if not RADAR_CFG.ENABLED then return end
			if kind == "Spawn" or kind == "Appear" or kind == "BossStart" then
				local p = (type(a2) == "table" and typeof(a2.pos) == "Vector3") and a2.pos or nil
				SpecialRadar.reportSpawn("naga", p, p and SpecialRadar.nearestTownName(p) or "จุดอัญเชิญ", os.clock() + 900, true)
			elseif kind == "End" or kind == "Defeat" or kind == "Despawn" then
				SpecialRadar.clearEntity("naga")
			end
		end))
	end
end
table.insert(connections, UserInputService.WindowFocusReleased:Connect(function()
	AutoFishing.mouseHeld = false
end))
table.insert(connections, BagSync.OnClientEvent:Connect(function(data)
	if type(data) ~= "table" then
		return
	end
	if type(data.hb0) == "number" and data.hb0 >= 1 then
		AutoFishing.bagHb0 = math.floor(data.hb0)
		AutoConsume.bagHb0 = math.floor(data.hb0)
	end
	if type(data.eq) == "table" then
		AutoConsume.eqState = data.eq
	end
	if type(data.cap) == "number" then
		AutoFishing.bagCap = math.max(1, math.floor(data.cap))
	end
	AutoFishing.bagOverflow = tonumber(data.overflow) or 0
	if type(data.bag) == "table" then
		AutoConsume.bagItems = data.bag
		AutoConsume.hasBagSynced = true
		if AUTO_CFG.AUTO_WEATHER_WEAR then
			task.spawn(function()
				AutoConsume.ensureWeatherWear(false)
			end)
		end
		local used, fishCount, fishValue = 0, 0, 0
		local limit = math.max(AutoFishing.bagCap, AutoFishing.bagHb0)
		for i = 1, limit do
			local slotItem = data.bag[i]
			if slotItem and slotItem ~= false then
				used += 1
				if type(slotItem) == "table" then
					local id = slotItem.id or slotItem.key
					local def = (type(id) == "string" and ItemDB.Items) and ItemDB.Items[id] or nil
					local isFish = (slotItem.kg ~= nil)
						or (def and def.fish == true)
						or (type(id) == "string" and FishDB.Fish and FishDB.Fish[id] ~= nil)
					if isFish then
						fishCount += 1
						fishValue += tonumber(slotItem.p) or 0
					end
				end
			end
		end
		AutoFishing.bagUsed = used
		AutoFishing.fishInBag = fishCount
		AutoFishing.fishTotalValue = fishValue
		AutoFishing.hasBagSynced = true
		AutoFishing.lastBagSyncAt = os.clock()
		refreshUI()
	end
end))
table.insert(connections, FishBuyerOpen.OnClientEvent:Connect(function(data)
	if type(data) == "table" then
		AutoFishing.lastBuyerData = data
		AutoFishing.lastBuyerAt = os.clock()
	end
end))
task.delay(1.5, function()
	if running and not AutoFishing.hasBagSynced then
		pcall(function()
			BagAction:FireServer("ready")
		end)
	end
end)

local function onStatChanged()
	refreshUI()
	AutoConsume.evaluateAndConsume()
end
table.insert(connections, LocalPlayer:GetAttributeChangedSignal("Hunger"):Connect(onStatChanged))
table.insert(connections, LocalPlayer:GetAttributeChangedSignal("Thirst"):Connect(onStatChanged))
table.insert(connections, LocalPlayer:GetAttributeChangedSignal("BodyTemp"):Connect(onStatChanged))
table.insert(connections, LocalPlayer.CharacterAdded:Connect(function()
	task.delay(2.0, function()
		if running and AUTO_CFG.AUTO_WEATHER_WEAR then
			table.clear(AutoConsume.lastWearTry)
			AutoConsume.ensureWeatherWear(false)
		end
	end)
end))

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
sendNotify("Suwana Hub v10.7", "โหลดเวอร์ชันล่าสุดเรียบร้อย")

-- Auto-resume saved fishing spot on Hub launch (per-UserId opt-in)
if FISH_CFG.AUTO_RESUME and AutoFishing.fishingSpot then
	task.delay(3.0, function()
		if running and FISH_CFG.AUTO_RESUME and not FISH_CFG.ENABLED and AutoFishing.fishingSpot then
			if not AutoFishing.hasBagSynced then
				pcall(function()
					BagAction:FireServer("ready")
				end)
				task.wait(0.8)
			end
			FISH_CFG.ENABLED = true
			AutoFishing.statusText = "เริ่มตกปลาอัตโนมัติจากจุดที่บันทึกไว้..."
			sendNotify("🎣 Auto-Resume", "เริ่มเดินไปจุดตกปลาที่บันทึกไว้แล้ว")
			refreshUI()
		end
	end)
end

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
		local ok, err = pcall(AutoFishing.stepLoop)
		if not ok then
			AutoFishing.selling = false
			AutoFishing.setMouseHeld(false)
			AutoFishing.setStatus("รีเซ็ตลูปตกปลา: " .. tostring(err):sub(1, 36))
			task.wait(1.0)
		end
	end
end))

table.insert(threads, task.spawn(function()
	SpecialRadar.scanOnce()
	while running do
		task.wait(RADAR_CFG.POLL_INTERVAL)
		if running and RADAR_CFG.ENABLED then
			SpecialRadar.scanOnce()
		end
	end
end))
