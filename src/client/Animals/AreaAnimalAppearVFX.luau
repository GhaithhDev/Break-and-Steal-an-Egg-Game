--!strict
--[[
	AreaAnimalAppearVFX

	The burst where an animal broken out of an area egg appears, as its egg
	finishes poofing and it starts fading in (AreaAnimalFadeInController calls
	Play). ReplicatedStorage.Shared.Assets.VFX.Impact at the centre of the
	animal, sized to it (AreaAnimalsConfig.APPEAR_VFX_SIZE_PER_STUD). Played on
	every device, like the fade.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local AreaAnimalsConfig = require(ReplicatedStorage.Shared.Configs.AreaAnimalsConfig)

--//Packages
local ParticleBurst = require(ReplicatedStorage.Shared.Packages.ParticleBurst)

local playImpact = ParticleBurst.ModelBurst("Impact")

local AreaAnimalAppearVFX = {}

function AreaAnimalAppearVFX.Play(animal: Model)
	if AreaAnimalsConfig.APPEAR_VFX_ENABLED then
		playImpact(animal, AreaAnimalsConfig.APPEAR_VFX_SIZE_PER_STUD)
	end
end

return AreaAnimalAppearVFX
