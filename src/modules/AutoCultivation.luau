--!strict
--[[
	AutoCultivation Module (วิชากาย / ฝึกกำลังกาย)
	Automates all 4 PhysicalCultivation lines cleanly using exact Config contracts:
	1. Strength   (พลังหมัด): Auto-equip fists, face nearest CultPunchTarget, punch M1
	2. Durability (ความทนทาน): Auto-brace on exact server ram timestamp ("ram" -> "brace")
	3. TrackRun   (พละกำลัง + ความว่องไว): Smoothly sprint around Config.TRACK rounded-rect centerline
	4. FreeRun    (พละกำลัง): Sprint in a smooth circle anywhere on foot
	Includes Auto-Rest safety (pauses & walks to CultRestSpot before fatigue/injury hits FAINT=100)
	and optional Auto-Promote when rank requirements are met.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer

local AutoCultivation = {}
AutoCultivation.__index = AutoCultivation

export type Config = {
	ENABLED: boolean,
	MODE: string,             -- "Strength" | "Durability" | "TrackRun" | "FreeRun"
	AUTO_REST: boolean,       -- พักอัตโนมัติเมื่อความล้า/บาดเจ็บสูงกันสลบ
	REST_AT_PCT: number,      -- เริ่มพักเมื่อความล้าหรือบาดเจ็บ >= ค่านี้ (DANGER = 70)
	RESUME_AT_PCT: number,    -- กลับมาฝึกเมื่อความล้าและบาดเจ็บ <= ค่านี้
	AUTO_PROMOTE: boolean,    -- กดเลื่อนขั้นอัตโนมัติเมื่อเงื่อนไขครบ
	PUNCH_INTERVAL: number,   -- จังหวะต่อย (>= PUNCH_MIN_GAP 0.28)
	SPRINT_SPEED: number,     -- ความเร็ววิ่งบนลู่ (อยู่ในช่วง [18, 31.9] ของ RUN config)
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	MODE = "Strength",
	AUTO_REST = true,
	REST_AT_PCT = 65,
	RESUME_AT_PCT = 15,
	AUTO_PROMOTE = true,
	PUNCH_INTERVAL = 0.36,
	SPRINT_SPEED = 25,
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

local function buildTrackWaypoints(track: any): { Vector3 }
	local cx = track.Center.X
	local cy = track.Center.Y
	local cz = track.Center.Z
	local ix = track.HalfX - track.Corner
	local iz = track.HalfZ - track.Corner
	local r = track.Corner

	local pts: { Vector3 } = {}
	local corners = {
		{ x = cx + ix, z = cz + iz, a0 = 0, a1 = math.pi * 0.5 },
		{ x = cx - ix, z = cz + iz, a0 = math.pi * 0.5, a1 = math.pi },
		{ x = cx - ix, z = cz - iz, a0 = math.pi, a1 = math.pi * 1.5 },
		{ x = cx + ix, z = cz - iz, a0 = math.pi * 1.5, a1 = math.pi * 2.0 },
	}
	for _, c in ipairs(corners) do
		for step = 0, 4 do
			local a = c.a0 + (c.a1 - c.a0) * (step / 4)
			table.insert(pts, Vector3.new(c.x + math.cos(a) * r, cy, c.z + math.sin(a) * r))
		end
	end
	return pts
end

function AutoCultivation.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local cultFolder = ReplicatedStorage:WaitForChild("PhysicalCultivation")
	local cultConfig = require(cultFolder:WaitForChild("Config") :: ModuleScript) :: any
	local remotes = cultFolder:WaitForChild("Remotes")
	local cultRequest = remotes:WaitForChild("Request") :: RemoteFunction
	local cultEvent = remotes:WaitForChild("Event") :: RemoteEvent

	local combatFolder = ReplicatedStorage:WaitForChild("Combat")
	local combatInput = combatFolder:WaitForChild("Remotes"):WaitForChild("CombatInput") :: RemoteEvent
	local okCC, combatController = pcall(function()
		return require(combatFolder:WaitForChild("Client"):WaitForChild("CombatController") :: ModuleScript)
	end)

	local self = setmetatable({
		config = cfg :: Config,
		cultConfig = cultConfig,
		cultRequest = cultRequest,
		cultEvent = cultEvent,
		combatInput = combatInput,
		combatController = if okCC then combatController else nil,
		trackWaypoints = buildTrackWaypoints(cultConfig.TRACK),
		trackIndex = 1,
		freeOrigin = nil :: Vector3?,
		freeAngle = 0,
		state = nil :: any,
		isResting = false,
		isBracing = false,
		statusText = "ปิดอยู่",
		lastPunchAt = 0,
		lastStatePollAt = 0,
		lastPromoteCheckAt = 0,
		running = false,
		sprintingNow = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoCultivation)

	return self
end

function AutoCultivation:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoCultivation:getCharParts(): (Model?, Humanoid?, BasePart?)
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

function AutoCultivation:fetchState()
	local ok, res = pcall(self.cultRequest.InvokeServer, self.cultRequest, "get")
	if ok and type(res) == "table" and res.state then
		self.state = res.state
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoCultivation:getNearestTagged(tagName: string, origin: Vector3): (Instance?, Vector3?, number)
	local bestInst: Instance? = nil
	local bestPos: Vector3? = nil
	local bestDist = math.huge

	for _, inst in ipairs(CollectionService:GetTagged(tagName)) do
		if inst:IsDescendantOf(workspace) then
			local pos: Vector3? = nil
			if inst:IsA("BasePart") then
				pos = inst.Position
			elseif inst:IsA("Model") then
				local cf = inst:GetBoundingBox()
				pos = cf.Position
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

function AutoCultivation:tryAutoPromote()
	if not self.config.AUTO_PROMOTE or not self.state then
		return
	end
	local now = os.clock()
	if (now - self.lastPromoteCheckAt) < 4 then
		return
	end
	self.lastPromoteCheckAt = now

	local linesToCheck: { string } = if self.config.MODE == "TrackRun"
		then { "Stamina", "Agility" }
		elseif self.config.MODE == "FreeRun" then { "Stamina" }
		else { self.config.MODE }

	for _, line in ipairs(linesToCheck) do
		local rank = (self.state.ranks and self.state.ranks[line]) or 1
		local nextSpec = self.cultConfig.PROMOTE[line] and self.cultConfig.PROMOTE[line][rank + 1]
		if nextSpec then
			local statsMet = true
			for _, req in ipairs(nextSpec.need) do
				local cur = (self.state.stats and self.state.stats[req[1]]) or 0
				if cur < req[2] then
					statsMet = false
					break
				end
			end
			local questMet = (not nextSpec.quest) or (self.state.quests and self.state.quests[line .. "_" .. (rank + 1)] ~= nil)
			if statsMet and questMet then
				local ok, res = pcall(self.cultRequest.InvokeServer, self.cultRequest, "promote", line)
				if ok and type(res) == "table" and res.state then
					self.state = res.state
					if self.onChangeCallback then
						self.onChangeCallback()
					end
				end
			end
		end
	end
end

function AutoCultivation:shouldRest(): boolean
	if not self.config.AUTO_REST or not self.state then
		return false
	end
	local fat = tonumber(self.state.fatigue) or 0
	local inj = tonumber(self.state.injury) or 0
	local rec = tonumber(self.state.recover) or 0

	if rec > 0 then
		self.isResting = true
		return true
	end
	if self.isResting then
		if fat <= self.config.RESUME_AT_PCT and inj <= self.config.RESUME_AT_PCT then
			self.isResting = false
			return false
		end
		return true
	end
	if fat >= self.config.REST_AT_PCT or inj >= self.config.REST_AT_PCT then
		self.isResting = true
		return true
	end
	return false
end

function AutoCultivation:doRest(hum: Humanoid, hrp: BasePart)
	self.sprintingNow = false
	local _, restPos, dist = self:getNearestTagged(self.cultConfig.TAG.Rest, hrp.Position)
	if restPos and dist > 4.5 and dist < 160 then
		self:setStatus("ความล้าสูง → เดินไปจุดพักฟื้น")
		hum:MoveTo(restPos)
	else
		hum:MoveTo(hrp.Position)
		local fat = math.floor((self.state and self.state.fatigue) or 0)
		local inj = math.floor((self.state and self.state.injury) or 0)
		self:setStatus(string.format("กำลังพักฟื้น (ล้า %d%% / บาดเจ็บ %d%%)", fat, inj))
	end
	task.wait(0.6)
end

function AutoCultivation:doStrength(char: Model, hum: Humanoid, hrp: BasePart)
	self.sprintingNow = false
	local _, bagPos, dist = self:getNearestTagged(self.cultConfig.TAG.Punch, hrp.Position)
	if not bagPos then
		self:setStatus("ไม่พบกระสอบทราย (ไปที่โรงฝึกวิชากาย)")
		task.wait(0.8)
		return
	end

	-- Unequip tools and toggle fists on
	if char:FindFirstChildOfClass("Tool") then
		hum:UnequipTools()
		task.wait(0.15)
	end
	if char:GetAttribute("FistsEquipped") ~= true then
		self.combatInput:FireServer("ToggleFists")
		task.wait(0.35)
		return
	end

	if dist > 4.4 then
		self:setStatus(string.format("เดินไปกระสอบทราย (%dm)", math.floor(dist + 0.5)))
		local dir = Vector3.new(hrp.Position.X - bagPos.X, 0, hrp.Position.Z - bagPos.Z)
		local standOffset = if dir.Magnitude > 0.1 then dir.Unit * 3.0 else Vector3.new(0, 0, 3.0)
		hum:MoveTo(Vector3.new(bagPos.X + standOffset.X, bagPos.Y, bagPos.Z + standOffset.Z))
		task.wait(0.25)
		return
	end

	hum:MoveTo(hrp.Position)
	local lookTarget = Vector3.new(bagPos.X, hrp.Position.Y, bagPos.Z)
	if (lookTarget - hrp.Position).Magnitude > 0.25 then
		hrp.CFrame = CFrame.lookAt(hrp.Position, lookTarget)
	end

	self:setStatus("กำลังฝึกพลังหมัด (ต่อยเป้า)")
	local now = os.clock()
	if (now - self.lastPunchAt) >= self.config.PUNCH_INTERVAL then
		self.lastPunchAt = now
		if self.combatController and self.combatController.Press then
			pcall(function()
				self.combatController.Press("M1")
				task.delay(0.08, function()
					if self.combatController.Release then
						self.combatController.Release("M1")
					end
				end)
			end)
		else
			self.combatInput:FireServer("M1", "Light")
		end
	end
	task.wait(0.1)
end

function AutoCultivation:doDurability(hum: Humanoid, hrp: BasePart)
	self.sprintingNow = false
	if self.isBracing then
		self:setStatus("กำลังตั้งรับซุงอัตโนมัติ (ตรงจังหวะ)")
		task.wait(0.25)
		return
	end

	local station, pos, dist = self:getNearestTagged(self.cultConfig.TAG.Brace, hrp.Position)
	if not station or not pos then
		self:setStatus("ไม่พบซุงทดสอบ (ไปที่โรงฝึกวิชากาย)")
		task.wait(0.8)
		return
	end

	if dist > 6 then
		self:setStatus(string.format("เดินไปซุงทดสอบ (%dm)", math.floor(dist + 0.5)))
		hum:MoveTo(pos)
		task.wait(0.3)
		return
	end

	hum:MoveTo(hrp.Position)
	self:setStatus("พร้อมตั้งรับอัตโนมัติ (กด E ที่ซุงเพื่อเริ่ม)")
	task.wait(0.4)
end

function AutoCultivation:doTrackRun(hum: Humanoid, hrp: BasePart)
	if hum.Sit or hum.SeatPart then
		self.sprintingNow = false
		self:setStatus("ลงจากพาหนะก่อน (ขี่ม้าไม่นับวิ่ง)")
		task.wait(0.5)
		return
	end

	local trackCenter = self.cultConfig.TRACK.Center
	local distCenter = (hrp.Position - trackCenter).Magnitude
	if distCenter > 130 then
		self.sprintingNow = false
		self:setStatus("อยู่นอกโรงฝึก (ไปที่ลู่วิ่ง หรือเปลี่ยนเป็น วิ่งทุกที่)")
		task.wait(0.8)
		return
	end

	-- Pick closest waypoint when starting far from current index
	local wp = self.trackWaypoints[self.trackIndex]
	local wpDistXZ = Vector3.new(wp.X - hrp.Position.X, 0, wp.Z - hrp.Position.Z).Magnitude
	if wpDistXZ > 35 then
		local bestIdx = 1
		local bestD = math.huge
		for idx, p in ipairs(self.trackWaypoints) do
			local d = Vector3.new(p.X - hrp.Position.X, 0, p.Z - hrp.Position.Z).Magnitude
			if d < bestD then
				bestD = d
				bestIdx = idx
			end
		end
		self.trackIndex = bestIdx
		wp = self.trackWaypoints[self.trackIndex]
		wpDistXZ = bestD
	end

	if wpDistXZ <= 5.5 then
		self.trackIndex = (self.trackIndex % #self.trackWaypoints) + 1
		wp = self.trackWaypoints[self.trackIndex]
	end

	self.sprintingNow = true
	hum:MoveTo(Vector3.new(wp.X, hrp.Position.Y, wp.Z))
	local onTrack = self.cultConfig.onTrack(hrp.Position)
	self:setStatus(onTrack and "วิ่งลู่วิ่ง (พละกำลัง + ว่องไว)" or "กำลังวิ่งเข้าสู่ลู่วิ่ง...")
	task.wait(0.15)
end

function AutoCultivation:doFreeRun(hum: Humanoid, hrp: BasePart)
	if hum.Sit or hum.SeatPart then
		self.sprintingNow = false
		self:setStatus("ลงจากพาหนะก่อน (ขี่ม้าไม่นับวิ่ง)")
		task.wait(0.5)
		return
	end

	if not self.freeOrigin or (hrp.Position - self.freeOrigin).Magnitude > 45 then
		self.freeOrigin = hrp.Position
		self.freeAngle = 0
	end

	local origin = self.freeOrigin :: Vector3
	local radius = 14
	local target = Vector3.new(
		origin.X + math.cos(self.freeAngle) * radius,
		hrp.Position.Y,
		origin.Z + math.sin(self.freeAngle) * radius
	)
	if Vector3.new(target.X - hrp.Position.X, 0, target.Z - hrp.Position.Z).Magnitude <= 4.5 then
		self.freeAngle = (self.freeAngle + math.pi / 4) % (math.pi * 2)
		target = Vector3.new(
			origin.X + math.cos(self.freeAngle) * radius,
			hrp.Position.Y,
			origin.Z + math.sin(self.freeAngle) * radius
		)
	end

	self.sprintingNow = true
	hum:MoveTo(target)
	self:setStatus("กำลังวิ่งวนสะสมระยะ (พละกำลัง)")
	task.wait(0.15)
end

function AutoCultivation:stepLoop()
	if not self.config.ENABLED then
		self.sprintingNow = false
		self:setStatus("ปิดอยู่")
		task.wait(0.35)
		return
	end

	local now = os.clock()
	if (not self.state) or (now - self.lastStatePollAt) >= 8 then
		self.lastStatePollAt = now
		self:fetchState()
	end

	local char, hum, hrp = self:getCharParts()
	if not char or not hum or not hrp then
		self.sprintingNow = false
		self:setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	self:tryAutoPromote()

	if self:shouldRest() then
		self:doRest(hum, hrp)
		return
	end

	local mode = self.config.MODE
	if mode == "Strength" then
		self:doStrength(char, hum, hrp)
	elseif mode == "Durability" then
		self:doDurability(hum, hrp)
	elseif mode == "TrackRun" then
		self:doTrackRun(hum, hrp)
	else
		self:doFreeRun(hum, hrp)
	end
end

function AutoCultivation:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	self.freeOrigin = nil
	if nextState then
		self:fetchState()
	else
		self.sprintingNow = false
		self.isResting = false
		local _, hum, hrp = self:getCharParts()
		if hum and hrp then
			hum:MoveTo(hrp.Position)
			hum.WalkSpeed = 16
		end
		self:setStatus("ปิดอยู่")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoCultivation:isEnabled(): boolean
	return self.config.ENABLED
end

function AutoCultivation:mountTab(page: Frame, ThaiUI: any, uiHelpers: any, onStateChanged: () -> ())
	local Color = ThaiUI.Color
	self.onChangeCallback = onStateChanged

	local statusCard = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, statusCard)
	ThaiUI.stroke(statusCard, Color.WoodLine, 1, 0.25)

	local strainLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 15),
		FontFace = ThaiUI.Font.BodyBold,
		Text = "ความล้า 0% · บาดเจ็บ 0%",
		TextSize = 11,
		TextColor3 = Color.IvoryDim,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, statusCard)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 24),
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
		Size = UDim2.new(1, 0, 0, 38),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.Heading,
		TextSize = 15,
		TextColor3 = Color.Ivory,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleBtn)
	local toggleStroke = ThaiUI.stroke(toggleBtn, Color.Gold, 1.2, 0.35)

	-- 2x2 Mode grid (Strength / Durability / TrackRun / FreeRun)
	local modeGrid = make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 62),
		BackgroundTransparency = 1,
	}, page)
	make("UIGridLayout", {
		CellSize = UDim2.new(0.5, -3, 0, 28),
		CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, modeGrid)

	local modeBtns: { [string]: TextButton } = {}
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
		}, modeGrid)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
		modeBtns[entry.id] = b

		table.insert(self.connections, b.Activated:Connect(function()
			self.config.MODE = entry.id
			self.freeOrigin = nil
			if self.onChangeCallback then
				self.onChangeCallback()
			end
		end))
	end

	-- Auto-Rest & Auto-Promote toggles
	local optRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, optRow)

	local restBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.5, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 11,
		TextColor3 = Color.Ivory,
	}, optRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, restBtn)

	local promoteBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.5, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 11,
		TextColor3 = Color.Ivory,
	}, optRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, promoteBtn)

	uiHelpers.makeStepperRow(page, 5, "พักอัตโนมัติเมื่อล้าถึง", "%", 40, 90, 5,
		function() return self.config.REST_AT_PCT end,
		function(v: number) self.config.REST_AT_PCT = v end
	)

	local navBtn = make("TextButton", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "📍 นำทางไปโรงฝึกวิชากาย",
		TextSize = 11,
		TextColor3 = Color.GoldPale,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, navBtn)

	make("TextLabel", {
		LayoutOrder = 7,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		TextWrapped = true,
		FontFace = ThaiUI.Font.Body,
		Text = "พักอัตโนมัติที่จุดพักฟื้นกันสลบ 3 นาที · วิ่งลู่ได้ทั้งพละกำลัง+ว่องไว",
		TextSize = 10,
		TextColor3 = Color.IvoryDim,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, restBtn.Activated:Connect(function()
		self.config.AUTO_REST = not self.config.AUTO_REST
		if not self.config.AUTO_REST then
			self.isResting = false
		end
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, promoteBtn.Activated:Connect(function()
		self.config.AUTO_PROMOTE = not self.config.AUTO_PROMOTE
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, navBtn.Activated:Connect(function()
		local mc = LocalPlayer:FindFirstChild("MenuCommand")
		if mc and mc:IsA("BindableEvent") then
			mc:Fire("nav:" .. self.cultConfig.POI_ID)
		end
	end))

	return function()
		local fat = math.floor((self.state and self.state.fatigue) or 0)
		local inj = math.floor((self.state and self.state.injury) or 0)
		strainLbl.Text = string.format("ความล้า %d%% · บาดเจ็บ %d%%", fat, inj)
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = Color.Jade
			toggleStroke.Color = Color.JadeBright
			toggleBtn.Text = "● ออโต้ฝึกวิชากาย: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = Color.Oxblood
			toggleStroke.Color = Color.OxbloodBright
			toggleBtn.Text = "○ ออโต้ฝึกวิชากาย: ปิดอยู่"
		end

		for mid, b in pairs(modeBtns) do
			local active = (self.config.MODE == mid)
			b.BackgroundColor3 = active and Color.GoldDim or Color.Wood
			b.TextColor3 = active and Color.Ivory or Color.IvoryDim
		end

		restBtn.BackgroundColor3 = self.config.AUTO_REST and Color.Indigo or Color.WoodLight
		restBtn.Text = if self.config.AUTO_REST then "พักกันสลบ: เปิด" else "พักกันสลบ: ปิด"
		promoteBtn.BackgroundColor3 = self.config.AUTO_PROMOTE and Color.Indigo or Color.WoodLight
		promoteBtn.Text = if self.config.AUTO_PROMOTE then "ออโต้เลื่อนขั้น: เปิด" else "ออโต้เลื่อนขั้น: ปิด"
	end
end

function AutoCultivation:start()
	if self.running then
		return
	end
	self.running = true

	-- Listen for server cultivation state & brace ram events
	table.insert(self.connections, self.cultEvent.OnClientEvent:Connect(function(kind: string, data: any)
		if kind == "state" and type(data) == "table" then
			self.state = data
			if self.onChangeCallback then
				self.onChangeCallback()
			end
		elseif kind == "brace_begin" then
			self.isBracing = true
		elseif kind == "brace_end" then
			self.isBracing = false
		elseif kind == "ram" and type(data) == "table" and data.who == LocalPlayer then
			if self.config.ENABLED and self.config.MODE == "Durability" and type(data.at) == "number" then
				local delaySec = math.max(0, data.at - workspace:GetServerTimeNow())
				task.delay(delaySec, function()
					if self.running and self.config.ENABLED and self.config.MODE == "Durability" then
						self.cultEvent:FireServer("brace")
					end
				end)
			end
		end
	end))

	-- Maintain legal sprint speed (25 studs/s) strictly while actively running in TrackRun/FreeRun
	table.insert(self.connections, RunService.Heartbeat:Connect(function()
		if not self.running or not self.config.ENABLED or not self.sprintingNow then
			return
		end
		local _, hum = self:getCharParts()
		if hum and not hum.Sit and not hum.SeatPart then
			hum.WalkSpeed = self.config.SPRINT_SPEED
		end
	end))

	self.loopThread = task.spawn(function()
		while self.running do
			self:stepLoop()
		end
	end)
end

function AutoCultivation:destroy()
	self.running = false
	self.sprintingNow = false
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoCultivation
