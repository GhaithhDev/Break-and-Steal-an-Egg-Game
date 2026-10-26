--[[
	AreaAnimalGround

	An area animal while it lies on the ground: where it sits, its Steal
	prompt, and its despawn clock ("DespawnAt" in server time while down,
	paused into "RemainingTime" while carried). Expired animals are swept here.

	The prompt's Triggered is handled by AreaAnimalRequests, which listens for
	STEAL_PROMPT_NAME on ProximityPromptService - so this module never has to
	require the steal path that requires it.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local AreaAnimalsConfig = require(ReplicatedStorage.Shared.Configs.AreaAnimalsConfig)

--//Packages
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)
local ProximityPromptsUtils = require(ReplicatedStorage.Shared.Packages.ProximityPromptsUtils)

--//Modules
local AreaAnimalRegistry = require(script.Parent.AreaAnimalRegistry)
local PathfindingAgent = require(ServerScriptService.Server.NPCs.PathfindingAgent)

local AreaAnimalGround = {}

AreaAnimalGround.STEAL_PROMPT_NAME = "StealPrompt"

local animalsFolder: Folder

function AreaAnimalGround.GetAnimalsFolder(): Folder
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

-- How close a thief has to be to the animal's PrimaryPart (the prompt's
-- part) to steal it. The prompt measures from that one point, so the reach
-- is STEAL_PROMPT_MAX_DISTANCE past the farthest ground corner of the
-- animal's box - otherwise a big animal can't be stolen from beside its
-- tail, however close you stand.
function AreaAnimalGround.GetStealReach(animal: Model): number
	local primaryPosition = (animal.PrimaryPart :: BasePart).Position
	local boxCFrame, size = animal:GetBoundingBox()
	local farthest = 0
	for _, corner in { Vector3.new(1, -1, 1), Vector3.new(1, -1, -1), Vector3.new(-1, -1, 1), Vector3.new(-1, -1, -1) } do
		local cornerPosition = boxCFrame:PointToWorldSpace(corner * size / 2)
		farthest = math.max(farthest, (cornerPosition - primaryPosition).Magnitude)
	end
	return AreaAnimalsConfig.STEAL_PROMPT_MAX_DISTANCE + farthest
end

local function AddStealPrompt(animal: Model)
	local part = animal.PrimaryPart
	if not part or part:FindFirstChild(AreaAnimalGround.STEAL_PROMPT_NAME) then
		return
	end

	local prompt = ProximityPromptsUtils.Create()
	prompt.Name = AreaAnimalGround.STEAL_PROMPT_NAME
	prompt.ActionText = AreaAnimalsConfig.STEAL_PROMPT_ACTION_TEXT
	prompt.ObjectText = animal:GetAttribute("AnimalName") or animal.Name
	prompt.HoldDuration = AreaAnimalsConfig.STEAL_PROMPT_HOLD_DURATION
	prompt.MaxActivationDistance = AreaAnimalGround.GetStealReach(animal)
	prompt.RequiresLineOfSight = false
	prompt.Parent = part
end

local function RemoveStealPrompt(animal: Model)
	local prompt = animal.PrimaryPart and animal.PrimaryPart:FindFirstChild(AreaAnimalGround.STEAL_PROMPT_NAME)
	if prompt then
		prompt:Destroy()
	end
end

-- Just the heading of `facing`, standing upright - a carrier mid-jump or
-- ragdolling must not tip the animal over.
local function UprightHeading(facing: CFrame?): CFrame
	if not facing then
		return CFrame.identity
	end
	local _, yaw = facing:ToOrientation()
	return CFrame.Angles(0, yaw, 0)
end

-- Stands the animal upright with its bottom on `groundPosition`, turned to
-- `facing`'s heading if given.
local function PoseOnGround(animal: Model, groundPosition: Vector3, facing: CFrame?)
	animal:PivotTo(CFrame.new(groundPosition) * UprightHeading(facing))
	ModelUtils.AlignModelBottom(animal, groundPosition)
end

local function StartClock(animal: Model, secondsLeft: number)
	animal:SetAttribute("RemainingTime", nil)
	animal:SetAttribute("DespawnAt", workspace:GetServerTimeNow() + secondsLeft)
