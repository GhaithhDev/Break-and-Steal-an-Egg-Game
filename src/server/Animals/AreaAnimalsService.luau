--[[
	AreaAnimalsService

	The animals that pop out of a broken area egg - the thing players steal,
	carry, and get chased for. This is the public face other services require;
	the work lives in the modules under Animals/AreaAnimals:
	  AreaAnimalRegistry - who carries what, what's on the ground
	  AreaAnimalSpawner  - building the animal out of a broken egg
	  AreaAnimalGround   - lying on the ground: prompt, despawn clock, expiry
	  AreaAnimalCarry    - picking up, dropping, claiming
	  AreaAnimalRequests - the player's steal prompt and drop button

	Lifecycle of one animal:
	  1. SpawnFromEgg - BreakEggsService breaks an egg; the egg's animal
	     (AnimalsConfig.PetForEgg) appears on the same spot, anchored, with a
	     Steal prompt, its stats billboard and a despawn countdown
	     (AreaAnimalsConfig.DESPAWN_TIME_MIN..MAX, the "DespawnAt" attribute in
	     server time). Anyone can steal it.
	  2. Steal - welded above the thief's head. The clock pauses: the time left
	     moves to a "RemainingTime" attribute until it's put down again.
	  3. Drop - the drop button, death, a guard catch, a bat hit or the night
	     reset puts it back on the ground in front of the carrier, timer
	     resuming from what was left. Stealable again.
	  4. ClaimCarried - ZoneTrackerService takes it off a carrier crossing into
	     the Bases zone and grants it as an inventory animal.
	  5. Expiry - a ground animal whose DespawnAt passes just vanishes.

	GetCarried(rig) hands back the models a rig is carrying, each with the
	"Area" attribute EggGuardsService targets by and TreadmillService's carry
	slowdown reads.
]]

--//Modules
local AreaAnimalCarry = require(script.Parent.AreaAnimals.AreaAnimalCarry)
local AreaAnimalGround = require(script.Parent.AreaAnimals.AreaAnimalGround)
local AreaAnimalRegistry = require(script.Parent.AreaAnimals.AreaAnimalRegistry)
local AreaAnimalSpawner = require(script.Parent.AreaAnimals.AreaAnimalSpawner)

local AreaAnimalsService = {}

AreaAnimalsService.GetCarried = AreaAnimalRegistry.GetCarried
AreaAnimalsService.GetCarriedCount = AreaAnimalRegistry.GetCarriedCount
AreaAnimalsService.GetSlowestCarried = AreaAnimalRegistry.GetSlowestCarried

-- Called by BreakEggsService once an egg's break animation is done.
AreaAnimalsService.SpawnFromEgg = AreaAnimalSpawner.SpawnFromEgg

-- Everything involuntary - a guard catch, a bat hit, the night reset - drops
-- the whole load. Hands back the dropped animals' names.
AreaAnimalsService.ForceDrop = AreaAnimalCarry.DropAll

-- ZoneTrackerService claims a carrier's animals into the inventory.
AreaAnimalsService.ClaimCarried = AreaAnimalCarry.ClaimCarried

-- NestResetService's night reset, right after it has force-dropped every carrier.
AreaAnimalsService.ClearGroundAnimals = AreaAnimalGround.ClearGroundAnimals

return AreaAnimalsService
