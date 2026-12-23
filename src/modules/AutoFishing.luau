--!strict
--[[
	AutoFishing Module v6.5 (ตกปลา + มินิเกมเกาะปลาแน่น ~3-4 วิ + พับจอได้ + ขายทันที)
	- Configurable Hotbar rod slot (default Slot 3 for FishingRod_Naga)
	- Set Fishing Spot (CFrame: position + facing direction) & Set Sell Spot (CFrame)
	- Uses RunService.Heartbeat + VirtualInputManager + WindowFocusReleased desync guard for Alt-Tab stability
	- High-precision Dual-Regime PD reel controller locks fish dead-center (~3-4s catch)
	- Fast Sell mode (default ON): walks to Sell Spot and invokes FishBuyer.Trade ("SellAll") directly with zero UI delay (optional real-UI mode toggle)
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
	SELL_RESERVE_SLOTS = 0,
	WAIT_BITE_TIMEOUT = 22,
	REEL_TIMEOUT = 46,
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

	local fishing = ReplicatedStorage:WaitForChild("Fishing")
	local fishingAnimator = require(fishing:WaitForChild("Animation"):WaitForChild("FishingAnimator") :: ModuleScript) :: any
	local fishDB = require(fishing:WaitForChild("FishDB") :: ModuleScript) :: any

	local fishBuyer = ReplicatedStorage:WaitForChild("FishBuyer")
	local buyerOpen = fishBuyer:WaitForChild("Open") :: RemoteEvent
	local buyerTrade = fishBuyer:WaitForChild("Trade") :: RemoteFunction
	local buyerConfig = require(fishBuyer:WaitForChild("BuyerConfig") :: ModuleScript) :: any

	local okBranches, shopBranches = pcall(function()
		return require(ReplicatedStorage:WaitForChild("ShopBranches", 5) :: ModuleScript)
	end)

	local self = setmetatable({
		config = cfg :: Config,
		bagAction = bagAction,
		bagSync = bagSync,
		bridge = fishingAnimator.Bridge,
		fishDB = fishDB,
		buyerOpen = buyerOpen,
		buyerTrade = buyerTrade,
		buyerConfig = buyerConfig,
		shopBranches = if okBranches then shopBranches else nil,
		fishingSpot = nil :: CFrame?,
		sellSpot = nil :: CFrame?,
		bagUsed = 0,
		bagCap = tonumber(LocalPlayer:GetAttribute("BagSlots")) or 20,
		fishInBag = 0,
		hasBagSynced = false,
		lastBuyerData = nil :: any,
		lastBuyerAt = 0,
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

function AutoFishing:setMouseHeld(isDown: boolean)
	if self.mouseHeld == isDown then
		return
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

function AutoFishing:clickOnce()
	self:setMouseHeld(true)
	task.wait(randRange(0.045, 0.065))
	self:setMouseHeld(false)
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

	-- Smooth cursor glide so UI hover/press feels natural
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
	local cap = math.max(1, self.bagCap)
	return self.bagUsed >= math.max(1, cap - self.config.SELL_RESERVE_SLOTS)
end

function AutoFishing:setFishingSpotHere(): boolean
	local _, _, hrp = self:getCharParts()
	if not hrp then
		return false
	end
	self.fishingSpot = hrp.CFrame
	self:setStatus("บันทึกจุดตกปลาแล้ว")
	return true
end

function AutoFishing:setSellSpotHere(): boolean
	local _, _, hrp = self:getCharParts()
	if not hrp then
		return false
	end
	self.sellSpot = hrp.CFrame
	self:setStatus("บันทึกจุดขายปลาแล้ว")
	return true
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

	-- Prefer natural key press/hold (respecting HoldDuration) so the prompt ring animates naturally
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

	-- Fallback: fireproximityprompt if available, else extended key hold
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

function AutoFishing:sellAllFishNow(): boolean
	self:setMouseHeld(false)
	if self.onRequestClosePanel then
		self.onRequestClosePanel()
	end
	local dest = self:getSellDestination()
	if not dest then
		self:setStatus("ยังไม่ได้ตั้งจุดขายปลา (และไม่พบ NPC)")
		task.wait(1)
		return false
	end

	local arrived = self:walkToPoint(dest, 7, "กระเป๋าเต็ม → เดินไปจุดขายปลา")
	if not arrived then
		self:setStatus("เดินไปจุดขายปลาไม่ถึง ลอง Set จุดขายใหม่")
		task.wait(1)
		return false
	end

	local _, _, hrp = self:getCharParts()
	if hrp and self.sellSpot then
		smoothFace(hrp, self.sellSpot.LookVector, 0.18)
	end

	-- Fast Sell mode (default): invoke FishBuyer.Trade("SellAll") directly with zero UI delay (100% Alt-Tab safe)
	if self.config.FAST_SELL then
		local fastPayload = {
			count = math.max(1, self.fishInBag),
			total = 0,
		}
		self:setStatus(string.format("ขายปลาทันที (%d ตัว)...", fastPayload.count))
		local okFast, fastOk, fastMsg, _, fastEarned = pcall(function()
			return self.buyerTrade:InvokeServer("SellAll", fastPayload)
		end)
		if okFast and fastOk == true then
			local earnedNum = math.floor(tonumber(fastEarned) or 0)
			if earnedNum > 0 then
				self:setStatus(string.format("ขายทันทีสำเร็จ +%d เหรียญ!", earnedNum))
			else
				self:setStatus("ขายปลาทันทีเรียบร้อย!")
			end
			self.bagAction:FireServer("ready")
			task.wait(0.28)
			return true
		end
		-- If server requires FishBuyer.Open payload (exact total), fetch once via prompt then invoke immediately
		local prevAt = self.lastBuyerAt
		if hrp then
			self:triggerNearestBuyerPrompt(hrp.Position, true)
		end
		local wt = os.clock()
		while (os.clock() - wt) < 1.2 and self.lastBuyerAt == prevAt do
			task.wait(0.05)
		end
		if self.lastBuyerData and type(self.lastBuyerData.fish) == "table" and #self.lastBuyerData.fish > 0 then
			local exactPayload = {
				count = #self.lastBuyerData.fish,
				total = tonumber(self.lastBuyerData.total) or 0,
			}
			local okExact, exOk, exMsg, _, exEarned = pcall(function()
				return self.buyerTrade:InvokeServer("SellAll", exactPayload)
			end)
			if okExact and exOk == true then
				local earnedNum = math.floor(tonumber(exEarned) or 0)
				local doneMsg = if earnedNum > 0 then string.format("ขายทันทีสำเร็จ +%d เหรียญ!", earnedNum) else "ขายปลาทันทีเรียบร้อย!"
				self:setStatus(doneMsg)
			elseif okExact and type(exMsg) == "string" and #exMsg > 0 then
				self:setStatus("ขายปลา: " .. exMsg)
			elseif okFast and type(fastMsg) == "string" and #fastMsg > 0 then
				self:setStatus("ขายปลา: " .. fastMsg)
			end
			-- Close UI cleanly if it opened during fallback
			local bg = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
			if bg and bg.Enabled then
				local closeBtn = self:findBuyerButton(bg, function(b)
					return b.Text == "✕" or b.Text == "×" or b.Text == "X"
				end)
				if closeBtn then
					self:clickGuiButton(closeBtn, self.uiClickOffsetY)
				end
			end
			self.bagAction:FireServer("ready")
			task.wait(0.30)
			return true
		end
	end

	-- Real-UI Sell mode (when FAST_SELL = false)
	task.wait(randRange(0.30, 0.50))
	self:setStatus("เปิดหน้าร้านรับซื้อปลา...")

	local buyerGui = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
	local prevOpenAt = self.lastBuyerAt

	-- Try natural key press first, then fallback if FishBuyerGui didn't open
	for attempt = 1, 2 do
		if buyerGui and buyerGui.Enabled and self.lastBuyerAt > prevOpenAt then
			break
		end
		if hrp then
			self:triggerNearestBuyerPrompt(hrp.Position, attempt == 2)
		end
		local t0 = os.clock()
		while (os.clock() - t0) < 1.35 do
			buyerGui = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
			if (buyerGui and buyerGui.Enabled) or self.lastBuyerAt > prevOpenAt then
				break
			end
			task.wait(0.06)
		end
	end

	-- Let FishBuyerGui open animation settle naturally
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

			-- Self-calibrating click: try current offset, retry with GuiInset.Y if confirm dialog didn't open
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

				-- Wait for FishBuyerClient's Trade call to finish & clear the fish list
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

	-- Safety-net fallback only if UI flow didn't trigger the sale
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
				total = 0,
			}
		end

		if payload then
			self:setStatus(string.format("กำลังขายปลา %d ตัว...", payload.count))
			local okInvoke, resOk, resMsg, _, earned = pcall(function()
				return self.buyerTrade:InvokeServer("SellAll", payload)
			end)
			if okInvoke and resOk == true then
				if tonumber(earned) and tonumber(earned) > 0 then
					self:setStatus(string.format("ขายสำเร็จ +%d เหรียญ", math.floor(tonumber(earned) or 0)))
				end
			elseif okInvoke and type(resMsg) == "string" and #resMsg > 0 then
				self:setStatus("ขายปลา: " .. resMsg)
			end
		end
	end

	-- Let sell toast & coin animation play cleanly, then close via UI "✕" button (never Escape!)
	task.wait(randRange(0.60, 0.85))
	buyerGui = PlayerGui:FindFirstChild("FishBuyerGui") :: ScreenGui?
	if buyerGui and buyerGui.Enabled then
		local closeBtn = self:findBuyerButton(buyerGui, function(b)
			return b.Text == "✕" or b.Text == "×" or b.Text == "X"
		end)
		if closeBtn then
			self:clickGuiButton(closeBtn, self.uiClickOffsetY)
			local wt = os.clock()
			while (os.clock() - wt) < 0.55 and buyerGui.Enabled do
				task.wait(0.05)
			end
		end
		if buyerGui.Enabled then
			local dim = buyerGui:FindFirstChild("Dim")
			if dim and dim:IsA("GuiObject") then
				self:clickGuiButton(dim, self.uiClickOffsetY)
				task.wait(0.25)
			end
		end
	end

	-- Request fresh bag sync and pause naturally before walking back
	self.bagAction:FireServer("ready")
	task.wait(randRange(0.45, 0.68))
	self:setStatus("ขายปลาเรียบร้อย → เดินกลับจุดตกปลา")
	return true
end

-- Locate vertical catch track, zone bar (any color: green/brown/amber), and fish marker across all FishingGui instances
function AutoFishing:findReelElements(blacklist: { [Instance]: boolean }?): (GuiObject?, GuiObject?, GuiObject?)
	local bestTrack: GuiObject? = nil
	local bestZone: GuiObject? = nil
	local bestFish: GuiObject? = nil
	local bestTrackX = math.huge

	for _, gui in ipairs(PlayerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Name == "FishingGui" and gui.Enabled then
			for _, desc in ipairs(gui:GetDescendants()) do
				if desc:IsA("GuiObject") and isEffectivelyVisible(desc) then
					local sz = desc.AbsoluteSize
					-- Left catch track is tall, vertical, and wider than the thin progress bar
					if sz.Y >= 90 and sz.X >= 14 and sz.X <= 135 and sz.Y >= sz.X * 2.1 then
						local candidates: { GuiObject } = {}
						for _, child in ipairs(desc:GetChildren()) do
							if child:IsA("GuiObject") and child.Visible then
								local csz = child.AbsoluteSize
								if csz.Y >= 8 and csz.Y < sz.Y * 0.92 and csz.X >= 8 then
									table.insert(candidates, child)
								end
							end
						end
						-- If direct children didn't yield both movable parts, check shallow descendants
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
							local zone: GuiObject? = nil
							local fish: GuiObject? = nil
							local bestZoneScore = -1
							local bestFishScore = -1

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

function AutoFishing:playReelMinigame()
	local startAt = os.clock()
	local prevFishN: number? = nil
	local prevZoneN: number? = nil
	local smoothFishV = 0
	local smoothZoneV = 0
	local prevTime = startAt
	local lastToggleAt = 0
	local nextMinHold = 0.08
	local trackObj: GuiObject? = nil
	local zoneBar: GuiObject? = nil
	local fishMarker: GuiObject? = nil
	local lockedReported = false
	local blacklist: { [Instance]: boolean } = {}
	local lockStartAt = 0
	local minZoneY, maxZoneY = math.huge, -math.huge
	local minFishY, maxFishY = math.huge, -math.huge
	local outOfZoneSec = 0
	local fallbackOutSince = 0
	local fallbackDir = true

	while self.running and self.config.ENABLED and self.bridge.state == "reel" do
		local now = os.clock()
		if (now - startAt) > self.config.REEL_TIMEOUT then
			break
		end

		if not trackObj or not trackObj.Parent or not zoneBar or not zoneBar.Parent or not fishMarker or not fishMarker.Parent then
			trackObj, zoneBar, fishMarker = self:findReelElements(blacklist)
			prevFishN = nil
			prevZoneN = nil
			smoothFishV = 0
			smoothZoneV = 0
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
				self:setStatus("กำลังดึงปลา (ล็อกโซน ✓)")
			end

			local zY = zoneBar.AbsolutePosition.Y
			local fY = fishMarker.AbsolutePosition.Y
			if zY < minZoneY then minZoneY = zY end
			if zY > maxZoneY then maxZoneY = zY end
			if fY < minFishY then minFishY = fY end
			if fY > maxFishY then maxFishY = fY end

			if self.bridge.inZone then
				outOfZoneSec = 0
			else
				outOfZoneSec += dt
			end

			-- Live Motion Watchdog: detect if we accidentally locked onto a static decorative GUI element
			local lockAge = now - lockStartAt
			if (lockAge > 0.85 and (maxZoneY - minZoneY) < 1.5) or (outOfZoneSec > 1.0 and (maxFishY - minFishY) < 1.0) then
				if (maxZoneY - minZoneY) < 1.5 then
					blacklist[zoneBar] = true
				end
				if (maxFishY - minFishY) < 1.0 then
					blacklist[fishMarker] = true
				end
				trackObj = nil
				zoneBar = nil
				fishMarker = nil
				lockedReported = false
				RunService.Heartbeat:Wait()
				continue
			end

			local trackTop = trackObj.AbsolutePosition.Y
			local trackH = trackObj.AbsoluteSize.Y

			-- Normalized [0 = top, 1 = bottom] coordinates
			local zoneN = (zY + zoneBar.AbsoluteSize.Y * 0.5 - trackTop) / trackH
			local fishN = (fY + fishMarker.AbsoluteSize.Y * 0.5 - trackTop) / trackH

			-- Ultra-crisp velocity filter (~21ms time constant) for tight 3-4s catch lock
			local alpha = 1 - math.exp(-dt * 48)
			if prevFishN ~= nil and prevZoneN ~= nil then
				local rawFishV = math.clamp((fishN - prevFishN) / dt, -5.5, 5.5)
				local rawZoneV = math.clamp((zoneN - prevZoneN) / dt, -5.5, 5.5)
				smoothFishV = smoothFishV + (rawFishV - smoothFishV) * alpha
				smoothZoneV = smoothZoneV + (rawZoneV - smoothZoneV) * alpha
			end
			prevFishN = fishN
			prevZoneN = zoneN

			local halfZoneN = (zoneBar.AbsoluteSize.Y * 0.5) / trackH
			local minCenter = halfZoneN + 0.01
			local maxCenter = 1 - halfZoneN - 0.01

			-- Tight Dual-Regime PD: locks fish dead-center (~98-100% inZone -> ~3-4s finish)
			local distFromCenter = math.abs(fishN - zoneN)
			local chasing = (not self.bridge.inZone) or (distFromCenter > halfZoneN * 0.38) or (math.abs(smoothFishV) > 0.22)

			local targetN: number
			local predZoneN: number
			local deadband: number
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
			local desiredHold: boolean? = nil

			if fishN <= minCenter + 0.020 then
				desiredHold = true
			elseif fishN >= maxCenter - 0.020 and zoneN >= maxCenter - 0.030 and smoothZoneV >= -0.06 then
				desiredHold = false
			elseif err > deadband then
				desiredHold = true
			elseif err < -deadband then
				desiredHold = false
			end

			if desiredHold ~= nil and desiredHold ~= self.mouseHeld then
				local minGap = if chasing then randRange(0.018, 0.028) else nextMinHold
				if (now - lastToggleAt) >= minGap then
					self:setMouseHeld(desiredHold)
					lastToggleAt = now
					nextMinHold = randRange(0.038, 0.055)
				end
			end
		else
			-- Smart fallback if FishingGui structure ever couldn't be locked
			self:setStatus("กำลังดึงปลา (โหมดสำรอง)")
			if self.bridge.inZone then
				fallbackOutSince = 0
				-- Gentle hover feathering to keep bar floating inside zone
				if (now - lastToggleAt) >= 0.085 then
					self:setMouseHeld(not self.mouseHeld)
					lastToggleAt = now
				end
			else
				if fallbackOutSince == 0 then
					fallbackOutSince = now
					fallbackDir = not self.mouseHeld
					self:setMouseHeld(fallbackDir)
					lastToggleAt = now
				elseif (now - fallbackOutSince) >= 0.35 then
					fallbackDir = not fallbackDir
					fallbackOutSince = now
					self:setMouseHeld(fallbackDir)
					lastToggleAt = now
				end
			end
		end

		RunService.Heartbeat:Wait()
	end

	self:setMouseHeld(false)
end

function AutoFishing:hookBiteAndReel()
	self:setStatus("ปลากินเบ็ด! กดดึง...")
	task.wait(randRange(0.05, 0.10))
	self:clickOnce()

	-- Direct immediate Heartbeat handoff to reel minigame (works cleanly when Alt-Tabbed too)
	local waitReelT0 = os.clock()
	while self.running and self.config.ENABLED and (os.clock() - waitReelT0) < 1.0 do
		if self.bridge.state == "reel" then
			self:playReelMinigame()
			task.wait(randRange(0.35, 0.52))
			return
		elseif self.bridge.state == "idle" and (os.clock() - waitReelT0) > 0.45 then
			return
		end
		RunService.Heartbeat:Wait()
	end
end

function AutoFishing:stepLoop()
	if not self.config.ENABLED then
		self:setMouseHeld(false)
		task.wait(0.35)
		return
	end

	local _, hum, hrp = self:getCharParts()
	if not hum or not hrp then
		self:setMouseHeld(false)
		self:setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	-- 1) Check bag full -> sell fish (guard against bag full of non-fish items)
	if self:isBagFull() and self.bridge.state ~= "reel" then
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
		-- Smoothly turn toward water direction saved in FishingSpot
		local curLook = hrp.CFrame.LookVector
		local targetLook = self.fishingSpot.LookVector
		local flatCur = Vector3.new(curLook.X, 0, curLook.Z)
		local flatTgt = Vector3.new(targetLook.X, 0, targetLook.Z)
		if flatCur.Magnitude > 0.01 and flatTgt.Magnitude > 0.01 and flatCur.Unit:Dot(flatTgt.Unit) < 0.96 then
			smoothFace(hrp, flatTgt, 0.24)
			task.wait(randRange(0.18, 0.30))
		end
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
		task.wait(randRange(0.35, 0.52))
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
			task.wait(randRange(0.45, 0.65))
			return
		end

		if self.onRequestClosePanel then
			self.onRequestClosePanel()
			task.wait(0.14)
		end

		local jitteredPower = self.config.CAST_POWER + randRange(-3, 3)
		local targetPower = math.clamp(jitteredPower / 100, 0.2, 0.98)
		self:setStatus(string.format("ง้างเบ็ด (%d%%)...", math.floor(targetPower * 100 + 0.5)))
		self:setMouseHeld(true)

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
			elseif (os.clock() - castT0) > 0.5 and not chargeStarted then
				-- Click wasn't picked up (e.g. still on cooldown); release and retry cleanly
				break
			end
			task.wait(0.03)
		end
		self:setMouseHeld(false)

		if not chargeStarted then
			task.wait(0.45)
			return
		end

		task.wait(randRange(0.45, 0.65))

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
				task.wait(randRange(0.35, 0.52))
				return
			elseif s == "idle" and (os.clock() - waitT0) > 1.8 then
				-- Cast missed water or cancelled
				break
			end
			task.wait(0.04)
		end
		return
	end

	-- Waiting / casting
	self:setStatus("รอปลากินเบ็ด...")
	task.wait(0.08)
end

function AutoFishing:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if not nextState then
		self:setMouseHeld(false)
		local _, hum, hrp = self:getCharParts()
		if hum and hrp then
			hum:MoveTo(hrp.Position)
		end
		self:setStatus("ปิดอยู่")
	else
		self.bagAction:FireServer("ready")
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
		Size = UDim2.new(0.38, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, actionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, autoSellBtn)

	local fastSellBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.34, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, actionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, fastSellBtn)

	local sellNowBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(0.28, -2, 1, 0),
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

	make("TextLabel", {
		LayoutOrder = 7,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		TextWrapped = true,
		FontFace = ThaiUI.Font.Body,
		Text = "ยืนหันหน้าลงน้ำแล้วกด Set จุดตก · ยืนหน้าป้ายรับซื้อปลาแล้วกด Set จุดขาย",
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
		autoSellBtn.Text = if self.config.AUTO_SELL then "เต็ม→ขาย: เปิด" else "เต็ม→ขาย: ปิด"
		fastSellBtn.BackgroundColor3 = self.config.FAST_SELL and Color.Jade or Color.WoodLight
		fastSellBtn.Text = if self.config.FAST_SELL then "ขายทันที ⚡" else "กด UI จริง"
	end
end

function AutoFishing:start()
	if self.running then
		return
	end
	self.running = true

	-- Track exact bag usage & fish count from ThaiBag.Remotes.Sync
	table.insert(self.connections, self.bagSync.OnClientEvent:Connect(function(data: any)
		if type(data) ~= "table" then
			return
		end
		if type(data.cap) == "number" then
			self.bagCap = math.max(1, math.floor(data.cap))
		end
		if type(data.bag) == "table" then
			local used = 0
			local fishCount = 0
			for i = 1, self.bagCap do
				local slotItem = data.bag[i]
				if slotItem and slotItem ~= false then
					used += 1
					if type(slotItem) == "table" then
						local id = slotItem.id or slotItem.key
						if (type(id) == "string" and self.fishDB.Fish and self.fishDB.Fish[id]) or slotItem.w ~= nil then
							fishCount += 1
						end
					end
				end
			end
			self.bagUsed = used
			self.fishInBag = fishCount
			self.hasBagSynced = true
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

	-- Reset local mouseHeld mirror when Alt-Tabbing out so controller re-asserts hold cleanly on next Heartbeat
	table.insert(self.connections, UserInputService.WindowFocusReleased:Connect(function()
		self.mouseHeld = false
	end))

	-- Request initial bag snapshot
	pcall(function()
		self.bagAction:FireServer("ready")
	end)

	self.loopThread = task.spawn(function()
		while self.running do
			self:stepLoop()
		end
	end)
end

function AutoFishing:destroy()
	self.running = false
	self:setMouseHeld(false)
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
