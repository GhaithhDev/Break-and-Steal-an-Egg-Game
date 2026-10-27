--!strict
--[[
	EggBreakFXController

	The break and grow-in of area eggs, played on every device - not just the
	breaker's - off the attributes BreakEggsService / SpawnsEggsService put on
	the egg:

	  Breaking = true  -> squish, shiver, pop white and spin away (EggBounce.Break)
	                      with puffs and shell chips (EggPoof.Play), then the ForceField-Break
	                      burst as it spins away (EggBreakVFX). The server
	                      removes the egg PickaxesConfig.Break.Duration later.
	                      With a LuckMultiplier too, the egg first grows and
	                      shakes under its luck counter (EggLuck) for
	                      PickaxesConfig.LuckDuration(), then poofs under a
	                      burst of WorldConfetti.
	  SpawnedAt        -> a fresh egg rolled into an emptied nest (or a whole
	                      night reset) grows in (EggBounce.Appear / EggPoof.Appear)
	                      instead of popping into existence. Only when it arrived
	                      just now - an egg streaming in as you walk up to it was
	                      there all along and just shows up.

	Sounds are non-positional local cues, so only eggs near the local character
	make any.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)

--//Packages
local WorldConfetti = require(ReplicatedStorage.Shared.Packages.WorldConfetti)

--//Controllers
local EggBounce = require(script.Parent.EggBounce)
local EggBreakVFX = require(script.Parent.EggBreakVFX)
local EggLuck = require(script.Parent.EggLuck)
local EggPoof = require(script.Parent.EggPoof)
local PickaxeSounds = require(script.Parent.PickaxeSounds)
local SoundController = require(script.Parent.Parent.Sound.SoundController)

-- How recently (seconds, server time) an egg has to have spawned to grow in
local APPEAR_WINDOW = 1.5
-- Studs from the local character within which a break is heard
local SOUND_DISTANCE = 60

local EggBreakFXController = {}

local function IsNearLocalCharacter(egg: Model): boolean
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return false
	end
	return (egg:GetPivot().Position - root.Position).Magnitude <= SOUND_DISTANCE
end

local function PlayPoof(egg: Model)
	-- direction: from the camera, so the chips fly away from where you're watching
	local camera = workspace.CurrentCamera
	local direction = if camera then egg:GetPivot().Position - camera.CFrame.Position else nil

	EggPoof.Play(egg, direction)
	EggBounce.Break(egg)
	EggBreakVFX.Play(egg)

	if IsNearLocalCharacter(egg) then
		local chargeEnd, _, duration = PickaxesConfig.BreakTimes()
		task.delay(chargeEnd, PickaxeSounds.Play, "Chips")
		task.delay(duration, PickaxeSounds.Play, "Break")
	end
end

-- A SoundService.SFX sound by name (PickaxesConfig.Luck.Sounds); nil when
-- there's no such sound.
local function PlaySfx(name: string): Sound?
	local source = SoundService.SFX:FindFirstChild(name)
	return if source and source:IsA("Sound") then SoundController.PlayLocalSound(source) else nil
end

-- The luck show's cues while it grows: the riser once, the counter ticking on
-- a loop until the number lands, then the reveal.
local function PlayLuckSounds()
	local sounds = PickaxesConfig.Luck.Sounds
	PlaySfx(sounds.Riser)
	local ticking = PlaySfx(sounds.Ticking)
	if ticking then
		ticking.Looped = true
	end
	task.delay(PickaxesConfig.Luck.GrowTime, function()
		if ticking then
			ticking:Destroy()
		end
		PlaySfx(sounds.Reveal)
	end)
end

-- A lucky egg (LuckMultiplier) grows and shakes first, then poofs - the server
-- waits PickaxesConfig.LuckDuration() longer before removing it.
local function PlayBreak(egg: Model)
	local luck = egg:GetAttribute("LuckMultiplier")
	if typeof(luck) ~= "number" then
		PlayPoof(egg)
		return
	end
	local stopLuck = EggLuck.Play(egg, luck)
	local heard = IsNearLocalCharacter(egg)
	if heard then
		PlayLuckSounds()
	end
	task.delay(PickaxesConfig.LuckDuration(), function()
		stopLuck()
		if egg.Parent then
			if heard then
				PlaySfx(PickaxesConfig.Luck.Sounds.Poof)
			end
			-- measured before the poof starts shrinking it: rains on the grown egg
			WorldConfetti.Burst(egg:GetBoundingBox())
			PlayPoof(egg)
		end
	end)
end

local function PlayAppear(egg: Model)
	local cfg = PickaxesConfig.Respawn
	if not cfg.Enabled then
		return
	end
	local gather = if cfg.Puffs > 0 then cfg.Gather else 0
	-- before Appear, while the egg is still its full size, so the puffs know how big it is
	EggPoof.Appear(egg, gather)
	EggBounce.Appear(egg, gather)
	if gather > 0 and IsNearLocalCharacter(egg) then
		task.delay(gather, PickaxeSounds.Play, "Respawn")
	end
end

local function Bind(instance: Instance)
	if not instance:IsA("Model") then
		return
	end
	local egg = instance

	local spawnedAt = egg:GetAttribute("SpawnedAt")
	if typeof(spawnedAt) == "number" and workspace:GetServerTimeNow() - spawnedAt <= APPEAR_WINDOW then
		PlayAppear(egg)
	end

	if egg:GetAttribute("Breaking") then
		EggBounce.Hide(egg) -- streamed in mid-poof
		return
	end
	local connection
	connection = egg:GetAttributeChangedSignal("Breaking"):Connect(function()
		if egg:GetAttribute("Breaking") then
			connection:Disconnect()
			PlayBreak(egg)
		end
	end)
end

function EggBreakFXController.Start()
	CollectionService:GetInstanceAddedSignal(Tags.AreaEgg):Connect(Bind)
	for _, egg in CollectionService:GetTagged(Tags.AreaEgg) do
		Bind(egg)
	end
end

return EggBreakFXController
