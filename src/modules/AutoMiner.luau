--!strict
--[[
	AutoMiner Module
	Smart cave & RedCliff (ผาแดง) auto-mining with:
	- 8-way radial Stand-Point raycast solver (floor normal + headroom + OBB reach check)
	- Dual-pass PathfindingService (AgentCanJump = false first to stop random jumping)
	- Stuck Watchdog (raycast sidestep -> repath -> 30s node blacklist)
	- Automatic PickaxeConfig minPickaxe level validation & legal mineTime cadence
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")

local LocalPlayer = Players.LocalPlayer

local AutoMiner = {}
AutoMiner.__index = AutoMiner

export type Config = {
	ENABLED: boolean,
	WALK_TO_ORE: boolean,       -- true = เดินหาแร่ออโต้ | false = ช่วยขุดเฉพาะก้อนใกล้ตัว
	PRIORITY_MODE: string,      -- "RareFirst" | "Nearest"
	REGION_FILTER: string,      -- "All" | "RedCliff" | "Cave"
	SEARCH_RADIUS: number,      -- รัศมีค้นหาก้อนแร่ (studs)
	MAX_Y_DIFF: number,         -- ความต่างความสูงสูงสุดของเป้าหมาย (กันเดินชนผาข้ามชั้น)
	REACH_MARGIN: number,       -- ระยะปลอดภัยต่ำกว่า SwingReach (7)
	STAND_OFFSET: number,       -- ระยะยืนห่างจากขอบก้อนแร่
	STUCK_CHECK_SEC: number,    -- รอบตรวจอาการติด
	STUCK_MIN_MOVE: number,     -- ขยับน้อยกว่านี้ถือว่าติด
	BLACKLIST_SEC: number,      -- พักก้อนที่เดินไม่ถึง (วินาที)
	JUMP_COOLDOWN: number,      -- เว้นระยะกระโดดขั้นต่ำเมื่อจำเป็น
	AVOID_OTHER_PLAYERS: boolean, -- ไม่แย่งแร่ที่มีผู้เล่นอื่น/ไอดีอื่นจองหรือยืนใกล้ (3 จอไม่ชนกัน!)
	AVOID_PREDATORS: boolean,   -- หลบจระเข้ / เสือ / งู อัตโนมัติ (< 45 studs)
	ROADMAP_ENABLED: boolean,   -- โหมด Speedrun Roadmap: ซื้อเกวียนไปผาแดง, ขายแร่เว้นเหล็กไหล+แก้วมณี, อัป Lv.10+3
	RETURN_MODE: string,        -- "carriage" (ปลอดภัยไม่เสียเงิน) | "respawn" (ไวสุดสาย speedrun)
}

local DEFAULT_CONFIG: Config = {
	ENABLED = false,
	WALK_TO_ORE = true,
	PRIORITY_MODE = "RareFirst",
	REGION_FILTER = "RedCliff",
	SEARCH_RADIUS = 180,
	MAX_Y_DIFF = 26,
	REACH_MARGIN = 0.5,
	STAND_OFFSET = 2.6,
	STUCK_CHECK_SEC = 0.65,
	STUCK_MIN_MOVE = 1.15,
	BLACKLIST_SEC = 30,
	JUMP_COOLDOWN = 1.6,
	AVOID_OTHER_PLAYERS = true,
	AVOID_PREDATORS = true,
	ROADMAP_ENABLED = false,
	RETURN_MODE = "respawn",
}

local CLAIM_FILE = "suwana_ore_claims.json"
local CLAIM_TTL = 18
local OTHER_PLAYER_RADIUS = 12
local PREDATOR_RADIUS = 45
local PREDATOR_FOLDERS = { "Crocodiles", "ForestTigers", "Snakes" }

-- Hard-protected ores: NEVER sold under any circumstance!
local NEVER_SELL_ORES: { [string]: boolean } = {
	ore_leklai = true,
	ore_nagagem = true,
}

-- Forge material targets for PickaxeForge +1 -> +3 (reserved until Forge reaches +3)
local FORGE_TARGETS = {
	{ level = 1, coins = 2000, mats = { ore_chad = 20 } },
	{ level = 2, coins = 5000, mats = { ore_chad = 30, ore_ruby = 5 } },
	{ level = 3, coins = 12000, mats = { ore_ruby = 10, ore_sapphire = 5 } },
}

local MINE_RESTOCK_PLAN = {
	{ id = "straw_hat", label = "หมวกสาน", price = 150, minQty = 1, targetQty = 1, wearSlot = "head" },
	{ id = "blanket", label = "ผ้าห่ม", price = 250, minQty = 1, targetQty = 1, wearSlot = "body" },
	{ id = "sticky", label = "ข้าวเหนียวมะม่วง", price = 25, minQty = 5, targetQty = 20, wearSlot = nil },
	{ id = "water", label = "น้ำดื่ม", price = 8, minQty = 5, targetQty = 20, wearSlot = nil },
	{ id = "shaved_ice", label = "น้ำแข็งไส", price = 30, minQty = 4, targetQty = 12, wearSlot = nil },
	{ id = "ginger_tea", label = "น้ำขิงร้อน", price = 30, minQty = 4, targetQty = 12, wearSlot = nil },
}

local SELLABLE_ORES = {
	"ore_copper", "ore_iron", "ore_gold", "ore_diamond", "ore_emerald",
	"ore_chad", "ore_ruby", "ore_sapphire",
}

local RADIAL_ANGLES = { 0, 45, 90, 135, 180, 225, 270, 315 }
local RARITY_RANK: { [string]: number } = { common = 1, uncommon = 2, rare = 3, epic = 4 }
local TIER_RANK: { [string]: number } = { legendary = 5, mythic = 6 }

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

function AutoMiner.new(overrides: { [string]: any }?)
	local cfg = table.clone(DEFAULT_CONFIG) :: any
	if overrides then
		for k, v in pairs(overrides) do
			cfg[k] = v
		end
	end

	local miningSystem = ReplicatedStorage:WaitForChild("MiningSystem")
	local oreConfig = require(miningSystem:WaitForChild("OreConfig") :: ModuleScript) :: any
	local pickaxeConfig = require(miningSystem:WaitForChild("PickaxeConfig") :: ModuleScript) :: any
	local swingRequest = miningSystem:WaitForChild("Remotes"):WaitForChild("SwingRequest") :: RemoteEvent

	local self = setmetatable({
		config = cfg :: Config,
		oreConfig = oreConfig,
		pickaxeConfig = pickaxeConfig,
		swingRequest = swingRequest,
		trackedNodes = {} :: { [Instance]: boolean },
		blacklist = {} :: { [Instance]: number },
		currentTarget = nil :: Model?,
		claimedKey = nil :: string?,
		bagItems = {} :: { [number]: any },
		eqState = {} :: { [string]: any },
		bagHb0 = 55,
		bagUsed = 0,
		bagCap = tonumber(LocalPlayer:GetAttribute("BagSlots")) or 20,
		bagOverflow = 0,
		hasBagSynced = false,
		forgeLevel = 0,
		carriageOwned = false,
		lastRoadmapTownAt = 0,
		statusText = "ปิดอยู่",
		lastSwingAt = 0,
		swingSeq = 0,
		lastJumpAt = 0,
		running = false,
		connections = {} :: { RBXScriptConnection },
		loopThread = nil :: thread?,
		onChangeCallback = nil :: (() -> ())?,
	}, AutoMiner)

	return self
end

function AutoMiner:setStatus(text: string)
	if self.statusText ~= text then
		self.statusText = text
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end
end

function AutoMiner:getCharacterParts(): (Model?, Humanoid?, BasePart?)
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

function AutoMiner:getHeldPickaxe(): (Tool?, number)
	local char = LocalPlayer.Character
	if not char then
		return nil, 0
	end
	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Tool") and (child:GetAttribute("IsPickaxe") or child.Name == "Pickaxe") then
			local lv = self.pickaxeConfig.LevelOfTool(child.Name) or 1
			return child, lv
		end
	end
	return nil, 0
end

function AutoMiner:distToNode(node: Model, pos: Vector3): (number, Vector3, Vector3)
	local cf, size = node:GetBoundingBox()
	local localPos = cf:PointToObjectSpace(pos)
	local half = size / 2
	local clamped = Vector3.new(
		math.clamp(localPos.X, -half.X, half.X),
		math.clamp(localPos.Y, -half.Y, half.Y),
		math.clamp(localPos.Z, -half.Z, half.Z)
	)
	return (localPos - clamped).Magnitude, cf.Position, size
end

function AutoMiner:getSwingReach(): number
	local reach = (self.oreConfig.Settings and self.oreConfig.Settings.SwingReach) or 7
	return math.max(3, reach - self.config.REACH_MARGIN)
end

function AutoMiner:isNodeMineable(node: Instance, pickaxeLevel: number): boolean
	if not node:IsA("Model") or not node.Parent or not node:IsDescendantOf(workspace) then
		return false
	end
	local exp = self.blacklist[node]
	if exp then
		if os.clock() < exp then
			return false
		end
		self.blacklist[node] = nil
	end

	local oreId = node:GetAttribute("OreId")
	if type(oreId) ~= "string" then
		return false
	end
	local info = self.oreConfig.Ores[oreId]
	if not info then
		return false
	end

	if self.config.REGION_FILTER ~= "All" then
		local region = info.region or "Cave"
		if region ~= self.config.REGION_FILTER then
			return false
		end
	end

	if info.minPickaxe and pickaxeLevel < info.minPickaxe then
		return false
	end

	return true
end

-- Find a walkable floor stand point around the ore rock (never inside rock, never steep wall)
function AutoMiner:findStandPoint(node: Model, origin: Vector3, char: Model): Vector3?
	local _, center, size = self:distToNode(node, origin)
	local halfXZ = math.max(size.X, size.Z) * 0.5
	local ringRadius = math.clamp(halfXZ + self.config.STAND_OFFSET, 3.2, self:getSwingReach() - 0.6)
	local maxReach = self:getSwingReach()

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { char, node }

	local bestPoint: Vector3? = nil
	local bestScore = math.huge

	for _, deg in ipairs(RADIAL_ANGLES) do
		local rad = math.rad(deg)
		local offset = Vector3.new(math.cos(rad) * ringRadius, 0, math.sin(rad) * ringRadius)
		local probeTop = Vector3.new(center.X + offset.X, center.Y + math.max(4, size.Y * 0.5 + 2.5), center.Z + offset.Z)

		local floorHit = workspace:Raycast(probeTop, Vector3.new(0, -18, 0), rayParams)
		if floorHit and floorHit.Normal.Y >= 0.65 then
			local standPos = floorHit.Position + Vector3.new(0, 2.5, 0)
			local reachDist = self:distToNode(node, standPos)
			if reachDist <= maxReach then
				-- Check ceiling headroom so character doesn't jam under low rock lip
				local headHit = workspace:Raycast(floorHit.Position + Vector3.new(0, 0.5, 0), Vector3.new(0, 5.2, 0), rayParams)
				if not headHit then
					local score = (standPos - origin).Magnitude + math.abs(standPos.Y - origin.Y) * 1.4
					if score < bestScore then
						bestScore = score
						bestPoint = floorHit.Position
					end
				end
			end
		end
	end

	return bestPoint
end

function AutoMiner:hasClearLine(fromPos: Vector3, toPos: Vector3, char: Model, node: Model): boolean
	if math.abs(toPos.Y - fromPos.Y) > 3.2 then
		return false
	end
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { char, node }

	local dir = Vector3.new(toPos.X - fromPos.X, 0, toPos.Z - fromPos.Z)
	if dir.Magnitude < 0.5 then
		return true
	end
	local hit = workspace:Raycast(fromPos + Vector3.new(0, 0.5, 0), dir, rayParams)
	return hit == nil
end

function AutoMiner:computeSmartPath(fromPos: Vector3, toPos: Vector3): { PathWaypoint }?
	-- Pass 1: Walk-only path (AgentCanJump = false prevents random cave jumping)
	local walkPath = PathfindingService:CreatePath({
		AgentRadius = 3.2,
		AgentHeight = 5.5,
		AgentCanJump = false,
		AgentCanClimb = false,
		WaypointSpacing = 4,
		Costs = { Water = 20 },
	})
	local ok = pcall(function()
		walkPath:ComputeAsync(fromPos, toPos)
	end)
	if ok and walkPath.Status == Enum.PathStatus.Success then
		return walkPath:GetWaypoints()
	end

	-- Pass 2: Allow jumping only when a flat path does not exist (e.g. RedCliff Pit steps)
	local jumpPath = PathfindingService:CreatePath({
		AgentRadius = 2.6,
		AgentHeight = 5.5,
		AgentCanJump = true,
		AgentCanClimb = false,
		WaypointSpacing = 4,
		Costs = { Water = 20 },
	})
	local ok2 = pcall(function()
		jumpPath:ComputeAsync(fromPos, toPos)
	end)
	if ok2 and jumpPath.Status == Enum.PathStatus.Success then
		return jumpPath:GetWaypoints()
	end

	return nil
end

function AutoMiner:sidestepUnstuck(char: Model, hum: Humanoid, hrp: BasePart)
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { char }

	local cf = hrp.CFrame
	local dirs = {
		cf.RightVector,
		-cf.RightVector,
		-cf.LookVector,
		(cf.RightVector - cf.LookVector).Unit,
		(-cf.RightVector - cf.LookVector).Unit,
	}

	local bestDir = -cf.LookVector
	local bestClear = 0
	for _, d in ipairs(dirs) do
		local flat = Vector3.new(d.X, 0, d.Z)
		if flat.Magnitude > 0.01 then
			flat = flat.Unit
			local hit = workspace:Raycast(hrp.Position, flat * 5.5, rayParams)
			local clearDist = hit and hit.Distance or 5.5
			if clearDist > bestClear then
				bestClear = clearDist
				bestDir = flat
			end
		end
	end

	hum:MoveTo(hrp.Position + bestDir * math.min(3.5, math.max(2, bestClear - 1)))
	task.wait(0.35)
end

function AutoMiner:getNodeKey(node: Instance): string
	local _, c = self:distToNode(node :: Model, Vector3.zero)
	return string.format("%d_%d_%d", math.floor(c.X + 0.5), math.floor(c.Y + 0.5), math.floor(c.Z + 0.5))
end

function AutoMiner:readClaims(): { [string]: { uid: number, t: number } }
	local out: { [string]: { uid: number, t: number } } = {}
	pcall(function()
		local rf = (getfenv() :: any).readfile
		local isf = (getfenv() :: any).isfile
		if type(rf) == "function" and (type(isf) ~= "function" or isf(CLAIM_FILE)) then
			local raw = rf(CLAIM_FILE)
			if type(raw) == "string" and #raw > 2 then
				local decoded = game:GetService("HttpService"):JSONDecode(raw)
				if type(decoded) == "table" then
					local now = os.time()
					for k, v in pairs(decoded) do
						if type(v) == "table" and tonumber(v.t) and tonumber(v.t) > now then
							out[tostring(k)] = { uid = tonumber(v.uid) or 0, t = tonumber(v.t) or 0 }
						end
					end
				end
			end
		end
	end)
	return out
end

function AutoMiner:writeClaims(claims: { [string]: { uid: number, t: number } })
	pcall(function()
		local wf = (getfenv() :: any).writefile
		if type(wf) == "function" then
			wf(CLAIM_FILE, game:GetService("HttpService"):JSONEncode(claims))
		end
	end)
end

function AutoMiner:claimNode(node: Instance)
	if not self.config.AVOID_OTHER_PLAYERS then
		return
	end
	local key = self:getNodeKey(node)
	local claims = self:readClaims()
	if self.claimedKey and self.claimedKey ~= key then
		claims[self.claimedKey] = nil
	end
	claims[key] = { uid = LocalPlayer.UserId, t = os.time() + CLAIM_TTL }
	self.claimedKey = key
	self:writeClaims(claims)
end

function AutoMiner:releaseClaim()
	if not self.claimedKey then
		return
	end
	local claims = self:readClaims()
	local entry = claims[self.claimedKey]
	if entry and entry.uid == LocalPlayer.UserId then
		claims[self.claimedKey] = nil
		self:writeClaims(claims)
	end
	self.claimedKey = nil
end

function AutoMiner:isNodeClaimedOrOccupied(node: Model, center: Vector3, claims: { [string]: { uid: number, t: number } }): boolean
	if not self.config.AVOID_OTHER_PLAYERS then
		return false
	end
	local key = self:getNodeKey(node)
	local c = claims[key]
	if c and c.uid ~= LocalPlayer.UserId and c.t > os.time() then
		return true
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and plr.Character then
			local pr = plr.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if pr and (pr.Position - center).Magnitude <= OTHER_PLAYER_RADIUS then
				return true
			end
		end
	end
	return false
end

function AutoMiner:isNearPredator(pos: Vector3): boolean
	if not self.config.AVOID_PREDATORS then
		return false
	end
	for _, folderName in ipairs(PREDATOR_FOLDERS) do
		local folder = workspace:FindFirstChild(folderName)
		if folder then
			for _, mob in ipairs(folder:GetChildren()) do
				local root: BasePart? = nil
				if mob:IsA("BasePart") then
					root = mob
				elseif mob:IsA("Model") then
					root = (mob:FindFirstChild("HumanoidRootPart") or mob.PrimaryPart or mob:FindFirstChildWhichIsA("BasePart", true)) :: BasePart?
				end
				if root and (root.Position - pos).Magnitude <= PREDATOR_RADIUS then
					return true
				end
			end
		end
	end
	return false
end

function AutoMiner:getOrePriority(oreId: string?): number
	if type(oreId) ~= "string" then
		return 0
	end
	local info = self.oreConfig.Ores[oreId]
	if not info then
		return 0
	end
	local rank = (info.tier and TIER_RANK[info.tier]) or (info.rarity and RARITY_RANK[info.rarity]) or 1
	local value = tonumber(info.value) or 0
	return rank * 100000 + value
end

function AutoMiner:findNearestCandidate(origin: Vector3, pickaxeLevel: number, maxDist: number): Model?
	local bestNode: Model? = nil
	local bestPriority = -1
	local bestScore = math.huge
	local rareFirst = (self.config.PRIORITY_MODE == "RareFirst")
	local claims = if self.config.AVOID_OTHER_PLAYERS then self:readClaims() else {}

	for inst in pairs(self.trackedNodes) do
		if self:isNodeMineable(inst, pickaxeLevel) then
			local node = inst :: Model
			local dist, center = self:distToNode(node, origin)
			local dy = math.abs(center.Y - origin.Y)
			if dist <= maxDist and dy <= self.config.MAX_Y_DIFF then
				if self:isNodeClaimedOrOccupied(node, center, claims) then
					continue
				end
				if self:isNearPredator(center) then
					continue
				end
				local score = dist + dy * 1.5
				if rareFirst then
					local prio = self:getOrePriority(node:GetAttribute("OreId") :: string?)
					if prio > bestPriority or (prio == bestPriority and score < bestScore) then
						bestPriority = prio
						bestScore = score
						bestNode = node
					end
				elseif score < bestScore then
					bestScore = score
					bestNode = node
				end
			end
		end
	end

	return bestNode
end

function AutoMiner:hasRarerTarget(origin: Vector3, pickaxeLevel: number, currentNode: Model): boolean
	if self.config.PRIORITY_MODE ~= "RareFirst" then
		return false
	end
	local curPrio = self:getOrePriority(currentNode:GetAttribute("OreId") :: string?)
	local best = self:findNearestCandidate(origin, pickaxeLevel, self.config.SEARCH_RADIUS)
	if best and best ~= currentNode then
		return self:getOrePriority(best:GetAttribute("OreId") :: string?) > curPrio
	end
	return false
end

function AutoMiner:faceNode(hrp: BasePart, node: Model)
	local _, center = self:distToNode(node, hrp.Position)
	local lookTarget = Vector3.new(center.X, hrp.Position.Y, center.Z)
	if (lookTarget - hrp.Position).Magnitude > 0.3 then
		hrp.CFrame = CFrame.lookAt(hrp.Position, lookTarget)
	end
end

function AutoMiner:mineNodeInReach(node: Model)
	local oreId = node:GetAttribute("OreId")
	local info = type(oreId) == "string" and self.oreConfig.Ores[oreId] or nil
	local oreName = (info and info.name) or tostring(oreId)
	local mineTime = (info and info.mineTime) or (self.oreConfig.Settings and self.oreConfig.Settings.AirSwingTime) or 1.0
	local oreHp = (info and tonumber(info.hp)) or 200
	local startAt = os.clock()
	local swingCount = 0

	self:setStatus("กำลังขุด: " .. oreName)

	while self.running and self.config.ENABLED do
		local char, hum, hrp = self:getCharacterParts()
		local tool, lv = self:getHeldPickaxe()
		if not char or not hum or not hrp or not tool then
			return
		end
		if not self:isNodeMineable(node, lv) then
			return
		end

		local dist, center = self:distToNode(node, hrp.Position)
		if dist > self:getSwingReach() + 0.4 then
			return
		end
		-- Prevent staring/swinging endlessly at an ore on the other side of a solid wall!
		if not self:hasClearLine(hrp.Position, center, char, node) then
			self.blacklist[node] = os.clock() + 45
			self:setStatus("มีกำแพงบัง " .. oreName .. " → ข้าม 45 วิ")
			return
		end

		local pickInfo = self.pickaxeConfig.Get(lv)
		local pickPower = (pickInfo and tonumber(pickInfo.power)) or 20
		local maxSwings = math.max(12, math.ceil(oreHp / math.max(1, pickPower)) + 6)
		if swingCount >= maxSwings or (os.clock() - startAt) > (mineTime * maxSwings + 3.0) then
			self.blacklist[node] = os.clock() + 45
			self:setStatus("ขุดไม่เข้า/ติดบั๊ก → ข้าม " .. oreName .. " 45 วิ")
			return
		end

		-- Stop walking and face ore horizontally
		hum:MoveTo(hrp.Position)
		self:faceNode(hrp, node)

		local now = os.clock()
		local waitLeft = (self.lastSwingAt + mineTime + 0.05) - now
		if waitLeft <= 0 then
			self.lastSwingAt = now
			swingCount += 1
			self.swingSeq = (self.swingSeq or 0) + 1
			self.swingRequest:FireServer(node, self.swingSeq)
			task.wait(0.08)
		else
			task.wait(math.min(waitLeft, 0.15))
		end
	end
end

function AutoMiner:walkToNode(node: Model): boolean
	local char, hum, hrp = self:getCharacterParts()
	if not char or not hum or not hrp then
		return false
	end

	local standPos = self:findStandPoint(node, hrp.Position, char)
	if not standPos then
		self.blacklist[node] = os.clock() + self.config.BLACKLIST_SEC
		return false
	end

	local oreId = node:GetAttribute("OreId")
	local info = type(oreId) == "string" and self.oreConfig.Ores[oreId] or nil
	self:setStatus("กำลังเดินไป: " .. ((info and info.name) or tostring(oreId)))

	local repathAttempts = 0
	local stuckStrikes = 0

	while self.running and self.config.ENABLED do
		char, hum, hrp = self:getCharacterParts()
		local tool, lv = self:getHeldPickaxe()
		if not char or not hum or not hrp or not tool then
			return false
		end
		if not self:isNodeMineable(node, lv) then
			return false
		end
		if self:hasRarerTarget(hrp.Position, lv, node) then
			hum:MoveTo(hrp.Position)
			return false
		end

		if self:distToNode(node, hrp.Position) <= self:getSwingReach() then
			hum:MoveTo(hrp.Position)
			return true
		end

		-- Direct line-of-sight shortcut when close and unobstructed
		if (standPos - hrp.Position).Magnitude <= 14 and self:hasClearLine(hrp.Position, standPos, char, node) then
			hum:MoveTo(standPos)
			local startPos = hrp.Position
			task.wait(self.config.STUCK_CHECK_SEC)
			if not self.running or not self.config.ENABLED then
				return false
			end
			if self:distToNode(node, hrp.Position) <= self:getSwingReach() then
				return true
			end
			local movedXZ = Vector3.new(hrp.Position.X - startPos.X, 0, hrp.Position.Z - startPos.Z).Magnitude
			if movedXZ < self.config.STUCK_MIN_MOVE then
				stuckStrikes += 1
				if stuckStrikes == 1 then
					self:sidestepUnstuck(char, hum, hrp)
				else
					self.blacklist[node] = os.clock() + self.config.BLACKLIST_SEC
					return false
				end
			else
				stuckStrikes = 0
			end
		else
			local waypoints = self:computeSmartPath(hrp.Position, standPos)
			if not waypoints or #waypoints < 2 then
				self.blacklist[node] = os.clock() + self.config.BLACKLIST_SEC
				return false
			end

			local needRepath = false
			for i = 2, #waypoints do
				if not self.running or not self.config.ENABLED then
					return false
				end
				char, hum, hrp = self:getCharacterParts()
				tool, lv = self:getHeldPickaxe()
				if not char or not hum or not hrp or not tool or not self:isNodeMineable(node, lv) then
					return false
				end
				if self:distToNode(node, hrp.Position) <= self:getSwingReach() then
					hum:MoveTo(hrp.Position)
					return true
				end

				local wp = waypoints[i]
				if wp.Action == Enum.PathWaypointAction.Jump then
					local now = os.clock()
					if (now - self.lastJumpAt) >= self.config.JUMP_COOLDOWN and hum.FloorMaterial ~= Enum.Material.Air then
						self.lastJumpAt = now
						hum.Jump = true
					end
				end

				hum:MoveTo(wp.Position)
				local wpStart = os.clock()
				local lastCheckPos = hrp.Position
				local lastCheckTime = wpStart

				while self.running and self.config.ENABLED do
					if not node.Parent or not node:IsDescendantOf(workspace) then
						return false
					end
					if self:distToNode(node, hrp.Position) <= self:getSwingReach() then
						hum:MoveTo(hrp.Position)
						return true
					end

					local wpDistXZ = Vector3.new(wp.Position.X - hrp.Position.X, 0, wp.Position.Z - hrp.Position.Z).Magnitude
					if wpDistXZ <= 3.2 then
						stuckStrikes = 0
						break
					end

					local now = os.clock()
					if (now - lastCheckTime) >= self.config.STUCK_CHECK_SEC then
						local movedXZ = Vector3.new(hrp.Position.X - lastCheckPos.X, 0, hrp.Position.Z - lastCheckPos.Z).Magnitude
						lastCheckPos = hrp.Position
						lastCheckTime = now

						if movedXZ < self.config.STUCK_MIN_MOVE then
							stuckStrikes += 1
							if stuckStrikes == 1 then
								self:sidestepUnstuck(char, hum, hrp)
								needRepath = true
								break
							elseif stuckStrikes == 2 then
								needRepath = true
								break
							else
								self.blacklist[node] = os.clock() + self.config.BLACKLIST_SEC
								return false
							end
						else
							stuckStrikes = 0
						end
					end

					if (now - wpStart) > 4.0 then
						needRepath = true
						break
					end
					task.wait(0.1)
				end

				if needRepath then
					break
				end
			end

			repathAttempts += 1
			if repathAttempts >= 3 then
				self.blacklist[node] = os.clock() + self.config.BLACKLIST_SEC
				return false
			end
		end
	end

	return false
end

function AutoMiner:countBagItem(itemId: string, wearSlot: string?): number
	local total = 0
	if wearSlot then
		local eq = self.eqState[wearSlot]
		if type(eq) == "string" and eq == itemId then
			total += 1
		elseif type(eq) == "table" and (eq.id or eq.key) == itemId then
			total += 1
		end
	end
	for i = 1, self.bagHb0 + 5 do
		local item = self.bagItems[i]
		if type(item) == "table" and (item.id or item.key) == itemId then
			total += tonumber(item.q or item.qty or item.count or item.n) or 1
		end
	end
	return total
end

function AutoMiner:getOwnedPickaxeMaxLevel(): number
	local ownedStr = tostring(LocalPlayer:GetAttribute("PickaxeOwned") or "")
	local best = 0
	for lv = 1, 10 do
		if string.find(ownedStr, "," .. lv .. ",", 1, true) then
			best = lv
		end
	end
	return best
end

function AutoMiner:reservedForgeQty(oreId: string): number
	if self.forgeLevel >= 3 then
		return 0
	end
	local need = 0
	for _, stage in ipairs(FORGE_TARGETS) do
		if stage.level > self.forgeLevel and stage.mats[oreId] then
			need += stage.mats[oreId]
		end
	end
	return need
end

function AutoMiner:walkSimple(targetPos: Vector3, arriveRadius: number, label: string): boolean
	self:setStatus(label)
	local char, hum, hrp = self:getCharacterParts()
	if not char or not hum or not hrp then
		return false
	end
	if (hrp.Position - targetPos).Magnitude <= arriveRadius then
		return true
	end
	local wps = self:computePath(hrp.Position, targetPos)
	if wps and #wps >= 2 then
		for i = 2, #wps do
			if not self.running or not self.config.ENABLED then
				return false
			end
			_, hum, hrp = self:getCharacterParts()
			if not hum or not hrp then
				return false
			end
			if (hrp.Position - targetPos).Magnitude <= arriveRadius then
				hum:MoveTo(hrp.Position)
				return true
			end
			hum:MoveTo(wps[i].Position)
			local t0 = os.clock()
			while self.running and self.config.ENABLED and (os.clock() - t0) < 3.0 do
				_, hum, hrp = self:getCharacterParts()
				if not hum or not hrp then
					return false
				end
				if (Vector3.new(wps[i].Position.X - hrp.Position.X, 0, wps[i].Position.Z - hrp.Position.Z)).Magnitude <= 3.5 then
					break
				end
				task.wait(0.1)
			end
		end
	else
		hum:MoveTo(targetPos)
		local t0 = os.clock()
		while self.running and self.config.ENABLED and (os.clock() - t0) < 6.0 do
			_, hum, hrp = self:getCharacterParts()
			if not hum or not hrp then
				return false
			end
			if (hrp.Position - targetPos).Magnitude <= arriveRadius then
				hum:MoveTo(hrp.Position)
				return true
			end
			task.wait(0.12)
		end
	end
	_, hum, hrp = self:getCharacterParts()
	return hum ~= nil and hrp ~= nil and (hrp.Position - targetPos).Magnitude <= (arriveRadius + 4)
end

function AutoMiner:findNearestStationMaster(origin: Vector3): (BasePart?, ProximityPrompt?)
	local folder = workspace:FindFirstChild("SUWANA_CarriageStations")
	if not folder then
		return nil, nil
	end
	local bestRoot: BasePart? = nil
	local bestPrompt: ProximityPrompt? = nil
	local bestDist = math.huge
	for _, st in ipairs(folder:GetChildren()) do
		local npc = st:FindFirstChild("StationMaster")
		local root = npc and npc:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			local d = (root.Position - origin).Magnitude
			if d < bestDist then
				bestDist = d
				bestRoot = root
				local pr = npc:FindFirstChild("CarriagePrompt", true)
				bestPrompt = if pr and pr:IsA("ProximityPrompt") then pr else nil
			end
		end
	end
	return bestRoot, bestPrompt
end

function AutoMiner:rideCarriage(destId: string): boolean
	local cs = ReplicatedStorage:FindFirstChild("CarriageSystem")
	local req = cs and cs:FindFirstChild("Remotes") and cs.Remotes:FindFirstChild("Request") :: RemoteFunction?
	if not req then
		return false
	end
	local _, _, hrp = self:getCharacterParts()
	if not hrp then
		return false
	end

	-- Walk close to the nearest StationMaster first (server enforces UseRadius <= 30)
	local stationRoot, stationPrompt = self:findNearestStationMaster(hrp.Position)
	if not stationRoot then
		self:setStatus("ไม่พบสถานีเกวียนในระยะ")
		return false
	end
	if (hrp.Position - stationRoot.Position).Magnitude > 14 then
		if not self:walkSimple(stationRoot.Position, 10, "เดินไปสถานีเกวียน...") then
			return false
		end
	end
	if stationPrompt and stationPrompt.Enabled then
		local key = if stationPrompt.KeyboardKeyCode ~= Enum.KeyCode.Unknown then stationPrompt.KeyboardKeyCode else Enum.KeyCode.E
		pcall(function()
			local vim = game:GetService("VirtualInputManager")
			vim:SendKeyEvent(true, key, false, game)
			task.wait(math.max(0.14, (stationPrompt.HoldDuration or 0) + 0.18))
			vim:SendKeyEvent(false, key, false, game)
		end)
		task.wait(0.3)
	end

	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	if not self.carriageOwned and money >= 30000 then
		self:setStatus("กำลังซื้อเกวียนเดี่ยว (30,000)...")
		local okBuy, resBuy = pcall(function()
			return req:InvokeServer("Buy", { level = 1 })
		end)
		if okBuy and type(resBuy) == "table" and resBuy.ok then
			self.carriageOwned = true
		end
	end
	self:setStatus("เรียกเกวียนเดินทาง → " .. destId)
	local okTr, resTr = pcall(function()
		return req:InvokeServer("Travel", { dest = destId })
	end)
	if not okTr or type(resTr) ~= "table" or not resTr.ok then
		return false
	end
	self.carriageOwned = true
	pcall(function()
		req:InvokeServer("Depart")
	end)
	local goal = if destId == "mine" then Vector3.new(-5244, 20, -3810) else Vector3.new(-96, 20, -125)
	local t0 = os.clock()
	while self.running and self.config.ENABLED and (os.clock() - t0) < 260 do
		local _, _, curHrp = self:getCharacterParts()
		if curHrp and (Vector3.new(curHrp.Position.X - goal.X, 0, curHrp.Position.Z - goal.Z)).Magnitude <= 350 then
			self:setStatus("ถึงสถานีเกวียนแล้ว!")
			return true
		end
		task.wait(1.0)
	end
	return false
end

function AutoMiner:runRoadmapTownCycle()
	local now = os.clock()
	if (now - self.lastRoadmapTownAt) < 15 then
		return
	end
	self.lastRoadmapTownAt = now

	local _, _, hrp = self:getCharacterParts()
	if not hrp then
		return
	end

	-- 1) If far from town (e.g. at RedCliff) return first
	local distFromHub = (Vector3.new(hrp.Position.X + 96, 0, hrp.Position.Z + 125)).Magnitude
	if distFromHub > 900 then
		if self.config.RETURN_MODE == "respawn" then
			self:setStatus("Respawn ⚡ กลับเมือง...")
			local _, hum = self:getCharacterParts()
			if hum then
				hum.Health = 0
			end
			task.wait(5.0)
		else
			self:rideCarriage("suwanna_west")
		end
	end

	local okBr, shopBranches = pcall(function()
		return require(ReplicatedStorage:WaitForChild("ShopBranches", 5) :: ModuleScript)
	end)
	local br = if okBr then shopBranches else nil

	-- 2) Sell surplus ores via ItemBuyer ("Sell" per oreId — NEVER SellAll! NEVER touch leklai or nagagem!)
	local ibFolder = ReplicatedStorage:FindFirstChild("ItemBuyer")
	local ibTrade = ibFolder and ibFolder:FindFirstChild("Trade") :: RemoteFunction?
	if ibTrade and br then
		_, _, hrp = self:getCharacterParts()
		local npc = workspace:FindFirstChild("คนรับขายของ")
		local npcRoot = br.NearestRoot("ItemBuyer", npc and npc:FindFirstChild("HumanoidRootPart"), hrp and hrp.Position or Vector3.zero)
		if npcRoot and hrp and self:walkSimple(npcRoot.Position, 8, "เดินขายแร่ (เว้นเหล็กไหล+แก้วมณี)...") then
			for _, oreId in ipairs(SELLABLE_ORES) do
				if not NEVER_SELL_ORES[oreId] then
					local owned = self:countBagItem(oreId, nil)
					local keep = self:reservedForgeQty(oreId)
					local sellQty = owned - keep
					if sellQty > 0 then
						pcall(function()
							ibTrade:InvokeServer("Sell", oreId, sellQty)
						end)
						task.wait(0.2)
					end
				end
			end
		end
	end

	-- 3) Visit Grocery for Pickaxe/Bag upgrades & supplies (sticky + water + hat + blanket + temp food)
	local grFolder = ReplicatedStorage:FindFirstChild("GrocerySalesman")
	local grBuy = grFolder and grFolder:FindFirstChild("Buy") :: RemoteFunction?
	local grPick = grFolder and grFolder:FindFirstChild("BuyPickaxe") :: RemoteFunction?
	local grBag = grFolder and grFolder:FindFirstChild("BuyBag") :: RemoteFunction?
	if grFolder and br then
		_, _, hrp = self:getCharacterParts()
		local fallbackShop = workspace:FindFirstChild("ThaiGroceryShop_1800")
		local fallbackNpc = fallbackShop and fallbackShop:FindFirstChild("พ่อค้าร้านชำ")
		local grRoot = br.NearestRoot("Grocery", fallbackNpc and fallbackNpc:FindFirstChild("HumanoidRootPart"), hrp and hrp.Position or Vector3.zero)
		if grRoot and hrp and self:walkSimple(grRoot.Position, 9, "แวะร้านชำ: อัปเกรด + เติมเสบียง...") then
			-- Supplies (hat, blanket, sticky, water, shaved_ice, ginger_tea)
			if grBuy then
				for _, plan in ipairs(MINE_RESTOCK_PLAN) do
					local owned = self:countBagItem(plan.id, plan.wearSlot)
					local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
					if owned < plan.minQty and money >= plan.price then
						local qty = math.min(plan.targetQty - owned, math.floor(money / plan.price))
						if qty >= 1 then
							pcall(function()
								grBuy:InvokeServer(plan.id, qty)
							end)
							task.wait(0.2)
						end
					end
				end
			end
			-- Pickaxe upgrade (roadmap Lv.1 -> Lv.10)
			local maxPick = self:getOwnedPickaxeMaxLevel()
			if grPick and maxPick < 10 then
				local nxt = self.pickaxeConfig.Get(maxPick + 1)
				local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
				if nxt and money >= (tonumber(nxt.price) or math.huge) then
					self:setStatus(string.format("ซื้ออีเต้อ Lv.%d (%s)...", maxPick + 1, tostring(nxt.nameTh or "")))
					pcall(function()
						grPick:InvokeServer(maxPick + 1)
					end)
					task.wait(0.3)
				end
			end
			-- Bag upgrade (roadmap Lv.1 -> Lv.5)
			local bagLv = tonumber(LocalPlayer:GetAttribute("BagLevel")) or 0
			local okBg, bagCfg = pcall(function()
				return require(ReplicatedStorage:WaitForChild("ThaiBag"):WaitForChild("BagConfig") :: ModuleScript)
			end)
			if grBag and okBg and bagCfg and bagLv < (bagCfg.MaxLevel or 5) then
				local nxtBag = bagCfg.Get(bagLv + 1)
				local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
				if nxtBag and money >= (tonumber(nxtBag.price) or math.huge) then
					self:setStatus(string.format("อัปกระเป๋า Lv.%d...", bagLv + 1))
					pcall(function()
						grBag:InvokeServer(bagLv + 1)
					end)
					task.wait(0.3)
				end
			end
		end
	end

	-- 4) If Pickaxe Lv.10 is owned, walk to RedCliffForge.AnvilTop first, then attempt PickaxeForge upgrade up to +3
	if self:getOwnedPickaxeMaxLevel() >= 10 and self.forgeLevel < 3 then
		local pfFolder = ReplicatedStorage:FindFirstChild("PickaxeForge")
		local pfUp = pfFolder and pfFolder:FindFirstChild("Upgrade") :: RemoteFunction?
		local target = FORGE_TARGETS[self.forgeLevel + 1]
		if pfUp and target then
			local canForge = (tonumber(LocalPlayer:GetAttribute("Money")) or 0) >= target.coins
			for oid, needQty in pairs(target.mats) do
				if self:countBagItem(oid, nil) < needQty then
					canForge = false
				end
			end
			if canForge then
				local forgeModel = workspace:FindFirstChild("RedCliffForge")
				local anvil = forgeModel and forgeModel:FindFirstChild("AnvilTop") :: BasePart?
				if anvil and self:walkSimple(anvil.Position, 9, "เดินไปทั่งตีเหล็ก...") then
					self:setStatus(string.format("ตีบวกอีเต้อ Lv.10 +%d...", target.level))
					local okUp, resOk = pcall(function()
						return pfUp:InvokeServer(target.level)
					end)
					if okUp and resOk == true then
						self.forgeLevel = target.level
					end
				end
			end
		end
	end

	-- 5) Priority travel to RedCliff by carriage once affordable or owned!
	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	if self.carriageOwned or money >= 30000 then
		self.config.REGION_FILTER = "RedCliff"
		self:rideCarriage("mine")
	else
		self.config.REGION_FILTER = "Cave"
	end
