--//Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local Trove = require(ReplicatedStorage.Shared.Packages.Trove)

--//Controllers
local DangerCornersController = require(script.Parent.Parent.UI.DangerCornersController)
local UIRef = require(script.Parent.Parent.UI.UIRef)

local localPlayer = Players.LocalPlayer

local CarryAnimalsController = {}

local mainGui: ScreenGui
local dropButton: TextButton

-- reused across spawns: :Clean()'d at the start of every ListenToCharacter
-- call so only the current character's connections are ever live
local characterTrove = Trove.new()

-- A stolen area animal (AreaAnimalsService tags it) - not an animal Tool,
-- which also carries an AnimalName but is a Tool.
local function IsCarriedAnimal(instance: Instance): boolean
	return instance:IsA("Model") and CollectionService:HasTag(instance, Tags.AreaAnimal)
end

-- The server parents a stolen animal under the character, so counting those
-- children is the whole carry state - there is no remote for it.
local function CountCarriedAnimals(character: Model): number
	local count = 0
	for _, child in character:GetChildren() do
		if IsCarriedAnimal(child) then
			count += 1
		end
	end
	return count
end

local function SetCarrying(isCarrying: boolean)
	dropButton.Visible = isCarrying
	DangerCornersController.ToggleDangerCorners(isCarrying)
end

local function ListenToCharacter(character: Model)
	characterTrove:Clean()

	local function Refresh()
		SetCarrying(CountCarriedAnimals(character) > 0)
	end

	Refresh()

	characterTrove:Connect(character.ChildAdded, function(child)
		if IsCarriedAnimal(child) then
			Refresh()
		end
	end)
	characterTrove:Connect(character.ChildRemoved, function(child)
		if IsCarriedAnimal(child) then
			Refresh()
		end
	end)

	local humanoid = character:FindFirstChildWhichIsA("Humanoid") or character:WaitForChild("Humanoid")
	characterTrove:Connect(humanoid.Died, function()
		SetCarrying(false)
	end)

	characterTrove:Connect(localPlayer.CharacterRemoving, function()
		SetCarrying(false)
	end)
end

function CarryAnimalsController.Start()
	mainGui = UIRef.Main()
	dropButton = mainGui:WaitForChild("Frames"):WaitForChild("DropEgg") :: TextButton
	dropButton.Visible = false
	local dropTextButton = dropButton:WaitForChild("TextButton")
	if dropTextButton then
		dropTextButton.Activated:Connect(function()
			Net:RemoteEvent(RemoteConfig.Animals.DropCarriedAnimal.Name):FireServer()
		end)
	end

	if localPlayer.Character then
		ListenToCharacter(localPlayer.Character)
	end
	localPlayer.CharacterAdded:Connect(ListenToCharacter)
end

return CarryAnimalsController
