--!strict
--[[
	AutoFishing Module (ตกปลา + ขายปลาออโต้)
	- Configurable Hotbar rod slot (default Slot 3 for FishingRod_Naga)
	- Set Fishing Spot (CFrame: position + facing direction) & Set Sell Spot (CFrame)
	- Uses FishingAnimator.Bridge live state ("idle"/"charging"/"waiting"/"bite"/"reel"/"catching")
	- 60 FPS PD-controller tracks PlayerGui.FishingGui green catch zone vs fish marker
	- Monitors ThaiBag.Remotes.Sync for bag-full detection, walks to Sell Spot,
	  sells all fish via FishBuyer.Trade ("SellAll"), and returns to Fishing Spot.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")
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
	SELL_RESERVE_SLOTS: number, -- เว้นช่องว่างกี่ช่องก่อนไปขาย (0 = เต็มเป๊ะ)
	WAIT_BITE_TIMEOUT: number,  -- รอปลากินนานสุดกี่วิแล้วค่อยเหวี่ยงใหม่
	REEL_TIMEOUT: number,       -- กันค้างในมินิเกม
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	ROD_SLOT = 3,
	CAST_POWER = 75,
	AUTO_SELL = true,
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
		RunService.RenderStepped:Wait()
	end
	if hrp.Parent then
		hrp.CFrame = CFrame.new(hrp.Position) * endRot
	end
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
		lastBuyerData = nil :: any,
		lastBuyerAt = 0,
		mouseHeld = false,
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

function AutoFishing:setMouseHeld(isDown: boolean)
	if self.mouseHeld == isDown then
		return
	end
	self.mouseHeld = isDown

	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	local x = math.floor(vp.X * 0.25)
	local y = math.floor(vp.Y * 0.45)

	local ok = pcall(function()
		VirtualInputManager:SendMouseButtonEvent(x, y, 0, isDown, game, 1)
	end)
	if not ok then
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
	task.wait(0.07)
	self:setMouseHeld(false)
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
		-- Direct MoveTo fallback for short open distances
		hum:MoveTo(targetPos)
		local t0 = os.clock()
		while self.running and (os.clock() - t0) < 8 do
			_, hum, hrp = self:getCharParts()
			if not hum or not hrp then
				return false
			end
			if (hrp.Position - targetPos).Magnitude <= arriveRadius then
				hum:MoveTo(hrp.Position)
				return true
			end
			task.wait(0.15)
		end
		return (hrp.Position - targetPos).Magnitude <= arriveRadius + 2
	end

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
		while self.running and (os.clock() - wpStart) < 4 do
			_, hum, hrp = self:getCharParts()
			if not hum or not hrp then
				return false
			end
			local dx = wp.Position.X - hrp.Position.X
			local dz = wp.Position.Z - hrp.Position.Z
			if math.sqrt(dx * dx + dz * dz) <= 3.5 then
				break
			end
			task.wait(0.1)
		end
	end

	_, hum, hrp = self:getCharParts()
	if hum and hrp then
		hum:MoveTo(hrp.Position)
		return (hrp.Position - targetPos).Magnitude <= arriveRadius + 3
	end
	return false
end

function AutoFishing:triggerNearestBuyerPrompt(origin: Vector3)
	local bestPrompt: ProximityPrompt? = nil
	local bestDist = self.buyerConfig.MaxDistance + 6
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

	if bestPrompt then
		local okFire = pcall(function()
			local fn = (getfenv() :: any).fireproximityprompt
			if type(fn) == "function" then
				fn(bestPrompt)
			else
				error("no fireproximityprompt")
			end
		end)
		if not okFire then
			local key = (bestPrompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown) and bestPrompt.KeyboardKeyCode or Enum.KeyCode.E
			pcall(function()
				VirtualInputManager:SendKeyEvent(true, key, false, game)
				task.wait(0.08)
				VirtualInputManager:SendKeyEvent(false, key, false, game)
			end)
		end
	end
end

function AutoFishing:sellAllFishNow(): boolean
	self:setMouseHeld(false)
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
		smoothFace(hrp, self.sellSpot.LookVector, 0.24)
	end

	-- Natural brief pause before interacting with the Fish Buyer NPC
	task.wait(randRange(0.35, 0.55))
	self:setStatus("เปิดหน้าร้านรับซื้อปลา...")
	local prevOpenAt = self.lastBuyerAt
	if hrp then
		self:triggerNearestBuyerPrompt(hrp.Position)
	end

	-- Wait for FishBuyer.Open payload + smooth UI open animation
	local t0 = os.clock()
	while (os.clock() - t0) < 1.5 and self.lastBuyerAt == prevOpenAt do
		task.wait(0.08)
	end
	task.wait(randRange(0.45, 0.7))

	local payload: any = nil
	if self.lastBuyerData and type(self.lastBuyerData.fish) == "table" and #self.lastBuyerData.fish > 0 then
		payload = {
			count = #self.lastBuyerData.fish,
			total = tonumber(self.lastBuyerData.total) or 0,
		}
	else
		payload = {
			count = math.max(1, self.fishInBag),
			total = 0,
		}
	end

	self:setStatus(string.format("กำลังขายปลา %d ตัว...", payload.count))
	pcall(function()
		self.buyerTrade:InvokeServer("SellAll", payload)
	end)

	-- Let sell toast & coin animation play cleanly before closing UI
	task.wait(randRange(0.6, 0.85))
	pcall(function()
		VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Escape, false, game)
		task.wait(0.07)
		VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Escape, false, game)
	end)

	-- Request fresh bag sync and pause naturally before walking back
	self.bagAction:FireServer("ready")
	task.wait(randRange(0.45, 0.65))
	self:setStatus("ขายปลาเรียบร้อย → เดินกลับจุดตกปลา")
	return true
