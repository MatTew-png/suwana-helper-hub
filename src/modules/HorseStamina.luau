--!strict
--[[
	HorseStamina Module
	Tracks all CollectionService-tagged "RideableHorse" models and sets their
	StaminaMultiplier attribute to 10 (1,000/1,000 max cap in HorseRideClient),
	restoring original values when toggled off.
]]

local CollectionService = game:GetService("CollectionService")

local HorseStamina = {}
HorseStamina.__index = HorseStamina

export type Config = {
	ENABLED: boolean,
	TARGET_MULT: number,
	MIN_MULT: number,
	MAX_MULT: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	TARGET_MULT = 10, -- 10 * 100 = 1,000 (HorseRideClient clamp cap)
	MIN_MULT = 5,
	MAX_MULT = 10,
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

function HorseStamina.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local self = setmetatable({
		config = cfg :: Config,
		horseConns = {} :: { [Instance]: RBXScriptConnection },
		originalMults = {} :: { [Instance]: number? },
		connections = {} :: { RBXScriptConnection },
		running = false,
		onChangeCallback = nil :: (() -> ())?,
	}, HorseStamina)

	return self
end

function HorseStamina:getTrackedCount(): number
	local n = 0
	for horse in pairs(self.horseConns) do
		if horse.Parent then
			n += 1
		end
	end
	return n
end

function HorseStamina:enforce(horse: Instance)
	if not self.config.ENABLED then
		return
	end
	local target = math.clamp(self.config.TARGET_MULT, self.config.MIN_MULT, self.config.MAX_MULT)
	if horse:GetAttribute("StaminaMultiplier") ~= target then
		horse:SetAttribute("StaminaMultiplier", target)
	end
end

function HorseStamina:applyAll()
	local target = math.clamp(self.config.TARGET_MULT, self.config.MIN_MULT, self.config.MAX_MULT)
	for horse in pairs(self.horseConns) do
		if horse.Parent then
			if self.config.ENABLED then
				if horse:GetAttribute("StaminaMultiplier") ~= target then
					horse:SetAttribute("StaminaMultiplier", target)
				end
			else
				local orig = self.originalMults[horse]
				if orig ~= nil and horse:GetAttribute("StaminaMultiplier") ~= orig then
					horse:SetAttribute("StaminaMultiplier", orig)
				end
			end
		end
	end
end

function HorseStamina:trackHorse(horse: Instance)
	if not horse:IsA("Model") or self.horseConns[horse] then
		return
	end

	local current = horse:GetAttribute("StaminaMultiplier")
	if type(current) == "number" then
		self.originalMults[horse] = current
	end

	if self.config.ENABLED then
		self:enforce(horse)
	end

	self.horseConns[horse] = horse:GetAttributeChangedSignal("StaminaMultiplier"):Connect(function()
		if self.config.ENABLED then
			self:enforce(horse)
		end
	end)

	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function HorseStamina:untrackHorse(horse: Instance)
	local conn = self.horseConns[horse]
	if conn then
		conn:Disconnect()
		self.horseConns[horse] = nil
	end
	self.originalMults[horse] = nil
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function HorseStamina:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	self:applyAll()
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function HorseStamina:isEnabled(): boolean
	return self.config.ENABLED
end

function HorseStamina:mountTab(page: Frame, ThaiUI: any, uiHelpers: any, onStateChanged: () -> ())
	local Color = ThaiUI.Color
	self.onChangeCallback = onStateChanged

	local infoCard = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, infoCard)
	ThaiUI.stroke(infoCard, Color.WoodLine, 1, 0.25)

	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 16),
		FontFace = ThaiUI.Font.BodyBold,
		Text = "แรงม้าสูงสุด (RideableHorse)",
		TextSize = 12,
		TextColor3 = Color.IvoryDim,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, infoCard)

	local summaryLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 24),
		Size = UDim2.new(1, -20, 0, 22),
		FontFace = ThaiUI.Font.Number,
		Text = "1,000 แรงม้า · พบม้า 0 ตัว",
		TextSize = 15,
		TextColor3 = Color.GoldBright,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, infoCard)

	local toggleBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 40),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.Heading,
		TextSize = 15,
		TextColor3 = Color.Ivory,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleBtn)
	local toggleStroke = ThaiUI.stroke(toggleBtn, Color.Gold, 1.2, 0.35)

	uiHelpers.makeStepperRow(page, 3, "ตัวคูณแรงม้า (x100)", "x", self.config.MIN_MULT, self.config.MAX_MULT, 1,
		function() return self.config.TARGET_MULT end,
		function(v: number) self.config.TARGET_MULT = v end,
		function()
			self:applyAll()
			if self.onChangeCallback then
				self.onChangeCallback()
			end
		end
	)

	local applyNowBtn = make("TextButton", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "บังคับอัปเดตม้าทุกตัวตอนนี้",
		TextSize = 12,
		TextColor3 = Color.GoldPale,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, applyNowBtn)
	ThaiUI.stroke(applyNowBtn, Color.GoldDim, 1, 0.3)

	make("TextLabel", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 40),
		BackgroundTransparency = 1,
		TextWrapped = true,
		FontFace = ThaiUI.Font.Body,
		Text = "ตั้ง StaminaMultiplier = 10 (1,000 แรงม้าสูงสุดของเกม)\nหากกำลังขี่ม้าอยู่ ให้ลงแล้วขึ้นใหม่ 1 รอบเพื่อให้หลอดอัปเดต",
		TextSize = 11,
		TextColor3 = Color.IvoryDim,
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, applyNowBtn.Activated:Connect(function()
		self:applyAll()
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))

	return function()
		local staminaVal = math.floor(self.config.TARGET_MULT * 100 + 0.5)
		local count = self:getTrackedCount()
		summaryLbl.Text = string.format("%d แรงม้า · พบม้า %d ตัว", staminaVal, count)

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = Color.Jade
			toggleStroke.Color = Color.JadeBright
			toggleBtn.Text = "● แรงม้า 1,000: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = Color.Oxblood
			toggleStroke.Color = Color.OxbloodBright
			toggleBtn.Text = "○ แรงม้า 1,000: ปิดอยู่"
		end
	end
end

function HorseStamina:start()
	if self.running then
		return
	end
	self.running = true

	for _, horse in ipairs(CollectionService:GetTagged("RideableHorse")) do
		self:trackHorse(horse)
	end

	table.insert(self.connections, CollectionService:GetInstanceAddedSignal("RideableHorse"):Connect(function(horse)
		self:trackHorse(horse)
	end))
	table.insert(self.connections, CollectionService:GetInstanceRemovedSignal("RideableHorse"):Connect(function(horse)
		self:untrackHorse(horse)
	end))
end

function HorseStamina:destroy()
	self.running = false
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	for horse, conn in pairs(self.horseConns) do
		conn:Disconnect()
		self.horseConns[horse] = nil
	end
	table.clear(self.originalMults)
end

return HorseStamina