end

function AutoMiner:stepLoop()
	if not self.config.ENABLED then
		self:releaseClaim()
		self:setStatus("ปิดอยู่")
		task.wait(0.35)
		return
	end

	-- Roadmap cycle when bag is full or overflow > 0
	if self.config.ROADMAP_ENABLED and self.hasBagSynced then
		if self.bagOverflow > 0 or self.bagUsed >= math.max(1, self.bagCap) then
			self:releaseClaim()
			self:runRoadmapTownCycle()
			return
		end
	end

	local char, hum, hrp = self:getCharacterParts()
	if not char or not hum or not hrp then
		self:setStatus("รอตัวละครเกิด...")
		task.wait(0.5)
		return
	end

	local tool, pickLv = self:getHeldPickaxe()
	if not tool then
		self:setStatus("กรุณาถืออีเต้อก่อน")
		task.wait(0.5)
		return
	end

	-- Mode 1: Assist-only (mine any mineable ore within reach while player walks manually)
	if not self.config.WALK_TO_ORE then
		local nearNode = self:findNearestCandidate(hrp.Position, pickLv, self:getSwingReach())
		if nearNode then
			self.currentTarget = nearNode
			self:mineNodeInReach(nearNode)
			self.currentTarget = nil
		else
			self:setStatus("พร้อมขุด (เดินเข้าใกล้แร่)")
			task.wait(0.2)
		end
		return
	end

	-- Mode 2: Smart Path auto-walk + auto-mine
	local target = self:findNearestCandidate(hrp.Position, pickLv, self.config.SEARCH_RADIUS)
	if not target then
		self:setStatus(string.format("ไม่พบแร่ที่ขุดได้ (อีเต้อ Lv.%d)", pickLv))
		task.wait(0.6)
		return
	end

	self.currentTarget = target
	self:claimNode(target)
	local distNow, centerNow = self:distToNode(target, hrp.Position)
	if distNow <= self:getSwingReach() and self:hasClearLine(hrp.Position, centerNow, char, target) then
		self:mineNodeInReach(target)
	else
		local arrived = self:walkToNode(target)
		if arrived and self.running and self.config.ENABLED then
			self:mineNodeInReach(target)
		end
	end
	self:releaseClaim()
	self.currentTarget = nil
