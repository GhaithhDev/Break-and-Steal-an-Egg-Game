--[[
	AreaAnimalTimerController

	Ticks the despawn countdown (the Timer label in the DespawnTimer row of the
	stats billboard every animal broken out of an area egg wears - see
	AnimalStatsGui.ShowDespawnTimer). The server only stamps the deadline:
	DespawnAt (server time) while the animal is on the ground, RemainingTime
	(seconds, frozen) while someone is carrying it - so the label counts down on
	the ground and holds still in a thief's arms.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

--//Configs
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

-- Under this many seconds the label turns red
local WARNING_SECONDS = 10
local NORMAL_COLOR = Color3.fromRGB(255, 220, 80)
local WARNING_COLOR = Color3.fromRGB(255, 70, 70)

local AreaAnimalTimerController = {}

-- [animal] = its countdown label
local labels: { [Model]: TextLabel } = {}

local function Track(instance: Instance)
	if not instance:IsA("Model") then
		return
	end
	local animal = instance
	local function Bind(row: Instance)
		if row.Name ~= "DespawnTimer" then
			return
		end
		local label = row:WaitForChild("Timer", 5)
		if label and label:IsA("TextLabel") then
			labels[animal] = label
		end
	end
	for _, descendant in animal:GetDescendants() do
		Bind(descendant)
	end
	-- Streaming can deliver the billboard after the tagged Model itself
	animal.DescendantAdded:Connect(Bind)
end

local function SecondsLeft(animal: Model): number?
	local despawnAt = animal:GetAttribute("DespawnAt")
	if typeof(despawnAt) == "number" then
		return despawnAt - workspace:GetServerTimeNow()
	end
	local remaining = animal:GetAttribute("RemainingTime")
	if typeof(remaining) == "number" then
		return remaining
	end
	return nil
end

local function Update()
	for animal, label in labels do
		if not animal.Parent or not label.Parent then
			labels[animal] = nil
			continue
		end
		local seconds = SecondsLeft(animal)
		if not seconds then
			continue
		end
		local whole = math.max(math.ceil(seconds), 0)
		label.Text = `{whole}s`
		label.TextColor3 = if whole <= WARNING_SECONDS then WARNING_COLOR else NORMAL_COLOR
	end
end

function AreaAnimalTimerController.Start()
	CollectionService:GetInstanceAddedSignal(Tags.AreaAnimal):Connect(Track)
	CollectionService:GetInstanceRemovedSignal(Tags.AreaAnimal):Connect(function(instance)
		labels[instance :: Model] = nil
	end)
	for _, animal in CollectionService:GetTagged(Tags.AreaAnimal) do
		Track(animal)
	end
	RunService.Heartbeat:Connect(Update)
end

return AreaAnimalTimerController
