--[[
	AreaAnimalRegistry

	Who is carrying which area animal, and which ones are lying on the ground.
	Pure bookkeeping - no instances are touched here.

	The carried table is "absent, never empty" like the old carried-egg table:
	a rig carrying nothing has no entry.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local CarrySpeedConfig = require(ReplicatedStorage.Shared.Configs.CarrySpeedConfig)

local AreaAnimalRegistry = {}

-- [rig] = { Model } - the animal(s) that rig is carrying. Absent when empty.
AreaAnimalRegistry.Carried = {} :: { [Model]: { Model } }
-- [animal] = true for every animal lying on the ground, waiting to be stolen
AreaAnimalRegistry.Ground = {} :: { [Model]: boolean }

-- The animals a rig is carrying. Always a list, empty when none.
function AreaAnimalRegistry.GetCarried(rig: Model): { Model }
	return AreaAnimalRegistry.Carried[rig] or {}
end

function AreaAnimalRegistry.GetCarriedCount(rig: Model): number
	local carried = AreaAnimalRegistry.Carried[rig]
	return if carried then #carried else 0
end

-- The carried animal from the harshest area, by CarrySpeedConfig's modifier -
-- the one that sets the carrier's walk speed, since the penalties don't stack.
function AreaAnimalRegistry.GetSlowestCarried(rig: Model): Model?
	local slowest: Model?, slowestModifier: number?
	for _, animal in AreaAnimalRegistry.GetCarried(rig) do
		local modifier = CarrySpeedConfig.GetModifier(animal:GetAttribute("Area"))
		if not slowestModifier or modifier < slowestModifier then
			slowest, slowestModifier = animal, modifier
		end
	end
	return slowest
end

-- Returns true when this is the rig's first carried animal.
function AreaAnimalRegistry.AddCarried(rig: Model, animal: Model): boolean
	local carried = AreaAnimalRegistry.Carried[rig]
	local isFirst = carried == nil
	if not carried then
		carried = {}
		AreaAnimalRegistry.Carried[rig] = carried
	end
	table.insert(carried, animal)
	return isFirst
end

-- Returns whether the rig was carrying it, and whether the rig is now empty.
function AreaAnimalRegistry.RemoveCarried(rig: Model, animal: Model): (boolean, boolean)
	local carried = AreaAnimalRegistry.Carried[rig]
	local index = carried and table.find(carried, animal)
	if not index then
		return false, false
	end
	table.remove(carried, index)
	if #carried > 0 then
		return true, false
	end
	AreaAnimalRegistry.Carried[rig] = nil
	return true, true
end

return AreaAnimalRegistry