end

function AutoMiner:setEnabled(nextState: boolean)
	self.config.ENABLED = nextState
	if nextState then
		table.clear(self.blacklist)
	else
		local _, hum, hrp = self:getCharacterParts()
		if hum and hrp then
			hum:MoveTo(hrp.Position)
		end
		self.currentTarget = nil
		self:setStatus("ปิดอยู่")
	end
	if self.onChangeCallback then
		self.onChangeCallback()
	end
end

function AutoMiner:isEnabled(): boolean
	return self.config.ENABLED
end

function AutoMiner:mountTab(page: Frame, ThaiUI: any, uiHelpers: any, onStateChanged: () -> ())
	local Color = ThaiUI.Color
	self.onChangeCallback = onStateChanged

	local statusCard = make("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 52),
		BackgroundColor3 = Color.Wood,
		BorderSizePixel = 0,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, statusCard)
	ThaiUI.stroke(statusCard, Color.WoodLine, 1, 0.25)

	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 15),
		FontFace = ThaiUI.Font.BodyBold,
		Text = "สถานะออโต้ขุดเหมือง",
		TextSize = 11,
		TextColor3 = Color.IvoryDim,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, statusCard)

	local statusLbl = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 23),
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

	local modeRow = make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, modeRow)

	local modeBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.5, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 11,
		TextColor3 = Color.Ivory,
	}, modeRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, modeBtn)

	local prioBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.5, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 11,
		TextColor3 = Color.Ivory,
	}, modeRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, prioBtn)

	-- Region filter row (RedCliff / Cave / All)
	local regionRow = make("Frame", {
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, regionRow)

	local regionBtns: { [string]: TextButton } = {}
	for idx, entry in ipairs({
		{ id = "RedCliff", label = "ผาแดง" },
		{ id = "Cave", label = "ถ้ำหลัก" },
		{ id = "All", label = "ทุกโซน" },
	}) do
		local b = make("TextButton", {
			LayoutOrder = idx,
			Size = UDim2.new(1 / 3, -4, 1, 0),
			BorderSizePixel = 0,
			AutoButtonColor = false,
			FontFace = ThaiUI.Font.BodyBold,
			Text = entry.label,
			TextSize = 12,
			TextColor3 = Color.Ivory,
		}, regionRow)
		make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
		regionBtns[entry.id] = b

		table.insert(self.connections, b.Activated:Connect(function()
			self.config.REGION_FILTER = entry.id
			table.clear(self.blacklist)
			if self.onChangeCallback then
				self.onChangeCallback()
			end
		end))
	end

	uiHelpers.makeStepperRow(page, 5, "รัศมีค้นหาแร่", "m", 40, 350, 20,
		function() return self.config.SEARCH_RADIUS end,
		function(v: number) self.config.SEARCH_RADIUS = v end
	)

	local clearBlBtn = make("TextButton", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundColor3 = Color.WoodLight,
		BorderSizePixel = 0,
		FontFace = ThaiUI.Font.BodyBold,
		Text = "รีเซ็ตก้อนแร่ที่ข้ามไว้",
		TextSize = 11,
		TextColor3 = Color.GoldPale,
	}, page)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, clearBlBtn)

	local roadRow = make("Frame", {
		LayoutOrder = 7,
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
	}, page)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, roadRow)

	local roadmapBtn = make("TextButton", {
		LayoutOrder = 1,
		Size = UDim2.new(0.56, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, roadRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, roadmapBtn)

	local retModeBtn = make("TextButton", {
		LayoutOrder = 2,
		Size = UDim2.new(0.44, -3, 1, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		FontFace = ThaiUI.Font.BodyBold,
		TextSize = 10,
		TextColor3 = Color.Ivory,
	}, roadRow)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, retModeBtn)

	make("TextLabel", {
		LayoutOrder = 8,
		Size = UDim2.new(1, 0, 0, 40),
		BackgroundTransparency = 1,
		TextWrapped = true,
		FontFace = ThaiUI.Font.Body,
		Text = "กันแย่งแร่ 3 จอ + หลบจระเข้/เสือ/งู เปิดอยู่ตลอด\nRoadmap: เกวียน 30k→ผาแดง · ไม่ขายเหล็กไหล/แก้วมณี · เป้า Lv.10+3",
		TextSize = 10,
		TextColor3 = Color.IvoryDim,
	}, page)

	table.insert(self.connections, roadmapBtn.Activated:Connect(function()
		self.config.ROADMAP_ENABLED = not self.config.ROADMAP_ENABLED
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, retModeBtn.Activated:Connect(function()
		self.config.RETURN_MODE = if self.config.RETURN_MODE == "carriage" then "respawn" else "carriage"
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))

	table.insert(self.connections, toggleBtn.Activated:Connect(function()
		self:setEnabled(not self.config.ENABLED)
	end))
	table.insert(self.connections, modeBtn.Activated:Connect(function()
		self.config.WALK_TO_ORE = not self.config.WALK_TO_ORE
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, prioBtn.Activated:Connect(function()
		self.config.PRIORITY_MODE = if self.config.PRIORITY_MODE == "RareFirst" then "Nearest" else "RareFirst"
		if self.onChangeCallback then
			self.onChangeCallback()
		end
	end))
	table.insert(self.connections, clearBlBtn.Activated:Connect(function()
		table.clear(self.blacklist)
		self:setStatus("รีเซ็ตรายการข้ามแล้ว")
	end))

	return function()
		statusLbl.Text = self.statusText

		if self.config.ENABLED then
			toggleBtn.BackgroundColor3 = Color.Jade
			toggleStroke.Color = Color.JadeBright
			toggleBtn.Text = "● ออโต้ขุด: เปิดใช้งาน"
		else
			toggleBtn.BackgroundColor3 = Color.Oxblood
			toggleStroke.Color = Color.OxbloodBright
			toggleBtn.Text = "○ ออโต้ขุด: ปิดอยู่"
		end

		if self.config.WALK_TO_ORE then
			modeBtn.BackgroundColor3 = Color.Indigo
			modeBtn.Text = "โหมด: เดินหาแร่"
		else
			modeBtn.BackgroundColor3 = Color.WoodLight
			modeBtn.Text = "โหมด: ขุดใกล้ตัว"
		end

		if self.config.PRIORITY_MODE == "RareFirst" then
			prioBtn.BackgroundColor3 = Color.GoldDim
			prioBtn.Text = "ลำดับ: หายากก่อน"
		else
			prioBtn.BackgroundColor3 = Color.WoodLight
			prioBtn.Text = "ลำดับ: ใกล้สุดก่อน"
		end

		for rid, b in pairs(regionBtns) do
			local active = (self.config.REGION_FILTER == rid)
			b.BackgroundColor3 = active and Color.GoldDim or Color.Wood
			b.TextColor3 = active and Color.Ivory or Color.IvoryDim
		end

		roadmapBtn.BackgroundColor3 = self.config.ROADMAP_ENABLED and Color.Jade or Color.WoodLight
		roadmapBtn.Text = if self.config.ROADMAP_ENABLED then "🚀 Roadmap Lv.10+3: เปิด" else "🚀 Roadmap Lv.10+3: ปิด"
		retModeBtn.BackgroundColor3 = if self.config.RETURN_MODE == "respawn" then Color.Oxblood else Color.Indigo
		retModeBtn.Text = if self.config.RETURN_MODE == "respawn" then "กลับเมือง: Respawn ⚡" else "กลับเมือง: เกวียน"
	end
end

function AutoMiner:start()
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
		self.blacklist[inst] = nil
	end))

	local thaiBag = ReplicatedStorage:FindFirstChild("ThaiBag")
	local syncEv = thaiBag and thaiBag:FindFirstChild("Remotes") and thaiBag.Remotes:FindFirstChild("Sync")
	if syncEv and syncEv:IsA("RemoteEvent") then
		table.insert(self.connections, syncEv.OnClientEvent:Connect(function(data: any)
			if type(data) ~= "table" then
				return
			end
			if type(data.hb0) == "number" and data.hb0 >= 1 then
				self.bagHb0 = math.floor(data.hb0)
			end
			if type(data.cap) == "number" then
				self.bagCap = math.max(1, math.floor(data.cap))
			end
			self.bagOverflow = tonumber(data.overflow) or 0
			if type(data.eq) == "table" then
				self.eqState = data.eq
			end
			if type(data.bag) == "table" then
				self.bagItems = data.bag
				local used = 0
				for i = 1, math.max(self.bagCap, self.bagHb0) do
					if data.bag[i] and data.bag[i] ~= false then
						used += 1
					end
				end
				self.bagUsed = used
				self.hasBagSynced = true
			end
		end))
	end

	self.loopThread = task.spawn(function()
		while self.running do
			self:stepLoop()
		end
	end)
end

function AutoMiner:destroy()
	self.running = false
	self:releaseClaim()
	for _, conn in ipairs(self.connections) do
		conn:Disconnect()
	end
	table.clear(self.connections)
	if self.loopThread then
		pcall(task.cancel, self.loopThread)
		self.loopThread = nil
	end
	table.clear(self.blacklist)
	table.clear(self.trackedNodes)
end

return AutoMiner
