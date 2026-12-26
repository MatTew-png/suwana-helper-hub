--!strict
--[[
	AutoFishing Module v7.6 (Clean Client Protocol + สมการจริง FishingClient + AutoRestock)
	- Direct readout of PlayerGui.FishingGui.Reel.Track.Zone & Fish via exact Scale coords
	- Closed-form stopping-distance controller matched 1:1 to FishingClient.stepReel (~2.7 toggles/s, calm human-pro cadence)
	- Prompt-first FishBuyer quote before SellAll (exact server count/total w/ boost pct) + re-entrancy lock & bagSync wait
	- AutoRestock from nearest Grocery NPC ("พ่อค้าร้านชำ"): straw_hat + blanket (once), rice, water, shaved_ice, ginger_tea
	- Zero direct Fishing.Remotes.Action("Cast"/"Hook") injections & zero eager BagAction("ready") spam
	- Respects CastCooldown (1.5-2.2s), natural bite reaction (0.22-0.42s), and FishBuyer MaxDistance (<= 6 studs)
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local AutoFishing = {}
AutoFishing.__index = AutoFishing

export type Config = {
	ENABLED: boolean,
	ROD_SLOT: number,           -- ช่อง Hotbar ที่ใส่เบ็ด (เช่น ช่อง 3 สำหรับเบ็ดพญานาค)
	CAST_POWER: number,         -- แรงเหวี่ยงเบ็ด 20-100 (%)
	AUTO_SELL: boolean,         -- ขายปลาอัตโนมัติเมื่อกระเป๋าเต็ม
	FAST_SELL: boolean,         -- ขายทันทีผ่าน Trade Remote เมื่อเดินถึงหน้าร้าน (ไม่ต้องรอกด UI)
	AUTO_RESTOCK: boolean,      -- เติมเสบียงจากพ่อค้าร้านชำข้างๆ หลังขายปลาเสร็จ
	AUTO_RESUME: boolean,       -- เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub (ถ้าเคยตั้งจุดตกไว้แล้ว)
	SELL_RESERVE_SLOTS: number, -- เว้นช่องว่างกี่ช่องก่อนไปขาย (0 = เต็มเป๊ะ)
	WAIT_BITE_TIMEOUT: number,  -- รอปลากินนานสุดกี่วิแล้วค่อยเหวี่ยงใหม่
	REEL_TIMEOUT: number,       -- กันค้างในมินิเกม
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	ROD_SLOT = 3,
	CAST_POWER = 75,
	AUTO_SELL = true,
	FAST_SELL = true,
	AUTO_RESTOCK = true,
	AUTO_RESUME = false,
	SELL_RESERVE_SLOTS = 0,
	WAIT_BITE_TIMEOUT = 22,
	REEL_TIMEOUT = 46,
}

-- Slot-efficient restock plan: 2 permanent wearables + only 4 bag slots (leaves maximum space for fish!)
local RESTOCK_PLAN: { { id: string, label: string, price: number, minQty: number, targetQty: number, wearSlot: string? } } = {
	{ id = "straw_hat", label = "หมวกสาน", price = 150, minQty = 1, targetQty = 1, wearSlot = "head" },
	{ id = "blanket", label = "ผ้าห่ม", price = 250, minQty = 1, targetQty = 1, wearSlot = "body" },
	{ id = "sticky", label = "ข้าวเหนียวมะม่วง", price = 25, minQty = 5, targetQty = 20, wearSlot = nil },
	{ id = "water", label = "น้ำดื่ม", price = 8, minQty = 5, targetQty = 20, wearSlot = nil },
	{ id = "shaved_ice", label = "น้ำแข็งไส", price = 30, minQty = 4, targetQty = 12, wearSlot = nil },
	{ id = "ginger_tea", label = "น้ำขิงร้อน", price = 30, minQty = 4, targetQty = 12, wearSlot = nil },
}

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local obj = Instance.new(className)
	for k, v in pairs(props) do
		(obj :: any)[k] = v
	end
	if parent then
		obj.Parent = parent
	end
	return obj
end

local function randRange(minV: number, maxV: number): number
	return minV + math.random() * (maxV - minV)
end

local function smoothFace(hrp: BasePart, lookVec: Vector3, duration: number)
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

local function isEffectivelyVisible(obj: GuiObject): boolean
	local cur: Instance? = obj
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

function AutoFishing.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local thaiBag = ReplicatedStorage:WaitForChild("ThaiBag")
	local bagRemotes = thaiBag:WaitForChild("Remotes")
	local bagAction = bagRemotes:WaitForChild("Action") :: RemoteEvent
	local bagSync = bagRemotes:WaitForChild("Sync") :: RemoteEvent
	local itemDB = require(thaiBag:WaitForChild("ItemDB") :: ModuleScript) :: any
	local bagConfig = require(thaiBag:WaitForChild("BagConfig") :: ModuleScript) :: any

	local fishing = ReplicatedStorage:WaitForChild("Fishing")
	local fishingAnimator = require(fishing:WaitForChild("Animation"):WaitForChild("FishingAnimator") :: ModuleScript) :: any
	local fishDB = require(fishing:WaitForChild("FishDB") :: ModuleScript) :: any
	local rodDB = require(fishing:WaitForChild("RodDB") :: ModuleScript) :: any

	local fishBuyer = ReplicatedStorage:WaitForChild("FishBuyer")
	local buyerOpen = fishBuyer:WaitForChild("Open") :: RemoteEvent
	local buyerTrade = fishBuyer:WaitForChild("Trade") :: RemoteFunction
	local buyerConfig = require(fishBuyer:WaitForChild("BuyerConfig") :: ModuleScript) :: any

	local okBranches, shopBranches = pcall(function()
		return require(ReplicatedStorage:WaitForChild("ShopBranches", 5) :: ModuleScript)
	end)

	local groceryFolder = ReplicatedStorage:FindFirstChild("GrocerySalesman")
	local groceryBuy = groceryFolder and groceryFolder:FindFirstChild("Buy") :: RemoteFunction?
	local groceryCfg: any = { NpcName = "พ่อค้าร้านชำ", MaxDistance = 18 }
	pcall(function()
		if groceryFolder then
			local mod = groceryFolder:FindFirstChild("ShopConfig")
			if mod and mod:IsA("ModuleScript") then
				groceryCfg = require(mod)
			end
		end
	end)

	local self = setmetatable({
		config = cfg :: Config,
		bagAction = bagAction,
		bagSync = bagSync,
		itemDB = itemDB,
		bagConfig = bagConfig,
		bagHb0 = math.max(itemDB.Capacity or 20, (bagConfig.StorageSlots or bagConfig.MaxSlots or 60)) - (itemDB.HotbarSize or 5),
		bagItems = {} :: { [number]: any },
		eqState = {} :: { [string]: any },
		bridge = fishingAnimator.Bridge,
		fishDB = fishDB,
		rodDB = rodDB,
		buyerOpen = buyerOpen,
		buyerTrade = buyerTrade,
		buyerConfig = buyerConfig,
		groceryBuy = groceryBuy,
		groceryConfig = groceryCfg,
		shopBranches = if okBranches then shopBranches else nil,
		fishingSpot = nil :: CFrame?,
		fishingAimDir = nil :: Vector3?,
		sellSpot = nil :: CFrame?,
		bagUsed = 0,
		bagCap = tonumber(LocalPlayer:GetAttribute("BagSlots")) or (itemDB.Capacity or 20),
		bagOverflow = 0,
		fishInBag = 0,
		fishTotalValue = 0,
		hasBagSynced = false,
		lastBagSyncAt = 0,
		lastRestockAt = 0,
		selling = false,
		lastBuyerData = nil :: any,
		lastBuyerAt = 0,
		suppressBuyerUntil = 0,
		sellRetryAfter = 0,
		lastCloseBuyerAt = 0,
		mouseHeld = false,
		lastClickX = 320,
		lastClickY = 320,
		cursorX = 320,
		cursorY = 320,
		uiClickOffsetY = 0,
		statusText = "ปิดอยู่ (ตั้งจุดตกและจุดขายก่อน)",
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
		onRequestClosePanel = nil :: (() -> ())?,
		onConfigSave = nil :: (() -> ())?,
	}, AutoFishing)

	return self
end

function AutoFishing:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoFishing:getCharParts(): (Model?, Humanoid?, BasePart?)
	local char = LocalPlayer.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not hrp or hum.Health <= 0 then
		return nil, nil, nil
	end
	return char, hum, hrp
end

function AutoFishing:getEquippedRod(): Tool?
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

function AutoFishing:getRodAgility(): number
	local tool = self:getEquippedRod()
	local ok, agility = pcall(function()
		local stats = self.rodDB.Stats(tool or "FishingRod")
		local applied = self.rodDB.ApplyToReel({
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

function AutoFishing:getSafeClickPoint(): (number, number)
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

function AutoFishing:sendMouseState(isDown: boolean, moveCursorFirst: boolean?)
	if isDown then
		local bg = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
		if bg and bg.Enabled then
			return
		end
	end
	self.mouseHeld = isDown
	if isDown then
		local x, y = self:getSafeClickPoint()
		self.lastClickX = x
		self.lastClickY = y
	end

	local x = self.lastClickX
	local y = self.lastClickY

	local ok = pcall(function()
		if moveCursorFirst then
			VirtualInputManager:SendMouseMoveEvent(x, y, game)
		end
		VirtualInputManager:SendMouseButtonEvent(x, y, 0, isDown, game, 1)
	end)
	-- Only fall back to OS-level mouse1press/release when Roblox window is focused (never hijack clicks while Alt-Tabbed)
	if not ok and UserInputService.WindowFocused then
		pcall(function()
			local fn = if isDown then (getfenv() :: any).mouse1press else (getfenv() :: any).mouse1release
			if type(fn) == "function" then
				fn()
			end
		end)
	end
end

function AutoFishing:setMouseHeld(isDown: boolean)
	if self.mouseHeld == isDown then
		return
	end
	self:sendMouseState(isDown, false)
end

function AutoFishing:clickOnce()
	self:sendMouseState(true, true)
	task.wait(randRange(0.045, 0.065))
	self:sendMouseState(false, false)
end

function AutoFishing:clickGuiButton(btn: GuiObject, extraOffsetY: number?): boolean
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

	local sx, sy = self.cursorX, self.cursorY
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
	self.cursorX = tx
	self.cursorY = ty
	task.wait(randRange(0.04, 0.08))

	local okClick = pcall(function()
		VirtualInputManager:SendMouseButtonEvent(tx, ty, 0, true, game, 1)
		task.wait(randRange(0.05, 0.08))
		VirtualInputManager:SendMouseButtonEvent(tx, ty, 0, false, game, 1)
	end)
	return okClick
end

function AutoFishing:isHoldingRod(): boolean
	return self:getEquippedRod() ~= nil
end

function AutoFishing:ensureRodEquipped(): boolean
	if self:isHoldingRod() then
		return true
	end
	self.bagAction:FireServer("hot", self.config.ROD_SLOT)
	local t0 = os.clock()
	while (os.clock() - t0) < 1.2 do
		if self:isHoldingRod() then
			return true
		end
		task.wait(0.1)
	end
	return self:isHoldingRod()
end

function AutoFishing:isBagFull(): boolean
	if not self.config.AUTO_SELL then
		return false
	end
	if self.bagOverflow > 0 then
		return true
	end
	local cap = math.max(1, self.bagCap)
	return self.bagUsed >= math.max(1, cap - self.config.SELL_RESERVE_SLOTS)
end

function AutoFishing:setFishingSpotHere(): boolean
	local _, _, hrp = self:getCharParts()
	if not hrp then
		return false
	end
	self.fishingSpot = hrp.CFrame
	-- Save camera aim direction too because FishingClient.aimDir() casts along CurrentCamera.CFrame.LookVector!
	local cam = workspace.CurrentCamera
	local look = if cam then cam.CFrame.LookVector else hrp.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.05 then
		flat = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
	end
	self.fishingAimDir = if flat.Magnitude >= 0.05 then flat.Unit else Vector3.new(0, 0, -1)
	self:setStatus("บันทึกจุดตกปลา + ทิศเล็งน้ำลง config แล้ว")
	if self.onConfigSave then
		self.onConfigSave()
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
	return true
end

function AutoFishing:setSellSpotHere(): boolean
	local _, _, hrp = self:getCharParts()
	if not hrp then
		return false
	end
	self.sellSpot = hrp.CFrame
	self:setStatus("บันทึกจุดขายปลาลง config แล้ว")
	if self.onConfigSave then
		self.onConfigSave()
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
	return true
end

function AutoFishing:exportSpots(): { [string]: any }
	local function packCF(cf: CFrame?): { [string]: number }?
		if not cf then
			return nil
		end
		local p = cf.Position
		local lv = cf.LookVector
		return { x = p.X, y = p.Y, z = p.Z, lx = lv.X, ly = lv.Y, lz = lv.Z }
	end
	local function packV3(v: Vector3?): { [string]: number }?
		if not v then
			return nil
		end
		return { x = v.X, y = v.Y, z = v.Z }
	end
	return {
		fishingSpot = packCF(self.fishingSpot),
		fishingAimDir = packV3(self.fishingAimDir),
		sellSpot = packCF(self.sellSpot),
	}
end

function AutoFishing:importSpots(data: { [string]: any }?)
	if type(data) ~= "table" then
		return
	end
	local function unpackCF(t: any): CFrame?
		if type(t) ~= "table" then
			return nil
		end
		if type(t.x) ~= "number" or type(t.y) ~= "number" or type(t.z) ~= "number" then
			return nil
		end
		local pos = Vector3.new(t.x, t.y, t.z)
		local lv = Vector3.new(tonumber(t.lx) or 0, tonumber(t.ly) or 0, tonumber(t.lz) or -1)
		if lv.Magnitude < 0.05 then
			lv = Vector3.new(0, 0, -1)
		end
		return CFrame.lookAt(pos, pos + lv.Unit)
	end
	local function unpackV3(t: any): Vector3?
		if type(t) ~= "table" then
			return nil
		end
		if type(t.x) ~= "number" or type(t.y) ~= "number" or type(t.z) ~= "number" then
			return nil
		end
		local v = Vector3.new(t.x, t.y, t.z)
		return if v.Magnitude >= 0.05 then v.Unit else nil
	end
	local fs = unpackCF(data.fishingSpot)
	local ad = unpackV3(data.fishingAimDir)
	local ss = unpackCF(data.sellSpot)
	if fs then self.fishingSpot = fs end
	if ad then self.fishingAimDir = ad end
	if ss then self.sellSpot = ss end
	if self.fishingSpot then
		self:setStatus("โหลดจุดตกปลาที่บันทึกไว้แล้ว")
	end
end

function AutoFishing:alignCameraToWater(hrp: BasePart)
	local targetDir = self.fishingAimDir
	if not targetDir and self.fishingSpot then
		local lv = self.fishingSpot.LookVector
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

function AutoFishing:getSellDestination(): Vector3?
	if self.sellSpot then
		return self.sellSpot.Position
	end
	local _, _, hrp = self:getCharParts()
	if not hrp then
		return nil
	end
	local npc = workspace:FindFirstChild(self.buyerConfig.NpcName)
	local npcRoot = npc and npc:FindFirstChild("HumanoidRootPart") :: BasePart?
	if self.shopBranches and self.shopBranches.NearestRoot then
		local nearest = self.shopBranches.NearestRoot("FishBuyer", npcRoot, hrp.Position)
		if nearest then
			return nearest.Position
		end
	end
	return npcRoot and npcRoot.Position or nil
end

function AutoFishing:walkToPoint(targetPos: Vector3, arriveRadius: number, statusLabel: string): boolean
	local _, hum, hrp = self:getCharParts()
	if not hum or not hrp then
		return false
	end
	if (hrp.Position - targetPos).Magnitude <= arriveRadius then
		return true
	end

	self:setStatus(statusLabel)
	for attempt = 1, 2 do
		if not self.running then
			return false
		end
		_, hum, hrp = self:getCharParts()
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

		local waypoints: { PathWaypoint }? = if ok and path.Status == Enum.PathStatus.Success then path:GetWaypoints() else nil
		if not waypoints or #waypoints < 2 then
			hum:MoveTo(targetPos)
			local t0 = os.clock()
			local lastCheckAt = t0
			local lastPos = hrp.Position
			while self.running and (os.clock() - t0) < 8 do
				_, hum, hrp = self:getCharParts()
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
						local sideSign = if attempt == 1 then 4 else -4
						local side = hrp.CFrame.RightVector * sideSign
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
				if not self.running then
					return false
				end
				_, hum, hrp = self:getCharParts()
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
				while self.running and (os.clock() - wpStart) < 3.6 do
					_, hum, hrp = self:getCharParts()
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
							local sideSign = if (i % 2 == 0) then 3.5 else -3.5
							local side = hrp.CFrame.RightVector * sideSign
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

		_, hum, hrp = self:getCharParts()
		if hum and hrp and (hrp.Position - targetPos).Magnitude <= arriveRadius + 2.5 then
			hum:MoveTo(hrp.Position)
			return true
		end
	end

	_, hum, hrp = self:getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
		return (hrp.Position - targetPos).Magnitude <= arriveRadius + 3
	end
	return false
end

function AutoFishing:findNearestBuyerPrompt(origin: Vector3): ProximityPrompt?
	local bestPrompt: ProximityPrompt? = nil
	local bestDist = self.buyerConfig.MaxDistance + 8
	for _, inst in ipairs(workspace:GetDescendants()) do
		if inst:IsA("ProximityPrompt") and inst.Enabled then
			local parent = inst.Parent
			local pos: Vector3? = nil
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

function AutoFishing:triggerNearestBuyerPrompt(origin: Vector3, allowDirectFire: boolean): boolean
	local bestPrompt = self:findNearestBuyerPrompt(origin)
	if not bestPrompt then
		return false
	end

	if not allowDirectFire then
		local key = if bestPrompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown then bestPrompt.KeyboardKeyCode else Enum.KeyCode.E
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
		local fn = (getfenv() :: any).fireproximityprompt
		if type(fn) == "function" then
			fn(bestPrompt)
		else
			error("no fireproximityprompt")
		end
	end)
	if not okFire then
		local key = if bestPrompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown then bestPrompt.KeyboardKeyCode else Enum.KeyCode.E
		local holdTime = math.max(0.18, (bestPrompt.HoldDuration or 0) + 0.35)
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, key, false, game)
			task.wait(holdTime)
			VirtualInputManager:SendKeyEvent(false, key, false, game)
		end)
	end
	return true
end

function AutoFishing:findBuyerButton(buyerGui: ScreenGui, matcher: (TextButton) -> boolean): TextButton?
	for _, desc in ipairs(buyerGui:GetDescendants()) do
		if desc:IsA("TextButton") and isEffectivelyVisible(desc) and matcher(desc) then
			return desc
		end
	end
	return nil
end

function AutoFishing:findBuyerCloseButton(bg: ScreenGui): TextButton?
	-- 1) Text match (covers unicode variants)
	local byText = self:findBuyerButton(bg, function(b)
		local t = string.gsub(b.Text or "", "%s+", "")
		return t == "✕" or t == "×" or t == "X" or t == "x" or t == "✖"
	end)
	if byText then
		return byText
	end
	-- 2) Structural fallback: small square button in top-right corner of FishBuyerGui.Window
	local win = bg:FindFirstChild("Window")
	if win then
		local best: TextButton? = nil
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

