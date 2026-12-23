--!strict
--[[
	AutoConsume Module
	Monitors LocalPlayer Hunger & Thirst attributes (0-100) and triggers
	ThaiBag hotbar slots (Slot 1 = Food, Slot 2 = Water) automatically.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local LocalPlayer = Players.LocalPlayer

local AutoConsume = {}
AutoConsume.__index = AutoConsume

export type Config = {
	ENABLED: boolean,
	MAX_VALUE: number,
	HUNGER_THRESHOLD: number,
	THIRST_THRESHOLD: number,
	FOOD_SLOT: number,
	WATER_SLOT: number,
	EAT_COOLDOWN: number,
	DRINK_COOLDOWN: number,
	POLL_INTERVAL: number,
	MAX_FAILS: number,
	EMPTY_BACKOFF: number,
	NOTIFY: boolean,
}

local DEFAULT_CONFIG: Config = {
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

function AutoConsume.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local self = setmetatable({
		config = cfg :: Config,
		bagAction = ReplicatedStorage:WaitForChild("ThaiBag")
			:WaitForChild("Remotes")
			:WaitForChild("Action") :: RemoteEvent,
		statState = {
			Hunger = { failedAttempts = 0, lastAttemptPct = nil :: number?, backoffUntil = 0 },
			Thirst = { failedAttempts = 0, lastAttemptPct = nil :: number?, backoffUntil = 0 },
		},
		busyUntil = 0,
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoConsume)

	return self
end

function AutoConsume:sendNotify(title: string, text: string)
	if not self.config.NOTIFY then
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

function AutoConsume:isAlive(): boolean
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.Health > 0
end

function AutoConsume:readPercent(attrName: string): number
	local raw = tonumber(LocalPlayer:GetAttribute(attrName))
	if not raw or raw ~= raw then
		raw = self.config.MAX_VALUE
	end
	return math.clamp((raw / self.config.MAX_VALUE) * 100, 0, 100)
end

function AutoConsume:getStatus()
	local hunger = self:readPercent("Hunger")
	local thirst = self:readPercent("Thirst")
	return {
		hunger = hunger,
		thirst = thirst,
		isHungerLow = hunger < self.config.HUNGER_THRESHOLD,
		isThirstLow = thirst < self.config.THIRST_THRESHOLD,
	}
end

function AutoConsume:isFoodOnCooldown(): boolean
	local readyAt = LocalPlayer:GetAttribute("FoodEatReadyAt")
	return type(readyAt) == "number" and workspace:GetServerTimeNow() < readyAt
end

function AutoConsume:useSlot(slot: number)
	self.bagAction:FireServer("hot", slot)
end

function AutoConsume:tryUseStat(attrName: string, labelTh: string, threshold: number, slot: number, cooldown: number): boolean
	local pct = self:readPercent(attrName)
	local state = (self.statState :: any)[attrName]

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
	if attrName == "Hunger" and self:isFoodOnCooldown() then
		return false
	end

	if state.lastAttemptPct ~= nil then
		if pct > state.lastAttemptPct then
			state.failedAttempts = 0
		else
			state.failedAttempts += 1
			if state.failedAttempts >= self.config.MAX_FAILS then
				state.backoffUntil = now + self.config.EMPTY_BACKOFF
				state.failedAttempts = 0
				state.lastAttemptPct = nil
				self:sendNotify(
					"ของหมดหรือใช้ไม่ได้",
					string.format(
						"%s เหลือ %d%% แต่ช่อง %d ไม่ตอบสนอง (พัก %d วิ)",
						labelTh,
						math.floor(pct + 0.5),
						slot,
						self.config.EMPTY_BACKOFF
					)
				)
				return false
			end
		end
	end

	state.lastAttemptPct = pct
	self.busyUntil = now + cooldown
	self:useSlot(slot)

	self:sendNotify(
		"ออโต้เติมพลัง",
		string.format("%s เหลือ %d%% → กดช่อง %d อัตโนมัติ", labelTh, math.floor(pct + 0.5), slot)
	)
	return true
end

function AutoConsume:evaluateAndConsume()
	if not self.config.ENABLED or not self:isAlive() then
		return
	end
	if os.clock() < self.busyUntil then
		return
	end

	local h = self:readPercent("Hunger")
	local t = self:readPercent("Thirst")

	if h <= t then
		if not self:tryUseStat("Hunger", "ค่าอาหาร", self.config.HUNGER_THRESHOLD, self.config.FOOD_SLOT, self.config.EAT_COOLDOWN) then
			self:tryUseStat("Thirst", "ค่าน้ำ", self.config.THIRST_THRESHOLD, self.config.WATER_SLOT, self.config.DRINK_COOLDOWN)
		end
	else
		if not self:tryUseStat("Thirst", "ค่าน้ำ", self.config.THIRST_THRESHOLD, self.config.WATER_SLOT, self.config.DRINK_COOLDOWN) then
			self:tryUseStat("Hunger", "ค่าอาหาร", self.config.HUNGER_THRESHOLD, self.config.FOOD_SLOT, self.config.EAT_COOLDOWN)
		end
	end
end

function AutoConsume:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if nextState then
		self.statState.Hunger.backoffUntil = 0
		self.statState.Thirst.backoffUntil = 0
		self.statState.Hunger.failedAttempts = 0
		self.statState.Thirst.failedAttempts = 0
		self:evaluateAndConsume()
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoConsume:isEnabled(): boolean
	return self.config.ENABLED
end

function AutoConsume:mountTab(page: Frame, ThaiUI: any, uiHelpers: any, onStateChanged: () -> ())
	local Color = ThaiUI.Color
	self.onChangeCallback = onStateChanged

	local statsRow = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, statsRow)

	local function makeStatCard(order: number, title: string, barColor: Color3)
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
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleAutoBtn)
	local autoStroke = ThaiUI.stroke(toggleAutoBtn, Color.Gold, 1.2, 0.35)

	uiHelpers.makeStepperRow(page, 3, "กินข้าวเมื่อต่ำกว่า", "%", 5, 95, 5,
		function() return self.config.HUNGER_THRESHOLD end,
		function(v: number) self.config.HUNGER_THRESHOLD = v end,
		function() self:evaluateAndConsume() end
	)
	uiHelpers.makeStepperRow(page, 4, "กินน้ำเมื่อต่ำกว่า", "%", 5, 95, 5,
		function() return self.config.THIRST_THRESHOLD end,
		function(v: number) self.config.THIRST_THRESHOLD = v end,
		function() self:evaluateAndConsume() end
	)

	local testRow = make("Frame", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
	}, page)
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
	}, page)

	table.insert(self.connections, toggleAutoBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, testFoodBtn.Activated:Connect(function()
		self:useSlot(self.config.FOOD_SLOT)
	end))
	table.insert(self.connections, testWaterBtn.Activated:Connect(function()
		self:useSlot(self.config.WATER_SLOT)
	end))

	return function()
		local h = self:readPercent("Hunger")
		local t = self:readPercent("Thirst")
		hungerCard.valueLabel.Text = math.floor(h + 0.5) .. "%"
		hungerCard.fill.Size = UDim2.fromScale(h / 100, 1)
		thirstCard.valueLabel.Text = math.floor(t + 0.5) .. "%"
		thirstCard.fill.Size = UDim2.fromScale(t / 100, 1)

		if self.config.ENABLED then
			toggleAutoBtn.BackgroundColor3 = Color.Jade
			autoStroke.Color = Color.JadeBright
			toggleAutoBtn.Text = "● ออโต้กิน: เปิดใช้งาน"
		else
			toggleAutoBtn.BackgroundColor3 = Color.Oxblood
			autoStroke.Color = Color.OxbloodBright
			toggleAutoBtn.Text = "○ ออโต้กิน: ปิดอยู่"
		end
	end
end

function AutoConsume:start()
	if self.running then
		return
	end
	self.running = true

	local function onStatChanged()
		if self.onChangeCallback then
			self.onChangeCallback()
		end
		self:evaluateAndConsume()
	end

	table.insert(self.connections, LocalPlayer:GetAttributeChangedSignal("Hunger"):Connect(onStatChanged))
	table.insert(self.connections, LocalPlayer:GetAttributeChangedSignal("Thirst"):Connect(onStatChanged))

	self.loopThread = task.spawn(function()
		while self.running do
			self:evaluateAndConsume()
			task.wait(self.config.POLL_INTERVAL)
		end
	end)
end

function AutoConsume:destroy()
	self.running = false
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
end

return AutoConsume
