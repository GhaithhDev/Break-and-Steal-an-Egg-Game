--[[
	AreaAnimalSpawner

	Builds the animal that pops out of a broken area egg and puts it on the
	ground where the egg stood (BreakEggsService -> AreaAnimalsService.SpawnFromEgg).
	AnimalsService is injected in Start - it sits on a require chain that leads
	back to AreaAnimalsService.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local AnimalsConfig = require(ReplicatedStorage.Shared.Configs.AnimalsConfig)
local AreaAnimalsConfig = require(ReplicatedStorage.Shared.Configs.AreaAnimalsConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Packages
local AnimalStatsGui = require(ReplicatedStorage.Shared.Packages.AnimalStatsGui)
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)

--//Modules
local AreaAnimalGround = require(script.Parent.AreaAnimalGround)

--//Services
local AnimalsService

--//Assets
local AnimalModels = ReplicatedStorage.Shared.Assets.Animals

local AreaAnimalSpawner = {}

-- The egg's animal and the scale a hatch would have given it, or nil.
local function ResolvePet(eggName: string, eggScale: number): (string?, number?)
	local animalName = AnimalsConfig.PetForEgg[eggName]
	if not animalName then
		warn(`AreaAnimalSpawner: no pet configured for egg "{eggName}"`)
		return nil, nil
	end
	return animalName, AnimalsService.ComputeAnimalScale(eggName, eggScale, animalName)
end

-- A clone of the species' template as a prop: PrimaryPart resolved, Humanoid
-- stripped (it's never an NPC), anchored and non-colliding.
local function CloneTemplate(animalName: string): Model?
	local template = AnimalModels:FindFirstChild(animalName)
	if not (template and template:IsA("Model")) then
		warn(`AreaAnimalSpawner: no animal model named "{animalName}" in {AnimalModels:GetFullName()}`)
		return nil
	end

	local animal = template:Clone()
	local primaryPart = animal.PrimaryPart or animal:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not primaryPart then
		animal:Destroy()
		warn(`AreaAnimalSpawner: animal "{animalName}" has no PrimaryPart or HumanoidRootPart`)
		return nil
	end
	animal.PrimaryPart = primaryPart
	local humanoid = animal:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:Destroy()
	end
	ModelUtils.AnchorModel(animal)
	ModelUtils.DisableDescendantsCollision(animal, true)
	return animal
end

-- The species' template at `scale`, its stats billboard (with the despawn
-- countdown on top) attached before scaling so it scales with it.
local function BuildAnimal(animalName: string, scale: number): Model?
	local animal = CloneTemplate(animalName)
	if not animal then
		return nil
	end
	local primaryPart = animal.PrimaryPart :: BasePart

	animal:SetAttribute("MoneyPerSecond", AnimalsConfig.Pets[animalName].MoneyPerSecond * AnimalsService.GetSizeMoneyMultiplier(animalName, scale))
	local statsGuiRoot = AnimalStatsGui.Attach(animal, animalName, animal, primaryPart)
	AnimalStatsGui.ShowDespawnTimer(statsGuiRoot)

	animal:ScaleTo(scale)
	return animal
end

local function TagAnimal(animal: Model, animalName: string, scale: number, area: string, eggName: string, eggScale: number)
	animal:SetAttribute("AnimalName", animalName)
	animal:SetAttribute("Scale", scale)
	animal:SetAttribute("Area", area)
	animal:SetAttribute("EggName", eggName)
	animal:SetAttribute("EggScale", eggScale)
	-- Server time it came out of the egg: clients fade a fresh one in
	-- (AreaAnimalFadeInController) rather than one that streams in later
	animal:SetAttribute("SpawnedAt", workspace:GetServerTimeNow())
	CollectionService:AddTag(animal, Tags.AreaAnimal)
end

local function RollLifetime(): number
	return AreaAnimalsConfig.DESPAWN_TIME_MIN
		+ math.random() * (AreaAnimalsConfig.DESPAWN_TIME_MAX - AreaAnimalsConfig.DESPAWN_TIME_MIN)
end

-- Random heading so a field of freshly broken eggs doesn't all face one way
local function RandomHeading(): CFrame
	return CFrame.Angles(0, math.random() * math.pi * 2, 0)
end

-- Puts the egg's animal on the spot where the egg stood, for anyone to steal.
function AreaAnimalSpawner.SpawnFromEgg(area: string, eggName: string, eggScale: number, groundPosition: Vector3): Model?
	local animalName, scale = ResolvePet(eggName, eggScale)
	if not (animalName and scale) then
		return nil
	end
	local animal = BuildAnimal(animalName, scale)
	if not animal then
		return nil
	end
	TagAnimal(animal, animalName, scale, area, eggName, eggScale)
	AreaAnimalGround.PlaceOnGround(animal, groundPosition, RollLifetime(), RandomHeading())
	return animal
end

function AreaAnimalSpawner.Start(Services)
	AnimalsService = Services.AnimalsService
end

return AreaAnimalSpawner