function AutoFishing:closeBuyerGui(): boolean
	local bg = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
	if not bg or not bg.Enabled then
		return true
	end

	local function fireBtn(btn: GuiButton?)
		if not btn then
			return
		end
		pcall(function()
			local fs = (getfenv() :: any).firesignal
			if type(fs) == "function" then
				fs(btn.Activated)
			end
		end)
		if bg.Enabled then
			pcall(function()
				local gc = (getfenv() :: any).getconnections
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
			local thaiUI = require(mod) :: any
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
	local closeBtn = self:findBuyerCloseButton(bg)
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
		local insetY = if okInset and typeof(topLeft) == "Vector2" then topLeft.Y else 36
		for _, offY in ipairs({ 0, insetY }) do
			self:clickGuiButton(closeBtn, offY)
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
		local vp = if cam then cam.ViewportSize else Vector2.new(960, 540)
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
		self:setStatus("ปิดหน้าต่างขายไม่ลง (กด X 1 ครั้ง)")
	end
	return not bg.Enabled
end

function AutoFishing:waitForBagSyncAfterSell(prevSyncAt: number, prevFishCount: number)
	local wt = os.clock()
	while self.running and (os.clock() - wt) < 1.5 do
		if self.lastBagSyncAt > prevSyncAt or (self.hasBagSynced and self.fishInBag < prevFishCount) then
			return
		end
		task.wait(0.08)
	end
end

function AutoFishing:sellAllFishNow(): boolean
	if self.selling then
		return false
	end
	self.selling = true

	local function finish(ok: boolean): boolean
		self.selling = false
		return ok
	end

	self:setMouseHeld(false)
	if self.onRequestClosePanel then
		self.onRequestClosePanel()
	end
	local dest = self:getSellDestination()
	if not dest then
		self:setStatus("ยังไม่ได้ตั้งจุดขายปลา (และไม่พบ NPC)")
		task.wait(1)
		return finish(false)
	end

	local arrived = self:walkToPoint(dest, 5, "กระเป๋าเต็ม → เดินไปจุดขายปลา")
	if not arrived then
		self:setStatus("เดินไปจุดขายปลาไม่ถึง ลอง Set จุดขายใหม่")
		task.wait(1)
		return finish(false)
	end

	-- Verify actual distance to nearest FishBuyer NPC root is safely inside MaxDistance (14)
	local _, _, hrp = self:getCharParts()
	if not hrp then
		self:setStatus("ตัวละครไม่พร้อมขายปลา")
		return finish(false)
	end

	local npc = workspace:FindFirstChild(self.buyerConfig.NpcName)
	local npcRoot = npc and npc:FindFirstChild("HumanoidRootPart") :: BasePart?
	if self.shopBranches and self.shopBranches.NearestRoot then
		local nearest = self.shopBranches.NearestRoot("FishBuyer", npcRoot, hrp.Position)
		if nearest then
			npcRoot = nearest
		end
	end
	if npcRoot and (hrp.Position - npcRoot.Position).Magnitude > (self.buyerConfig.MaxDistance - 2) then
		self:walkToPoint(npcRoot.Position, 6, "ขยับเข้าใกล้ NPC รับซื้อปลา...")
		_, _, hrp = self:getCharParts()
		if not hrp then
			return finish(false)
		end
	end

	if self.sellSpot then
		smoothFace(hrp, self.sellSpot.LookVector, 0.22)
	end

	local prevSyncAt = self.lastBagSyncAt
	local prevFishCount = self.fishInBag

	-- Fast Sell mode (default): open FishBuyer prompt first to receive the exact server quote (handles pct/boosts cleanly),
	-- then invoke Trade("SellAll") with exact { count, total } and close the UI immediately.
	if self.config.FAST_SELL then
		local prevAt = self.lastBuyerAt
		self:setStatus("เปิดหน้าร้านรับซื้อปลา (ขอราคาจริง)...")
		for attempt = 1, 2 do
			if self.lastBuyerAt > prevAt then
				break
			end
			self:triggerNearestBuyerPrompt(hrp.Position, attempt == 2)
			local wt = os.clock()
			while (os.clock() - wt) < 2.2 and self.lastBuyerAt == prevAt do
				task.wait(0.05)
			end
		end

		local payload: { count: number, total: number }? = nil
		if self.lastBuyerAt > prevAt and self.lastBuyerData and type(self.lastBuyerData.fish) == "table" then
			if #self.lastBuyerData.fish == 0 then
				self:setStatus("ไม่มีปลาให้ขายในกระเป๋า")
				self:closeBuyerGui()
				task.wait(0.4)
				return finish(false)
			end
			payload = {
				count = #self.lastBuyerData.fish,
				total = tonumber(self.lastBuyerData.total) or 0,
			}
		elseif self.fishInBag > 0 then
			payload = {
				count = self.fishInBag,
				total = math.max(0, self.fishTotalValue),
			}
		end

		if payload then
			task.wait(randRange(0.20, 0.35))
			self:setStatus(string.format("ขายปลาทันที (%d ตัว)...", payload.count))
			local okFast, fastOk, fastMsg, _, fastEarned = pcall(function()
				return self.buyerTrade:InvokeServer("SellAll", payload)
			end)
			self.suppressBuyerUntil = os.clock() + 3.5
			self:closeBuyerGui()
			if okFast and fastOk == true then
				self.sellRetryAfter = os.clock() + 4.0
				local earnedNum = math.floor(tonumber(fastEarned) or 0)
				if earnedNum > 0 then
					self:setStatus(string.format("ขายทันทีสำเร็จ +%d เหรียญ!", earnedNum))
				else
					self:setStatus("ขายปลาทันทีเรียบร้อย!")
				end
				self:waitForBagSyncAfterSell(prevSyncAt, prevFishCount)
				task.wait(randRange(0.35, 0.55))
				self:closeBuyerGui()
				return finish(true)
			elseif okFast and type(fastMsg) == "string" and #fastMsg > 0 then
				self.sellRetryAfter = os.clock() + 5.0
				self:setStatus("ขายปลาไม่สำเร็จ: " .. fastMsg)
				task.wait(0.75)
				return finish(false)
			else
				self.sellRetryAfter = os.clock() + 5.0
				self:setStatus("ขายปลาไม่สำเร็จ ลองโหมดกด UI จริง")
				task.wait(0.75)
				return finish(false)
			end
		else
			self.suppressBuyerUntil = os.clock() + 2.0
			self.sellRetryAfter = os.clock() + 5.0
			self:closeBuyerGui()
			self:setStatus("ไม่พบข้อมูลปลาจากร้านรับซื้อ")
			task.wait(0.75)
			return finish(false)
		end
	end

	-- Real-UI Sell mode (when FAST_SELL = false)
	task.wait(randRange(0.30, 0.50))
	self:setStatus("เปิดหน้าร้านรับซื้อปลา...")

	local buyerGui = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
	local prevOpenAt = self.lastBuyerAt

	for attempt = 1, 2 do
		if buyerGui and buyerGui.Enabled and self.lastBuyerAt > prevOpenAt then
			break
		end
		self:triggerNearestBuyerPrompt(hrp.Position, attempt == 2)
		local t0 = os.clock()
		while (os.clock() - t0) < 1.35 do
			buyerGui = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
			if (buyerGui and buyerGui.Enabled) or self.lastBuyerAt > prevOpenAt then
				break
			end
			task.wait(0.06)
		end
	end

	task.wait(randRange(0.45, 0.68))
	buyerGui = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?

	local soldViaUI = false
	if buyerGui and buyerGui.Enabled then
		local sellAllBtn = self:findBuyerButton(buyerGui, function(b)
			return b.Active and string.find(b.Text, "ขายปลาทั้งหมด", 1, true) ~= nil
		end)

		if sellAllBtn then
			self:setStatus("กดปุ่มขายปลาทั้งหมด...")
			local confirmBtn: TextButton? = nil

			local offsetsToTry = { self.uiClickOffsetY }
			local okInset, topLeft = pcall(function()
				return GuiService:GetGuiInset()
			end)
			local insetY = if okInset and typeof(topLeft) == "Vector2" then topLeft.Y else 36
			if self.uiClickOffsetY == 0 then
				table.insert(offsetsToTry, insetY)
			else
				table.insert(offsetsToTry, 0)
			end

			for _, offY in ipairs(offsetsToTry) do
				self:clickGuiButton(sellAllBtn, offY)
				local wt = os.clock()
				while (os.clock() - wt) < 0.45 do
					confirmBtn = self:findBuyerButton(buyerGui, function(b)
						return b.Active and (string.find(b.Text, "ขาย ·", 1, true) ~= nil or b.Text == "ขายทั้งหมด")
					end)
					if confirmBtn then
						self.uiClickOffsetY = offY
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
				self:setStatus("ยืนยันการขายปลา...")
				self:clickGuiButton(confirmBtn, self.uiClickOffsetY)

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
		local payload: any = nil
		if self.lastBuyerData and type(self.lastBuyerData.fish) == "table" and #self.lastBuyerData.fish > 0 then
			payload = {
				count = #self.lastBuyerData.fish,
				total = tonumber(self.lastBuyerData.total) or 0,
			}
		elseif self.fishInBag > 0 then
			payload = {
				count = self.fishInBag,
				total = math.max(0, self.fishTotalValue),
			}
		end

		if payload then
			self:setStatus(string.format("กำลังขายปลา %d ตัว...", payload.count))
			local okInvoke, resOk, resMsg, _, earned = pcall(function()
				return self.buyerTrade:InvokeServer("SellAll", payload)
			end)
			if okInvoke and resOk == true then
				soldOk = true
				if tonumber(earned) and tonumber(earned) > 0 then
					self:setStatus(string.format("ขายสำเร็จ +%d เหรียญ", math.floor(tonumber(earned) or 0)))
				end
			elseif okInvoke and type(resMsg) == "string" and #resMsg > 0 then
				self:setStatus("ขายปลา: " .. resMsg)
			end
		end
	end

	task.wait(randRange(0.45, 0.70))
	self:closeBuyerGui()

	if soldOk then
		self:waitForBagSyncAfterSell(prevSyncAt, prevFishCount)
		if self.config.AUTO_RESTOCK then
			self:restockSuppliesIfNeeded()
		end
		task.wait(randRange(0.30, 0.50))
		self:setStatus("ขายปลาเรียบร้อย → กลับจุดตกปลา")
	end
	return finish(soldOk)
end

function AutoFishing:countOwnedItem(itemId: string, wearSlot: string?): number
	local total = 0
	if wearSlot then
		local eq = self.eqState[wearSlot]
		if type(eq) == "string" and eq == itemId then
			total += 1
		elseif type(eq) == "table" and (eq.id or eq.key) == itemId then
			total += 1
		end
	end
	-- Scan BOTH storage slots (1..bagHb0) AND hotbar slots (bagHb0+1..bagHb0+5) so rice/water on hotbar are counted!
	local scanMax = self.bagHb0 + (self.itemDB.HotbarSize or 5)
	for i = 1, scanMax do
		local item = self.bagItems[i]
		if type(item) == "table" then
			local id = item.id or item.key
			if id == itemId then
				total += tonumber(item.q or item.qty or item.count or item.n) or 1
			end
		end
	end
	return total
end

function AutoFishing:findNearestGroceryPrompt(origin: Vector3): ProximityPrompt?
	local bestPrompt: ProximityPrompt? = nil
	local maxD = (tonumber(self.groceryConfig and self.groceryConfig.MaxDistance) or 18) + 6
	local bestDist = maxD
	for _, inst in ipairs(workspace:GetDescendants()) do
		if inst:IsA("ProximityPrompt") and inst.Enabled then
			local parent = inst.Parent
			local pos: Vector3? = nil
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

function AutoFishing:closeGroceryGui()
	for _, gui in ipairs(PlayerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Enabled and (string.find(gui.Name, "Grocery", 1, true) or string.find(gui.Name, "Shop", 1, true)) then
			if gui.Name ~= "FishBuyerGui" then
				local closeBtn = self:findBuyerButton(gui, function(b)
					return b.Text == "✕" or b.Text == "×" or b.Text == "X" or b.Text == "ปิด"
				end)
				if closeBtn then
					self:clickGuiButton(closeBtn, 0)
					task.wait(0.15)
				end
			end
		end
	end
end

function AutoFishing:restockSuppliesIfNeeded(): boolean
	if not self.config.AUTO_RESTOCK or not self.hasBagSynced or not self.groceryBuy then
		return false
	end
	local now = os.clock()
	if (now - self.lastRestockAt) < 25 then
		return false
	end

	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	local shoppingList: { { id: string, label: string, price: number, qty: number } } = {}
	for _, plan in ipairs(RESTOCK_PLAN) do
		local owned = self:countOwnedItem(plan.id, plan.wearSlot)
		if owned < plan.minQty then
			local wantQty = plan.targetQty - owned
			if wantQty > 0 and money >= plan.price then
				table.insert(shoppingList, {
					id = plan.id,
					label = plan.label,
					price = plan.price,
					qty = wantQty,
				})
			end
		end
	end

	if #shoppingList == 0 then
		return false
	end

	local _, _, hrp = self:getCharParts()
	if not hrp then
		return false
	end

	local fallbackShop = workspace:FindFirstChild("ThaiGroceryShop_1800")
	local fallbackNpc = fallbackShop and fallbackShop:FindFirstChild(self.groceryConfig.NpcName or "พ่อค้าร้านชำ")
	local fallbackRoot = fallbackNpc and fallbackNpc:FindFirstChild("HumanoidRootPart") :: BasePart?
	local groceryRoot: BasePart? = nil
	if self.shopBranches and self.shopBranches.NearestRoot then
		groceryRoot = self.shopBranches.NearestRoot("Grocery", fallbackRoot, hrp.Position)
	else
		groceryRoot = fallbackRoot
	end
	if not groceryRoot then
		return false
	end

	local dist = (hrp.Position - groceryRoot.Position).Magnitude
	-- Only auto-walk if Grocery branch is reasonably nearby (e.g. ท่าเรือปากน้ำ where shops sit together)
	if dist > 220 then
		return false
	end

	self.lastRestockAt = now
	if dist > 10 then
		local okWalk = self:walkToPoint(groceryRoot.Position, 8, "เดินไปร้านชำเติมเสบียง...")
		if not okWalk then
			return false
		end
	end

	_, _, hrp = self:getCharParts()
	if not hrp then
		return false
	end
	local maxDist = tonumber(self.groceryConfig.MaxDistance) or 18
	if (hrp.Position - groceryRoot.Position).Magnitude > (maxDist - 2) then
		return false
	end

	-- Open grocery prompt cleanly before invoking Buy (protocol-faithful)
	local prompt = self:findNearestGroceryPrompt(hrp.Position)
	if prompt then
		local key = if prompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown then prompt.KeyboardKeyCode else Enum.KeyCode.E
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
			self:setStatus(string.format("ซื้อ%s ×%d...", entry.label, buyQty))
			local okCall, okBuy = pcall(function()
				return self.groceryBuy:InvokeServer(entry.id, buyQty)
			end)
			if okCall and okBuy == true then
				boughtAny = true
				money = math.max(0, curMoney - entry.price * buyQty)
			end
			task.wait(randRange(0.22, 0.35))
		end
	end

	self:closeGroceryGui()
	if boughtAny then
		task.wait(0.35)
		self:setStatus("เติมเสบียงเสร็จ → กลับจุดตกปลา")
	end
	return boughtAny
end

-- Exact FishingClient UI path: PlayerGui.FishingGui.Reel.Track.{Zone, Fish}
function AutoFishing:getExactReelNodes(): (GuiObject?, GuiObject?, GuiObject?)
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

-- Exact closed-form physics controller matched to FishingClient.stepReel:
--   vel = (vel + (pulling ? +3.0 : -2.4) * agility * dt) * (1 - 1.3 * dt)
--   zone.Position.Y.Scale = 1 - v4.zone - v4.zoneH, zone.Size.Y.Scale = v4.zoneH
--   fish.Position.Y.Scale = 1 - v4.fish
function AutoFishing:playReelMinigame()
	local startAt = os.clock()
	local agility = self:getRodAgility()
	local prevZoneCenter: number? = nil
	local prevFishPos: number? = nil
	local vZone = 0
	local vFish = 0
	local prevTime = startAt
	local lastToggleAt = 0
	local lastRetryAt = 0
	local nextCalmGap = randRange(0.065, 0.095)
	local trackObj: GuiObject? = nil
	local zoneBar: GuiObject? = nil
	local fishMarker: GuiObject? = nil
	local lockedReported = false

	-- Move cursor to unobstructed viewport point once at reel start so Tool.Activated/Deactivated always registers
	local sx, sy = self:getSafeClickPoint()
	self.lastClickX = sx
	self.lastClickY = sy
	pcall(function()
		VirtualInputManager:SendMouseMoveEvent(sx, sy, game)
	end)

	while self.running and self.config.ENABLED and self.bridge.state == "reel" do
		local now = os.clock()
		if (now - startAt) > self.config.REEL_TIMEOUT then
			break
		end

		if not trackObj or not trackObj.Parent or not zoneBar or not zoneBar.Parent or not fishMarker or not fishMarker.Parent then
			trackObj, zoneBar, fishMarker = self:getExactReelNodes()
			prevZoneCenter = nil
			prevFishPos = nil
			vZone = 0
			vFish = 0
			lockedReported = false
		end

		local dt = math.clamp(now - prevTime, 0.004, 0.05)
		prevTime = now

		if zoneBar and fishMarker then
			if not lockedReported then
				lockedReported = true
				self:setStatus(string.format("ดึงปลา (ฟิสิกส์เป๊ะ ✓ · ag %.2f)", agility))
			end

			-- Exact game coordinates [0 = bottom, 1 = top] directly from FishingClient's UDim2 Scale writes
			local zoneH = math.clamp(zoneBar.Size.Y.Scale, 0.06, 0.85)
			local zoneBottom = 1 - zoneBar.Position.Y.Scale - zoneH
			local zoneCenter = zoneBottom + zoneH * 0.5
			local fishPos = 1 - fishMarker.Position.Y.Scale

			if prevZoneCenter ~= nil and prevFishPos ~= nil then
				vZone = math.clamp((zoneCenter - prevZoneCenter) / dt, -2.5 * agility, 2.5 * agility)
				local rawVF = math.clamp((fishPos - prevFishPos) / dt, -4.0, 4.0)
				vFish = vFish + (rawVF - vFish) * (1 - math.exp(-dt * 26))
			end
			prevZoneCenter = zoneCenter
			prevFishPos = fishPos

			local halfZ = zoneH * 0.5
			local minC = halfZ
			local maxC = 1 - halfZ
			local aimPos = math.clamp(fishPos + vFish * 0.055, minC, maxC)

			-- Exact analytical stopping position under FishingClient's gravity (-2.4*ag), thrust (+3.0*ag), drag (1.3)
			local rv = vZone - vFish * 0.65
			local stopPos: number
			if rv >= 0 then
				stopPos = zoneCenter + (rv * rv) / (2 * (2.4 * agility + 0.65 * math.max(0, vZone)))
			else
				stopPos = zoneCenter - (rv * rv) / (2 * (3.0 * agility + 0.65 * math.max(0, -vZone)))
			end

			local err = aimPos - stopPos -- > 0 means bar will stop BELOW fish -> pull UP (true)
			local dist = math.abs(fishPos - zoneCenter)
			local inZone = (zoneBottom <= fishPos) and (fishPos <= zoneBottom + zoneH)
			local chasing = (not inZone) or (dist > halfZ * 0.48) or (math.abs(vFish) > 0.24)
			local deadband = if chasing then 0.014 else 0.032
			local minGap = if chasing then randRange(0.045, 0.065) else nextCalmGap

			local desiredHold: boolean? = nil
			if fishPos <= minC + 0.015 and zoneCenter <= minC + 0.022 and vZone <= 0.06 then
				desiredHold = false
			elseif fishPos >= maxC - 0.015 then
				desiredHold = true
			elseif err > deadband then
				desiredHold = true
			elseif err < -deadband then
				desiredHold = false
			end

			-- Live ground-truth sync with FishingClient's own u231 via FishingAnimator.Bridge.pulling!
			local actualPulling = (self.bridge.pulling == true)
			if desiredHold ~= nil and desiredHold ~= actualPulling then
				if (now - lastToggleAt) >= minGap or (now - lastRetryAt) >= 0.14 then
					local needMove = (now - lastToggleAt) < minGap
					self:sendMouseState(desiredHold, needMove)
					lastToggleAt = now
					lastRetryAt = now
					nextCalmGap = randRange(0.065, 0.095)
				end
			end
		end

		-- Sync 1:1 with FishingClient.onRender (which runs on RenderStepped)
		RunService.RenderStepped:Wait()
	end

	self:sendMouseState(false, false)
end

function AutoFishing:hookBiteAndReel()
	self:setStatus("ปลากินเบ็ด! กดดึง...")
	-- Natural human reaction window (well inside 3.0s BiteWindow)
	task.wait(randRange(0.22, 0.42))
	self:clickOnce()

	-- Wait cleanly for FishingClient to transition into reel state (zero direct remote injection)
	local waitReelT0 = os.clock()
	while self.running and self.config.ENABLED and (os.clock() - waitReelT0) < 1.2 do
		local st = self.bridge.state
		if st == "reel" then
			self:playReelMinigame()
			-- Respect FishingConfig.CastCooldown (1.2s) cleanly
			task.wait(randRange(1.5, 2.2))
			return
		elseif st == "idle" and (os.clock() - waitReelT0) > 0.55 then
			return
		end
		RunService.Heartbeat:Wait()
	end
end

function AutoFishing:stepLoop()
	if self.selling then
		task.wait(0.15)
		return
	end
	if not self.config.ENABLED then
		self:setMouseHeld(false)
		task.wait(0.35)
		return
	end

	-- Only auto-close FishBuyerGui during the brief post-sell grace window (late server Open echo);
	-- if the USER opened it manually, pause politely instead of slamming it shut!
	-- Only auto-close FishBuyerGui during the brief post-sell grace window (late server Open echo);
	-- if the USER opened it manually, pause politely instead of slamming it shut!
	local strayBuyer = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
	if strayBuyer and strayBuyer.Enabled then
		if os.clock() < self.suppressBuyerUntil then
			if (os.clock() - self.lastCloseBuyerAt) > 0.6 then
				self.lastCloseBuyerAt = os.clock()
				self:closeBuyerGui()
			end
		else
			self:setMouseHeld(false)
			self:setStatus("พักชั่วคราว (หน้าต่างขายปลาเปิดอยู่)")
			task.wait(0.4)
			return
		end
	end

	local _, hum, hrp = self:getCharParts()
	if not hum or not hrp then
		self:setMouseHeld(false)
		self:setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	-- 1) Check bag full -> sell fish (guard against bag full of non-fish items + retry cooldown)
	if self:isBagFull() and self.bridge.state ~= "reel" and os.clock() >= self.sellRetryAfter then
		if self.fishInBag > 0 or not self.hasBagSynced then
			self:sellAllFishNow()
			return
		else
			self:setStatus("กระเป๋าเต็มแต่ไม่มีปลาให้ขาย (เคลียร์ของก่อน)")
			task.wait(2.0)
			return
		end
	end

	-- 2) Walk to FishingSpot if configured
	if self.fishingSpot then
		local dist = (hrp.Position - self.fishingSpot.Position).Magnitude
		if dist > 4.5 then
			local okWalk = self:walkToPoint(self.fishingSpot.Position, 3.5, "เดินกลับจุดตกปลา...")
			if not okWalk then
				task.wait(0.5)
				return
			end
		end
		local curLook = hrp.CFrame.LookVector
		local targetLook = self.fishingAimDir or self.fishingSpot.LookVector
		local flatCur = Vector3.new(curLook.X, 0, curLook.Z)
		local flatTgt = Vector3.new(targetLook.X, 0, targetLook.Z)
		if flatCur.Magnitude > 0.01 and flatTgt.Magnitude > 0.01 and flatCur.Unit:Dot(flatTgt.Unit) < 0.96 then
			smoothFace(hrp, flatTgt, 0.22)
		end
		-- Ensure camera aims at the water too (FishingClient.aimDir reads CurrentCamera.CFrame.LookVector)
		self:alignCameraToWater(hrp)
	end

	-- 3) Equip fishing rod from configured Hotbar slot (e.g. Slot 3 = FishingRod_Naga)
	if not self:ensureRodEquipped() then
		self:setStatus(string.format("ไม่พบเบ็ดในช่อง %d (เช็กช่อง Hotbar)", self.config.ROD_SLOT))
		task.wait(0.8)
		return
	end

	local state = self.bridge.state

	-- 4) Handle reel minigame immediately if already in reel state
	if state == "reel" then
		self:playReelMinigame()
		task.wait(randRange(1.5, 2.2))
		return
	end

	-- 5) Handle bite with direct immediate handoff to reel
	if state == "bite" then
		self:hookBiteAndReel()
		return
	end

	-- 6) Charge & cast if idle
	if not state or state == "idle" or state == "catching" then
		if state == "catching" then
			self:setStatus("จับปลาสำเร็จ!")
			task.wait(randRange(1.4, 2.0))
			return
		end

		if self.onRequestClosePanel then
			self.onRequestClosePanel()
			task.wait(0.16)
		end

		local jitteredPower = self.config.CAST_POWER + randRange(-3, 3)
		local targetPower = math.clamp(jitteredPower / 100, 0.2, 0.98)
		self:setStatus(string.format("ง้างเบ็ด (%d%%)...", math.floor(targetPower * 100 + 0.5)))
		self:sendMouseState(true, true)

		local castT0 = os.clock()
		local chargeStarted = false
		while self.running and self.config.ENABLED and (os.clock() - castT0) < 1.5 do
			local st = self.bridge.state
			local p = tonumber(self.bridge.power) or 0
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
		self:sendMouseState(false, false)

		-- If cast didn't start (e.g. still on cooldown), wait cleanly and retry via normal click
		if not chargeStarted then
			task.wait(randRange(0.75, 1.05))
			return
		end

		task.wait(randRange(0.55, 0.75))

		-- Wait for bite
		self:setStatus("รอปลากินเบ็ด...")
		local waitT0 = os.clock()
		while self.running and self.config.ENABLED and (os.clock() - waitT0) < self.config.WAIT_BITE_TIMEOUT do
			local s = self.bridge.state
			if s == "bite" then
				self:hookBiteAndReel()
				return
			elseif s == "reel" then
				self:playReelMinigame()
				task.wait(randRange(1.5, 2.2))
				return
			elseif s == "idle" and (os.clock() - waitT0) > 1.8 then
				break
			end
			task.wait(0.04)
		end
		return
	end

	self:setStatus("รอปลากินเบ็ด...")
	task.wait(0.08)
