--[[
	AreaAnimalFadeInController

	An animal broken out of an area egg fades in over
	AreaAnimalsConfig.FADE_IN_TIME on this device, right as its egg finishes
	poofing, instead of popping into existence. Only one that came out of its
	egg just now (the "SpawnedAt" server time AreaAnimalSpawner stamps) - one
	streaming in as you walk up, or dropped by a thief, was already there.
	Its billboards come on once it's fully in, and the Impact burst
	(AreaAnimalAppearVFX) marks the moment it appears.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

--//Configs
local AreaAnimalsConfig = require(ReplicatedStorage.Shared.Configs.AreaAnimalsConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Controllers
local AreaAnimalAppearVFX = require(script.Parent.AreaAnimalAppearVFX)

-- How recently (seconds, server time) an animal has to have spawned to fade in
local FADE_WINDOW = 1

local AreaAnimalFadeInController = {}

local function SetFade(parts: { BasePart }, transparency: number)
	for _, part in parts do
		part.LocalTransparencyModifier = transparency
	end
end

local function SetBillboardsEnabled(billboards: { BillboardGui }, enabled: boolean)
	for _, billboard in billboards do
		billboard.Enabled = enabled
	end
end

local function FadeIn(animal: Model)
	local parts: { BasePart } = {}
	local billboards: { BillboardGui } = {}
	for _, descendant in animal:GetDescendants() do
		if descendant:IsA("BasePart") then
			table.insert(parts, descendant)
		elseif descendant:IsA("BillboardGui") and descendant.Enabled then
			table.insert(billboards, descendant)
		end
	end
	SetFade(parts, 1)
	SetBillboardsEnabled(billboards, false)

	local duration = math.max(AreaAnimalsConfig.FADE_IN_TIME, 0.05)
	local elapsed = 0
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function(dt)
		elapsed += dt
		local u = math.min(elapsed / duration, 1)
		SetFade(parts, 1 - u)
		if u >= 1 or not animal.Parent then
			connection:Disconnect()
			SetBillboardsEnabled(billboards, true)
		end
	end)
end

local function OnAnimalAdded(instance: Instance)
	if not instance:IsA("Model") then
		return
	end
	local spawnedAt = instance:GetAttribute("SpawnedAt")
	if typeof(spawnedAt) == "number" and workspace:GetServerTimeNow() - spawnedAt <= FADE_WINDOW then
		AreaAnimalAppearVFX.Play(instance)
		FadeIn(instance)
	end
end

function AreaAnimalFadeInController.Start()
	CollectionService:GetInstanceAddedSignal(Tags.AreaAnimal):Connect(OnAnimalAdded)
end

return AreaAnimalFadeInController