end

local function PauseClock(animal: Model)
	local despawnAt = animal:GetAttribute("DespawnAt") or 0
	animal:SetAttribute("RemainingTime", math.max(despawnAt - workspace:GetServerTimeNow(), 0))
	animal:SetAttribute("DespawnAt", nil)
end

-- Anchors the animal where it is, starts (or resumes) its despawn clock, and
-- makes it stealable.
local function Settle(animal: Model, secondsLeft: number)
	ModelUtils.AnchorModel(animal)
	StartClock(animal, secondsLeft)
	animal.Parent = AreaAnimalGround.GetAnimalsFolder()
	AreaAnimalRegistry.Ground[animal] = true
	AddStealPrompt(animal)
end

-- A fresh animal (never carried) standing on `groundPosition`, stealable.
function AreaAnimalGround.PlaceOnGround(animal: Model, groundPosition: Vector3, secondsLeft: number, facing: CFrame?)
	PoseOnGround(animal, groundPosition, facing)
	Settle(animal, secondsLeft)
end

-- A carried animal put down on `groundPosition`. Its parts were unanchored and
-- physics-owned by the carrier's client, and a server move made in the same
-- frame the server takes them back never reaches that client - it kept the
-- animal where it last simulated it, up by the carrier's head. So it settles
-- (anchored, which hands it back to the server) where it hangs right away,
-- and moves to the ground a frame later, once that move replicates. It's
-- registered from the start, so a night reset clears it and a steal in that
-- frame simply cancels the move.
function AreaAnimalGround.DropOnGround(animal: Model, groundPosition: Vector3, secondsLeft: number, facing: CFrame?)
	Settle(animal, secondsLeft)
	task.spawn(function()
		task.wait()
		if AreaAnimalRegistry.Ground[animal] and animal.Parent then
			PoseOnGround(animal, groundPosition, facing)
		end
	end)
end

-- The reverse of PlaceOnGround, for a steal: no longer stealable, clock paused.
function AreaAnimalGround.LiftOffGround(animal: Model)
	AreaAnimalRegistry.Ground[animal] = nil
	RemoveStealPrompt(animal)
	PauseClock(animal)
end

-- Only the world a player could stand on: no characters (the bat swinger
-- right beside a victim), no guards (the one making the catch), no area
-- animals, and nothing non-collidable (zone volumes, triggers).
local function BuildGroundParams(rig: Model): RaycastParams
	local spawns = workspace.Functional.Spawns
	local params = PathfindingAgent.BuildLosParams(rig, { AreaAnimalGround.GetAnimalsFolder(), spawns.EggGuards })
	params.RespectCanCollide = true
	return params
end

-- The floor under `from`; the rig's feet height when there's nothing below.
function AreaAnimalGround.GetGroundPosition(rig: Model, from: Vector3): Vector3
	local params = BuildGroundParams(rig)

	local result = workspace:Raycast(from + Vector3.new(0, 5, 0), Vector3.new(0, -60, 0), params)
	if result then
		print(result, result.Instance)
		return result.Position
	end
	return Vector3.new(from.X, ModelUtils.GetModelBottom(rig), from.Z)
end

local function SweepExpired()
	local now = workspace:GetServerTimeNow()
	for animal in AreaAnimalRegistry.Ground do
		local despawnAt = animal:GetAttribute("DespawnAt")
		if not animal.Parent or (despawnAt and despawnAt <= now) then
			AreaAnimalRegistry.Ground[animal] = nil
			animal:Destroy()
		end
	end
end

-- Destroys every animal lying on the ground - NestResetService's night reset,
-- right after it has force-dropped every carrier.
function AreaAnimalGround.ClearGroundAnimals()
	for animal in AreaAnimalRegistry.Ground do
		animal:Destroy()
	end
	table.clear(AreaAnimalRegistry.Ground)
end

function AreaAnimalGround.Start()
	task.spawn(function()
		while true do
			task.wait(AreaAnimalsConfig.DESPAWN_SWEEP_INTERVAL)
			SweepExpired()
		end
	end)
end

return AreaAnimalGround
