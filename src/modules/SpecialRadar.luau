--!strict
--[[
	SpecialRadar Module v7.5
	- Detects randomly spawning special NPCs & world bosses via BOTH workspace/CollectionService tags
	  and live server RemoteEvents (works even when streamed out across the 23,216x23,216 map!)
	- Pins glowing live markers directly onto PlayerGui.MapUI's Canvas (shows on BOTH Minimap & FullMap)
	- Optional 3D BillboardGui markers in workspace & one-shot spawn notifications
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local SpecialRadar = {}
SpecialRadar.__index = SpecialRadar

export type Config = {
	ENABLED: boolean,
	MAP_PINS: boolean,
	WORLD_MARKERS: boolean,
	NOTIFY: boolean,
	POLL_INTERVAL: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = true,
	MAP_PINS = true,
	WORLD_MARKERS = true,
	NOTIFY = true,
	POLL_INTERVAL = 1.0,
}

type EntityDef = {
	key: string,
	name: string,
	short: string,
	icon: string,
	color: Color3,
	tag: string?,
	modelName: string?,
	defaultPos: Vector3?,
	defaultZone: string?,
	defaultTTL: number,
	remoteFolder: string,
}

local ENTITY_DEFS: { EntityDef } = {
	{
		key = "monk",
		name = "หลวงพ่อธุดงค์",
		short = "พระ",
		icon = "🙏",
		color = Color3.fromRGB(255, 215, 64),
		tag = nil,
		modelName = "WanderingMonkNPC",
		defaultPos = nil,
		defaultZone = "สุ่มตามเมือง",
		defaultTTL = 780,
		remoteFolder = "WanderingMonk",
	},
	{
		key = "garuda",
		name = "พญาครุฑ",
		short = "ครุฑ",
		icon = "🦅",
		color = Color3.fromRGB(255, 140, 50),
		tag = "GarudaWorldBoss",
		modelName = "GarudaWorldBoss",
		defaultPos = nil,
		defaultZone = "สุ่มทั่วแมพ",
		defaultTTL = 3600,
		remoteFolder = "GarudaBoss",
	},
	{
		key = "naga",
		name = "พญานาค",
		short = "นาค",
		icon = "🐉",
		color = Color3.fromRGB(56, 228, 174),
		tag = "NagaKingBoss",
		modelName = nil,
		defaultPos = nil,
		defaultZone = "จุดอัญเชิญ",
		defaultTTL = 900,
		remoteFolder = "NagaBoss",
	},
	{
		key = "tiger",
		name = "เสือสมิง",
		short = "เสือ",
		icon = "🐯",
		color = Color3.fromRGB(255, 82, 82),
		tag = "TigerSpiritBoss",
		modelName = "เสือสมิงv2",
		defaultPos = nil,
		defaultZone = "แท่นบูชา",
		defaultTTL = 1800,
		remoteFolder = "TigerSpiritBoss",
	},
	{
		key = "preta",
		name = "ผีเปรต",
		short = "เปรต",
		icon = "👻",
		color = Color3.fromRGB(192, 132, 252),
		tag = "PretaBoss",
		modelName = nil,
		defaultPos = nil,
		defaultZone = "กลางคืน 19-05 น.",
		defaultTTL = 1200,
		remoteFolder = "PretaBoss",
	},
	{
		key = "jaradee",
		name = "จระเข้โบราณ",
		short = "จระเข้",
		icon = "🐊",
		color = Color3.fromRGB(74, 222, 128),
		tag = "JaradeeBoss",
		modelName = nil,
		defaultPos = Vector3.new(4340, 10, -965),
		defaultZone = "บ้านริมบึง",
		defaultTTL = 1800,
		remoteFolder = "Jaradee",
	},
	{
		key = "boneking",
		name = "จอมราชันกระดูก",
		short = "กระดูก",
		icon = "💀",
		color = Color3.fromRGB(226, 232, 240),
		tag = "BoneKing",
		modelName = "BoneKing",
		defaultPos = Vector3.new(4815, 16, 7613),
		defaultZone = "เมืองร้างปล่องฟ้า",
		defaultTTL = 1800,
		remoteFolder = "BoneKing",
	},
}

local DEF_BY_KEY: { [string]: EntityDef } = {}
for _, d in ipairs(ENTITY_DEFS) do
	DEF_BY_KEY[d.key] = d
end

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

local function getModelPos(inst: Instance?): Vector3?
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

function SpecialRadar.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local worldBounds = { X0 = -11608, Z0 = -9800, Size = 23216 }
	local towns: { { id: string, name: string, pos: Vector3 } } = {}
	pcall(function()
		local mapTowns = require(ReplicatedStorage:WaitForChild("MapSystem"):WaitForChild("MapTowns") :: ModuleScript) :: any
		if type(mapTowns.WorldBounds) == "table" then
			worldBounds = mapTowns.WorldBounds
		end
		if type(mapTowns.Towns) == "table" then
			for _, t in ipairs(mapTowns.Towns) do
				if type(t.name) == "string" and type(t.x) == "number" and type(t.z) == "number" then
					table.insert(towns, { id = tostring(t.id), name = t.name, pos = Vector3.new(t.x, 20, t.z) })
				end
			end
		end
	end)

	-- Include WanderingMonk town names/average coords (e.g. เมืองปากน้ำ vs ท่าเรือปากน้ำ)
	pcall(function()
		local wmFolder = ReplicatedStorage:FindFirstChild("WanderingMonk")
		local wmCfg = wmFolder and wmFolder:FindFirstChild("Config")
		if wmCfg and wmCfg:IsA("ModuleScript") then
			local cfgMod = require(wmCfg) :: any
			if type(cfgMod.Towns) == "table" then
				for _, t in ipairs(cfgMod.Towns) do
					if type(t.name) == "string" and type(t.nodes) == "table" and #t.nodes > 0 then
						local sum = Vector3.zero
						for _, p in ipairs(t.nodes) do
							sum += p
						end
						table.insert(towns, { id = tostring(t.id), name = t.name, pos = sum / #t.nodes })
					end
				end
			end
		end
	end)

	local self = setmetatable({
		config = cfg :: Config,
		worldBounds = worldBounds,
		towns = towns,
		active = {} :: { [string]: { pos: Vector3?, zone: string, expiresAt: number, model: Instance?, fromRemote: boolean, seenAt: number } },
		announcedAt = {} :: { [string]: number },
		pinContainer = nil :: Frame?,
		pins = {} :: { [string]: Frame },
		worldBillboards = {} :: { [string]: BillboardGui },
		rowLabels = {} :: { [string]: TextLabel },
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, SpecialRadar)

	return self
end

function SpecialRadar:sendNotify(title: string, text: string)
	if not self.config.NOTIFY then
		return
	end
	pcall(function()
		StarterGui:SetCore("SendNotification", {
			Title = title,
			Text = text,
			Duration = 6,
		})
	end)
end

function SpecialRadar:matchTown(text: string): (string?, Vector3?)
	if type(text) ~= "string" or #text == 0 then
		return nil, nil
	end
	for _, t in ipairs(self.towns) do
		if string.find(text, t.name, 1, true) then
			return t.name, t.pos
		end
	end
	return nil, nil
end

function SpecialRadar:nearestTownName(pos: Vector3): string
	local bestName = ""
	local bestDist = math.huge
	for _, t in ipairs(self.towns) do
		local d = (Vector3.new(t.pos.X, 0, t.pos.Z) - Vector3.new(pos.X, 0, pos.Z)).Magnitude
		if d < bestDist then
			bestDist = d
			bestName = t.name
		end
	end
	return bestName
end

function SpecialRadar:formatDistance(pos: Vector3?): string
	if not pos then
		return "รอพิกัด"
	end
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return "พบแล้ว"
	end
	local distM = math.floor((hrp.Position - pos).Magnitude / 3.57 + 0.5)
	return distM .. " ม."
end

function SpecialRadar:reportSpawn(key: string, pos: Vector3?, zoneText: string?, expiresAt: number?, fromRemote: boolean)
	local def = DEF_BY_KEY[key]
	if not def then
		return
	end
	local now = os.clock()
	local prev = self.active[key]
	local finalPos = pos or (prev and prev.pos) or def.defaultPos
	local finalZone = zoneText or (if finalPos then self:nearestTownName(finalPos) else (prev and prev.zone or def.defaultZone or ""))
	if finalZone == "" then
		finalZone = def.defaultZone or ""
	end

	self.active[key] = {
		pos = finalPos,
		zone = finalZone,
		expiresAt = expiresAt or (if prev then prev.expiresAt else now + def.defaultTTL),
		model = prev and prev.model or nil,
		fromRemote = fromRemote or (prev ~= nil and prev.fromRemote),
		seenAt = now,
	}

	local lastAnnounced = self.announcedAt[key] or 0
	if not prev or (now - lastAnnounced) > 60 then
		self.announcedAt[key] = now
		local distTxt = if finalPos then (" · ห่าง " .. self:formatDistance(finalPos)) else ""
		self:sendNotify(
			string.format("%s %s เกิดแล้ว!", def.icon, def.name),
			string.format("%s%s (ปักหมุดบนแผนที่แล้ว)", finalZone, distTxt)
		)
	end

	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function SpecialRadar:clearEntity(key: string)
	self.active[key] = nil
	local pin = self.pins[key]
	if pin then
		pin.Visible = false
	end
	local bb = self.worldBillboards[key]
	if bb then
		bb:Destroy()
		self.worldBillboards[key] = nil
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function SpecialRadar:getMapCanvas(): Frame?
	local mapUI = PlayerGui:FindFirstChild("MapUI")
	if not mapUI then
		return nil
	end
	local canvas = mapUI:FindFirstChild("Canvas", true)
	if canvas and canvas:IsA("Frame") then
		return canvas
	end
	return nil
end

function SpecialRadar:ensurePinContainer(): Frame?
	local canvas = self:getMapCanvas()
	if not canvas then
		return nil
	end
	if self.pinContainer and self.pinContainer.Parent == canvas then
		return self.pinContainer
	end
	if self.pinContainer then
		self.pinContainer:Destroy()
		self.pinContainer = nil
		table.clear(self.pins)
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
	self.pinContainer = container
	return container
end

function SpecialRadar:getOrCreatePin(def: EntityDef, container: Frame): Frame
	local existing = self.pins[def.key]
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
	make("UIStroke", {
		Color = Color3.new(1, 1, 1),
		Thickness = 2,
	}, pin)
	make("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = def.icon,
		TextSize = 13,
		ZIndex = 26,
	}, pin)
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

	self.pins[def.key] = pin
	return pin
end

function SpecialRadar:updateWorldBillboard(def: EntityDef, model: Instance?)
	local existing = self.worldBillboards[def.key]
	if not self.config.ENABLED or not self.config.WORLD_MARKERS or not model or not model.Parent then
		if existing then
			existing:Destroy()
			self.worldBillboards[def.key] = nil
		end
		return
	end

	local adornee: Instance? = nil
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
		self.worldBillboards[def.key] = bb
		existing = bb
	end

	local lbl = existing:FindFirstChild("Lbl", true) :: TextLabel?
	if lbl then
		lbl.Text = string.format("%s %s (%s)", def.icon, def.short, self:formatDistance(getModelPos(model)))
	end
end

function SpecialRadar:scanOnce()
	local now = os.clock()
	for _, def in ipairs(ENTITY_DEFS) do
		local foundInst: Instance? = nil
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
			local pos = getModelPos(foundInst)
			local entry = self.active[def.key]
			if not entry then
				self:reportSpawn(def.key, pos, nil, now + def.defaultTTL, false)
				entry = self.active[def.key]
			else
				if pos then
					entry.pos = pos
					entry.zone = self:nearestTownName(pos)
				end
				entry.seenAt = now
			end
			if entry then
				entry.model = foundInst
			end
			self:updateWorldBillboard(def, foundInst)
		else
			local entry = self.active[def.key]
			if entry then
				if entry.model and not entry.model.Parent then
					-- Model just vanished/despawned
					self:clearEntity(def.key)
				elseif now >= entry.expiresAt then
					self:clearEntity(def.key)
				else
					self:updateWorldBillboard(def, nil)
				end
			end
		end
	end

	-- Update map pins on PlayerGui.MapUI Canvas
	if self.config.ENABLED and self.config.MAP_PINS then
		local container = self:ensurePinContainer()
		if container then
			local wb = self.worldBounds
			for _, def in ipairs(ENTITY_DEFS) do
				local entry = self.active[def.key]
				local pin = self.pins[def.key]
				if entry and entry.pos then
					pin = self:getOrCreatePin(def, container)
					local u = math.clamp((entry.pos.X - wb.X0) / wb.Size, 0.01, 0.99)
					local v = math.clamp((entry.pos.Z - wb.Z0) / wb.Size, 0.01, 0.99)
					pin.Position = UDim2.fromScale(u, v)
					pin.Visible = true
				elseif pin then
					pin.Visible = false
				end
			end
		end
	elseif self.pinContainer then
		for _, pin in pairs(self.pins) do
			pin.Visible = false
		end
	end

	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function SpecialRadar:bindRemotes()
	-- 1) WanderingMonk (หลวงพ่อธุดงค์)
	local wm = ReplicatedStorage:FindFirstChild("WanderingMonk")
	local wmEv = wm and wm:FindFirstChild("Remotes") and wm.Remotes:FindFirstChild("Event")
	if wmEv and wmEv:IsA("RemoteEvent") then
		table.insert(self.connections, wmEv.OnClientEvent:Connect(function(kind: any, payload: any)
			if not self.config.ENABLED or type(payload) ~= "table" then
				return
			end
			if kind == "MonkFX" and typeof(payload.pos) == "Vector3" then
				self:reportSpawn("monk", payload.pos, self:nearestTownName(payload.pos), os.clock() + 660, true)
			elseif kind == "Notice" and type(payload.text) == "string" then
				if string.find(payload.text, "จากไป", 1, true) or string.find(payload.text, "ออกเดินทาง", 1, true) then
					self:clearEntity("monk")
				else
					local townName, townPos = self:matchTown(payload.text)
					if townName or string.find(payload.text, "ธุดงค์", 1, true) or string.find(payload.text, "หลวงพ่อ", 1, true) then
						self:reportSpawn("monk", townPos, townName or "สุ่มตามเมือง", os.clock() + 720, true)
					end
				end
			end
		end))
	end

	-- 2) GarudaBoss (พญาครุฑ)
	local gb = ReplicatedStorage:FindFirstChild("GarudaBoss")
	local gbEv = gb and gb:FindFirstChild("Remotes") and gb.Remotes:FindFirstChild("Event")
	if gbEv and gbEv:IsA("RemoteEvent") then
		table.insert(self.connections, gbEv.OnClientEvent:Connect(function(kind: any, payload: any)
			if not self.config.ENABLED then
				return
			end
			if kind == "Appear" and type(payload) == "table" then
				local p = if typeof(payload.p) == "Vector3" then payload.p else nil
				local rem = math.max(60, (tonumber(payload.endsAt) or 0) - workspace:GetServerTimeNow())
				self:reportSpawn("garuda", p, if p then self:nearestTownName(p) else "สุ่มทั่วแมพ", os.clock() + rem, true)
			elseif kind == "Defeat" or kind == "End" or kind == "Despawn" then
				self:clearEntity("garuda")
			end
		end))
	end

	-- 3) Jaradee (จระเข้โบราณ)
	local jr = ReplicatedStorage:FindFirstChild("Jaradee")
	local jrEv = jr and jr:FindFirstChild("Remotes") and jr.Remotes:FindFirstChild("Event")
	if jrEv and jrEv:IsA("RemoteEvent") then
		table.insert(self.connections, jrEv.OnClientEvent:Connect(function(kind: any, sub: any, msg: any)
			if not self.config.ENABLED then
				return
			end
			if sub == "spawn" then
				local def = DEF_BY_KEY["jaradee"]
				self:reportSpawn("jaradee", def.defaultPos, tostring(msg or "บ้านริมบึง"), os.clock() + def.defaultTTL, true)
			elseif sub == "dead" or sub == "despawn" or sub == "defeat" then
				self:clearEntity("jaradee")
			end
		end))
	end

	-- 4) PretaBoss (ผีเปรต)
	local pr = ReplicatedStorage:FindFirstChild("PretaBoss")
	local prEv = pr and pr:FindFirstChild("Remotes") and pr.Remotes:FindFirstChild("Event")
	if prEv and prEv:IsA("RemoteEvent") then
		table.insert(self.connections, prEv.OnClientEvent:Connect(function(kind: any, a2: any)
			if not self.config.ENABLED then
				return
			end
			if kind == "Announce" and type(a2) == "string" then
				if string.find(a2, "ปราบ", 1, true) or string.find(a2, "หายไป", 1, true) or string.find(a2, "จากไป", 1, true) then
					self:clearEntity("preta")
				elseif string.find(a2, "ปรากฏ", 1, true) or string.find(a2, "โผล่", 1, true) or string.find(a2, "เปรต", 1, true) then
					local townName, townPos = self:matchTown(a2)
					self:reportSpawn("preta", townPos, townName or "กลางคืน 19-05 น.", os.clock() + 1200, true)
				end
			end
		end))
	end

	-- 5) TigerSpiritBoss (เสือสมิง)
	local tg = ReplicatedStorage:FindFirstChild("TigerSpiritBoss")
	local tgEv = tg and tg:FindFirstChild("Remotes") and tg.Remotes:FindFirstChild("Event")
	if tgEv and tgEv:IsA("RemoteEvent") then
		table.insert(self.connections, tgEv.OnClientEvent:Connect(function(kind: any, a2: any)
			if not self.config.ENABLED then
				return
			end
			if kind == "Appeared" or kind == "BossSpawn" then
				local p = if typeof(a2) == "Vector3" then a2 elseif type(a2) == "table" and typeof(a2.pos) == "Vector3" then a2.pos else nil
				self:reportSpawn("tiger", p, if p then self:nearestTownName(p) else "แท่นบูชา", os.clock() + 1800, true)
			elseif kind == "Defeated" or kind == "Despawn" or kind == "BossEnd" then
				self:clearEntity("tiger")
			end
		end))
	end

	-- 6) BoneKing (จอมราชันกระดูก)
	local bk = ReplicatedStorage:FindFirstChild("BoneKing")
	local bkEv = bk and bk:FindFirstChild("Remotes") and bk.Remotes:FindFirstChild("Event")
	if bkEv and bkEv:IsA("RemoteEvent") then
		table.insert(self.connections, bkEv.OnClientEvent:Connect(function(kind: any, sub: any)
			if not self.config.ENABLED then
				return
			end
			if sub == "spawn" or kind == "Appear" then
				local def = DEF_BY_KEY["boneking"]
				self:reportSpawn("boneking", def.defaultPos, def.defaultZone, os.clock() + def.defaultTTL, true)
			elseif sub == "dead" or sub == "despawn" or kind == "End" then
				self:clearEntity("boneking")
			end
		end))
	end

	-- 7) NagaBoss (พญานาค)
	local ng = ReplicatedStorage:FindFirstChild("NagaBoss")
	local ngEv = ng and ng:FindFirstChild("Remotes") and ng.Remotes:FindFirstChild("Event")
	if ngEv and ngEv:IsA("RemoteEvent") then
		table.insert(self.connections, ngEv.OnClientEvent:Connect(function(kind: any, a2: any)
			if not self.config.ENABLED then
				return
			end
			if kind == "Spawn" or kind == "Appear" or kind == "BossStart" then
				local p = if type(a2) == "table" and typeof(a2.pos) == "Vector3" then a2.pos else nil
				self:reportSpawn("naga", p, if p then self:nearestTownName(p) else "จุดอัญเชิญ", os.clock() + 900, true)
			elseif kind == "End" or kind == "Defeat" or kind == "Despawn" then
				self:clearEntity("naga")
			end
		end))
	end