end

-- Locate vertical catch track, zone bar (any color: green/brown/amber), and fish marker inside PlayerGui.FishingGui
function AutoFishing:findReelElements(): (GuiObject?, GuiObject?, GuiObject?)
	local fg = PlayerGui:FindFirstChild("FishingGui")
	if not fg then
		return nil, nil, nil
	end

	local bestTrack: GuiObject? = nil
	local bestZone: GuiObject? = nil
	local bestFish: GuiObject? = nil
	local bestTrackX = math.huge

	for _, desc in ipairs(fg:GetDescendants()) do
		if desc:IsA("GuiObject") and desc.Visible then
			local sz = desc.AbsoluteSize
			-- Left catch track is tall & wider than the thin right-side progress bar (~10-14px)
			if sz.Y >= 100 and sz.X >= 18 and sz.X <= 95 then
				-- Collect direct visible movable children first (color-independent: handles green AND brown/orange out-of-zone states)
				local candidates: { GuiObject } = {}
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("GuiObject") and child.Visible then
						local csz = child.AbsoluteSize
						if csz.Y >= 8 and csz.Y < sz.Y * 0.90 and csz.X >= 8 then
							table.insert(candidates, child)
						end
					end
				end

				if #candidates >= 2 then
					local zone: GuiObject? = nil
					local fish: GuiObject? = nil
					local bestZoneScore = -1
					local bestFishScore = -1

					for _, child in ipairs(candidates) do
						local csz = child.AbsoluteSize
						local lname = string.lower(child.Name)
						local zScore = 0
						if string.find(lname, "zone") or string.find(lname, "catch") or string.find(lname, "bar") or string.find(lname, "green") then
							zScore += 80
						end
						-- Zone bar is tall (>= 14% of track) and spans most of the track width
						if csz.Y >= sz.Y * 0.14 and csz.Y <= sz.Y * 0.85 and csz.X >= sz.X * 0.45 then
							zScore += 40 + (csz.Y / sz.Y) * 30
						end
						if zScore > bestZoneScore then
							bestZoneScore = zScore
							zone = child
						end
					end

					if zone then
						for _, child in ipairs(candidates) do
							if child ~= zone then
								local csz = child.AbsoluteSize
								if csz.Y <= sz.Y * 0.32 and csz.Y < zone.AbsoluteSize.Y * 0.95 then
									local lname = string.lower(child.Name)
									local fScore = 10
									if string.find(lname, "fish") or string.find(lname, "target") or string.find(lname, "marker") or string.find(lname, "icon") then
										fScore += 100
									end
									if child:IsA("ImageLabel") or child:FindFirstChildWhichIsA("ImageLabel") then
										fScore += 45
									elseif child:IsA("TextLabel") or child:FindFirstChildWhichIsA("TextLabel") then
										fScore += 35
									end
									-- Prefer smaller square-ish fish icon over decorative bars
									local aspect = csz.X / math.max(1, csz.Y)
									if aspect >= 0.45 and aspect <= 2.2 then
										fScore += 20
									end
									if fScore > bestFishScore then
										bestFishScore = fScore
										fish = child
									end
								end
							end
						end
					end

					-- Prefer leftmost valid track (catch track sits left of progress bar)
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
	local nextMinHold = 0.1
	local trackObj: GuiObject? = nil
	local zoneBar: GuiObject? = nil
	local fishMarker: GuiObject? = nil
	local lockedReported = false

	while self.running and self.config.ENABLED and self.bridge.state == "reel" do
		if (os.clock() - startAt) > self.config.REEL_TIMEOUT then
			break
		end

		if not trackObj or not trackObj.Parent or not zoneBar or not zoneBar.Parent or not fishMarker or not fishMarker.Parent then
			trackObj, zoneBar, fishMarker = self:findReelElements()
			prevFishN = nil
			prevZoneN = nil
			smoothFishV = 0
			smoothZoneV = 0
			lockedReported = false
		end

		local now = os.clock()
		local dt = math.clamp(now - prevTime, 0.004, 0.05)
		prevTime = now

		if trackObj and zoneBar and fishMarker and zoneBar.Visible and fishMarker.Visible and trackObj.AbsoluteSize.Y > 40 then
			if not lockedReported then
				lockedReported = true
				self:setStatus("กำลังดึงปลา (ล็อกโซนสมูท ✓)")
			end

			local trackTop = trackObj.AbsolutePosition.Y
			local trackH = trackObj.AbsoluteSize.Y

			-- Normalized [0 = top, 1 = bottom] coordinates
			local zoneN = (zoneBar.AbsolutePosition.Y + zoneBar.AbsoluteSize.Y * 0.5 - trackTop) / trackH
			local fishN = (fishMarker.AbsolutePosition.Y + fishMarker.AbsoluteSize.Y * 0.5 - trackTop) / trackH

			-- Smooth velocity filter (~32ms time constant)
			local alpha = 1 - math.exp(-dt * 32)
			if prevFishN ~= nil and prevZoneN ~= nil then
				local rawFishV = math.clamp((fishN - prevFishN) / dt, -4.5, 4.5)
				local rawZoneV = math.clamp((zoneN - prevZoneN) / dt, -4.5, 4.5)
				smoothFishV = smoothFishV + (rawFishV - smoothFishV) * alpha
				smoothZoneV = smoothZoneV + (rawZoneV - smoothZoneV) * alpha
			end
			prevFishN = fishN
			prevZoneN = zoneN

			local halfZoneN = (zoneBar.AbsoluteSize.Y * 0.5) / trackH
			local minCenter = halfZoneN + 0.01
			local maxCenter = 1 - halfZoneN - 0.01
			local targetN = math.clamp(fishN + smoothFishV * 0.05, minCenter, maxCenter)

			-- Second-order braking curve with generous comfort deadband inside the green zone
			local brakingN = zoneN + smoothZoneV * 0.14 + (smoothZoneV * math.abs(smoothZoneV)) * 0.09
			local err = brakingN - targetN
			local comfortBand = math.clamp(halfZoneN * 0.24, 0.025, 0.075)
			local nearEscape = math.abs(fishN - zoneN) > (halfZoneN * 0.72)

			local desiredHold: boolean? = nil
			if fishN <= minCenter + 0.015 then
				desiredHold = true
			elseif fishN >= maxCenter - 0.015 and zoneN >= maxCenter - 0.04 and smoothZoneV >= -0.15 then
				desiredHold = false
			elseif err > comfortBand then
				desiredHold = true
			elseif err < -comfortBand then
				desiredHold = false
			end

			-- Rate-limit press/release cadence to smooth human-paced taps (95-135ms normal, 45ms emergency)
			if desiredHold ~= nil and desiredHold ~= self.mouseHeld then
				local minGap = if nearEscape then 0.045 else nextMinHold
				if (now - lastToggleAt) >= minGap then
					self:setMouseHeld(desiredHold)
					lastToggleAt = now
					nextMinHold = randRange(0.095, 0.135)
				end
			end
		else
			self:setStatus("กำลังดึงปลา (Fallback ⚠)")
			if (now - lastToggleAt) >= 0.12 then
				self:setMouseHeld(not self.bridge.inZone)
				lastToggleAt = now
			end
		end

		RunService.RenderStepped:Wait()
	end

	self:setMouseHeld(false)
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

	-- 1) Check bag full -> sell fish
	if self:isBagFull() and self.bridge.state ~= "reel" then
		self:sellAllFishNow()
		return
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
			task.wait(randRange(0.2, 0.35))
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
		task.wait(randRange(0.75, 1.15))
		return
	end

	-- 5) Handle bite with natural reaction delay (well inside 3s BiteWindow)
	if state == "bite" then
		self:setStatus("ปลากินเบ็ด! กดดึง...")
		task.wait(randRange(0.16, 0.30))
		self:clickOnce()
		task.wait(0.25)
		return
	end

	-- 6) Charge & cast if idle
	if not state or state == "idle" or state == "catching" then
		if state == "catching" then
			self:setStatus("จับปลาสำเร็จ!")
			task.wait(randRange(0.85, 1.25))
			return
		end

		if self.onRequestClosePanel then
			self.onRequestClosePanel()
		end

		local jitteredPower = self.config.CAST_POWER + randRange(-3, 3)
		local targetPower = math.clamp(jitteredPower / 100, 0.2, 0.98)
		self:setStatus(string.format("ง้างเบ็ด (%d%%)...", math.floor(targetPower * 100 + 0.5)))
		self:setMouseHeld(true)

		local castT0 = os.clock()
		while self.running and self.config.ENABLED and (os.clock() - castT0) < 1.5 do
			local p = tonumber(self.bridge.power) or 0
			if self.bridge.state == "charging" and p >= targetPower then
				break
			end
			if self.bridge.state == "waiting" or self.bridge.state == "bite" or self.bridge.state == "reel" then
				break
			end
			task.wait(0.03)
		end
		self:setMouseHeld(false)
		task.wait(randRange(0.5, 0.7))

		-- Wait for bite
		self:setStatus("รอปลากินเบ็ด...")
		local waitT0 = os.clock()
		while self.running and self.config.ENABLED and (os.clock() - waitT0) < self.config.WAIT_BITE_TIMEOUT do
			local s = self.bridge.state
			if s == "bite" then
				self:setStatus("ปลากินเบ็ด! กดดึง!")
				task.wait(randRange(0.16, 0.30))
				self:clickOnce()
				task.wait(0.22)
				break
			elseif s == "reel" then
				break
			elseif s == "idle" and (os.clock() - waitT0) > 1.8 then
				-- Cast missed water or cancelled
				break
			end
			task.wait(0.05)
		end
		return
	end

	-- Waiting / casting
	self:setStatus("รอปลากินเบ็ด...")
	task.wait(0.1)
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

	-- Row 4: Auto-Sell toggle + Sell Now button
	local actionRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, actionRow)

	local autoSellBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.58, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 11,
		TextColor3 = Color.Ivory,
	}, actionRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, autoSellBtn)

	local sellNowBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.42, -3, 1, 0),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "ขายปลาตอนนี้",
		TextSize = 11,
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
	table.insert(self.connections, sellNowBtn.Activated:Connect(function()
		task.spawn(function()
			self:sellAllFishNow()
		end)
	end))

	return function()
		local fTag = if self.fishingSpot then "✓" else "✗"
		local sTag = if self.sellSpot then "✓" else "Auto"
		bagLbl.Text = string.format("กระเป๋า %d/%d · เบ็ดช่อง %d · จุดตก:%s จุดขาย:%s", self.bagUsed, self.bagCap, self.config.ROD_SLOT, fTag, sTag)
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
		autoSellBtn.Text = if self.config.AUTO_SELL then "เต็มแล้วไปขาย: เปิด" else "เต็มแล้วไปขาย: ปิด"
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
