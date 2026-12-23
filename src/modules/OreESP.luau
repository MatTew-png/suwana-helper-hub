--!strict
--[[
	OreESP Module
	Highlights MiningOre nodes via CollectionService using a fixed 26-Highlight
	distance-prioritized pool (safely below Roblox's 31-Highlight engine cap)
	plus BillboardGui name/distance labels driven directly by OreConfig.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local LocalPlayer = Players.LocalPlayer

local OreESP = {}
OreESP.__index = OreESP

export type Config = {
	ENABLED: boolean,
	THROUGH_WALLS: boolean,
	SHOW_LABELS: boolean,
	MAX_DISTANCE: number,
	MAX_HIGHLIGHTS: number,
	REFRESH_INTERVAL: number,
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	THROUGH_WALLS = true,
	SHOW_LABELS = true,
	MAX_DISTANCE = 150,
	MAX_HIGHLIGHTS = 26,
	REFRESH_INTERVAL = 0.35,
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

function OreESP.new(containerParent: Instance, ThaiUI: any, overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local miningSystem = ReplicatedStorage:WaitForChild("MiningSystem")
	local oreConfig = require(miningSystem:WaitForChild("OreConfig") :: ModuleScript) :: any

	local oreOrder: { string } = {}
	if oreConfig.Order and #oreConfig.Order > 0 then
		for _, id in ipairs(oreConfig.Order) do
			table.insert(oreOrder, id)
		end
	else
		for id in pairs(oreConfig.Ores) do
			table.insert(oreOrder, id)
		end
		table.sort(oreOrder)
	end

	local selectedOres: { [string]: boolean } = {}
	for _, id in ipairs(oreOrder) do
		selectedOres[id] = true
	end

	local espFolder = make("Folder", { Name = "OreEspContainer" }, containerParent)
	local highlightPool: { Highlight } = {}
	for i = 1, cfg.MAX_HIGHLIGHTS do
		highlightPool[i] = make("Highlight", {
			Name = "OreHL_" .. i,
			Enabled = false,
			FillTransparency = 0.45,
			OutlineTransparency = 0,
			DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
		}, espFolder)
	end

	local self = setmetatable({
		config = cfg :: Config,
		thaiUI = ThaiUI,
		oreConfig = oreConfig,
		oreOrder = oreOrder,
		selectedOres = selectedOres,
		espFolder = espFolder,
		highlightPool = highlightPool,
		billboards = {} :: { [Instance]: { gui: BillboardGui, label: TextLabel } },
		trackedNodes = {} :: { [Instance]: boolean },
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, OreESP)

	return self
end

function OreESP:isRareOre(oreId: string): boolean
	local info = self.oreConfig.Ores[oreId]
	if not info then
		return false
	end
	return info.rarity ~= "common" or info.tier ~= nil
end

function OreESP:getOreColor(oreId: string): Color3
	local Color = self.thaiUI.Color
	local info = self.oreConfig.Ores[oreId]
	if not info then
		return Color.GoldBright
	end
	if info.tier and self.oreConfig.Tiers and self.oreConfig.Tiers[info.tier] then
		return self.oreConfig.Tiers[info.tier].color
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

function OreESP:getViewerPosition(): Vector3?
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if hrp then
		return hrp.Position
	end
	local cam = workspace.CurrentCamera
	return cam and cam.CFrame.Position or nil
end

function OreESP:clear()
	for _, hl in ipairs(self.highlightPool) do
		hl.Enabled = false
		hl.Adornee = nil
	end
	for node, entry in pairs(self.billboards) do
		if entry.gui and entry.gui.Parent then
			entry.gui:Destroy()
		end
		self.billboards[node] = nil
	end
end

function OreESP:ensureBillboard(node: Instance, part: BasePart, color: Color3)
	local existing = self.billboards[node]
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
		MaxDistance = self.config.MAX_DISTANCE + 20,
		ResetOnSpawn = false,
	}, self.espFolder)

	local lbl = make("TextLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		FontFace = self.thaiUI.Font.BodyBold,
		TextSize = 13,
		TextColor3 = color,
		TextStrokeTransparency = 0.2,
		TextStrokeColor3 = self.thaiUI.Color.WoodBlack,
	}, bb)

	local entry = { gui = bb, label = lbl }
	self.billboards[node] = entry
	return entry
end

function OreESP:update()
	if not self.config.ENABLED then
		self:clear()
		return
	end

	local origin = self:getViewerPosition()
	if not origin then
		return
	end

	local matches = {}
	local activeSet: { [Instance]: boolean } = {}

	for node in pairs(self.trackedNodes) do
		if node.Parent and node:IsDescendantOf(workspace) then
			local oreId = node:GetAttribute("OreId")
			if type(oreId) == "string" and self.selectedOres[oreId] then
				local model = node :: Model
				local part = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
				if part then
					local dist = (part.Position - origin).Magnitude
					if dist <= self.config.MAX_DISTANCE then
						local info = self.oreConfig.Ores[oreId]
						table.insert(matches, {
							node = node,
							part = part,
							dist = dist,
							color = self:getOreColor(oreId),
							icon = (info and info.icon) or "⛏️",
							name = (info and info.name) or oreId,
						})
						activeSet[node] = true
					end
				end
			end
		else
			self.trackedNodes[node] = nil
		end
	end

	table.sort(matches, function(a, b)
		return a.dist < b.dist
	end)

	local depthMode = self.config.THROUGH_WALLS
		and Enum.HighlightDepthMode.AlwaysOnTop
		or Enum.HighlightDepthMode.Occluded

	local hlCount = math.min(#matches, self.config.MAX_HIGHLIGHTS)
	for i = 1, hlCount do
		local m = matches[i]
		local hl = self.highlightPool[i]
		hl.Adornee = m.node
		hl.FillColor = m.color
		hl.OutlineColor = Color3.new(1, 1, 1):Lerp(m.color, 0.35)
		hl.DepthMode = depthMode
		hl.Enabled = true
	end
	for i = hlCount + 1, self.config.MAX_HIGHLIGHTS do
		local hl = self.highlightPool[i]
		hl.Enabled = false
		hl.Adornee = nil
	end

	if self.config.SHOW_LABELS then
		for _, m in ipairs(matches) do
			local bb = self:ensureBillboard(m.node, m.part, m.color)
			bb.gui.MaxDistance = self.config.MAX_DISTANCE + 20
			bb.label.Text = string.format("%s %s (%dm)", m.icon, m.name, math.floor(m.dist + 0.5))
		end
	end

	for node, entry in pairs(self.billboards) do
		if (not self.config.SHOW_LABELS) or (not activeSet[node]) then
			if entry.gui and entry.gui.Parent then
				entry.gui:Destroy()
			end
			self.billboards[node] = nil
		end
	end
end

function OreESP:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	self:update()
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function OreESP:isEnabled(): boolean
	return self.config.ENABLED
end

function OreESP:selectPreset(mode: "all" | "rare" | "none")
	for _, id in ipairs(self.oreOrder) do
		if mode == "all" then
			self.selectedOres[id] = true
		elseif mode == "rare" then
			self.selectedOres[id] = self:isRareOre(id)
		else
			self.selectedOres[id] = false
		end
	end
	self:update()
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function OreESP:mountTab(page: Frame, ThaiUI: any, uiHelpers: any, onStateChanged: () -> ())
	local Color = ThaiUI.Color
	self.onChangeCallback = onStateChanged

	local toggleEspBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 38),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.Heading,
		TextSize = 15,
		TextColor3 = Color.Ivory,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, toggleEspBtn)
	local espStroke = ThaiUI.stroke(toggleEspBtn, Color.Gold, 1.2, 0.35)

	local modeRow = make("Frame", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundTransparency = 1,
	}, page)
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

	uiHelpers.makeStepperRow(page, 3, "ระยะส่องแร่", "m", 50, 400, 25,
		function() return self.config.MAX_DISTANCE end,
		function(v: number) self.config.MAX_DISTANCE = v end,
		function() self:update() end
	)

	local presetRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, presetRow)

	local function makePresetBtn(order: number, text: string)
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
	}, page)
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

	local oreButtons: { [string]: any } = {}
	for idx, oreId in ipairs(self.oreOrder) do
		local info = self.oreConfig.Ores[oreId]
		local col = self:getOreColor(oreId)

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
		table.insert(self.connections, b.Activated:Connect(function()
			self.selectedOres[oreId] = not self.selectedOres[oreId]
			self:update()
			if self.onChangeCallback then
				self.onChangeCallback()
			end
		end))
	end

	table.insert(self.connections, toggleEspBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, wallBtn.Activated:Connect(function()
		self.config.THROUGH_WALLS = not self.config.THROUGH_WALLS
		self:update()
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, labelBtn.Activated:Connect(function()
		self.config.SHOW_LABELS = not self.config.SHOW_LABELS
		self:update()
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, btnAll.Activated:Connect(function()
		self:selectPreset("all")
	end))
	table.insert(self.connections, btnRare.Activated:Connect(function()
		self:selectPreset("rare")
	end))
	table.insert(self.connections, btnNone.Activated:Connect(function()
		self:selectPreset("none")
	end))

	return function()
		if self.config.ENABLED then
			toggleEspBtn.BackgroundColor3 = Color.Jade
			espStroke.Color = Color.JadeBright
			toggleEspBtn.Text = "● ส่องแร่: เปิดใช้งาน"
		else
			toggleEspBtn.BackgroundColor3 = Color.Oxblood
			espStroke.Color = Color.OxbloodBright
			toggleEspBtn.Text = "○ ส่องแร่: ปิดอยู่"
		end

		wallBtn.BackgroundColor3 = self.config.THROUGH_WALLS and Color.Indigo or Color.WoodLight
		wallBtn.Text = self.config.THROUGH_WALLS and "ทะลุกำแพง: เปิด" or "ทะลุกำแพง: ปิด"
		labelBtn.BackgroundColor3 = self.config.SHOW_LABELS and Color.Indigo or Color.WoodLight
		labelBtn.Text = self.config.SHOW_LABELS and "ป้ายชื่อแร่: เปิด" or "ป้ายชื่อแร่: ปิด"

		for oreId, ui in pairs(oreButtons) do
			local on = self.selectedOres[oreId] == true
			ui.btn.BackgroundColor3 = on and Color.WoodLight or Color.WoodDeep
			ui.stroke.Transparency = on and 0.15 or 0.78
			ui.dot.BackgroundTransparency = on and 0 or 0.7
			ui.label.TextColor3 = on and Color.Ivory or Color.IvoryMute
		end
	end
end

function OreESP:start()
	if self.running then
		return
	end
	self.running = true

	for _, inst in ipairs(CollectionService:GetTagged("MiningOre")) do
		self.trackedNodes[inst] = true
	end

	table.insert(self.connections, CollectionService:GetInstanceAddedSignal("MiningOre"):Connect(function(inst)
		self.trackedNodes[inst] = true
	end))

	table.insert(self.connections, CollectionService:GetInstanceRemovedSignal("MiningOre"):Connect(function(inst)
		self.trackedNodes[inst] = nil
		local bb = self.billboards[inst]
		if bb then
			if bb.gui and bb.gui.Parent then
				bb.gui:Destroy()
			end
			self.billboards[inst] = nil
		end
	end))

	self.loopThread = task.spawn(function()
		while self.running do
			self:update()
			task.wait(self.config.REFRESH_INTERVAL)
		end
	end)
end

function OreESP:destroy()
	self.running = false
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
	self:clear()
	if self.espFolder and self.espFolder.Parent then
		self.espFolder:Destroy()
	end
end

return OreESP