end

function AutoFishing:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if not nextState then
		self:sendMouseState(false, false)
		local _, hum, hrp = self:getCharParts()
		if hum and hrp then
			hum:MoveTo(hrp.Position)
		end
		self:setStatus("ปิดอยู่")
	else
		if not self.hasBagSynced then
			pcall(function()
				self.bagAction:FireServer("ready")
			end)
		end
		if self.onRequestClosePanel then
			self.onRequestClosePanel()
		end
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoFishing:isEnabled(): boolean
	return self.config.ENABLED
end

function AutoFishing:mountTab(page: Frame, ThaiUI: any, uiHelpers: any, onStateChanged: () -> (), closePanelFn: (() -> ())?)
	local Color = ThaiUI.Color
	self.onChangeCallback = onStateChanged
	self.onRequestClosePanel = closePanelFn

	local statusCard = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 50),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, statusCard)
	ThaiUI.stroke(statusCard, Color.WoodLine, 1, 0.25)

	local bagLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 5),
		Size = UDim2.new(1, -20, 0, 15),
		FontFace = ThaiUI.Font.BodyBold,
		Text = "กระเป๋า 0/20 · จุดตก: ยังไม่ตั้ง · จุดขาย: อัตโนมัติ",
		TextSize = 11,
		TextColor3 = Color.IvoryDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, statusCard)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 22),
		Size = UDim2.new(1, -20, 0, 22),
		FontFace = ThaiUI.Font.BodyBold,
		Text = self.statusText,
		TextSize = 13,
		TextColor3 = Color.GoldBright,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, statusCard)

	local toggleBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 36),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.Heading,
		TextSize = 15,
		TextColor3 = Color.Ivory,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleBtn)
	local toggleStroke = ThaiUI.stroke(toggleBtn, Color.Gold, 1.2, 0.35)

	-- Row 3: Set Fishing Spot / Set Sell Spot
	local spotRow = make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, spotRow)

	local setFishSpotBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.5, -3, 1, 0),
		BackgroundColor3 = Color.Indigo,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "📍 Set จุดตกปลา",
		TextSize = 11,
		TextColor3 = Color.Ivory,
	}, spotRow)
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
	}, spotRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, setSellSpotBtn)

	-- Row 4: Auto-Sell toggle + Fast-Sell toggle + Sell Now button
	local actionRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, actionRow)

	local autoSellBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.26, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, actionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, autoSellBtn)

	local fastSellBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.25, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, actionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, fastSellBtn)

	local restockBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(0.26, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, actionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, restockBtn)

	local sellNowBtn = make("TextButton", {
		LayoutOrder = 4,
		Size = UDim2.new(0.23, -1, 1, 0),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "ขายตอนนี้",
		TextSize = 10,
		TextColor3 = Color.GoldPale,
	}, actionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, sellNowBtn)

	uiHelpers.makeStepperRow(page, 5, "ช่อง Hotbar เบ็ดตกปลา", "", 1, 5, 1,
		function() return self.config.ROD_SLOT end,
		function(v: number) self.config.ROD_SLOT = v end,
		onStateChanged
	)

	uiHelpers.makeStepperRow(page, 6, "แรงเหวี่ยงเบ็ด", "%", 20, 100, 5,
		function() return self.config.CAST_POWER end,
		function(v: number) self.config.CAST_POWER = v end
	)

	local autoResumeBtn = make("TextButton", {
		LayoutOrder = 7,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "🚀 เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub: ปิด",
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, autoResumeBtn)
	ThaiUI.stroke(autoResumeBtn, Color.GoldDim, 1, 0.35)

	make("TextLabel", {
		LayoutOrder = 8,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		TextWrapped = true,
		FontFace = ThaiUI.Font.Body,
		Text = "จุดตก/จุดขายบันทึกถาวรแยกตามไอดี · เปิดด้านบนเพื่อให้เริ่มตกเองทุกครั้งที่รัน Hub",
		TextSize = 10,
		TextColor3 = Color.IvoryDim,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, setFishSpotBtn.Activated:Connect(function()
		self:setFishingSpotHere()
	end))
	table.insert(self.connections, setSellSpotBtn.Activated:Connect(function()
		self:setSellSpotHere()
	end))
	table.insert(self.connections, autoSellBtn.Activated:Connect(function()
		self.config.AUTO_SELL = not self.config.AUTO_SELL
		onStateChanged()
	end))
	table.insert(self.connections, fastSellBtn.Activated:Connect(function()
		self.config.FAST_SELL = not self.config.FAST_SELL
		onStateChanged()
	end))
	table.insert(self.connections, restockBtn.Activated:Connect(function()
		self.config.AUTO_RESTOCK = not self.config.AUTO_RESTOCK
		self.lastRestockAt = 0
		onStateChanged()
	end))
	table.insert(self.connections, autoResumeBtn.Activated:Connect(function()
		self.config.AUTO_RESUME = not self.config.AUTO_RESUME
		if self.config.AUTO_RESUME and not self.fishingSpot then
			self:setStatus("เปิด Auto-Resume แล้ว (อย่าลืมกด Set จุดตกปลา)")
		elseif self.config.AUTO_RESUME then
			self:setStatus("เปิด Auto-Resume แล้ว (เปิด Hub รอบหน้าจะเริ่มตกทันที)")
		end
		if self.onConfigSave then
			self.onConfigSave()
		end
		onStateChanged()
	end))
	table.insert(self.connections, sellNowBtn.Activated:Connect(function()
		task.spawn(function()
			self:sellAllFishNow()
		end)
	end))

	return function()
		local fTag = if self.fishingSpot then "✓" else "✗"
		local sTag = if self.sellSpot then "✓" else "Auto"
		bagLbl.Text = string.format("กระเป๋า %d/%d (ปลา %d) · ช่อง %d · ตก:%s ขาย:%s", self.bagUsed, self.bagCap, self.fishInBag, self.config.ROD_SLOT, fTag, sTag)
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = Color.Jade
			toggleStroke.Color = Color.JadeBright
			toggleBtn.Text = "● ออโต้ตกปลา: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = Color.Oxblood
			toggleStroke.Color = Color.OxbloodBright
			toggleBtn.Text = "○ ออโต้ตกปลา: ปิดอยู่"
		end

		autoSellBtn.BackgroundColor3 = self.config.AUTO_SELL and Color.Indigo or Color.WoodLight
		autoSellBtn.Text = if self.config.AUTO_SELL then "เต็ม→ขาย: ✓" else "เต็ม→ขาย: ✗"
		fastSellBtn.BackgroundColor3 = self.config.FAST_SELL and Color.Jade or Color.WoodLight
		fastSellBtn.Text = if self.config.FAST_SELL then "ขายทันที ⚡" else "กด UI จริง"
		restockBtn.BackgroundColor3 = self.config.AUTO_RESTOCK and Color.GoldDim or Color.WoodLight
		restockBtn.Text = if self.config.AUTO_RESTOCK then "เติมเสบียง: ✓" else "เติมเสบียง: ✗"
		autoResumeBtn.BackgroundColor3 = self.config.AUTO_RESUME and Color.Indigo or Color.WoodLight
		autoResumeBtn.Text = if self.config.AUTO_RESUME then "🚀 เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub: เปิด" else "🚀 เริ่มตกปลาอัตโนมัติเมื่อเปิด Hub: ปิด"
	end
end

function AutoFishing:start()
	if self.running then
		return
	end
	self.running = true

	table.insert(self.connections, self.bagSync.OnClientEvent:Connect(function(data: any)
		if type(data) ~= "table" then
			return
		end
		if type(data.hb0) == "number" and data.hb0 >= 1 then
			self.bagHb0 = math.floor(data.hb0)
		end
		if type(data.eq) == "table" then
			self.eqState = data.eq
		end
		if type(data.cap) == "number" then
			self.bagCap = math.max(1, math.floor(data.cap))
		end
		self.bagOverflow = tonumber(data.overflow) or 0
		if type(data.bag) == "table" then
			self.bagItems = data.bag
			local used = 0
			local fishCount = 0
			local fishValue = 0
			local limit = math.max(self.bagCap, self.bagHb0)
			for i = 1, limit do
				local slotItem = data.bag[i]
				if slotItem and slotItem ~= false then
					used += 1
					if type(slotItem) == "table" then
						local id = slotItem.id or slotItem.key
						local def = if type(id) == "string" and self.itemDB.Items then self.itemDB.Items[id] else nil
						local isFish = (slotItem.kg ~= nil)
							or (def and def.fish == true)
							or (type(id) == "string" and self.fishDB.Fish and self.fishDB.Fish[id] ~= nil)
						if isFish then
							fishCount += 1
							fishValue += tonumber(slotItem.p) or 0
						end
					end
				end
			end
			self.bagUsed = used
			self.fishInBag = fishCount
			self.fishTotalValue = fishValue
			self.hasBagSynced = true
			self.lastBagSyncAt = os.clock()
			if self.onChangeCallback then
				self.onChangeCallback()
			end
		end
	end))

	table.insert(self.connections, self.buyerOpen.OnClientEvent:Connect(function(data: any)
		if type(data) == "table" then
			self.lastBuyerData = data
			self.lastBuyerAt = os.clock()
		end
	end))

	table.insert(self.connections, UserInputService.WindowFocusReleased:Connect(function()
		self.mouseHeld = false
	end))

	task.delay(1.5, function()
		if self.running and not self.hasBagSynced then
			pcall(function()
				self.bagAction:FireServer("ready")
			end)
		end
	end)

	self.loopThread = task.spawn(function()
		while self.running do
			local ok, err = pcall(function()
				self:stepLoop()
			end)
			if not ok then
				self.selling = false
				self:setMouseHeld(false)
				self:setStatus("รีเซ็ตลูปตกปลา: " .. tostring(err):sub(1, 36))
				task.wait(1.0)
			end
		end
	end)
end

function AutoFishing:destroy()
	self.running = false
	self:sendMouseState(false, false)
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoFishing
