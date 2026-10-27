--[[
	AreaAnimalCarry

	Picking an area animal up and putting it down. A carried animal rides
	welded above its carrier's head, slows them (TreadmillService reads the
	registry), puts their pickaxe away until the load is gone, and is dropped
	back on the ground if the carrier dies, leaves or is destroyed.
	TreadmillService is injected in Start - it requires AreaAnimalsService, which
	requires this - and PickaxesService with it.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local AreaAnimalsConfig = require(ReplicatedStorage.Shared.Configs.AreaAnimalsConfig)

--//Packages
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)
local Trove = require(ReplicatedStorage.Shared.Packages.Trove)

--//Modules
local AreaAnimalGround = require(script.Parent.AreaAnimalGround)
local AreaAnimalRegistry = require(script.Parent.AreaAnimalRegistry)

--//Services
local AnimationService = require(ServerScriptService.Server.Animation.AnimationService)
local TreadmillService
local PickaxesService

local CARRY_WELD_NAME = "CarryWeld"
local CARRY_PART_WELD_NAME = "CarryPartWeld"

local AreaAnimalCarry = {}

-- [rig] = the Trove holding that rig's carry lifecycle connections (death,
-- CharacterRemoving, Destroying). Created with the carry, destroyed with it.
local carryTroves: { [Model]: any } = {}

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

------------------------------------------------------------------------
-- Putting down
------------------------------------------------------------------------

-- Unregisters the animal from the rig and unwelds it from the root. Returns
-- false when the rig wasn't carrying it.
local function TakeFromCarrier(rig: Model, animal: Model): boolean
	local removed, nowEmpty = AreaAnimalRegistry.RemoveCarried(rig, animal)
	if not removed then
		return false
	end
	if nowEmpty then
		AnimationService.Stop(rig, "Carry")
		ClearCarryTrove(rig)
	end
	-- Back to full speed before anything else - a guard catch force-drops and
	-- *then* ragdolls, so the stun has to snapshot the unburdened speed.
	RefreshCarrySpeed(rig)

	-- The per-part welds stay (anchored on the ground they're harmless, and
	-- the next steal reuses them); only the weld to the carrier has to go.
	local carryWeld = animal.PrimaryPart and animal.PrimaryPart:FindFirstChild(CARRY_WELD_NAME)
	if carryWeld then
		carryWeld:Destroy()
	end
	return true
end

-- The floor a few studs in front of the rig.
local function GetDropPosition(rig: Model): Vector3
	local pivot = rig:GetPivot()
	local dropFrom = pivot.Position + pivot.LookVector * AreaAnimalsConfig.DROP_OFFSET
	return AreaAnimalGround.GetGroundPosition(rig, dropFrom)
end

