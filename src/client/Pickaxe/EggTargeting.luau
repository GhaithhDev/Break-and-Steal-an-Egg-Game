--!strict
--[[
	EggTargeting

	Finding eggs in the world for the pickaxe. Port of the mining system's Rocks module,
	with the name-matching dropped: an egg is any Model tagged Tags.AreaEgg, which
	SpawnsEggsService stamps on every area egg.

	The server spawns area eggs with CanQuery off, so they don't block the guards'
	line-of-sight rays. Start turns it back on locally for every egg part, which is
	all GetPartBoundsInRadius and the mouse raycast need here - the server never sees it.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

local EggTargeting = {}

local function MakeQueryable(egg: Instance)
	for _, part in egg:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanQuery = true
		end
	end
	-- Streaming can deliver the egg's parts after the tagged Model itself
	egg.DescendantAdded:Connect(function(part)
		if part:IsA("BasePart") then
			part.CanQuery = true
		end
	end)
end

function EggTargeting.Start()
	CollectionService:GetInstanceAddedSignal(Tags.AreaEgg):Connect(MakeQueryable)
	for _, egg in CollectionService:GetTagged(Tags.AreaEgg) do
		MakeQueryable(egg)
	end
end

-- The egg a part belongs to, or nil: the nearest ancestor Model tagged Tags.AreaEgg.
-- Anything inside a character or NPC (a Model with a Humanoid) or a Tool is never an egg.
function EggTargeting.FromPart(part: Instance): Model?
	local current: Instance? = part
	while current and current ~= workspace do
		if current:IsA("Tool") or (current:IsA("Model") and current:FindFirstChildOfClass("Humanoid")) then
			return nil
		end
		if current:IsA("Model") and CollectionService:HasTag(current, Tags.AreaEgg) then
			return current
		end
		current = current.Parent
	end
	return nil
end

-- The point on a part's box nearest to `point`: on its surface, or `point` itself when
-- that's already inside the box.
function EggTargeting.ClosestPointOnPart(part: BasePart, point: Vector3): Vector3
	local half = part.Size / 2
	local p = part.CFrame:PointToObjectSpace(point)
	local clamped = Vector3.new(
		math.clamp(p.X, -half.X, half.X),
		math.clamp(p.Y, -half.Y, half.Y),
		math.clamp(p.Z, -half.Z, half.Z)
	)
	return part.CFrame:PointToWorldSpace(clamped)
end

-- Studs from a point to the surface of a part's box (0 when the point is inside it).
function EggTargeting.DistanceToPart(part: BasePart, point: Vector3): number
	return (point - EggTargeting.ClosestPointOnPart(part, point)).Magnitude
end

-- The visible part of an egg whose box is nearest to a point, or nil if it has none.
function EggTargeting.NearestPartOf(egg: Instance, point: Vector3): BasePart?
	local nearest: BasePart? = nil
	local nearestDistance = math.huge
	for _, part in egg:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			local distance = EggTargeting.DistanceToPart(part, point)
			if distance < nearestDistance then
				nearest, nearestDistance = part, distance
			end
		end
	end
	return nearest
end

-- The point on the face of a part's box that faces `from`, straight under `point`, and
-- that face's outward normal. The face is the one `from` is furthest outside of (the
-- nearest one when `from` is inside the box); `point` is clamped to the face's edges, so
-- it lands on the face even when it's inside the box or off to one side.
function EggTargeting.ProjectOntoFacingFace(part: BasePart, from: Vector3, point: Vector3): (Vector3, Vector3)
	local cf = part.CFrame
	local size = part.Size
	local half = { size.X / 2, size.Y / 2, size.Z / 2 }
	local o = cf:PointToObjectSpace(from)
	local outside = { o.X, o.Y, o.Z }

	-- the axis `from` sticks out along the most, as a fraction of the box
	local axis, best = 1, -1
	for i = 1, 3 do
		local ratio = if half[i] > 0 then math.abs(outside[i]) / half[i] else 0
		if ratio > best then
			axis, best = i, ratio
		end
	end
	local sign = if outside[axis] < 0 then -1 else 1

	local p = cf:PointToObjectSpace(point)
	local onFace = { p.X, p.Y, p.Z }
	local normal = { 0, 0, 0 }
	for i = 1, 3 do
		if i == axis then
			onFace[i] = sign * half[i]
			normal[i] = sign
		else
			onFace[i] = math.clamp(onFace[i], -half[i], half[i])
		end
	end
	return cf:PointToWorldSpace(Vector3.new(onFace[1], onFace[2], onFace[3])),
		cf:VectorToWorldSpace(Vector3.new(normal[1], normal[2], normal[3]))
end

-- The closest egg within range of a point, and the part of it that is closest. accept
-- (optional) can turn eggs down, e.g. ones that are breaking.
function EggTargeting.FindNearest(
	origin: Vector3,
	range: number,
	ignore: { Instance },
	accept: ((Model) -> boolean)?
): (Model?, BasePart?)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore

	local bestEgg: Model? = nil
	local bestPart: BasePart? = nil
	local bestDistance = range
	for _, part in workspace:GetPartBoundsInRadius(origin, range, params) do
		local distance = EggTargeting.DistanceToPart(part, origin)
		if distance <= bestDistance then
			local egg = EggTargeting.FromPart(part)
			if egg and (not accept or accept(egg)) then
				bestEgg, bestPart, bestDistance = egg, part, distance
			end
		end
	end
	return bestEgg, bestPart
end

return EggTargeting
