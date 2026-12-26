--!strict
--[[
	AutoConsume Module v7.4
	- Monitors LocalPlayer Hunger & Thirst (0-100) -> ThaiBag hotbar slots (1 = Food, 2 = Water)
	- Monitors BodyTemp (0-100, neutral = 50) -> uses coolers/warmers directly from ThaiBag (no hotbar slot wasted!)
	- Auto-equips straw_hat (head) & blanket (body) from ThaiBag via exact InventoryClient "equip" remote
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
	AUTO_WEATHER_FOOD: boolean,
	AUTO_WEATHER_WEAR: boolean,
	AUTO_MEDITATE_EAT: boolean,
	TEMP_HOT_THRESHOLD: number,
	TEMP_COLD_THRESHOLD: number,
	WEATHER_FOOD_COOLDOWN: number,
	WEAR_RETRY_INTERVAL: number,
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
local ITEM_LABELS: { [string]: string } = {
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
local DAY_LABELS: { [string]: string } = {
	hot = "🔥 ร้อนมาก",
	normal = "🍃 ปกติ",
	cold = "🌬️ หนาวมาก",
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

	local thaiBag = ReplicatedStorage:WaitForChild("ThaiBag")
	local bagRemotes = thaiBag:WaitForChild("Remotes")
	local self = setmetatable({
		config = cfg :: Config,
		bagAction = bagRemotes:WaitForChild("Action") :: RemoteEvent,
		bagSync = bagRemotes:WaitForChild("Sync") :: RemoteEvent,
		bagItems = {} :: { [number]: any },
		eqState = {} :: { [string]: any },
		bagHb0 = 55,
		hasBagSynced = false,
		lastWearTry = {} :: { [string]: number },
		weatherBackoff = { hot = 0, cold = 0 },
		statState = {
			Hunger = { failedAttempts = 0, lastAttemptPct = nil :: number?, backoffUntil = 0 },
			Thirst = { failedAttempts = 0, lastAttemptPct = nil :: number?, backoffUntil = 0 },
		},
		busyUntil = 0,
		meditateCycleActive = false,
		meditateRetryAfter = 0,
		meditateSatAt = 0,
		wasMeditating = false,
		lastMedType = nil :: string?,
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

function AutoConsume:readBodyTemp(): number
	local raw = tonumber(LocalPlayer:GetAttribute("BodyTemp"))
	if not raw or raw ~= raw then
		return 50
	end
	return math.clamp(raw, 0, 100)
end

function AutoConsume:readDayTypeLabel(): string
	local sys = ReplicatedStorage:FindFirstChild("DayTypeSystem")
	local t = sys and sys:GetAttribute("Type")
	if type(t) == "string" and DAY_LABELS[t] then
		return DAY_LABELS[t]
	end
	return "🍃 ปกติ"
end

function AutoConsume:isWearing(eqSlot: string, targetId: string): boolean
	local cur = self.eqState[eqSlot]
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

function AutoConsume:findBagItemSlot(priorityIds: { string }): (number?, string?)
	if not self.hasBagSynced then
		return nil, nil
	end
	local scanMax = self.bagHb0 + 5
	for _, wantId in ipairs(priorityIds) do
		for i = 1, scanMax do
			local item = self.bagItems[i]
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

function AutoConsume:countBagItems(ids: { string }): number
	if not self.hasBagSynced then
		return 0
	end
	local want: { [string]: boolean } = {}
	for _, id in ipairs(ids) do
		want[id] = true
	end
	local total = 0
	local scanMax = self.bagHb0 + 5
	for i = 1, scanMax do
		local item = self.bagItems[i]
		if type(item) == "table" then
			local id = item.id or item.key
			if type(id) == "string" and want[id] then
				total += tonumber(item.q or item.qty or item.count or item.n) or 1
			end
		end
	end
	return total
end

function AutoConsume:ensureWeatherWear(forceNow: boolean?): number
	if not self.hasBagSynced or not self:isAlive() then
		return 0
	end
	local now = os.clock()
	local equippedCount = 0
	for _, target in ipairs(WEAR_TARGETS) do
		local cur = self.eqState[target.slot]
		local slotOccupied = cur ~= nil and cur ~= false
		-- On auto mode don't overwrite another equipped item; on manual button force equip hat/blanket
		if not self:isWearing(target.slot, target.id) and (forceNow or not slotOccupied) then
			local lastAt = self.lastWearTry[target.id] or 0
			if forceNow or (now - lastAt) >= self.config.WEAR_RETRY_INTERVAL then
				local slotIdx = self:findBagItemSlot({ target.id })
				if slotIdx then
					self.lastWearTry[target.id] = now
					self.bagAction:FireServer("equip", slotIdx, target.id)
					equippedCount += 1
					self:sendNotify("ใส่ชุดกันอากาศ", "สวม" .. target.label .. " อัตโนมัติแล้ว")
					task.wait(0.15)
				elseif forceNow then
					self:sendNotify("ไม่พบ" .. target.label, "ยังไม่มี" .. target.label .. " ในกระเป๋า (ซื้อที่ร้านชำ)")
				end
			end
		end
	end
	return equippedCount
end

function AutoConsume:tryUseWeatherFood(): boolean
	if not self.config.AUTO_WEATHER_FOOD or not self.hasBagSynced then
		return false
	end
	if self:isFoodOnCooldown() then
		return false
	end

	local temp = self:readBodyTemp()
	local side: string? = nil
	local candidates: { string }? = nil
	local label = ""

	if temp >= self.config.TEMP_HOT_THRESHOLD then
		side = "hot"
		candidates = COOLER_ITEMS
		label = "แก้ร้อน"
	elseif temp <= self.config.TEMP_COLD_THRESHOLD then
		side = "cold"
		candidates = WARMER_ITEMS
		label = "แก้หนาว"
	else
		self.weatherBackoff.hot = 0
		self.weatherBackoff.cold = 0
		return false
	end

	local now = os.clock()
	if now < (self.weatherBackoff :: any)[side] then
		return false
	end

	local slotIdx, itemId = self:findBagItemSlot(candidates :: { string })
	if not slotIdx or not itemId then
		(self.weatherBackoff :: any)[side] = now + self.config.EMPTY_BACKOFF
		self:sendNotify(
			"ของ" .. label .. "หมด",
			string.format("อุณหภูมิ %d — ไม่มีของ%sในกระเป๋า (พัก %d วิ)", math.floor(temp + 0.5), label, self.config.EMPTY_BACKOFF)
		)
		return false
	end

	self.busyUntil = now + self.config.WEATHER_FOOD_COOLDOWN
	local locLabel: string
	if slotIdx > self.bagHb0 then
		local hotSlot = slotIdx - self.bagHb0
		self.bagAction:FireServer("hot", hotSlot)
		locLabel = "แถบด่วน " .. tostring(hotSlot)
	else
		self.bagAction:FireServer("use", slotIdx, itemId)
		locLabel = "ช่องกระเป๋า " .. tostring(slotIdx)
	end
	local itemName = ITEM_LABELS[itemId] or itemId
	self:sendNotify(
		"ออโต้" .. label,
		string.format("อุณหภูมิ %d → กิน%s (%s)", math.floor(temp + 0.5), itemName, locLabel)
	)
	return true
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

function AutoConsume:isMeditating(): boolean
	local char = LocalPlayer.Character
	return char ~= nil and char:GetAttribute("TempleMeditating") == true
end

function AutoConsume:getMeditateType(): string
	local char = LocalPlayer.Character
	if char and char:GetAttribute("MeditateTier") ~= nil then
		return "mystery"
	end
	return "temple"
end

function AutoConsume:getMeditateRemote(medType: string): RemoteEvent?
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

function AutoConsume:shouldInterruptMeditation(): boolean
	if not self.config.AUTO_MEDITATE_EAT or not self.config.ENABLED then
		return false
	end
	local now = os.clock()
	if self.meditateCycleActive or now < self.meditateRetryAfter then
		return false
	end
	if (now - self.meditateSatAt) < 1.8 then
		return false
	end
	local foodReady = not self:isFoodOnCooldown()
	if self:readPercent("Thirst") < self.config.THIRST_THRESHOLD and now >= self.statState.Thirst.backoffUntil then
		return true
	end
	if foodReady and self:readPercent("Hunger") < self.config.HUNGER_THRESHOLD and now >= self.statState.Hunger.backoffUntil then
		return true
	end
	if foodReady and self.config.AUTO_WEATHER_FOOD then
		local temp = self:readBodyTemp()
		if temp >= self.config.TEMP_HOT_THRESHOLD and now >= self.weatherBackoff.hot then
			return true
		end
		if temp <= self.config.TEMP_COLD_THRESHOLD and now >= self.weatherBackoff.cold then
			return true
		end
	end
	return false
end

function AutoConsume:runMeditateEatCycle()
	if self.meditateCycleActive then
		return
	end
	self.meditateCycleActive = true
	if self.onChangeCallback then
		self.onChangeCallback()
	end

	task.spawn(function()
		local ok, err = pcall(function()
			local medType = self:getMeditateType()
			self.lastMedType = medType
			local rem = self:getMeditateRemote(medType)
			if not rem then
				self.meditateRetryAfter = os.clock() + 8
				self:sendNotify("🧘 ไม่พบระบบสมาธิ", "ไม่พบรีโมทนั่งสมาธิ (" .. medType .. ")")
				return
			end

			self:sendNotify("🧘 โหมดสมาธิ", "หิว/กระหาย/ร้อนหนาว — ลุกกินแป๊บ เดี๋ยวนั่งต่อ")
			rem:FireServer("Stand")

			local standDeadline = os.clock() + 2.5
			while self.running and self:isAlive() and self:isMeditating() and os.clock() < standDeadline do
				task.wait(0.15)
			end
			if self:isMeditating() then
				self.meditateRetryAfter = os.clock() + 5
				self:sendNotify("🧘 ลุกไม่สำเร็จ", "ลองรอสักครู่แล้วจะลองใหม่อีกครั้ง")
				return
			end

			-- Let server clear TempleMeditating busy flag before consuming
			task.wait(0.35)

			-- 1) Weather cooler/warmer (at most 1 item per stand cycle to prevent hot↔cold ping-pong)
			if self.running and self:isAlive() and self.config.AUTO_WEATHER_FOOD then
				local temp = self:readBodyTemp()
				local needCool = temp >= self.config.TEMP_HOT_THRESHOLD and os.clock() >= self.weatherBackoff.hot
				local needWarm = temp <= self.config.TEMP_COLD_THRESHOLD and os.clock() >= self.weatherBackoff.cold
				if needCool or needWarm then
					local cdWait = os.clock() + 3.5
					while self.running and self:isAlive() and self:isFoodOnCooldown() and os.clock() < cdWait do
						task.wait(0.2)
					end
					if self:tryUseWeatherFood() then
						task.wait(1.0)
					end
				end
			end

			-- 2) Hunger (eat up to 3 bites until >= HUNGER_THRESHOLD)
			local hTries = 0
			while self.running and self:isAlive() and hTries < 3 and self:readPercent("Hunger") < self.config.HUNGER_THRESHOLD do
				local cdWait = os.clock() + 4.5
				while self.running and self:isAlive() and self:isFoodOnCooldown() and os.clock() < cdWait do
					task.wait(0.2)
				end
				if not self.running or not self:isAlive() then
					break
				end
				local beforeH = self:readPercent("Hunger")
				self:useSlot(self.config.FOOD_SLOT)
				hTries += 1
				local pollEnd = os.clock() + 2.2
				while self.running and os.clock() < pollEnd and self:readPercent("Hunger") <= beforeH do
					task.wait(0.15)
				end
				if self:readPercent("Hunger") <= beforeH then
					self.statState.Hunger.backoffUntil = os.clock() + self.config.EMPTY_BACKOFF
					self:sendNotify(
						"ของหมดหรือใช้ไม่ได้",
						string.format("ค่าอาหาร ช่อง %d ไม่เพิ่ม (พัก %d วิ)", self.config.FOOD_SLOT, self.config.EMPTY_BACKOFF)
					)
					break
				end
			end

			-- 3) Thirst (drink up to 3 sips until >= THIRST_THRESHOLD)
			local tTries = 0
			while self.running and self:isAlive() and tTries < 3 and self:readPercent("Thirst") < self.config.THIRST_THRESHOLD do
				if not self.running or not self:isAlive() then
					break
				end
				local beforeT = self:readPercent("Thirst")
				self:useSlot(self.config.WATER_SLOT)
				tTries += 1
				local pollEnd = os.clock() + 2.2
				while self.running and os.clock() < pollEnd and self:readPercent("Thirst") <= beforeT do
					task.wait(0.15)
				end
				if self:readPercent("Thirst") <= beforeT then
					self.statState.Thirst.backoffUntil = os.clock() + self.config.EMPTY_BACKOFF
					self:sendNotify(
						"ของหมดหรือใช้ไม่ได้",
						string.format("ค่าน้ำ ช่อง %d ไม่เพิ่ม (พัก %d วิ)", self.config.WATER_SLOT, self.config.EMPTY_BACKOFF)
					)
					break
				end
			end

			-- 4) Sit back down cleanly
			task.wait(0.35)
			if self.running and self:isAlive() and self.config.AUTO_MEDITATE_EAT and self.config.ENABLED and not self:isMeditating() then
				local sat = false
				for _ = 1, 2 do
					rem:FireServer("Sit")
					local sitDeadline = os.clock() + 2.5
					while self.running and self:isAlive() and not self:isMeditating() and os.clock() < sitDeadline do
						task.wait(0.15)
					end
					if self:isMeditating() then
						sat = true
						break
					end
					task.wait(0.4)
				end
				if sat then
					self.meditateSatAt = os.clock()
					self.wasMeditating = true
					self.meditateRetryAfter = os.clock() + 2.0
					self:sendNotify("🧘 กลับมานั่งสมาธิ", "เติมพลังแล้ว นั่งสมาธิต่ออัตโนมัติ")
				else
					self.meditateRetryAfter = os.clock() + 5.0
					self:sendNotify("🧘 นั่งต่อไม่สำเร็จ", "ตรวจสอบว่ายืนอยู่ในเขตแดนสมาธิ/เสื่อวัด")
				end
			end
		end)

		self.meditateCycleActive = false
		if not ok then
			self.meditateRetryAfter = os.clock() + 5.0
			warn("[SuwanaHelper] meditateCycle error:", err)
		end
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end)
end

function AutoConsume:evaluateAndConsume()
	if not self:isAlive() then
		return
	end

	-- Keep straw_hat + blanket equipped even when regular food toggle is paused if AUTO_WEATHER_WEAR is ON
	if self.config.AUTO_WEATHER_WEAR then
		self:ensureWeatherWear(false)
	end

	if not self.config.ENABLED then
		return
	end

	local meditatingNow = self:isMeditating()
	if meditatingNow and not self.wasMeditating then
		self.meditateSatAt = os.clock()
		self.lastMedType = self:getMeditateType()
	end
	self.wasMeditating = meditatingNow

	if self.meditateCycleActive then
		return
	end

	-- Server marks TempleMeditating as busy (blocks consuming food/drinks)
	if meditatingNow then
		self.statState.Hunger.failedAttempts = 0
		self.statState.Hunger.lastAttemptPct = nil
		self.statState.Thirst.failedAttempts = 0
		self.statState.Thirst.lastAttemptPct = nil
		if self:shouldInterruptMeditation() then
			self:runMeditateEatCycle()
		end
		return
	end
	if os.clock() < self.busyUntil then
		return
	end

	-- Emergency temperature protection takes priority before normal Hunger/Thirst
	local temp = self:readBodyTemp()
	if self.config.AUTO_WEATHER_FOOD and (temp >= 85 or temp <= 15) then
		if self:tryUseWeatherFood() then
			return
		end
	end

	local h = self:readPercent("Hunger")
	local t = self:readPercent("Thirst")
	local usedNormal = false

	if h <= t then
		usedNormal = self:tryUseStat("Hunger", "ค่าอาหาร", self.config.HUNGER_THRESHOLD, self.config.FOOD_SLOT, self.config.EAT_COOLDOWN)
		if not usedNormal then
			usedNormal = self:tryUseStat("Thirst", "ค่าน้ำ", self.config.THIRST_THRESHOLD, self.config.WATER_SLOT, self.config.DRINK_COOLDOWN)
		end
	else
		usedNormal = self:tryUseStat("Thirst", "ค่าน้ำ", self.config.THIRST_THRESHOLD, self.config.WATER_SLOT, self.config.DRINK_COOLDOWN)
		if not usedNormal then
			usedNormal = self:tryUseStat("Hunger", "ค่าอาหาร", self.config.HUNGER_THRESHOLD, self.config.FOOD_SLOT, self.config.EAT_COOLDOWN)
		end
	end

	if not usedNormal and self.config.AUTO_WEATHER_FOOD then
		self:tryUseWeatherFood()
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
	}, page)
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
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleAutoBtn)
	local autoStroke = ThaiUI.stroke(toggleAutoBtn, Color.Gold, 1.2, 0.35)

	local weatherRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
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
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, medBtn)
	ThaiUI.stroke(medBtn, Color.GoldDim, 1, 0.35)

	uiHelpers.makeStepperRow(page, 6, "กินข้าวเมื่อต่ำกว่า", "%", 5, 95, 5,
		function() return self.config.HUNGER_THRESHOLD end,
		function(v: number) self.config.HUNGER_THRESHOLD = v end,
		function() self:evaluateAndConsume() end
	)
	uiHelpers.makeStepperRow(page, 7, "กินน้ำเมื่อต่ำกว่า", "%", 5, 95, 5,
		function() return self.config.THIRST_THRESHOLD end,
		function(v: number) self.config.THIRST_THRESHOLD = v end,
		function() self:evaluateAndConsume() end
	)
	uiHelpers.makeStepperRow(page, 8, "กินแก้ร้อนเมื่อ ≥", "°", 60, 95, 5,
		function() return self.config.TEMP_HOT_THRESHOLD end,
		function(v: number) self.config.TEMP_HOT_THRESHOLD = v end,
		function() self:evaluateAndConsume() end
	)
	uiHelpers.makeStepperRow(page, 9, "กินแก้หนาวเมื่อ ≤", "°", 5, 40, 5,
		function() return self.config.TEMP_COLD_THRESHOLD end,
		function(v: number) self.config.TEMP_COLD_THRESHOLD = v end,
		function() self:evaluateAndConsume() end
	)

	local testRow = make("Frame", {
		LayoutOrder = 11,
		Size = UDim2.new(1, 0, 0, 30),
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

	local slotRow = make("Frame", {
		LayoutOrder = 10,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, slotRow)

	local function makeSlotPicker(order: number, labelText: string, getSlot: () -> number, setSlot: (number) -> (), statKey: string)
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

		local function step(delta: number)
			local nxt = math.clamp(getSlot() + delta, 1, 5)
			setSlot(nxt)
			local st = (self.statState :: any)[statKey]
			if st then
				st.failedAttempts = 0
				st.lastAttemptPct = nil
				st.backoffUntil = 0
			end
			onStateChanged()
		end
		table.insert(self.connections, minus.Activated:Connect(function() step(-1) end))
		table.insert(self.connections, plus.Activated:Connect(function() step(1) end))
		return valLbl
	end

	local foodSlotValLbl = makeSlotPicker(1, "ช่องข้าว", function() return self.config.FOOD_SLOT end, function(v) self.config.FOOD_SLOT = v end, "Hunger")
	local waterSlotValLbl = makeSlotPicker(2, "ช่องน้ำ", function() return self.config.WATER_SLOT end, function(v) self.config.WATER_SLOT = v end, "Thirst")

	make("TextLabel", {
		LayoutOrder = 12,
		Size = UDim2.new(1, 0, 0, 26),
		BackgroundTransparency = 1,
		TextWrapped = true,
		FontFace = ThaiUI.Font.Body,
		Text = "ปรับช่องข้าว/น้ำด้านบนได้ (1–5) · น้ำแข็งไส/น้ำขิง/หมวก/ผ้าไว้ในกระเป๋าได้เลย",
		TextSize = 10,
		TextColor3 = Color.IvoryDim,
	}, page)

	table.insert(self.connections, toggleAutoBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, weatherFoodBtn.Activated:Connect(function()
		self.config.AUTO_WEATHER_FOOD = not self.config.AUTO_WEATHER_FOOD
		self.weatherBackoff.hot = 0
		self.weatherBackoff.cold = 0
		if self.config.AUTO_WEATHER_FOOD then
			self:evaluateAndConsume()
		end
		onStateChanged()
	end))
	table.insert(self.connections, weatherWearBtn.Activated:Connect(function()
		self.config.AUTO_WEATHER_WEAR = not self.config.AUTO_WEATHER_WEAR
		if self.config.AUTO_WEATHER_WEAR then
			table.clear(self.lastWearTry)
			task.spawn(function()
				self:ensureWeatherWear(false)
			end)
		end
		onStateChanged()
	end))
	table.insert(self.connections, equipNowBtn.Activated:Connect(function()
		task.spawn(function()
			self:ensureWeatherWear(true)
			onStateChanged()
		end)
	end))
	table.insert(self.connections, medBtn.Activated:Connect(function()
		self.config.AUTO_MEDITATE_EAT = not self.config.AUTO_MEDITATE_EAT
		if self.config.AUTO_MEDITATE_EAT then
			self.meditateRetryAfter = 0
			self.statState.Hunger.backoffUntil = 0
			self.statState.Thirst.backoffUntil = 0
			self.weatherBackoff.hot = 0
			self.weatherBackoff.cold = 0
			self:evaluateAndConsume()
		end
		onStateChanged()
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
		local temp = self:readBodyTemp()
		local tempInt = math.floor(temp + 0.5)
		local hatTag = if self:isWearing("head", "straw_hat") then "✓" else "✗"
		local blkTag = if self:isWearing("body", "blanket") then "✓" else "✗"
		local coolCnt = self:countBagItems(COOLER_ITEMS)
		local warmCnt = self:countBagItems(WARMER_ITEMS)

		hungerCard.titleLabel.Text = string.format("ข้าว (ช่อง %d)", self.config.FOOD_SLOT)
		thirstCard.titleLabel.Text = string.format("น้ำ (ช่อง %d)", self.config.WATER_SLOT)
		foodSlotValLbl.Text = tostring(self.config.FOOD_SLOT)
		waterSlotValLbl.Text = tostring(self.config.WATER_SLOT)
		testFoodBtn.Text = string.format("ลองกิน (ช่อง %d)", self.config.FOOD_SLOT)
		testWaterBtn.Text = string.format("ลองดื่ม (ช่อง %d)", self.config.WATER_SLOT)

		hungerCard.valueLabel.Text = math.floor(h + 0.5) .. "%"
		hungerCard.fill.Size = UDim2.fromScale(h / 100, 1)
		thirstCard.valueLabel.Text = math.floor(t + 0.5) .. "%"
		thirstCard.fill.Size = UDim2.fromScale(t / 100, 1)

		local medTag = if self:isMeditating() then " · 🧘สมาธิ" else ""
		weatherLbl.Text = string.format("🌡 %d · %s · 👒%s 🧣%s · เย็น:%d อุ่น:%d%s", tempInt, self:readDayTypeLabel(), hatTag, blkTag, coolCnt, warmCnt, medTag)
		if temp >= self.config.TEMP_HOT_THRESHOLD then
			weatherLbl.TextColor3 = Color.Ember
		elseif temp <= self.config.TEMP_COLD_THRESHOLD then
			weatherLbl.TextColor3 = Color.IndigoBright
		else
			weatherLbl.TextColor3 = Color.IvoryDim
		end

		if self.config.ENABLED then
			toggleAutoBtn.BackgroundColor3 = Color.Jade
			autoStroke.Color = Color.JadeBright
			toggleAutoBtn.Text = "● ออโต้กิน: เปิดใช้งาน"
		else
			toggleAutoBtn.BackgroundColor3 = Color.Oxblood
			autoStroke.Color = Color.OxbloodBright
			toggleAutoBtn.Text = "○ ออโต้กิน: ปิดอยู่"
		end

		weatherFoodBtn.BackgroundColor3 = self.config.AUTO_WEATHER_FOOD and Color.Indigo or Color.WoodLight
		weatherFoodBtn.Text = if self.config.AUTO_WEATHER_FOOD then "แก้ร้อน/หนาว: เปิด" else "แก้ร้อน/หนาว: ปิด"
		weatherWearBtn.BackgroundColor3 = self.config.AUTO_WEATHER_WEAR and Color.Jade or Color.WoodLight
		weatherWearBtn.Text = if self.config.AUTO_WEATHER_WEAR then "ออโต้หมวก+ผ้า: เปิด" else "ออโต้หมวก+ผ้า: ปิด"
		if self.meditateCycleActive then
			medBtn.BackgroundColor3 = Color.GoldDim
			medBtn.Text = "🧘 โหมดสมาธิ: กำลังลุกกินข้าว/น้ำ..."
		elseif self.config.AUTO_MEDITATE_EAT then
			medBtn.BackgroundColor3 = Color.Indigo
			medBtn.Text = "🧘 โหมดสมาธิ (ลุกกิน+นั่งต่อ): เปิด"
		else
			medBtn.BackgroundColor3 = Color.WoodLight
			medBtn.Text = "🧘 โหมดสมาธิ (ลุกกิน+นั่งต่อ): ปิด"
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
	table.insert(self.connections, LocalPlayer:GetAttributeChangedSignal("BodyTemp"):Connect(onStatChanged))
	table.insert(self.connections, LocalPlayer.CharacterAdded:Connect(function()
		task.delay(2.0, function()
			if self.running and self.config.AUTO_WEATHER_WEAR then
				table.clear(self.lastWearTry)
				self:ensureWeatherWear(false)
			end
		end)
	end))

	table.insert(self.connections, self.bagSync.OnClientEvent:Connect(function(data: any)
		if type(data) ~= "table" then
			return
		end
		if type(data.hb0) == "number" and data.hb0 >= 1 then
			self.bagHb0 = math.floor(data.hb0)
		end
		if type(data.bag) == "table" then
			self.bagItems = data.bag
		end
		if type(data.eq) == "table" then
			self.eqState = data.eq
		end
		self.hasBagSynced = true
		if self.config.AUTO_WEATHER_WEAR then
			task.spawn(function()
				self:ensureWeatherWear(false)
			end)
		end
		if self.onChangeCallback then
			self.onChangeCallback()
		end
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
