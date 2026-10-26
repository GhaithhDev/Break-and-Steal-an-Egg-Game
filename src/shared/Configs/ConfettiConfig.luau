--[[
	ConfettiConfig

	Shared by both kinds of confetti: the screen-space shower
	(ConfettiController) and the in-world bursts (WorldConfetti).
]]

local ConfettiConfig = {}

ConfettiConfig.COLORS = {
	Color3.fromRGB(255, 0, 0),
	Color3.fromRGB(255, 0, 221),
	Color3.fromRGB(157, 0, 255),
	Color3.fromRGB(0, 187, 255),
	Color3.fromRGB(71, 238, 52),
	Color3.fromRGB(255, 176, 0),
	Color3.fromRGB(255, 255, 0),
}

-- WorldConfetti.Burst: four launchers low around a target (left, right, front
-- and back as the camera sees it) fire confetti up and inward over it; it
-- peaks above the target, then flutters down onto it, lands and fades.
ConfettiConfig.World = {
	PiecesPerSide = 25, -- per launcher, so 4x this in all
	PieceSize = Vector3.new(0.35, 0.03, 0.2), -- studs, before SizeVariation
	SizeVariation = 0.35, -- each piece is up to this fraction bigger or smaller
	-- Launchers sit this far out from the target's sides, as a fraction of its
	-- width, plus MinSideGap studs
	SideOffset = 0.5,
	MinSideGap = 2,
	-- The arc peaks this far above the target's top, as a fraction of its
	-- height (random between the two), plus MinRise studs
	RiseMin = 0.15,
	RiseMax = 0.4,
	MinRise = 3,
	Gravity = 70, -- studs/s^2 on the way up
	FallSpeed = 7, -- studs/s it settles to drifting down at
	AirDrag = 4, -- how fast it loses its sideways speed once it's falling (higher = lands closer to the target)
	Flutter = 2.2, -- studs/s it sways side to side while falling
	Spin = 9, -- radians/s it tumbles at, at most
	LandTime = 0.6, -- seconds it lies on the ground before fading
	FadeTime = 0.5,
	MaxLifetime = 6, -- seconds, whatever happens
	MaxDistance = 250, -- studs from the camera; further bursts aren't played
}

return ConfettiConfig
