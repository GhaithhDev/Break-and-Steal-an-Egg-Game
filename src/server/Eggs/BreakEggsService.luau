--!strict
--[[
	BreakEggsService

	The server half of breaking area eggs with a pickaxe. Unlike Build Ladder's
	client-only trees, an egg here is shared by everyone in the server and
	breaking it spawns a real animal, so the server owns the egg's health: the
	"Health" / "MaxHealth" attributes SpawnsEggsService puts on every AreaEgg,
	which replicate to drive the health bar and the client effects.

	  1. Swing relay: joints moved from code don't replicate, so the client tells
	     us about each swing and we pass the swinger's UserId on to everyone
	     within PickaxesConfig.Server.RelayDistance. A swing only counts if the
	     player is alive, holding an enabled Pickaxe, and not swinging faster
	     than the equipped pickaxe's cooldown allows (with one swing of slack for
	     lag). An accepted swing banks one hit.
	  2. Hits: at the swing's impact the client names the egg it hit. That costs
	     a banked hit and is checked against the egg (still a live, unbroken
	     AreaEgg) and range (from the character to the egg's bounding box), then
	     takes the equipped pickaxe's Damage (from the profile, not the Tool) off
	     its Health.
	  3. Breaking: at 0 Health the egg is marked "Breaking" - every client plays
	     the poof off that attribute (EggBreakFXController) - and Break.Duration
	     later it's removed, nest and all (AreaEggsService.RemoveSlotEgg, which
	     also schedules the slot's respawn) and its animal is spawned on the
	     same spot (AreaAnimalsService.SpawnFromEgg), free for anyone to steal.
	     Every break also gets a "LuckMultiplier" (PickaxesConfig.Luck): the
	     clients grow the egg to that size first, the removal waits for it, and
	     the animal comes out that much bigger.
	  4. The HUD's Auto Swing toggle, persisted so it survives a rejoin.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Packages
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Services
local AreaAnimalsService = require(ServerScriptService.Server.Animals.AreaAnimalsService)
local AreaEggsService = require(ServerScriptService.Server.Eggs.AreaEggsService)
local DataManager = require(ServerScriptService.Server.Data.Manager)
local TutorialService = require(ServerScriptService.Server.Tutorial.TutorialService)

local SAVED_SWINGS = 2 -- a lag spike can bunch two honest swings together; allow one to be saved up
local MAX_BANKED_HITS = 2 -- hits a player can have swung but not yet landed (one per in-flight swing)

--//Cache
type Allowance = { Swings: number, Time: number }
local allowances: { [Player]: Allowance } = {}
local bankedHits: { [Player]: number } = {}

local BreakEggsService = {}

------------------------------------------------------------------------
-- Swings
------------------------------------------------------------------------

local function EquippedPickaxe(player: Player): string?
	return DataManager.Get(player, "EquippedPickaxe")
end

-- One swing per cooldown on average, with one swing that can be saved up, so
-- network jitter never drops an honest swing but nobody can swing faster over
-- time. The client's PickaxeController times itself by the same number.
local function TakeSwing(player: Player): boolean
	local now = os.clock()
	local allowance = allowances[player]
	if not allowance then
		allowance = { Swings = SAVED_SWINGS, Time = now }
		allowances[player] = allowance
	end
	local cooldown = PickaxesConfig.Cooldown(PickaxesConfig.CooldownFor(EquippedPickaxe(player)))
	allowance.Swings = math.min(allowance.Swings + (now - allowance.Time) / cooldown, SAVED_SWINGS)
	allowance.Time = now
	if allowance.Swings < 1 then
		return false
	end
	allowance.Swings -= 1
	return true
end

local function HeldPickaxe(character: Model): Tool?
	for _, child in character:GetChildren() do
		if child:IsA("Tool") and child.Name == PickaxesConfig.Tool.ToolName then
			return child
		end
	end
	return nil
end

-- The character's root, if it's alive and holding an enabled pickaxe.
local function SwingingRoot(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local tool = character and HeldPickaxe(character)
	if not (root and root:IsA("BasePart") and humanoid and tool) then
		return nil
	end
	if humanoid.Health <= 0 or not tool.Enabled then
		return nil
	end
	return root
end

local function OnSwing(player: Player)
	local root = SwingingRoot(player)
	if not root or not TakeSwing(player) then
		return
	end

	bankedHits[player] = math.min((bankedHits[player] or 0) + 1, MAX_BANKED_HITS)

	local origin = root.Position
	local relayDistance = PickaxesConfig.Server.RelayDistance
	local event = Net:RemoteEvent(RemoteConfig.Pickaxe.Swing.Name)
	for _, other in Players:GetPlayers() do
		if other == player then
			continue
		end
		local otherCharacter = other.Character
		local otherRoot = otherCharacter and otherCharacter:FindFirstChild("HumanoidRootPart")
		if otherRoot and otherRoot:IsA("BasePart") and (otherRoot.Position - origin).Magnitude <= relayDistance then
			event:FireClient(other, player.UserId)
		end
	end
end

------------------------------------------------------------------------
-- Hits and breaking
------------------------------------------------------------------------

-- Studs from `position` to the nearest point of the model's bounding box (0 inside it).
local function DistanceToModel(model: Model, position: Vector3): number
	local cframe, size = model:GetBoundingBox()
	local localPosition = cframe:PointToObjectSpace(position)
	local half = size / 2
	local nearest = Vector3.new(
		math.clamp(localPosition.X, -half.X, half.X),
		math.clamp(localPosition.Y, -half.Y, half.Y),
		math.clamp(localPosition.Z, -half.Z, half.Z)
	)
	return (localPosition - nearest).Magnitude
end

-- The break's size boost (PickaxesConfig.Luck), or nil when luck is switched off.
local function RollLuck(): number?
	local cfg = PickaxesConfig.Luck
	if not cfg.Enabled then
		return nil
	end
	local multiplier = cfg.MinMultiplier + math.random() * (cfg.MaxMultiplier - cfg.MinMultiplier)
	return math.round(multiplier * 100) / 100
end

-- Seconds from the breaking hit until the egg is gone: the luck sequence (if
-- any) and then the poof - the clients play exactly this off the attributes.
local function BreakTime(luck: number?): number
	return (if luck then PickaxesConfig.LuckDuration() else 0) + PickaxesConfig.Break.Duration
end

local function Break(egg: Model)
	local luck = RollLuck()
	if luck then
		-- Set before Breaking: the clients read it when Breaking arrives
		egg:SetAttribute("LuckMultiplier", luck)
	end
	egg:SetAttribute("Breaking", true)

	task.delay(BreakTime(luck), function()
		if not egg.Parent then
			return -- a night reset cleared the nests mid-poof
		end
		local area = egg:GetAttribute("Area")
		local eggName = egg:GetAttribute("EggName")
		local eggScale = egg:GetAttribute("EggScale")
		local pivot = egg:GetPivot().Position
		local groundPosition = Vector3.new(pivot.X, ModelUtils.GetModelBottom(egg), pivot.Z)

		AreaEggsService.RemoveSlotEgg(egg)
		if typeof(area) == "string" and typeof(eggName) == "string" and typeof(eggScale) == "number" then
			-- The boost is real: the animal is sized (and paid) off the bigger egg
			AreaAnimalsService.SpawnFromEgg(area, eggName, eggScale * (luck or 1), groundPosition)
		end
	end)
end

local function OnHitEgg(player: Player, egg: any)
	if typeof(egg) ~= "Instance" or not egg:IsA("Model") or not CollectionService:HasTag(egg, Tags.AreaEgg) then
		return
	end
	if not egg:IsDescendantOf(workspace) or egg:GetAttribute("Breaking") then
		return
	end

	local banked = bankedHits[player] or 0
	if banked < 1 then
		return -- no accepted swing to land
	end

	local root = SwingingRoot(player)
	if not root then
		return
	end
	local reach = PickaxesConfig.Range() + PickaxesConfig.Tool.ServerRangeSlack
	if DistanceToModel(egg, root.Position) > reach then
		return
	end

	bankedHits[player] = banked - 1

	local health = egg:GetAttribute("Health")
	if typeof(health) ~= "number" then
		return
	end
	-- The equipped pickaxe from the profile, not the held Tool's PickaxeId: the
	-- profile is what PickaxesService cloned the Tool from, and the client can't edit it.
	local newHealth = math.max(health - PickaxesConfig.DamageFor(EquippedPickaxe(player)), 0)
	egg:SetAttribute("Health", newHealth)
	if newHealth <= 0 then
		Break(egg)
		TutorialService.CompleteSection(player, "BreakEgg")
	end
end

------------------------------------------------------------------------

-- The HUD's Auto Swing toggle. Nothing on the server acts on this - swings
-- still arrive as ordinary PickaxeSwing events through the same allowance -
-- it's stored only so the choice survives a rejoin, and so the client's icon
-- has one value to follow instead of guessing.
local function OnSetAutoSwing(player: Player, enabled: any)
	if typeof(enabled) ~= "boolean" then
		return
	end
	DataManager.Set(player, "AutoSwing", enabled)
end

function BreakEggsService.Start()
	Net:Connect(RemoteConfig.Pickaxe.Swing.Name, OnSwing)
	Net:Connect(RemoteConfig.Pickaxe.HitEgg.Name, OnHitEgg)
	Net:Connect(RemoteConfig.Pickaxe.SetAutoSwing.Name, OnSetAutoSwing)

	Players.PlayerRemoving:Connect(function(player)
		allowances[player] = nil
		bankedHits[player] = nil
	end)
end

return BreakEggsService
