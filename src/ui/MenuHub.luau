--!strict
--[[
	MenuHub UI Module
	Mounts a single "หน้าถัดไป" tile into slot #21 of MainMenu (6x4 grid, LayoutOrder = 99)
	and manages the tabbed ThaiUI modal window for pluggable helper modules.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer

local MenuHub = {}
MenuHub.__index = MenuHub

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

function MenuHub.new(options: { menuKey: string?, menuTitle: string?, toggleKey: Enum.KeyCode? }?)
	local opts = options or {}
	local menuKey = opts.menuKey or "nextpage"
	local menuTitle = opts.menuTitle or "หน้าถัดไป"
	local toggleKey = if opts.toggleKey ~= nil then opts.toggleKey else Enum.KeyCode.F6

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local ThaiUI = require(ReplicatedStorage:WaitForChild("ThaiUI") :: ModuleScript) :: any
	local Color = ThaiUI.Color

	local MenuCommand = LocalPlayer:WaitForChild("MenuCommand", 10) :: BindableEvent?
	local MainMenuGui = PlayerGui:WaitForChild("MainMenu")
	local MenuGrid = MainMenuGui:WaitForChild("DrawerFade")
		:WaitForChild("Drawer")
		:WaitForChild("Grid")

	-- Clean up any legacy or previous hub tiles/GUIs
	for _, oldTileName in ipairs({ "Item_autoconsume", "Item_oreesp", "Item_" .. menuKey }) do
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

	local gui = make("ScreenGui", {
		Name = "SuwanaHelperGui",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 120,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})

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

	-- Floating draggable Mini-HUD Pill (when minimized with —)
	local miniPill = make("TextButton", {
		Name = "MiniHudPill",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(230, 32),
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
		Text = "v10.3",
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

	-- Compact AFK Performance Saver bar (for multi-instance mining / low GPU)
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

	local curFpsCap = 60
	local render3dOn = true
	local lowFxApplied = false
	local ultraAfkOn = false
	local prevMasterVolume: number? = nil

	local function applyFpsCap(n: number)
		curFpsCap = n
		pcall(function()
			local fn = (getfenv() :: any).setfpscap
			if type(fn) == "function" then
				fn(n)
			end
		end)
	end

	local function applyLowFx()
		lowFxApplied = true
		pcall(function()
			local lighting = game:GetService("Lighting")
			lighting.GlobalShadows = false
			lighting.EnvironmentDiffuseScale = 0
			lighting.EnvironmentSpecularScale = 0
			for _, eff in ipairs(lighting:GetChildren()) do
				if eff:IsA("PostEffect") then
					(eff :: any).Enabled = false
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
			(settings() :: any).Rendering.QualityLevel = Enum.QualityLevel.Level01
		end)
		for _, inst in ipairs(workspace:GetDescendants()) do
			if inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam")
				or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles")
				or inst:IsA("PointLight") or inst:IsA("SpotLight") or inst:IsA("SurfaceLight") then
				(inst :: any).Enabled = false
			end
		end
	end

	local function setMuted(muted: boolean)
		pcall(function()
			local gs = (UserSettings() :: any):GetService("UserGameSettings")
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
		fpsBtn.BackgroundColor3 = if curFpsCap == 60 then Color.Wood elseif curFpsCap == 30 then Color.Indigo else Color.GoldDim
		renderBtn.BackgroundColor3 = render3dOn and Color.Jade or Color.Oxblood
		renderBtn.Text = if render3dOn then "3D: เปิด" else "3D: ปิด"
		fxBtn.BackgroundColor3 = lowFxApplied and Color.Jade or Color.WoodLight
		fxBtn.Text = if lowFxApplied then "ลดFX ✓" else "ลดFX"
		afkBtn.BackgroundColor3 = ultraAfkOn and Color.GoldDim or Color.Indigo
		afkBtn.Text = if ultraAfkOn then "AFK: เปิด ✓" else "AFK 1คลิก"
	end

	local function toggle3DRender()
		render3dOn = not render3dOn
		pcall(function()
			game:GetService("RunService"):Set3dRenderingEnabled(render3dOn)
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
				game:GetService("RunService"):Set3dRenderingEnabled(false)
			end)
			setMuted(true)
		else
			render3dOn = true
			pcall(function()
				game:GetService("RunService"):Set3dRenderingEnabled(true)
			end)
			applyFpsCap(60)
			setMuted(false)
		end
		refreshPerfButtons()
	end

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

	-- Slot #18 tile in MainMenu (matching v2 minimalist white glyph style)
	local menuTile = make("TextButton", {
		Name = "Item_" .. menuKey,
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
		Text = menuTitle,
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

	local self = setmetatable({
		gui = gui,
		panel = panel,
		panelScale = panelScale,
		miniPill = miniPill,
		backdrop = backdrop,
		tabBar = tabBar,
		tabRoot = tabRoot,
		menuTile = menuTile,
		tileBadge = tileBadge,
		thaiUI = ThaiUI,
		playerGui = PlayerGui,
		menuKey = menuKey,
		tabs = {} :: { [string]: any },
		tabOrder = {} :: { string },
		refreshers = {} :: { () -> () },
		activeCountProviders = {} :: { () -> boolean },
		cleanupCallbacks = {} :: { () -> () },
		connections = {} :: { RBXScriptConnection },
		destroyed = false,
	}, MenuHub)

	-- Draggable helper (works on Mouse & Touch)
	local function makeDraggable(handle: GuiObject, target: GuiObject, onClickNoDrag: (() -> ())?)
		local dragging = false
		local moved = false
		local dragStart = Vector2.zero
		local startPos = UDim2.new()
		table.insert(self.connections, handle.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				moved = false
				dragStart = Vector2.new(input.Position.X, input.Position.Y)
				startPos = target.Position
			end
		end))
		table.insert(self.connections, UserInputService.InputChanged:Connect(function(input)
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
		table.insert(self.connections, UserInputService.InputEnded:Connect(function(input)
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
		self.miniPill.Visible = false
		self:setOpen(true)
	end)

	table.insert(self.connections, minBtn.Activated:Connect(function()
		self:setOpen(false)
		self.miniPill.Visible = true
		self:refresh()
	end))

	local hoverTweenInfo = TweenInfo.new(0.16, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	table.insert(self.connections, menuTile.MouseEnter:Connect(function()
		tileStroke.Transparency = 0.25
		TweenService:Create(tileHoverScale, hoverTweenInfo, { Scale = 1.12 }):Play()
	end))
	table.insert(self.connections, menuTile.MouseLeave:Connect(function()
		tileStroke.Transparency = 0.55
		TweenService:Create(tileHoverScale, hoverTweenInfo, { Scale = 1 }):Play()
	end))

	local function closeMainMenu()
		local mmBackdrop = MainMenuGui:FindFirstChild("Backdrop")
		if mmBackdrop and mmBackdrop:IsA("GuiButton") then
			local okFire = pcall(function()
				local fn = (getfenv() :: any).firesignal
				if type(fn) == "function" then
					fn(mmBackdrop.Activated)
				else
					error("no firesignal")
				end
			end)
			if not okFire then
				pcall(function()
					local vim = game:GetService("VirtualInputManager")
					vim:SendMouseButtonEvent(12, 12, 0, true, game, 1)
					task.wait(0.03)
					vim:SendMouseButtonEvent(12, 12, 0, false, game, 1)
				end)
			end
		end
	end

	table.insert(self.connections, menuTile.Activated:Connect(function()
		closeMainMenu()
		if MenuCommand then
			MenuCommand:Fire(menuKey)
		else
			self:setOpen(not self.panel.Visible)
		end
	end))

	if MenuCommand then
		table.insert(self.connections, MenuCommand.Event:Connect(function(cmd)
			if cmd == menuKey then
				closeMainMenu()
				self:setOpen(not self.panel.Visible)
			elseif cmd == "opened:menu" and self.panel.Visible then
				self:setOpen(false)
			end
		end))
	end

	table.insert(self.connections, closeBtn.Activated:Connect(function()
		self:setOpen(false)
	end))
	table.insert(self.connections, backdrop.Activated:Connect(function()
		self:setOpen(false)
	end))

	if toggleKey then
		table.insert(self.connections, UserInputService.InputBegan:Connect(function(input, gameProcessed)
			if gameProcessed or UserInputService:GetFocusedTextBox() then
				return
			end
			if input.KeyCode == toggleKey then
				self:setOpen(not self.panel.Visible)
			end
		end))
	end

	table.insert(self.connections, fpsBtn.Activated:Connect(function()
		local nextCap = if curFpsCap == 60 then 30 elseif curFpsCap == 30 then 15 else 60
		applyFpsCap(nextCap)
		refreshPerfButtons()
	end))
	table.insert(self.connections, renderBtn.Activated:Connect(toggle3DRender))
	table.insert(self.connections, fxBtn.Activated:Connect(function()
		applyLowFx()
		refreshPerfButtons()
	end))
	table.insert(self.connections, afkBtn.Activated:Connect(toggleUltraAfk))
	table.insert(self.connections, UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.KeyCode == Enum.KeyCode.F7 then
			toggle3DRender()
		end
	end))
	table.insert(self.cleanupCallbacks, function()
		pcall(function()
			game:GetService("RunService"):Set3dRenderingEnabled(true)
		end)
		applyFpsCap(60)
		setMuted(false)
	end)

	table.insert(self.connections, gui.Destroying:Connect(function()
		self:destroy()
	end))

	return self
end

function MenuHub:getUIHelpers()
	local Color = self.thaiUI.Color
	local ThaiUI = self.thaiUI
	local conns = self.connections

	return {
		makeStepperRow = function(
			parent: Instance,
			order: number,
			labelText: string,
			unit: string,
			minV: number,
			maxV: number,
			step: number,
			getVal: () -> number,
			setVal: (number) -> (),
			onChange: (() -> ())?
		)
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

			local function adjust(delta: number)
				local nextVal = math.clamp(getVal() + delta, minV, maxV)
				setVal(nextVal)
				valLbl.Text = tostring(nextVal) .. unit
				if onChange then
					onChange()
				end
			end

			table.insert(conns, minusBtn.Activated:Connect(function()
				adjust(-step)
			end))
			table.insert(conns, plusBtn.Activated:Connect(function()
				adjust(step)
			end))
			return valLbl
		end,
	}
end

function MenuHub:addTab(id: string, title: string, isEnabledProvider: (() -> boolean)?): Frame
	local Color = self.thaiUI.Color
	local order = #self.tabOrder + 1
	table.insert(self.tabOrder, id)

	local btn = make("TextButton", {
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = self.thaiUI.Font.BodyBold,
		Text = title,
		TextSize = 10,
		TextColor3 = Color.Ivory,
		ZIndex = 4,
	}, self.tabBar)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
	local st = self.thaiUI.stroke(btn, Color.Gold, 1, 1)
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
	}, self.tabRoot)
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

	self.tabs[id] = { btn = btn, stroke = st, page = page, dot = dot, isActive = isEnabledProvider }
	if isEnabledProvider then
		table.insert(self.activeCountProviders, isEnabledProvider)
	end

	-- Rebalance tab widths equally
	local count = #self.tabOrder
	local gapAdjust = math.ceil((4 * (count - 1)) / count)
	for _, tid in ipairs(self.tabOrder) do
		self.tabs[tid].btn.Size = UDim2.new(1 / count, -gapAdjust, 1, 0)
	end

	table.insert(self.connections, btn.Activated:Connect(function()
		self:selectTab(id)
	end))

	return page
end

function MenuHub:registerRefresher(fn: () -> ())
	table.insert(self.refreshers, fn)
end

function MenuHub:registerCleanup(fn: () -> ())
	table.insert(self.cleanupCallbacks, fn)
end

function MenuHub:selectTab(id: string)
	local Color = self.thaiUI.Color
	for tid, t in pairs(self.tabs) do
		local isSel = (tid == id)
		t.page.Visible = isSel
		t.btn.BackgroundColor3 = isSel and Color.WoodLight or Color.WoodBlack
		t.btn.TextColor3 = isSel and Color.GoldBright or Color.IvoryDim
		t.stroke.Transparency = isSel and 0.25 or 1
	end
end

function MenuHub:refresh()
	for _, fn in ipairs(self.refreshers) do
		fn()
	end
	local activeCount = 0
	for _, t in pairs(self.tabs) do
		if t.isActive then
			local on = t.isActive()
			if t.dot then
				t.dot.Visible = on
			end
			if on then
				activeCount += 1
			end
		end
	end
	self.tileBadge.Visible = activeCount > 0
	self.tileBadge.Text = activeCount .. " ON"
	local temp = tonumber(LocalPlayer:GetAttribute("BodyTemp")) or 50
	self.miniPill.Text = string.format("● %d ON · 🌡%d · เปิด Hub", activeCount, math.floor(temp + 0.5))
end

function MenuHub:setOpen(isOpen: boolean)
	if isOpen then
		self.miniPill.Visible = false
		self.panel.Visible = true
		self.backdrop.Visible = true
		self.panelScale.Scale = 0.94
		TweenService:Create(self.panelScale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		self:refresh()
	else
		self.panel.Visible = false
		self.backdrop.Visible = false
	end
end

function MenuHub:mount(defaultTabId: string?)
	self.gui.Parent = self.playerGui
	local firstTab = defaultTabId or self.tabOrder[1]
	if firstTab then
		self:selectTab(firstTab)
	end
	self:refresh()
end

function MenuHub:destroy()
	if self.destroyed then
		return
	end
	self.destroyed = true
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	for _, fn in ipairs(self.cleanupCallbacks) do
		pcall(fn)
	end
	table.clear(self.cleanupCallbacks)
	if self.menuTile and self.menuTile.Parent then
		self.menuTile:Destroy()
	end
	if self.gui and self.gui.Parent then
		self.gui:Destroy()
	end
end

return MenuHub
