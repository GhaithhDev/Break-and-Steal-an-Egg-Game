--!strict
--[[
	EggBreakVFX

	The ForceField-Break burst on a breaking egg (PickaxesConfig.BreakVFX), timed
	to the moment it stops swelling and starts spinning away into nothing
	(EggBounce.Break's pop beat ending). EggBreakFXController calls Play as the
	break starts, on every device.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)

--//Packages
local ParticleBurst = require(ReplicatedStorage.Shared.Packages.ParticleBurst)

local playBreak = ParticleBurst.ModelBurst("ForceField-Break")

local EggBreakVFX = {}

function EggBreakVFX.Play(egg: Model)
	local cfg = PickaxesConfig.BreakVFX
	if not cfg.Enabled then
		return
	end
	local _, popEnd = PickaxesConfig.BreakTimes()
	task.delay(popEnd, function()
		if egg.Parent then
			playBreak(egg, cfg.SizePerStud)
		end
	end)
end

return EggBreakVFX
