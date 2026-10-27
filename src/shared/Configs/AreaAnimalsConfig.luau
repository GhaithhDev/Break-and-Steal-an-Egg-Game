--[[
	AreaAnimalsConfig

	The animals that pop out of a broken area egg (AreaAnimalsService): how long
	they wait to be stolen, the Steal prompt, and how a stolen one rides on its
	thief. Anyone can steal one; the area's guard chases whoever is carrying it
	until they cross into the Bases zone (ZoneTrackerService), where it's granted
	as an inventory animal to place in their base.
]]

local AreaAnimalsConfig = {}

-- Seconds a freshly broken-out animal waits on the ground before vanishing,
-- rolled uniformly between these. The clock pauses while it's being carried
-- and resumes from where it was if it's dropped.
AreaAnimalsConfig.DESPAWN_TIME_MIN = 30
AreaAnimalsConfig.DESPAWN_TIME_MAX = 40

-- How often (seconds) the server sweeps ground animals for expired timers
AreaAnimalsConfig.DESPAWN_SWEEP_INTERVAL = 0.25

-- Steal prompt on a ground animal
AreaAnimalsConfig.STEAL_PROMPT_ACTION_TEXT = "Steal"
AreaAnimalsConfig.STEAL_PROMPT_HOLD_DURATION = 0.3
AreaAnimalsConfig.STEAL_PROMPT_MAX_DISTANCE = 10
-- Slack on the server's own distance check over the prompt's, for latency
AreaAnimalsConfig.STEAL_DISTANCE_SLACK = 1.5

-- Studs between the top of the carrier's HumanoidRootPart and the bottom of
-- the animal riding above their head
AreaAnimalsConfig.CARRY_HEIGHT_ABOVE_ROOT = 3

-- How far in front of the carrier a dropped animal lands
AreaAnimalsConfig.DROP_OFFSET = 3

-- Seconds a freshly broken-out animal takes to fade in after its egg poofs
AreaAnimalsConfig.FADE_IN_TIME = 0.5

-- The burst that plays where it appears as it starts fading in
-- (AreaAnimalAppearVFX): ReplicatedStorage.Shared.Assets.VFX.Impact, each
-- emitter firing its EmitCount attribute. Sized to the animal: its particles are
-- SIZE_PER_STUD x the template's size for every stud of the animal's largest
-- side, so a big animal gets a big burst. The template's flare is tens of studs
-- wide and faces the camera, so much above this whites out the breaker's screen.
AreaAnimalsConfig.APPEAR_VFX_ENABLED = true
AreaAnimalsConfig.APPEAR_VFX_SIZE_PER_STUD = 0.03

return AreaAnimalsConfig
