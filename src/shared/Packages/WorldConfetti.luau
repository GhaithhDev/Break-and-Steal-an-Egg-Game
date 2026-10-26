--!strict
--[[
	WorldConfetti

	In-world confetti for celebrating something at a spot (client only):
	WorldConfetti.Burst(cframe, size) - the box from Model:GetBoundingBox() of
	whatever is being celebrated. Four launchers low around it (left, right,
	front and back as the camera sees it) fire pieces up and inward; each arcs
	to a random point above the box, then flutters down onto it, lies on the
	ground for a moment and fades. Tuned in ConfettiConfig.World.

	Pieces are anchored, non-colliding parts moved by hand every frame - a
	ballistic rise, then a slow swaying fall - so they never push anything and
	cost no physics. Everything is local to this device.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

--//Configs
local ConfettiConfig = require(ReplicatedStorage.Shared.Configs.ConfettiConfig)

local FOLDER_NAME = "WorldConfetti"

type Piece = {
	Part: BasePart,
	Position: Vector3,
	Velocity: Vector3,
	Rotation: CFrame,
	SpinAxis: Vector3,
	SpinSpeed: number,
	SwayDirection: Vector3,
	SwayPhase: number,
	Falling: boolean,
	LandedAt: number?, -- burst age it touched the ground
}

local WorldConfetti = {}

local random = Random.new()
local folder: Folder? = nil

local function GetFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local newFolder = Instance.new("Folder")
	newFolder.Name = FOLDER_NAME
	newFolder.Parent = workspace
	folder = newFolder
	return newFolder
end

local function RandomUnit(): Vector3
	return Vector3.new(random:NextNumber(-1, 1), random:NextNumber(-1, 1), random:NextNumber(-1, 1)).Unit
end

local function MakePart(): BasePart
	local cfg = ConfettiConfig.World
	local part = Instance.new("Part")
	part.Name = "Confetti"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.Size = cfg.PieceSize * (1 + random:NextNumber(-cfg.SizeVariation, cfg.SizeVariation))
	part.Color = ConfettiConfig.COLORS[random:NextInteger(1, #ConfettiConfig.COLORS)]
	return part
end

-- The velocity that carries a piece from `from` to peak exactly at `apex`.
local function LaunchVelocity(from: Vector3, apex: Vector3, gravity: number): Vector3
	local rise = math.max(apex.Y - from.Y, 0.5)
	local up = math.sqrt(2 * gravity * rise)
	local timeToApex = up / gravity
	local across = Vector3.new(apex.X - from.X, 0, apex.Z - from.Z) / timeToApex
	return across + Vector3.new(0, up, 0)
end

-- Left/right as the camera sees the target, flattened onto the ground.
local function ScreenRight(): Vector3
	local camera = workspace.CurrentCamera
	local right = if camera then camera.CFrame.RightVector else Vector3.xAxis
	local flat = Vector3.new(right.X, 0, right.Z)
	return if flat.Magnitude > 1e-3 then flat.Unit else Vector3.xAxis
end

-- The four launch points around the target's base - left, right, front and
-- back as the camera sees it - `distance` studs out from its centre.
local function GetLaunchers(base: Vector3, distance: number): { Vector3 }
	local right = ScreenRight()
	local forward = Vector3.yAxis:Cross(right)
	return {
		base - right * distance,
		base + right * distance,
		base - forward * distance,
		base + forward * distance,
	}
end

local function IsInRange(target: Vector3): boolean
	local camera = workspace.CurrentCamera
	return camera ~= nil and (camera.CFrame.Position - target).Magnitude <= ConfettiConfig.World.MaxDistance
end

local function SpawnPiece(launcher: Vector3, apex: Vector3): Piece
	local cfg = ConfettiConfig.World
	local part = MakePart()
	local swayHeading = random:NextNumber(0, 2 * math.pi)
	return {
		Part = part,
		Position = launcher,
		Velocity = LaunchVelocity(launcher, apex, cfg.Gravity),
		Rotation = CFrame.fromAxisAngle(RandomUnit(), random:NextNumber(0, 2 * math.pi)),
		SpinAxis = RandomUnit(),
		SpinSpeed = random:NextNumber(0.4, 1) * cfg.Spin,
		SwayDirection = Vector3.new(math.cos(swayHeading), 0, math.sin(swayHeading)),
		SwayPhase = random:NextNumber(0, 2 * math.pi),
		Falling = false,
		LandedAt = nil,
	}
end

-- One frame of a piece's flight: up on its arc, then a slow swaying fall onto
-- `floorY`, where it stops.
local function StepPiece(piece: Piece, dt: number, age: number, floorY: number)
	local cfg = ConfettiConfig.World
	if piece.LandedAt then
		return
	end
	local velocity = piece.Velocity
	if not piece.Falling then
		velocity -= Vector3.new(0, cfg.Gravity * dt, 0)
		piece.Falling = velocity.Y <= 0
	else
		-- drifts down at FallSpeed, losing its sideways speed, swaying as it goes
		local drag = math.exp(-cfg.AirDrag * dt)
		local fall = velocity.Y + (-cfg.FallSpeed - velocity.Y) * math.min(cfg.AirDrag * dt, 1)
		velocity = Vector3.new(velocity.X * drag, fall, velocity.Z * drag)
	end
	piece.Velocity = velocity

	local sway = if piece.Falling then piece.SwayDirection * math.sin(age * 6 + piece.SwayPhase) * cfg.Flutter else Vector3.zero
	local position = piece.Position + (velocity + sway) * dt
	if piece.Falling and position.Y <= floorY then
		position = Vector3.new(position.X, floorY, position.Z)
		piece.LandedAt = age
		-- lie flat on the ground
		piece.Rotation = CFrame.Angles(0, random:NextNumber(0, 2 * math.pi), 0)
	else
		piece.Rotation = CFrame.fromAxisAngle(piece.SpinAxis, piece.SpinSpeed * dt) * piece.Rotation
	end
	piece.Position = position
end

-- How see-through a piece is at `age`: solid until it has lain for LandTime
-- (or the burst runs out of time), then fading out over FadeTime.
local function FadeOf(piece: Piece, age: number): number
	local cfg = ConfettiConfig.World
	local fadeFrom = if piece.LandedAt then piece.LandedAt + cfg.LandTime else cfg.MaxLifetime - cfg.FadeTime
	return math.clamp((age - fadeFrom) / math.max(cfg.FadeTime, 0.05), 0, 1)
end

-- Celebrate the box `cframe`/`size` (what Model:GetBoundingBox() returns):
-- confetti fired from all four sides that rains down onto it.
function WorldConfetti.Burst(cframe: CFrame, size: Vector3)
	local cfg = ConfettiConfig.World
	local center = cframe.Position
	if not IsInRange(center) then
		return
	end

	local floorY = center.Y - size.Y / 2
	local topY = center.Y + size.Y / 2
	local halfWidth = math.max(size.X, size.Z) / 2
	local sideDistance = halfWidth + halfWidth * 2 * cfg.SideOffset + cfg.MinSideGap
	local launchers = GetLaunchers(Vector3.new(center.X, floorY, center.Z), sideDistance)

	local pieces: { Piece } = {}
	local parts: { BasePart } = {}
	local parent = GetFolder()
	for _, launcher in launchers do
		for _ = 1, cfg.PiecesPerSide do
			-- peaks somewhere over the target, so it all comes down on it
			local rise = size.Y * random:NextNumber(cfg.RiseMin, cfg.RiseMax) + cfg.MinRise
			local apex = Vector3.new(
				center.X + random:NextNumber(-halfWidth, halfWidth),
				topY + rise,
				center.Z + random:NextNumber(-halfWidth, halfWidth)
			)
			local piece = SpawnPiece(launcher + RandomUnit() * 0.3, apex)
			piece.Part.CFrame = CFrame.new(piece.Position) * piece.Rotation
			piece.Part.Parent = parent
			table.insert(pieces, piece)
			table.insert(parts, piece.Part)
		end
	end

	local age = 0
	local connection: RBXScriptConnection
	connection = RunService.Heartbeat:Connect(function(dt)
		age += dt
		local cframes: { CFrame } = table.create(#pieces)
		local allFaded = true
		for i, piece in pieces do
			StepPiece(piece, dt, age, floorY)
			cframes[i] = CFrame.new(piece.Position) * piece.Rotation
			local fade = FadeOf(piece, age)
			piece.Part.Transparency = fade
			allFaded = allFaded and fade >= 1
		end
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
		if allFaded or age >= cfg.MaxLifetime then
			connection:Disconnect()
			for _, part in parts do
				part:Destroy()
			end
		end
	end)
end

return WorldConfetti
