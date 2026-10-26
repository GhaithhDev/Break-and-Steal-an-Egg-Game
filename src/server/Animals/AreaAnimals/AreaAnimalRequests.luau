--[[
	AreaAnimalRequests

	The two things a player asks for: stealing a ground animal (its Steal
	prompt, heard here through ProximityPromptService) and dropping the one
	they carry (the drop button's remote). Validates, then hands off to
	AreaAnimalCarry.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local AreaAnimalsConfig = require(ReplicatedStorage.Shared.Configs.AreaAnimalsConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Modules
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)
local AreaAnimalCarry = require(script.Parent.AreaAnimalCarry)
local AreaAnimalGround = require(script.Parent.AreaAnimalGround)
local AreaAnimalRegistry = require(script.Parent.AreaAnimalRegistry)

--//Services
local TutorialService = require(ServerScriptService.Server.Tutorial.TutorialService)

local AreaAnimalRequests = {}

-- The player's character, if it's in the world and alive.
local function GetLiveRig(player: Player): Model?
	local rig = player.Character
	local humanoid = rig and rig:FindFirstChildOfClass("Humanoid")
	if not (rig and rig.Parent and humanoid and humanoid.Health > 0) then
		return nil
	end
	return rig
end

-- Server-side reach check, with slack for latency - the prompt's own
-- distance is checked on the client.
local function IsWithinReach(rig: Model, animal: Model): boolean
	local rootPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	local primaryPart = animal.PrimaryPart
	if not (rootPart and primaryPart) then
		return false
	end
	local reach = AreaAnimalGround.GetStealReach(animal) * AreaAnimalsConfig.STEAL_DISTANCE_SLACK
	return (rootPart.Position - primaryPart.Position).Magnitude <= reach
end

-- The rig that may steal `animal`, or nil (telling the player why when it's
-- something they can act on).
local function ValidateSteal(player: Player, animal: Model): Model?
	if not AreaAnimalRegistry.Ground[animal] or not animal.Parent then
		Notify.Send(player, "error", "Someone else grabbed it!")
		return nil
	end
	local rig = GetLiveRig(player)
	if not rig then
		return nil
	end
	if AreaAnimalRegistry.GetCarriedCount(rig) > 0 then
		Notify.Send(player, "error", "You're already carrying an animal!")
		return nil
	end
	if not IsWithinReach(rig, animal) then
		return nil -- moved away right as the prompt fired
	end
	return rig
end

local function StealAnimal(player: Player, animal: Model)
	local rig = ValidateSteal(player, animal)
	if rig and AreaAnimalCarry.CarryAnimal(rig, animal) then
		TutorialService.CompleteSection(player, "Steal")
	end
end

-- The area animal a Steal prompt belongs to - its nearest tagged ancestor.
local function GetPromptAnimal(prompt: ProximityPrompt): Model?
	local node = prompt.Parent
	while node and not CollectionService:HasTag(node, Tags.AreaAnimal) do
		node = node.Parent
	end
	return node :: Model?
end

local function OnPromptTriggered(prompt: ProximityPrompt, player: Player)
	if prompt.Name ~= AreaAnimalGround.STEAL_PROMPT_NAME then
		return
	end
	local animal = GetPromptAnimal(prompt)
	if animal then
		StealAnimal(player, animal)
	end
end

local function OnDropRequest(player: Player)
	local rig = GetLiveRig(player)
	if rig then
		AreaAnimalCarry.DropAnimal(rig)
	end
end

function AreaAnimalRequests.Start()
	ProximityPromptService.PromptTriggered:Connect(OnPromptTriggered)
	Net:Connect(RemoteConfig.Animals.DropCarriedAnimal.Name, OnDropRequest)
end

return AreaAnimalRequests
