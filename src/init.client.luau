--!strict
--[[
	Suwana Helper Hub — Entrypoint (StarterPlayerScripts)
	Wires modular AutoConsume + OreESP modules into the unified MenuHub ("หน้าถัดไป").
]]

local MenuHub = require(script.ui.MenuHub)
local AutoConsume = require(script.modules.AutoConsume)
local OreESP = require(script.modules.OreESP)
local HorseStamina = require(script.modules.HorseStamina)
local AutoMiner = require(script.modules.AutoMiner)
local AutoCultivation = require(script.modules.AutoCultivation)

local hub = MenuHub.new({
	menuKey = "nextpage",
	menuTitle = "หน้าถัดไป",
	toggleKey = Enum.KeyCode.F6,
})

local uiHelpers = hub:getUIHelpers()
local refreshAll = function()
	hub:refresh()
end

-- 1) Mount AutoConsume (Tab 1)
local autoConsume = AutoConsume.new()
local autoPage = hub:addTab("auto", "🍚กิน", function()
	return autoConsume:isEnabled()
end)
hub:registerRefresher(autoConsume:mountTab(autoPage, hub.thaiUI, uiHelpers, refreshAll))
hub:registerCleanup(function()
	autoConsume:destroy()
end)

-- 2) Mount OreESP (Tab 2)
local oreEsp = OreESP.new(hub.gui, hub.thaiUI)
local espPage = hub:addTab("esp", "💎แร่", function()
	return oreEsp:isEnabled()
end)
hub:registerRefresher(oreEsp:mountTab(espPage, hub.thaiUI, uiHelpers, refreshAll))
hub:registerCleanup(function()
	oreEsp:destroy()
end)

-- 3) Mount HorseStamina (Tab 3)
local horseStamina = HorseStamina.new()
local horsePage = hub:addTab("horse", "🐎ม้า", function()
	return horseStamina:isEnabled()
end)
hub:registerRefresher(horseStamina:mountTab(horsePage, hub.thaiUI, uiHelpers, refreshAll))
hub:registerCleanup(function()
	horseStamina:destroy()
end)

-- 4) Mount AutoMiner (Tab 4)
local autoMiner = AutoMiner.new()
local minerPage = hub:addTab("miner", "⛏️ขุด", function()
	return autoMiner:isEnabled()
end)
hub:registerRefresher(autoMiner:mountTab(minerPage, hub.thaiUI, uiHelpers, refreshAll))
hub:registerCleanup(function()
	autoMiner:destroy()
end)

-- 5) Mount AutoCultivation (Tab 5)
local autoCult = AutoCultivation.new()
local cultPage = hub:addTab("cult", "🥋ฝึก", function()
	return autoCult:isEnabled()
end)
hub:registerRefresher(autoCult:mountTab(cultPage, hub.thaiUI, uiHelpers, refreshAll))
hub:registerCleanup(function()
	autoCult:destroy()
end)

-- Start modules and display hub
hub:mount("auto")
autoConsume:start()
oreEsp:start()
horseStamina:start()
autoMiner:start()
autoCult:start()
