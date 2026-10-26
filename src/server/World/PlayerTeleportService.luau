--[[
	PlayerTeleportService

	Moves a player's character home to their own base - the plot's
	PlotSpawnLocations part, which is exactly what PlotBaseSpawner pivots the
	base model to. Used by PlotStart (players who finished the tutorial start
	at their base on join) and ZoneTrackerService (rescuing someone who fell
	off the map).

	Landing: the marker's facing is flattened to yaw, and the character is
	stood on whatever collidable floor a raycast finds under the marker -
	skipping rigs already standing there - so a base pivot a few studs above
	the ground still lands cleanly.
]]

--//Services
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

--//Services
local PlotAssignment = require(ServerScriptService.Server.Plot.PlotAssignment)
local PlotBaseSpawner = require(ServerScriptService.Server.Plot.PlotBaseSpawner)

-- The floor raycast starts this far above the marker and reaches this far
-- below it, stepping past at most FLOOR_RAY_MAX_RIG_SKIPS rigs standing there.
local FLOOR_RAY_UP = 10
local FLOOR_RAY_DOWN = 60
local FLOOR_RAY_MAX_RIG_SKIPS = 4

local PlayerTeleportService = {}

local function GetRig(player: Player): (Model?, Humanoid?, BasePart?)
	local rig = player.Character
	if not rig or not rig.Parent then
		return nil
	end
	local humanoid = rig:FindFirstChildWhichIsA("Humanoid")
	local rootPart = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or humanoid.Health <= 0 or not rootPart then
		return nil
	end
	return rig, humanoid, rootPart
end

-- The player's own base: the plot's PlotSpawnLocations part. nil until they
-- have a plot and it's built.
local function GetBaseCFrame(player: Player): CFrame?
	local plotFolder = PlotAssignment.GetOwnedPlotFolder(player)
	local plotNumber = plotFolder and PlotBaseSpawner.GetPlotNumber(plotFolder)
	local spawnLocation = plotNumber and PlotBaseSpawner.GetSpawnLocation(plotNumber)
	return spawnLocation and spawnLocation.CFrame
end

-- The Y of the first collidable, non-rig surface under the marker, or nil.
local function FindFloorY(markerPosition: Vector3, rig: Model): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	local excluded: { Instance } = { rig }

	local origin = markerPosition + Vector3.new(0, FLOOR_RAY_UP, 0)
	local direction = Vector3.new(0, -FLOOR_RAY_DOWN, 0)

	for _ = 1, FLOOR_RAY_MAX_RIG_SKIPS + 1 do
		params.FilterDescendantsInstances = excluded
		local result = Workspace:Raycast(origin, direction, params)
		if not result then
			return nil
		end

		-- Whoever is standing on the spot isn't the floor: step past their
		-- whole model and cast again.
		local hitModel = result.Instance:FindFirstAncestorWhichIsA("Model")
		if hitModel and hitModel:FindFirstChildWhichIsA("Humanoid") then
			table.insert(excluded, hitModel)
			continue
		end

		return result.Position.Y
	end
	return nil
end

local function LandingCFrame(marker: CFrame, rig: Model, humanoid: Humanoid, rootPart: BasePart): CFrame
	local look = marker.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 1e-3 then
		look = rig:GetPivot().LookVector * Vector3.new(1, 0, 1)
	end
	if look.Magnitude < 1e-3 then
		look = Vector3.zAxis
	end

	local floorY = FindFloorY(marker.Position, rig) or marker.Position.Y
	local standHeight = humanoid.HipHeight + rootPart.Size.Y / 2
	local position = Vector3.new(marker.Position.X, floorY + standHeight, marker.Position.Z)
	return CFrame.lookAt(position, position + look.Unit)
end

-- Moves the player's character onto the floor under `markerCFrame`, facing its
-- yaw. Returns false if there's no live character to move.
function PlayerTeleportService.TeleportToCFrame(player: Player, markerCFrame: CFrame): boolean
	local rig, humanoid, rootPart = GetRig(player)
	if not (rig and humanoid and rootPart) then
		return false
	end

	rootPart.AssemblyLinearVelocity = Vector3.zero
	rootPart.AssemblyAngularVelocity = Vector3.zero
	rig:PivotTo(LandingCFrame(markerCFrame, rig, humanoid, rootPart))
	return true
end

-- Sends the player home to their own base, or to the world SpawnLocation if
-- the base isn't ready. No cooldown or carrying check - callers deal with
-- whatever the player was carrying first.
function PlayerTeleportService.TeleportToBase(player: Player): boolean
	local spawnLocation = Workspace:FindFirstChildWhichIsA("SpawnLocation", true)
	local destination = GetBaseCFrame(player) or (spawnLocation and spawnLocation.CFrame)
	if not destination then
		return false
	end
	return PlayerTeleportService.TeleportToCFrame(player, destination)
end

return PlayerTeleportService