-- Puts one carried animal (the last one picked up by default) back on the
-- ground in front of the rig, its clock resuming from what was left - or
-- gone, if nothing was. Returns its name, nil when the rig wasn't carrying it.
function AreaAnimalCarry.DropAnimal(rig: Model, animal: Model?): string?
	local carried = AreaAnimalRegistry.GetCarried(rig)
	animal = animal or carried[#carried]
	if not animal or not TakeFromCarrier(rig, animal) then
		return nil
	end

	local animalName = animal:GetAttribute("AnimalName") or animal.Name
	local secondsLeft = animal:GetAttribute("RemainingTime") or 0
	if secondsLeft <= 0 or not rig.Parent then
		animal:Destroy()
	else
		AreaAnimalGround.DropOnGround(animal, GetDropPosition(rig), secondsLeft, rig:GetPivot())
	end
	return animalName
end

-- Drops the whole load. Hands back the dropped animals' names.
function AreaAnimalCarry.DropAll(rig: Model): { string }
	local dropped = {}
	local carried = table.clone(AreaAnimalRegistry.GetCarried(rig))
	for i = #carried, 1, -1 do
		local name = AreaAnimalCarry.DropAnimal(rig, carried[i])
		if name then
			table.insert(dropped, name)
		end
	end
	return dropped
end

-- Takes the rig off carrying duty and hands the models back without putting
-- them on the ground - ZoneTrackerService claims them into the inventory.
function AreaAnimalCarry.ClaimCarried(rig: Model): { Model }
	local claimed = table.clone(AreaAnimalRegistry.GetCarried(rig))
	for _, animal in claimed do
		TakeFromCarrier(rig, animal)
	end
	return claimed
end

-- Drops everything a leaving player's character carried and forgets the rig.
local function ReleaseRig(rig: Model)
	AreaAnimalCarry.DropAll(rig)
	ClearCarryTrove(rig)
	AreaAnimalRegistry.Carried[rig] = nil
end

------------------------------------------------------------------------
-- Picking up
------------------------------------------------------------------------

-- Above the head, facing the same way as the carrier.
local function PoseAboveHead(animal: Model, rootPart: BasePart)
	local _, size = animal:GetBoundingBox()
	local heightAbove = rootPart.Size.Y / 2 + AreaAnimalsConfig.CARRY_HEIGHT_ABOVE_ROOT + size.Y / 2
	local rootRotation = rootPart.CFrame - rootPart.CFrame.Position
	animal:PivotTo(CFrame.new(animal:GetPivot().Position) * rootRotation)
	ModelUtils.AlignModelCenter(animal, rootPart.Position + Vector3.new(0, heightAbove, 0))
end

-- Every part welded to the primary, the primary welded to the root, all of
-- it unanchored and massless so it rides along without weighing them down.
local function WeldToCarrier(animal: Model, rootPart: BasePart)
	local primaryPart = animal.PrimaryPart :: BasePart
	ModelUtils.WeldPartsToPrimary(animal, CARRY_PART_WELD_NAME)

	local carryWeld = Instance.new("WeldConstraint")
	carryWeld.Name = CARRY_WELD_NAME
	carryWeld.Part0 = rootPart
	carryWeld.Part1 = primaryPart
	carryWeld.Parent = primaryPart
	primaryPart.Anchored = false
	primaryPart.Massless = true
end

local function AddToCarried(rig: Model, animal: Model)
	if AreaAnimalRegistry.AddCarried(rig, animal) then
		AnimationService.Play(rig, "Carry", true, Enum.AnimationPriority.Action)
	end
	RefreshCarrySpeed(rig)
end

-- No swinging with an animal overhead: the pickaxe goes back in the Backpack on
-- pickup, and straight back again if they take it out before the load is gone.
-- Deferred - a tool can't be reparented from inside its own ChildAdded.
local function KeepPickaxeAway(trove: any, player: Player, rig: Model)
	if not PickaxesService then
		return
	end
	PickaxesService.PutAway(player)
	trove:Add(rig.ChildAdded:Connect(function(child)
		if PickaxesService.IsPickaxe(child) then
			task.defer(PickaxesService.PutAway, player)
		end
	end))
end

-- Drops the load if the carrier dies, respawns or is destroyed. One Trove per
-- rig, made with its first carried animal.
local function WatchCarrier(rig: Model, humanoid: Humanoid)
	if carryTroves[rig] then
		return
	end
	local trove = Trove.new()
	carryTroves[rig] = trove
	local function DropLoad()
		AreaAnimalCarry.DropAll(rig)
	end
	trove:Add(humanoid.Died:Connect(DropLoad))
	local player = Players:GetPlayerFromCharacter(rig)
	if player then
		trove:Add(player.CharacterRemoving:Connect(DropLoad))
		KeepPickaxeAway(trove, player, rig)
	end
	trove:Add(rig.Destroying:Connect(DropLoad))
end

-- Lifts a ground animal onto the rig. Returns false when the rig has no root
-- or humanoid to carry with.
function AreaAnimalCarry.CarryAnimal(rig: Model, animal: Model): boolean
	local rootPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	if not (rootPart and humanoid and animal.PrimaryPart) then
		return false
	end

	AreaAnimalGround.LiftOffGround(animal)
	PoseAboveHead(animal, rootPart)
	WeldToCarrier(animal, rootPart)
	animal.Parent = rig
	AddToCarried(rig, animal)
	WatchCarrier(rig, humanoid)
	return true
end

function AreaAnimalCarry.Start(Services)
	TreadmillService = Services.TreadmillService
	PickaxesService = Services.PickaxesService

	-- Safety net for a character that goes away without CharacterRemoving
	-- firing - a leaked Trove would otherwise hold the rig alive.
	Players.PlayerRemoving:Connect(function(player)
		local rig = player.Character
		if rig then
			ReleaseRig(rig)
		end
	end)
end

return AreaAnimalCarry