end

function SpecialRadar:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if not nextState then
		for _, pin in pairs(self.pins) do
			pin.Visible = false
		end
		for k, bb in pairs(self.worldBillboards) do
			bb:Destroy()
			self.worldBillboards[k] = nil
		end
	else
		self:scanOnce()
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function SpecialRadar:isEnabled(): boolean
	return self.config.ENABLED
end

function SpecialRadar:mountTab(page: Frame, ThaiUI: any, _uiHelpers: any, onStateChanged: () -> ())
	local Color = ThaiUI.Color
	self.onChangeCallback = onStateChanged

	local toggleBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 36),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.Heading,
		TextSize = 14,
		TextColor3 = Color.Ivory,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleBtn)
	local toggleStroke = ThaiUI.stroke(toggleBtn, Color.Gold, 1.2, 0.35)

	local optRow = make("Frame", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, optRow)

	local pinBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.34, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, optRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, pinBtn)

	local worldBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.33, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, optRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, worldBtn)

	local notifyBtn = make("TextButton", {
		LayoutOrder = 3,
		Size = UDim2.new(0.33, -2, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, optRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, notifyBtn)

	local listFrame = make("ScrollingFrame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 260),
		BackgroundColor3 = Color.WoodBlack,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = Color.Gold,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, listFrame)
	make("UIPadding", {
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 6),
		PaddingLeft = UDim.new(0, 6),
		PaddingRight = UDim.new(0, 6),
	}, listFrame)
	make("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 4),
	}, listFrame)

	for idx, def in ipairs(ENTITY_DEFS) do
		local row = make("Frame", {
			LayoutOrder = idx,
			Size = UDim2.new(1, 0, 0, 32),
			BackgroundColor3 = Color.Wood,
			BorderSizePixel = 0,
		}, listFrame)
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

		local statusLbl = make("TextLabel", {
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
		self.rowLabels[def.key] = statusLbl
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
	}, page)

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, pinBtn.Activated:Connect(function()
		self.config.MAP_PINS = not self.config.MAP_PINS
		self:scanOnce()
	end))
	table.insert(self.connections, worldBtn.Activated:Connect(function()
		self.config.WORLD_MARKERS = not self.config.WORLD_MARKERS
		self:scanOnce()
	end))
	table.insert(self.connections, notifyBtn.Activated:Connect(function()
		self.config.NOTIFY = not self.config.NOTIFY
		onStateChanged()
	end))

	return function()
		local activeCnt = 0
		for _, def in ipairs(ENTITY_DEFS) do
			local entry = self.active[def.key]
			local lbl = self.rowLabels[def.key]
			if entry then
				activeCnt += 1
				if lbl then
					lbl.Text = string.format("● %s (%s)", entry.zone, self:formatDistance(entry.pos))
					lbl.TextColor3 = Color.JadeBright
				end
			elseif lbl then
				lbl.Text = "ยังไม่พบ"
				lbl.TextColor3 = Color.IvoryDim
			end
		end

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = Color.Jade
			toggleStroke.Color = Color.JadeBright
			toggleBtn.Text = string.format("● เรดาร์บอส/พระ: เปิด (พบ %d)", activeCnt)
		else
			toggleBtn.BackgroundColor3 = Color.Oxblood
			toggleStroke.Color = Color.OxbloodBright
			toggleBtn.Text = "○ เรดาร์บอส/พระ: ปิดอยู่"
		end

		pinBtn.BackgroundColor3 = self.config.MAP_PINS and Color.Indigo or Color.WoodLight
		pinBtn.Text = if self.config.MAP_PINS then "หมุดแผนที่: เปิด" else "หมุดแผนที่: ปิด"
		worldBtn.BackgroundColor3 = self.config.WORLD_MARKERS and Color.Indigo or Color.WoodLight
		worldBtn.Text = if self.config.WORLD_MARKERS then "ป้าย 3D: เปิด" else "ป้าย 3D: ปิด"
		notifyBtn.BackgroundColor3 = self.config.NOTIFY and Color.GoldDim or Color.WoodLight
		notifyBtn.Text = if self.config.NOTIFY then "แจ้งเตือน: เปิด" else "แจ้งเตือน: ปิด"
	end
end

function SpecialRadar:start()
	if self.running then
		return
	end
	self.running = true
	self:bindRemotes()
	self:scanOnce()
	self.loopThread = task.spawn(function()
		while self.running do
			task.wait(self.config.POLL_INTERVAL)
			if self.running and self.config.ENABLED then
				self:scanOnce()
			end
		end
	end)
end

function SpecialRadar:destroy()
	self.running = false
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
	if self.pinContainer then
		self.pinContainer:Destroy()
		self.pinContainer = nil
	end
	table.clear(self.pins)
	for k, bb in pairs(self.worldBillboards) do
		bb:Destroy()
		self.worldBillboards[k] = nil
	end
end

return SpecialRadar
