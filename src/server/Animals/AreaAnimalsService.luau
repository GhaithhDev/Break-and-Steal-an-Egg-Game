--[[
	AreaAnimalsService

	The animals that pop out of a broken area egg - the thing players steal,
	carry, and get chased for. Takes over from the old carry-the-egg loop
	(CarryEggsService), keeping its shape: GetCarried(rig) still hands back the
	models a rig is carrying, each with the "Area" attribute EggGuardsService
	targets by and TreadmillService's carry slowdown reads.

	Lifecycle of one animal:
	  1. SpawnFromEgg - BreakEggsService breaks an egg; the egg's animal
	     (AnimalsConfig.PetForEgg) appears on the same spot, anchored, with a
	     Steal prompt, its stats billboard and a despawn countdown
	     (AreaAnimalsConfig.DESPAWN_TIME_MIN..MAX, the "DespawnAt" attribute in
	     server time). Anyone can steal it.
	  2. Steal - welded above the thief's head. The clock pauses: the time left
	     moves to a "RemainingTime" attribute until it's put down again.
	  3. Drop - the drop button, death, a guard catch, a bat hit or the night
	     reset puts it back on the ground in front of the carrier, timer
	     resuming from what was left. Stealable again.
	  4. ClaimCarried - ZoneTrackerService takes it off a carrier crossing into
	     the Bases zone and grants it as an inventory animal.
	  5. Expiry - a ground animal whose DespawnAt passes just vanishes.

	The registry is "absent, never empty" like the old carried-egg table: a rig
	carrying nothing has no entry. TreadmillService and AnimalsService are
	injected in Start rather than required, because both sit on require chains
	that lead back here.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local AnimalsConfig = require(ReplicatedStorage.Shared.Configs.AnimalsConfig)
local AreaAnimalsConfig = require(ReplicatedStorage.Shared.Configs.AreaAnimalsConfig)
local CarrySpeedConfig = require(ReplicatedStorage.Shared.Configs.CarrySpeedConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Packages
local AnimalStatsGui = require(ReplicatedStorage.Shared.Packages.AnimalStatsGui)
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local ProximityPromptsUtils = require(ReplicatedStorage.Shared.Packages.ProximityPromptsUtils)
local Trove = require(ReplicatedStorage.Shared.Packages.Trove)

--//Modules
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)

--//Services
local AnimationService = require(ServerScriptService.Server.Animation.AnimationService)
local TutorialService = require(ServerScriptService.Server.Tutorial.TutorialService)
local TreadmillService
local AnimalsService

--//Assets
local AnimalModels = ReplicatedStorage.Shared.Assets.Animals
local TimerGuiTemplate = ReplicatedStorage.Shared.Assets.BillBoards:FindFirstChild("DespawnTimerGui") :: BillboardGui?
if not TimerGuiTemplate then
	warn("AreaAnimalsService: no ReplicatedStorage.Shared.Assets.BillBoards.DespawnTimerGui - area animals spawn without a countdown")
end

local PROMPT_NAME = "StealPrompt"
local CARRY_WELD_NAME = "CarryWeld"
local CARRY_PART_WELD_NAME = "CarryPartWeld"

local AreaAnimalsService = {}

-- [rig] = { Model } - the animal(s) that rig is carrying. Absent when empty.
AreaAnimalsService.Carried = {} :: { [Model]: { Model } }
-- [animal] = true for every animal lying on the ground, waiting to be stolen
AreaAnimalsService.Ground = {} :: { [Model]: boolean }

-- [rig] = the Trove holding that rig's carry lifecycle connections (death,
-- CharacterRemoving, Destroying). Created with the carry, destroyed with it.
local carryTroves: { [Model]: any } = {}

local animalsFolder: Folder

local function GetAnimalsFolder(): Folder
	if animalsFolder and animalsFolder.Parent then
		return animalsFolder
	end
	local spawns = workspace.Functional.Spawns
	local folder = spawns:FindFirstChild("AreaAnimals")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "AreaAnimals"
		folder.Parent = spawns
	end
	animalsFolder = folder :: Folder
	return animalsFolder
end

------------------------------------------------------------------------
-- Registry
------------------------------------------------------------------------

-- The animals a rig is carrying. Always a list, empty when none.
function AreaAnimalsService.GetCarried(rig: Model): { Model }
	return AreaAnimalsService.Carried[rig] or {}
end

function AreaAnimalsService.GetCarriedCount(rig: Model): number
	local carried = AreaAnimalsService.Carried[rig]
	return if carried then #carried else 0
end

-- The carried animal from the harshest area, by CarrySpeedConfig's modifier -
-- the one that sets the carrier's walk speed, since the penalties don't stack.
function AreaAnimalsService.GetSlowestCarried(rig: Model): Model?
	local slowest: Model?, slowestModifier: number?
	for _, animal in AreaAnimalsService.GetCarried(rig) do
		local modifier = CarrySpeedConfig.GetModifier(animal:GetAttribute("Area"))
		if not slowestModifier or modifier < slowestModifier then
			slowest, slowestModifier = animal, modifier
		end
	end
	return slowest
end

local function RefreshCarrySpeed(rig: Model)
	local player = Players:GetPlayerFromCharacter(rig)
	if player and TreadmillService then
		TreadmillService.ApplySpeed(player)
	end
end

local function ClearCarryTrove(rig: Model)
	local trove = carryTroves[rig]
	if trove then
		trove:Destroy()
		carryTroves[rig] = nil
	end
end

local function RemoveFromCarried(rig: Model, animal: Model): boolean
	local carried = AreaAnimalsService.Carried[rig]
	local index = carried and table.find(carried, animal)
	if not index then
		return false
	end
	table.remove(carried, index)
	if #carried == 0 then
		AreaAnimalsService.Carried[rig] = nil
		AnimationService.Stop(rig, "Carry")
		ClearCarryTrove(rig)
	end
	return true
end

------------------------------------------------------------------------
-- On the ground
------------------------------------------------------------------------

local function SetAllParts(model: Model, anchored: boolean)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = anchored
			part.CanCollide = false
			part.Massless = not anchored
		end
	end
end

local stealAnimal

local function AddStealPrompt(animal: Model)
	local part = animal.PrimaryPart
	if not part or part:FindFirstChild(PROMPT_NAME) then
		return
	end

	local prompt = ProximityPromptsUtils.Create()
	prompt.Name = PROMPT_NAME
	prompt.ActionText = AreaAnimalsConfig.STEAL_PROMPT_ACTION_TEXT
	prompt.ObjectText = animal:GetAttribute("AnimalName") or animal.Name
	prompt.HoldDuration = AreaAnimalsConfig.STEAL_PROMPT_HOLD_DURATION
	prompt.MaxActivationDistance = AreaAnimalsConfig.STEAL_PROMPT_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = part
	prompt.Triggered:Connect(function(player: Player)
		stealAnimal(player, animal)
	end)
end

-- Anchors the animal standing with its bottom on `groundPosition`, facing
-- `facing` if given, and starts (or resumes) its despawn clock.
local function PlaceOnGround(animal: Model, groundPosition: Vector3, secondsLeft: number, facing: CFrame?)
	local rotation = if facing then facing - facing.Position else CFrame.identity
	animal:PivotTo(CFrame.new(groundPosition) * rotation)
	ModelUtils.AlignModelBottom(animal, groundPosition)
	SetAllParts(animal, true)

	animal:SetAttribute("RemainingTime", nil)
	animal:SetAttribute("DespawnAt", workspace:GetServerTimeNow() + secondsLeft)
	animal.Parent = GetAnimalsFolder()
	AreaAnimalsService.Ground[animal] = true
	AddStealPrompt(animal)
end

-- Builds a fresh animal model for an egg that was just broken: the species'
-- template at the same scale a hatch would have given it, Humanoid stripped
-- (it's a prop, never an NPC), billboards attached before scaling so they
-- scale with it.
local function BuildAnimal(animalName: string, scale: number): Model?
	local template = AnimalModels:FindFirstChild(animalName)
	if not (template and template:IsA("Model")) then
		warn(`AreaAnimalsService: no animal model named "{animalName}" in {AnimalModels:GetFullName()}`)
		return nil
	end

	local animal = template:Clone()
	local primaryPart = animal.PrimaryPart or animal:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not primaryPart then
		animal:Destroy()
		warn(`AreaAnimalsService: animal "{animalName}" has no PrimaryPart or HumanoidRootPart`)
		return nil
	end
	animal.PrimaryPart = primaryPart
	local humanoid = animal:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:Destroy()
	end
	ModelUtils.AnchorModel(animal)

	animal:SetAttribute("MoneyPerSecond", AnimalsConfig.Pets[animalName].MoneyPerSecond * AnimalsService.GetSizeMoneyMultiplier(animalName, scale))
	AnimalStatsGui.Attach(animal, animalName, animal, primaryPart)

	if TimerGuiTemplate then
		local _, size = animal:GetBoundingBox()
		local timerGui = TimerGuiTemplate:Clone()
		timerGui.Adornee = primaryPart
		timerGui.StudsOffsetWorldSpace = Vector3.new(0, size.Y / 2 + AreaAnimalsConfig.TIMER_GUI_HEIGHT_OFFSET, 0)
		timerGui.Parent = primaryPart
	end

	animal:ScaleTo(scale)
	return animal
end

-- Called by BreakEggsService once an egg's break animation is done: puts the
-- egg's animal on the spot where the egg stood, for anyone to steal.
function AreaAnimalsService.SpawnFromEgg(area: string, eggName: string, eggScale: number, groundPosition: Vector3): Model?
	local animalName = AnimalsConfig.PetForEgg[eggName]
	if not animalName then
		warn(`AreaAnimalsService: no pet configured for egg "{eggName}"`)
		return nil
	end
	local scale = AnimalsService.ComputeAnimalScale(eggName, eggScale, animalName)
	if not scale then
		return nil
	end

	local animal = BuildAnimal(animalName, scale)
	if not animal then
		return nil
	end
	animal:SetAttribute("AnimalName", animalName)
	animal:SetAttribute("Scale", scale)
	animal:SetAttribute("Area", area)
	animal:SetAttribute("EggName", eggName)
	animal:SetAttribute("EggScale", eggScale)
	CollectionService:AddTag(animal, Tags.AreaAnimal)

	local lifetime = AreaAnimalsConfig.DESPAWN_TIME_MIN
		+ math.random() * (AreaAnimalsConfig.DESPAWN_TIME_MAX - AreaAnimalsConfig.DESPAWN_TIME_MIN)
	-- Random heading so a field of freshly broken eggs doesn't all face one way
	PlaceOnGround(animal, groundPosition, lifetime, CFrame.Angles(0, math.random() * math.pi * 2, 0))
	return animal
end

------------------------------------------------------------------------
-- Carrying
------------------------------------------------------------------------

local function GetGroundPosition(rig: Model, from: Vector3): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { rig, GetAnimalsFolder() }

	local result = workspace:Raycast(from + Vector3.new(0, 5, 0), Vector3.new(0, -60, 0), params)
	if result then
		return result.Position
	end
	return Vector3.new(from.X, ModelUtils.GetModelBottom(rig), from.Z)
end

-- Puts one carried animal back on the ground in front of the rig, its clock
-- resuming from what was left - or gone, if nothing was. Returns its name,
-- nil when the rig wasn't carrying it.
local function DropAnimal(rig: Model, animal: Model?): string?
	local carried = AreaAnimalsService.GetCarried(rig)
	animal = animal or carried[#carried]
	if not animal or not RemoveFromCarried(rig, animal) then
		return nil
	end

	-- Back to full speed before anything else - a guard catch force-drops and
	-- *then* ragdolls, so the stun has to snapshot the unburdened speed.
	RefreshCarrySpeed(rig)

	local animalName = animal:GetAttribute("AnimalName") or animal.Name
	-- Ground animals are anchored part by part, so the carry welds only get in
	-- the way of the next steal re-making them.
	for _, descendant in animal:GetDescendants() do
		if descendant:IsA("WeldConstraint") and (descendant.Name == CARRY_WELD_NAME or descendant.Name == CARRY_PART_WELD_NAME) then
			descendant:Destroy()
		end
	end

	local secondsLeft = animal:GetAttribute("RemainingTime") or 0
	if secondsLeft <= 0 or not rig.Parent then
		animal:Destroy()
		return animalName
	end

	local pivot = rig:GetPivot()
	local dropFrom = pivot.Position + pivot.LookVector * AreaAnimalsConfig.DROP_OFFSET
	PlaceOnGround(animal, GetGroundPosition(rig, dropFrom), secondsLeft, pivot)
	return animalName
end

local function DropAll(rig: Model): { string }
	local dropped = {}
	local carried = table.clone(AreaAnimalsService.GetCarried(rig))
	for i = #carried, 1, -1 do
		local name = DropAnimal(rig, carried[i])
		if name then
			table.insert(dropped, name)
		end
	end
	return dropped
end

-- Everything involuntary - a guard catch, a bat hit, the night reset - drops
-- the whole load. Hands back the dropped animals' names.
function AreaAnimalsService.ForceDrop(rig: Model): { string }
	return DropAll(rig)
end

-- Takes the rig off carrying duty and hands the models back without putting
-- them on the ground - ZoneTrackerService claims them into the inventory.
function AreaAnimalsService.ClaimCarried(rig: Model): { Model }
	local claimed = table.clone(AreaAnimalsService.GetCarried(rig))
	for _, animal in claimed do
		RemoveFromCarried(rig, animal)
	end
	if #claimed > 0 then
		RefreshCarrySpeed(rig)
	end
	return claimed
end

local function CarryAnimal(rig: Model, animal: Model): boolean
	local rootPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	local primaryPart = animal.PrimaryPart
	if not (rootPart and humanoid and primaryPart) then
		return false
	end

	AreaAnimalsService.Ground[animal] = nil
	local prompt = primaryPart:FindFirstChild(PROMPT_NAME)
	if prompt then
		prompt:Destroy()
	end

	-- Pause the clock
	local despawnAt = animal:GetAttribute("DespawnAt") or 0
	animal:SetAttribute("RemainingTime", math.max(despawnAt - workspace:GetServerTimeNow(), 0))
	animal:SetAttribute("DespawnAt", nil)

	-- Ride above the head, facing the same way as the carrier
	local _, size = animal:GetBoundingBox()
	local rootTop = rootPart.Size.Y / 2
	local heightAbove = rootTop + AreaAnimalsConfig.CARRY_HEIGHT_ABOVE_ROOT + size.Y / 2
	local rootRotation = rootPart.CFrame - rootPart.CFrame.Position
	animal:PivotTo(CFrame.new(animal:GetPivot().Position) * rootRotation)
	ModelUtils.AlignModelCenter(animal, rootPart.Position + Vector3.new(0, heightAbove, 0))

	-- Unanchor and weld every part to the primary, then the primary to the root
	for _, part in animal:GetDescendants() do
		if part:IsA("BasePart") and part ~= primaryPart then
			local weld = Instance.new("WeldConstraint")
			weld.Name = CARRY_PART_WELD_NAME
			weld.Part0 = primaryPart
			weld.Part1 = part
			weld.Parent = part
		end
	end
	local carryWeld = Instance.new("WeldConstraint")
	carryWeld.Name = CARRY_WELD_NAME
	carryWeld.Part0 = rootPart
	carryWeld.Part1 = primaryPart
	carryWeld.Parent = primaryPart
	SetAllParts(animal, false)
	animal.Parent = rig

	local carried = AreaAnimalsService.Carried[rig]
	if not carried then
		carried = {}
		AreaAnimalsService.Carried[rig] = carried
		AnimationService.Play(rig, "Carry", true, Enum.AnimationPriority.Action)
	end
	table.insert(carried, animal)
	RefreshCarrySpeed(rig)

	if not carryTroves[rig] then
		local trove = Trove.new()
		carryTroves[rig] = trove
		trove:Add(humanoid.Died:Connect(function()
			DropAll(rig)
		end))
		local player = Players:GetPlayerFromCharacter(rig)
		if player then
			trove:Add(player.CharacterRemoving:Connect(function()
				DropAll(rig)
			end))
		end
		trove:Add(rig.Destroying:Connect(function()
			DropAll(rig)
		end))
	end
	return true
end

local function GetLiveRig(player: Player): Model?
	local rig = player.Character
	local humanoid = rig and rig:FindFirstChildOfClass("Humanoid")
	if not (rig and rig.Parent and humanoid and humanoid.Health > 0) then
		return nil
	end
	return rig
end

function stealAnimal(player: Player, animal: Model)
	if not AreaAnimalsService.Ground[animal] or not animal.Parent then
		Notify.Send(player, "error", "Someone else grabbed it!")
		return
	end
	local rig = GetLiveRig(player)
	if not rig then
		return
	end
	if AreaAnimalsService.GetCarriedCount(rig) > 0 then
		Notify.Send(player, "error", "You're already carrying an animal!")
		return
	end

	local rootPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	local primaryPart = animal.PrimaryPart
	if not (rootPart and primaryPart) then
		return
	end
	local reach = AreaAnimalsConfig.STEAL_PROMPT_MAX_DISTANCE * AreaAnimalsConfig.STEAL_DISTANCE_SLACK
	if (rootPart.Position - primaryPart.Position).Magnitude > reach then
		return -- moved away right as the prompt fired
	end

	if CarryAnimal(rig, animal) then
		TutorialService.CompleteSection(player, "Steal")
	end
end

local function OnDropRequest(player: Player)
	local rig = GetLiveRig(player)
	if rig then
		DropAnimal(rig)
	end
end

------------------------------------------------------------------------
-- Expiry / reset
------------------------------------------------------------------------

local function SweepExpired()
	local now = workspace:GetServerTimeNow()
	for animal in AreaAnimalsService.Ground do
		local despawnAt = animal:GetAttribute("DespawnAt")
		if not animal.Parent or (despawnAt and despawnAt <= now) then
			AreaAnimalsService.Ground[animal] = nil
			animal:Destroy()
		end
	end
end

-- Destroys every animal lying on the ground - NestResetService's night reset,
-- right after it has force-dropped every carrier.
function AreaAnimalsService.ClearGroundAnimals()
	for animal in AreaAnimalsService.Ground do
		animal:Destroy()
	end
	table.clear(AreaAnimalsService.Ground)
end

function AreaAnimalsService.Start(Services)
	TreadmillService = Services.TreadmillService
	AnimalsService = Services.AnimalsService

	Net:Connect(RemoteConfig.Animals.DropCarriedAnimal.Name, OnDropRequest)

	task.spawn(function()
		while true do
			task.wait(AreaAnimalsConfig.DESPAWN_SWEEP_INTERVAL)
			SweepExpired()
		end
	end)

	-- Safety net for a character that goes away without CharacterRemoving
	-- firing - a leaked Trove would otherwise hold the rig alive.
	Players.PlayerRemoving:Connect(function(player)
		local rig = player.Character
		if rig then
			DropAll(rig)
			ClearCarryTrove(rig)
			AreaAnimalsService.Carried[rig] = nil
		end
	end)
end

return AreaAnimalsService
