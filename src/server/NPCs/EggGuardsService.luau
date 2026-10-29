--[[
	EggGuardsService

	Spawns one guard per Workspace.Functional.EggGuardsSpawnPositions part and
	runs a simple 3-state behavior on top of PathfindingAgent:

	  Wandering -> nothing to chase; walk to a random point on this guard's
	               territory, stand for a short random pause, pick the next
	               point, repeat. The default mode - and the way home after a
	               chase, since every point it picks is on its own floor.
	  Chasing   -> some alive player is carrying an animal stolen from this
	               guard's area (AreaAnimalsService), wherever they are on the
	               map; chase the closest one, and drop the chase the instant
	               they no longer carry one (the leash in moveChasingGuard).
	               Everyone else is ignored.
	  Frozen    -> the FreezeGuards dev product (FreezeAll below): held dead
	               still under an ice crystal for FREEZE_DURATION, then handed
	               back to whatever mode it was in. Not a decision think() can
	               make - only FreezeAll enters it and only thawGuard leaves it.

	"Territory" is a real place, not a label: the workspace.Functional
	.SpawnEggFloors part named after the guard's Area attribute - that area's
	walkable ground - judged in XZ with a height cap
	(AreaEggsService.IsPositionInArea). It's where the guard wanders; chasing
	isn't bounded by it. A guard whose area has no floor part warns once at
	spawn and stands still between chases.

	Each mode has its own animation (state.animations, built per-guard at
	spawn: "<GuardName>Run" for Chasing, "<GuardName>Walk" for Wandering);
	setMode swaps between them on every transition. A wander pause just stops
	the Walk clip and resumes it when the guard sets off again.

	Catching an intruder force-drops the animal they're carrying
	(AreaAnimalsService.ForceDrop - it lands on the ground with its despawn
	timer still running, free for anyone to steal again), briefly stuns them
	and shoves them a fixed distance toward the bases, and puts them on this guard's CATCH_COOLDOWN so they aren't
	re-acquired the frame they hit the ground. The chase ends when the target
	no longer carries one of this area's animals - dropped, caught, or banked
	at the Bases border by ZoneTrackerService.

	Chasing is the one mode that doesn't use PathfindingAgent at all: a guard
	entering it anchors its root and is driven straight at its target by
	stepChase, one shared Heartbeat loop over every Chasing guard, at that
	guard's own WalkSpeed. The aim point is predicted from a few frames of
	tracked target positions plus the player's ping, because the position the
	server reads for a client-owned character is always a little stale. The
	same per-frame loop runs the leash, so dropping or banking the animal ends
	a chase within one Heartbeat rather than one think.
	Wandering still steers through PathfindingAgent, so
	spawn/despawn/loop plumbing (shared with any future pathfinding NPC
	service) still lives there; everything below is egg-guard-specific.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local PathfindingAgent = require(script.Parent.PathfindingAgent)

--//Configs
local CarrySpeedConfig = require(ReplicatedStorage.Shared.Configs.CarrySpeedConfig)
local EggGuardsConfig = require(ReplicatedStorage.Shared.Configs.EggGuardsConfig)
local PainPointOffersConfig = require(ReplicatedStorage.Shared.Configs.PainPointOffersConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Modules
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)
local ReplicatedTween = require(ReplicatedStorage.Shared.Modules.ReplicatedTween)
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Services
local AnimationService = require(ServerScriptService.Server.Animation.AnimationService)
local AreaEggsService = require(ServerScriptService.Server.Eggs.AreaEggsService)
local AreaAnimalsService = require(ServerScriptService.Server.Animals.AreaAnimalsService)
local KnockbackService = require(ServerScriptService.Server.Combat.KnockbackService)
local PainPointOffersService = require(ServerScriptService.Server.Monetization.PainPointOffersService)

local EggGuardAssets = ReplicatedStorage.Shared.Assets.Animals
local IceCrystalTemplate = ReplicatedStorage.Shared.Assets.IceCrystal -- Model whose PrimaryPart is the single crystal MeshPart

-- The difficulty billboard (e.g. "😱 Nightmare") authored, disabled, on each
-- guard species' template. The same templates are cloned as base animals and pets too, so it
-- stays off there and only a spawned guard switches it on.
local DIFFICULTY_GUI_NAME = "Difficulty"

local EggGuardsService = {}

local eggGuardsFolder: Folder?

-- Where the freeze crystals live. Deliberately NOT eggGuardsFolder: the
-- client's GuardAlertController treats every Model child of that folder as a
-- guard to hang a highlight and "!" off.
local iceCrystalsFolder: Folder?

-- Every live guard, [Model] = state - the only enumeration of guards there
-- is (chasingGuards below only holds the ones mid-chase). PathfindingAgent
-- fills it in SpawnNPC (opts.registry) and clears it in DespawnNPC.
local guardStates: { [Model]: any } = {}

-- Ignores Y - a guard's root sits at a different height than a player's, so
-- raw Vector3 distance stays large even when they're standing right next to
-- each other.
local function horizontalDistance(a: Vector3, b: Vector3): number
	return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

------------------------------------------------------------------------
-- TERRITORY + CATCH COOLDOWN
------------------------------------------------------------------------

-- state.catchCooldowns: [rig Model] = os.clock() at which this guard may
-- target it again. Lives on the guard's state rather than service-wide, so it
-- dies with the guard and another area's guard is never affected. Pruned on
-- every read - an entry outlives its expiry by at most one think, and one
-- whose rig was destroyed (respawn/leave) goes on the first sweep after;
-- nothing to hook on PlayerRemoving because the keys are characters, not
-- players.
local function pruneCatchCooldowns(state, now: number)
	for rig, expiresAt in state.catchCooldowns do
		if now >= expiresAt or not rig.Parent then
			state.catchCooldowns[rig] = nil -- nil-ing the current key mid-traversal is fine in Luau
		end
	end
end

local function isOnCatchCooldown(state, rig: Model, now: number): boolean
	local expiresAt = state.catchCooldowns[rig]
	return expiresAt ~= nil and now < expiresAt
end

local function startCatchCooldown(state, rig: Model)
	state.catchCooldowns[rig] = os.clock() + EggGuardsConfig.CATCH_COOLDOWN
end

-- The one definition of "someone this guard should be after", shared by
-- think() (acquire / keep) and the per-frame leash in moveChasingGuard so the
-- two can never disagree about a target: alive, not just caught by this
-- guard, and carrying at least one egg from this guard's area. Dropping or
-- banking those eggs mid-chase fails the carry check, so the leash ends the
-- chase that same frame.
local function isValidTarget(state, root: BasePart, now: number): boolean
	local rig = root.Parent
	if not rig then
		return false
	end
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false
	end
	if isOnCatchCooldown(state, rig, now) then
		return false
	end
	for _, animal in AreaAnimalsService.GetCarried(rig) do
		if animal:GetAttribute("Area") == state.area then
			return true
		end
	end
	return false
end

------------------------------------------------------------------------
-- CHASE REGISTRY + TARGET PREDICTION
------------------------------------------------------------------------

-- Every guard currently in Chasing, driven by stepChase once per frame.
-- Maintained inside setMode alone, so a guard can never be in the mode without
-- being in the set (or the other way round).
local chasingGuards: { [any]: boolean } = {}

-- [BasePart] = { positions: {Vector3}, times: {number}, head: number, count: number, velocity: Vector3 }
-- Keyed by the target part rather than by guard: three guards chasing the same
-- player read one shared velocity estimate, sampled once per frame.
local targetHistory: { [BasePart]: any } = {}

local function resetHistory(entry, position: Vector3, now: number)
	entry.positions = { position }
	entry.times = { now }
	entry.head = 1
	entry.count = 1
	entry.velocity = Vector3.zero
end

-- One sample per frame per tracked target. Velocity is measured across the
-- whole window instead of the last frame alone: a client-owned character
-- replicates unevenly, and a single jittery frame barely moves a window
-- average while it would swing a frame-to-frame delta wildly.
local function updateTargetHistory(part: BasePart, now: number)
	local entry = targetHistory[part]
	local position = part.Position

	if not entry then
		entry = {}
		targetHistory[part] = entry
		resetHistory(entry, position, now)
		return
	end

	-- A stalled frame or a respawn/teleport makes every speed derived across
	-- it garbage, so the window restarts from this sample rather than
	-- averaging through the gap.
	local lastTime = entry.times[entry.head]
	local lastPosition = entry.positions[entry.head]
	if
		now - lastTime > EggGuardsConfig.CHASE_MAX_SAMPLE_GAP
		or (position - lastPosition).Magnitude > EggGuardsConfig.CHASE_TELEPORT_DISTANCE
	then
		resetHistory(entry, position, now)
		return
	end

	local samples = EggGuardsConfig.CHASE_HISTORY_SAMPLES
	local head = entry.head % samples + 1
	entry.head = head
	entry.positions[head] = position
	entry.times[head] = now
	entry.count = math.min(entry.count + 1, samples)

	-- Oldest sample still in the window: index 1 while the ring is filling
	-- (samples land in order from 1), the next slot due to be overwritten once
	-- it's full.
	local oldest = if entry.count < samples then 1 else head % samples + 1
	local span = now - entry.times[oldest]
	if span <= 0 then
		entry.velocity = Vector3.zero
		return
	end

	-- Flat: guards chase along the ground, so vertical motion (a jump) would
	-- only ever aim the prediction into the floor or the sky.
	local delta = position - entry.positions[oldest]
	entry.velocity = Vector3.new(delta.X, 0, delta.Z) / span
end

-- Where the target is heading, not where it was: the measured window velocity
-- carried forward by the prediction time plus the player's ping, which is how
-- stale the position we just read already is. `player` is optional purely
-- defensively (a character mid-removal can briefly have no player) - with no
-- player there's no ping term.
local function getPredictedPosition(part: BasePart, player: Player?, fromPosition: Vector3): Vector3
	local entry = targetHistory[part]
	if not entry then
		return part.Position
	end

	local lead = EggGuardsConfig.CHASE_PREDICTION_TIME
	if player then
		lead += player:GetNetworkPing()
	end

	-- Two clamps, tighter one wins. CHASE_MAX_PREDICTION stops a sharp turn
	-- from flinging the aim point wide; the distance clamp stops it from
	-- crossing behind the guard. Players run at WalkSpeed 50 and up, so the
	-- raw offset is routinely 10+ studs - without this, a carrier closing in
	-- puts the aim point on the far side of the guard and it turns around and
	-- sprints away from someone standing right in front of it. Leaving
	-- CATCH_DISTANCE of room keeps the aim point ahead of the guard rather
	-- than exactly on it.
	local maxOffset = math.min(
		EggGuardsConfig.CHASE_MAX_PREDICTION,
		math.max(0, horizontalDistance(part.Position, fromPosition) - EggGuardsConfig.CATCH_DISTANCE)
	)

	local offset = entry.velocity * lead
	if offset.Magnitude > maxOffset then
		offset = offset.Unit * maxOffset
	end
	return part.Position + offset
end

-- Stops the outgoing mode's animation and resumes the incoming one, via the
-- per-mode animation names built once in state.animations at spawn time
-- (state.animations.Chasing = "<GuardName>Run", etc.) - a plain lookup.
-- Frozen is the exception: it has no clip of its own and instead holds the
-- outgoing one mid-pose (see below).
local function setMode(state, newMode: string)
	if state.mode == newMode then return end

	local previousMode = state.mode
	local previousAnimation = state.animations[previousMode]
	local nextAnimation = state.animations[newMode]
	state.mode = newMode
	state.model:SetAttribute("Mode", newMode)

	if newMode == "Frozen" then
		-- Hold the outgoing clip where it is instead of stopping it - a frozen
		-- guard should look stopped dead mid-stride, not snapped back to its
		-- bind pose. Remembered so the thaw can un-pause it, along with the
		-- mode to hand back to.
		state.frozenAnimation = previousAnimation
		state.modeBeforeFreeze = previousMode
		if previousAnimation then
			AnimationService.AdjustSpeed(state.model, previousAnimation, 0)
		end
	else
		if previousMode == "Frozen" then
			-- Un-pause explicitly: the client's Resume is a bare track:Play(),
			-- which isn't guaranteed to reset a 0 speed on a track that's still
			-- technically playing. Then treat the held clip as the outgoing one
			-- so the generic swap below stops it or keeps it as appropriate.
			previousAnimation = state.frozenAnimation
			state.frozenAnimation = nil
			if previousAnimation then
				AnimationService.AdjustSpeed(state.model, previousAnimation, 1)
			end
		end
		if previousAnimation and previousAnimation ~= nextAnimation then
			AnimationService.Stop(state.model, previousAnimation)
		end
		if nextAnimation then
			AnimationService.Resume(state.model, nextAnimation)
		end
	end

	-- Every entry into Wandering (after a chase, a catch, a thaw) starts a
	-- fresh walk from wherever the guard now stands. Clearing the pause too
	-- matters: the swap above just resumed the Walk clip, and a leftover pause
	-- would hold the guard still while it plays.
	if newMode == "Wandering" then
		state.wanderTarget = nil
		state.wanderStartedAt = nil
		state.wanderPauseUntil = nil
	end

	-- Only Chasing is in the per-frame chase set - a frozen guard mustn't be
	-- stepped, leashed or allowed to catch.
	if newMode == "Chasing" then
		chasingGuards[state] = true
	elseif previousMode == "Chasing" then
		chasingGuards[state] = nil
	end

	-- Chasing and Frozen both own the root outright: anchored - placed by
	-- stepChase every frame for one, held dead still for the other - so the
	-- Humanoid and SimplePath have to be told to let go first (StopPath
	-- cancels both the path and the MoveTo it issues directly, either of which
	-- would keep fighting the anchor). Handing the root back on the way out of
	-- either is what keeps a guard from staying stuck mid-map. Judged on both
	-- sides at once so Chasing <-> Frozen keeps the anchor without a gap.
	local ownsRoot = newMode == "Chasing" or newMode == "Frozen"
	local ownedRoot = previousMode == "Chasing" or previousMode == "Frozen"
	if ownsRoot then
		PathfindingAgent.StopPath(state)
		--ModelUtils.AnchorModel(state.model)
		state.root.Anchored = true
	elseif ownedRoot then
		--ModelUtils.UnAnchorModel(state.model)
		state.root.Anchored = false
		state.lastPathTarget = nil -- path from wherever it actually stopped, not from a stale target
	end
end

-- Every alive player carrying one of this guard's area's eggs, minus anyone
-- it caught within the last CATCH_COOLDOWN.
local function getIntrudersInArea(state): { { player: Player, root: BasePart } }
	local now = os.clock()
	pruneCatchCooldowns(state, now)

	local result = {}
	for _, plr in Players:GetPlayers() do
		local character = plr.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not root then
			continue
		end
		if not isValidTarget(state, root, now) then
			continue
		end

		table.insert(result, { player = plr, root = root })
	end
	return result
end

-- Closest intruder - no detection range, this guard will chase a carrier of
-- its eggs from anywhere on the map.
local function getClosestIntruderRoot(state): BasePart?
	local bestRoot: BasePart? = nil
	local bestDist = math.huge

	for _, entry in getIntrudersInArea(state) do
		local dist = horizontalDistance(entry.root.Position, state.root.Position)
		if dist < bestDist then
			bestDist = dist
			bestRoot = entry.root
		end
	end

	return bestRoot
end

-- Alert cue for the player a guard just started chasing, followed by the
-- chase-start cue only if that guard is still after them a moment later.
local function playChaseCues(state, target: BasePart)
	local player = Players:GetPlayerFromCharacter(target.Parent)
	if not player then return end

	local playLocalSound = Net:RemoteEvent(RemoteConfig.Sounds.PlayLocalSound.Name)
	playLocalSound:FireClient(player, "Alert")

	task.delay(EggGuardsConfig.CHASE_START_SOUND_DELAY, function()
		if state.target == target and player.Parent and state.mode == "Chasing" then
			playLocalSound:FireClient(player, "ChaseStart")
		end
	end)
end

-- The guard's base chase speed (studs/s), before stepChase's distance bonus.
-- Each species' speed is authored as its template Humanoid's WalkSpeed (the
-- Goose is deliberately faster than the Chicken), captured at spawn as
-- state.chaseSpeed - the live Humanoid walks at WANDER_SPEED on its floor.
local function getChaseSpeed(state): number
	return (state.chaseSpeed or 16) * EggGuardsConfig.CHASE_SPEED_MULTIPLIER
end

-- Ragdolls/shoves the target toward the bases, force-drops whatever animal
-- they're carrying, puts them on this guard's catch cooldown and sends the
-- guard back to wandering - called once a Chasing guard gets within
-- CATCH_DISTANCE. Only carriers are ever chased.
local function catchTarget(state, target: BasePart)
	local rig = target.Parent :: Model

	-- Read before the drop clears it: the eggs' slowdown is part of why they
	-- got caught, so the Speed offer below has to cover it. The slowest one is
	-- what was actually setting their speed (see TreadmillService).
	local carriedAnimal = AreaAnimalsService.GetSlowestCarried(rig)
	local carryModifier = CarrySpeedConfig.GetModifier(carriedAnimal and carriedAnimal:GetAttribute("Area"))

	AreaAnimalsService.ForceDrop(rig)

	-- A character mid-removal can briefly have no player - only a real player
	-- has anyone to tell.
	local victim = Players:GetPlayerFromCharacter(rig)
	if victim then
		Notify.Send(victim, "error", "A guard caught you!")
		Net:RemoteEvent(RemoteConfig.UIEffects.FlashScreen.Name):FireClient(victim, "Red")
		PainPointOffersService.OfferSpeed(victim, getChaseSpeed(state), carryModifier, PainPointOffersConfig.CAUGHT_PROMPT_DELAY)
	end

	-- A fixed shove toward the bases rather than away from the guard: away
	-- from the guard could point off the edge of the map.
	KnockbackService.RagdollAndPush(
		rig,
		EggGuardsConfig.KNOCKBACK_DIRECTION,
		EggGuardsConfig.KNOCKBACK_DISTANCE,
		EggGuardsConfig.KNOCKBACK_PUSH_TIME,
		EggGuardsConfig.KNOCKBACK_ARC_HEIGHT,
		EggGuardsConfig.STUN_DURATION
	)

	-- Registered before the mode change so the very next think() already
	-- skips this rig - otherwise a guard could re-lock onto the victim it's
	-- still standing on top of.
	startCatchCooldown(state, rig)
	state.target = nil
	setMode(state, "Wandering")
end

------------------------------------------------------------------------
-- CHASE: drives every Chasing guard directly, once per frame
------------------------------------------------------------------------

-- Steps a single guard toward its predicted aim point. No Humanoid, no
-- pathfinding, no LOS: the guard walks the straight line, through geometry if
-- geometry is in the way.
local function moveChasingGuard(state, deltaTime: number)
	local model = state.model
	local root = state.root
	if not (model.Parent and root.Parent) then
		chasingGuards[state] = nil
		return
	end

	local target = state.target
	if not (target and target.Parent) then
		return -- target gone; hold still until the next think() re-decides the mode
	end

	-- The leash: the moment the target stops being valid - no longer carrying
	-- one of this area's eggs, dead - the guard drops it
	-- *this frame* instead of waiting up to THINK_INTERVAL_MAX for think():
	-- at chase speed that's several studs of "why is it still coming?" past
	-- the border. Through setMode, never chasingGuards[state] = nil directly,
	-- to keep the registry invariant; clearing the current key while
	-- stepChase iterates is fine and is exactly what catchTarget does below.
	if not isValidTarget(state, target, os.clock()) then
		state.target = nil
		setMode(state, "Wandering")
		return
	end

	local position = model:GetPivot().Position

	-- Contact is judged on the target's real position - the prediction exists
	-- to steer toward, not to catch at.
	if
		horizontalDistance(target.Position, position)
		<= EggGuardsConfig.CATCH_DISTANCE + ModelUtils.GetModelLength(model) / 2
	then
		catchTarget(state, target)
		return
	end

	local aim = getPredictedPosition(target, Players:GetPlayerFromCharacter(target.Parent), position)
	local flat = Vector3.new(aim.X - position.X, 0, aim.Z - position.Z)
	local flatDistance = flat.Magnitude
	if flatDistance < 1e-3 then
		return
	end
	local direction = flat / flatDistance

	local speed = getChaseSpeed(state)

	local chaseMulti
	if flatDistance < EggGuardsConfig.NORMAL_SPEED_AT then
		chaseMulti = 1
	else
		chaseMulti = math.max(flatDistance / EggGuardsConfig.INCREASE_SPEED_EVERY,1)
	end

	speed += chaseMulti
	-- Clamped to the remaining distance: stepping past the aim point every
	-- frame is what would make a guard jitter back and forth on top of it.
	local step = math.min(speed * deltaTime, flatDistance)

	-- yPosition is only recorded RECORD_Y_AFTER seconds after spawn; a chase
	-- inside that window (someone already on the floor at server start) holds
	-- the current height until then.
	local newPosition = Vector3.new(
		position.X + direction.X * step,
		state.yPosition or position.Y,
		position.Z + direction.Z * step
	)

	local goalCFrame = CFrame.lookAt(newPosition, newPosition + direction)

	-- Capped turn rate, so a target cutting sideways makes the guard arc into
	-- the turn instead of snapping to face the new heading in one frame.
	local look = root.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude > 1e-3 then
		local angle = math.acos(math.clamp(flatLook.Unit:Dot(direction), -1, 1))
		local maxTurn = EggGuardsConfig.CHASE_TURN_SPEED * deltaTime
		if angle > maxTurn then
			local fromCFrame = CFrame.lookAt(newPosition, newPosition + flatLook.Unit)
			goalCFrame = fromCFrame:Lerp(goalCFrame, maxTurn / angle)
		end
	end

	model:PivotTo(goalCFrame)
end

-- One Heartbeat connection for the whole service (RenderStepped is client-only),
-- iterating a set that's empty whenever nobody's standing in a guarded area.
local function stepChase(deltaTime: number)
	if next(chasingGuards) == nil then
		-- Nobody's chasing, so nothing below would ever prune these - and each
		-- one holds a reference to a root part that may already be destroyed.
		if next(targetHistory) ~= nil then
			table.clear(targetHistory)
		end
		return
	end

	local now = os.clock()

	-- Sample every distinct target once before anyone moves, so guards sharing
	-- a target share one velocity estimate instead of each rebuilding it.
	local activeTargets: { [BasePart]: boolean } = {}
	for state in chasingGuards do
		local target = state.target
		if target and target.Parent and not activeTargets[target] then
			activeTargets[target] = true
			updateTargetHistory(target, now)
		end
	end
	for part in targetHistory do
		if not activeTargets[part] then
			targetHistory[part] = nil -- chase ended, or the character was removed
		end
	end

	for state in chasingGuards do
		local ok, err = pcall(moveChasingGuard, state, deltaTime)
		if not ok then
			warn("[EggGuardsService] chase error:", err)
		end
	end
end

------------------------------------------------------------------------
-- THINK: pick target + decide state
------------------------------------------------------------------------

local function think(state)
	-- FreezeAll owns the guard until thawGuard hands it back - no target
	-- acquisition, no egg spotting, no drifting home.
	if state.mode == "Frozen" then return end

	local root = state.root
	if not root or not root.Parent then return end
	-- Rebuilt every think so newly-joined players are excluded from LOS
	-- blocking, same as the crowd-exclude reasoning in PathfindingAgent.
	state._losParams = PathfindingAgent.BuildLosParams(state.model, { eggGuardsFolder })

	local target = getClosestIntruderRoot(state)
	if target then
		state.target = target
		if state.mode ~= "Chasing" then
			playChaseCues(state, target)
		end
		setMode(state, "Chasing")
		return
	end
	state.target = nil

	setMode(state, "Wandering")
end

------------------------------------------------------------------------
-- LOCOMOTE: move (runs more often than think)
------------------------------------------------------------------------

-- A random point on this guard's floor, preferring one at least
-- WANDER_MIN_DISTANCE away so a pause isn't followed by a one-step shuffle.
-- Gives up after a few rolls (a small floor may have no such point) and takes
-- the last one. nil when the area has no floor part.
local function pickWanderTarget(state): Vector3?
	local point: Vector3? = nil
	for _ = 1, 5 do
		point = AreaEggsService.GetRandomFloorPoint(state.area, EggGuardsConfig.WANDER_EDGE_MARGIN)
		if not point or horizontalDistance(point, state.root.Position) >= EggGuardsConfig.WANDER_MIN_DISTANCE then
			break
		end
	end
	return point
end

-- Stands the guard still at (or near) its wander point for a random pause.
-- The Walk clip stops for the duration - walking in place reads worse than
-- the bind pose.
local function startWanderPause(state)
	state.wanderTarget = nil
	state.wanderStartedAt = nil
	state.wanderPauseUntil = os.clock()
		+ EggGuardsConfig.WANDER_PAUSE_MIN
		+ math.random() * (EggGuardsConfig.WANDER_PAUSE_MAX - EggGuardsConfig.WANDER_PAUSE_MIN)
	PathfindingAgent.StopPath(state)
	AnimationService.Stop(state.model, state.animations.Wandering)
end

local function wander(state)
	local now = os.clock()

	if state.wanderPauseUntil then
		if now < state.wanderPauseUntil then
			PathfindingAgent.StopPath(state)
			return
		end
		state.wanderPauseUntil = nil
		AnimationService.Resume(state.model, state.animations.Wandering)
	end

	if not state.wanderTarget then
		state.wanderTarget = pickWanderTarget(state)
		state.wanderStartedAt = now
		if not state.wanderTarget then
			PathfindingAgent.StopPath(state) -- no floor to wander on
			return
		end
	end

	-- A chase can end anywhere on the map. Off its own floor the guard hurries
	-- home at its chase speed, and the give-up clock doesn't run - the walk
	-- home takes as long as it takes. Over its floor (XZ only - a big guard's
	-- root rides well above AREA_MAX_HEIGHT) it strolls.
	local isHome = AreaEggsService.IsPositionInArea(state.root.Position, state.area, 0)
	if state.humanoid then
		state.humanoid.WalkSpeed = if isHome then EggGuardsConfig.WANDER_SPEED else state.chaseSpeed
	end
	if not isHome then
		state.wanderStartedAt = now
	end

	-- Arrived, or stuck on something long enough that it's never going to.
	if
		horizontalDistance(state.wanderTarget, state.root.Position) <= EggGuardsConfig.ARRIVE_EPSILON
		or now - state.wanderStartedAt >= EggGuardsConfig.WANDER_MAX_WALK_TIME
	then
		startWanderPause(state)
		return
	end

	PathfindingAgent.MoveToward(state, state.wanderTarget, { repathDistance = EggGuardsConfig.REPATH_DISTANCE })
end

local function locomote(state)

	local root = state.root
	if not root or not root.Parent then return end
	local humanoid = state.humanoid
	if not humanoid or humanoid.Health <= 0 then return end

	-- Chasing steers itself every frame in stepChase, off this loop entirely;
	-- Frozen holds still (root anchored and path stopped on the way in).
	if state.mode == "Chasing" or state.mode == "Frozen" then
		return
	end

	wander(state)
end

------------------------------------------------------------------------
-- FREEZE: FreezeGuards dev product - every guard held under an ice crystal
------------------------------------------------------------------------

local frozenUntil = 0 -- os.clock() deadline of the current freeze; 0 = none
local freezeGeneration = 0 -- bumped per FreezeAll so a superseded thaw timer stands down
local frozenGuards: { [any]: boolean } = {} -- states frozen by FreezeAll, each owning a crystal

-- Wraps the guard in a clone of the IceCrystal mesh, popped out from its
-- centre. Sized per axis from the bounding box (see FREEZE_CRYSTAL_PADDING in
-- the config for why not a uniform scale). Server-side the rig is always in
-- its bind pose - animations only ever play on clients - so this is the
-- upright, standing box, oriented to the root's yaw: exactly the frame the
-- crystal should sit in. A mid-stride pose on the client is comfortably
-- covered by the padding.
local function spawnIceCrystal(state)
	local template = IceCrystalTemplate.PrimaryPart or IceCrystalTemplate:FindFirstChildWhichIsA("BasePart")
	if not template then
		warn("EggGuardsService: Shared.Assets.IceCrystal has no BasePart - guards freeze with no crystal")
		return
	end

	local boxCFrame, boxSize = state.model:GetBoundingBox()
	if boxSize.Magnitude <= 0 then
		-- Nothing to wrap: a guard whose area isn't built yet spawns over the
		-- void and loses every part to FallenPartsDestroyHeight, leaving an
		-- empty Model. It still freezes (harmless) but gets no crystal.
		return
	end
	local finalSize = (boxSize * EggGuardsConfig.FREEZE_CRYSTAL_PADDING):Max(EggGuardsConfig.FREEZE_CRYSTAL_MIN_SIZE)

	-- The asset is authored as a loose physical prop (unanchored, solid); here
	-- it's pure set dressing - a solid T-Rex-sized crystal would wall off half
	-- the area and swallow every raycast.
	local crystal = template:Clone()
	crystal.Name = "IceCrystal"
	crystal.Anchored = true
	crystal.CanCollide = false
	crystal.CanQuery = false
	crystal.CanTouch = false
	crystal.CFrame = boxCFrame
	crystal.Size = finalSize * EggGuardsConfig.FREEZE_CRYSTAL_POP_START_SCALE
	crystal.Parent = iceCrystalsFolder
	state.iceCrystal = crystal

	ReplicatedTween.Tween(
		crystal,
		TweenInfo.new(EggGuardsConfig.FREEZE_CRYSTAL_POP_TIME, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = finalSize }
	)
end

-- Fade-then-destroy, the same idiom as GrowingEggsService's hatch explode.
-- ReplicatedTween keeps one live tween per instance, so a melt landing while
-- the pop is still running simply takes over from it.
local function meltIceCrystal(state)
	local crystal = state.iceCrystal
	state.iceCrystal = nil
	if not (crystal and crystal.Parent) then
		return
	end

	local fadeTime = EggGuardsConfig.FREEZE_CRYSTAL_FADE_TIME
	ReplicatedTween.Tween(
		crystal,
		TweenInfo.new(fadeTime, Enum.EasingStyle.Linear, Enum.EasingDirection.Out),
		{ Transparency = 1 }
	)
	task.delay(fadeTime, function()
		if crystal.Parent then
			crystal:Destroy()
		end
	end)
end

-- Hands one guard back to its pre-freeze mode, then re-decides on the spot
-- rather than waiting a think: 15 seconds is plenty for the intruder to have left,
-- the egg to have been taken, etc. The crystal always melts, even for a
-- guard that despawned mid-freeze and so no longer has a mode to restore.
local function thawGuard(state)
	frozenGuards[state] = nil
	meltIceCrystal(state)
	if not (state._alive and state.model.Parent) or state.mode ~= "Frozen" then
		return
	end
	setMode(state, state.modeBeforeFreeze or "Wandering")
	pcall(think, state)
end

-- Freezes every live guard for `duration` seconds. A call landing mid-freeze
-- restarts the window from now (the guards are already frozen and keep
-- their crystals; only the deadline moves) - the generation counter is what
-- stops the earlier call's timer from thawing them early.
function EggGuardsService.FreezeAll(duration: number)
	freezeGeneration += 1
	local generation = freezeGeneration
	frozenUntil = os.clock() + duration

	for _, state in guardStates do
		if state.mode ~= "Frozen" and state._alive and state.model.Parent then
			setMode(state, "Frozen")
			frozenGuards[state] = true
			spawnIceCrystal(state)
		end
	end

	task.delay(duration, function()
		if generation ~= freezeGeneration then
			return -- a later purchase restarted the window; its own timer thaws
		end
		frozenUntil = 0
		for state in frozenGuards do -- nil-ing the current key mid-traversal is fine in Luau
			local ok, err = pcall(thawGuard, state)
			if not ok then
				warn("[EggGuardsService] thaw error:", err)
			end
		end
	end)
end

-- Seconds left on the current freeze (0 when none) - what FreezeGuardsService
-- mirrors into the workspace attribute the ActiveBoosts HUD row reads.
function EggGuardsService.GetFreezeRemaining(): number
	return math.max(0, frozenUntil - os.clock())
end

------------------------------------------------------------------------
-- SPAWN
------------------------------------------------------------------------

local function getAgentRadius(model: Model)
	return model:GetExtentsSize().X / 2
end

local function getAgentHeight(model: Model)
	return model:GetExtentsSize().Y
end

local function showDifficulty(model: Model)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BillboardGui") and descendant.Name == DIFFICULTY_GUI_NAME then
			descendant.Enabled = true
		end
	end
end

local function spawnEggGuardAt(part: BasePart)
	local template = EggGuardAssets:FindFirstChild(part.Name)
	if not template or not template:IsA("Model") then
		warn(`EggGuardsService: "{part.Name}" has no matching template under Assets.EggGuard - skipping`)
		return
	end

	local area = part:GetAttribute("Area")
	if not area then
		warn(`EggGuardsService: "{part.Name}" has no Area attribute set - skipping`)
		return
	end

	local params = {
		AgentRadius = getAgentRadius(template),
		AgentHeight = getAgentHeight(template),
		AgentCanJump = true,
		AgentCanClimb = false,
		WaypointSpacing = 4,
	}

	local state = PathfindingAgent.SpawnNPC({
		template = template,
		name = part.Name,
		parent = eggGuardsFolder,
		spawnCFrame = part.CFrame,
		agentParams = params,
		registry = guardStates,
	})

	state.chaseSpeed = if state.humanoid then state.humanoid.WalkSpeed else nil
	state.mode = "Wandering"
	state.model:SetAttribute("Mode", "Wandering")
	state.target = nil
	state.wanderTarget = nil
	state.wanderStartedAt = nil
	state.wanderPauseUntil = nil
	state.catchCooldowns = {}
	state.area = area
	showDifficulty(state.model)

	-- Territory is the area's floor part; without one there's nowhere to
	-- wander, so this guard stands at its spawn point between chases. Spawned
	-- anyway - it starts wandering the moment the floor is authored, no code
	-- change needed.
	if not AreaEggsService.GetAreaFloor(area) then
		warn(`EggGuardsService: "{part.Name}" guards {area}, which has no workspace.Functional.SpawnEggFloors.{area} part - it will stand still between chases`)
	end

	task.delay(EggGuardsConfig.RECORD_Y_AFTER,function()
		if state and state.model then 
			state.yPosition = state.model:GetPivot().Position.Y
		end
	end)
	
	state.animations = {
		Wandering = state.model.Name .. "Walk",
		Chasing = state.model.Name .. "Run",
	}
	local thinkInterval = EggGuardsConfig.THINK_INTERVAL_MIN
		+ math.random() * (EggGuardsConfig.THINK_INTERVAL_MAX - EggGuardsConfig.THINK_INTERVAL_MIN)

	-- Warm up every track once (forces them to load, and lets late joiners
	-- replay them correctly) then immediately silence them; explicitly resume
	-- Wandering's to match the starting state.mode - setMode only fires
	-- Play/Stop calls on an actual transition, so without this nothing would
	-- be playing at all until the first state change. Both looped, both
	-- Movement priority.
	for _, animationName in state.animations do
		AnimationService.Play(state.model, animationName, true, Enum.AnimationPriority.Movement)
		AnimationService.Stop(state.model, animationName)
	end
	AnimationService.Resume(state.model, state.animations.Wandering)

	pcall(think, state) -- set a correct initial state before the loop starts
	task.spawn(PathfindingAgent.RunLoop, state, think, locomote, thinkInterval, EggGuardsConfig.LOCOMOTION_STEP)
end

function EggGuardsService.Start()
	eggGuardsFolder = workspace.Functional.Spawns:FindFirstChild("EggGuards")
	if not eggGuardsFolder then
		eggGuardsFolder = Instance.new("Folder")
		eggGuardsFolder.Name = "EggGuards"
		eggGuardsFolder.Parent = workspace.Functional.Spawns
	end

	iceCrystalsFolder = workspace.Functional.Spawns:FindFirstChild("GuardIceCrystals")
	if not iceCrystalsFolder then
		iceCrystalsFolder = Instance.new("Folder")
		iceCrystalsFolder.Name = "GuardIceCrystals"
		iceCrystalsFolder.Parent = workspace.Functional.Spawns
	end

	local spawnPositions = workspace.Functional:FindFirstChild("EggGuardsSpawnPositions")
	if not spawnPositions then
		warn("EggGuardsService: workspace.Functional.EggGuardsSpawnPositions not found - no guards spawned")
		return
	end

	for _, part in spawnPositions:GetChildren() do
		if part:IsA("BasePart") then
			spawnEggGuardAt(part)
		end
	end

	RunService.Heartbeat:Connect(stepChase)

	workspace.Map.Areas.EggGuards:ClearAllChildren()
end

return EggGuardsService
