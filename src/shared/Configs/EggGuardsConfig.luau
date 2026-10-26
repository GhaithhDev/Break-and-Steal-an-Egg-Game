local EggsConfig = require(script.Parent.EggsConfig)
local EggGuardsConfig = {}

-- Cadences
EggGuardsConfig.THINK_INTERVAL_MIN = 0.08 -- target selection / state decision (randomized - staggers the guards)
EggGuardsConfig.THINK_INTERVAL_MAX = 0.15
EggGuardsConfig.LOCOMOTION_STEP = 0.1 -- steer / repath-staleness check

-- Movement
EggGuardsConfig.REPATH_DISTANCE = 6 -- only recompute a path once the target has drifted this far (studs)
EggGuardsConfig.ARRIVE_EPSILON = 3 -- treated as "reached the wander point"
EggGuardsConfig.RECORD_Y_AFTER = 5 -- record the y position of the guard after 5 seconds of it's spawn
-- Chase movement: a Chasing guard is driven directly by CFrame every Heartbeat
-- (EggGuardsService.stepChase), not by the Humanoid or pathfinding.
EggGuardsConfig.CHASE_SPEED_MULTIPLIER = 1 -- scales each guard's own Humanoid.WalkSpeed
EggGuardsConfig.CHASE_TURN_SPEED = 12 -- max radians/sec the guard can rotate while chasing
EggGuardsConfig.NORMAL_SPEED_AT = 100
EggGuardsConfig.INCREASE_SPEED_EVERY = 1.5 --this means that the speed will increase a stud per second for every 3 stud of distance (only for chasing)

-- Target prediction: a player's character is network-owned by their client, so
-- the position the server reads is stale by roughly their ping. The chase aims
-- at where they're heading instead of where they were.
EggGuardsConfig.CHASE_HISTORY_SAMPLES = 8 -- frames of position history kept per tracked target
EggGuardsConfig.CHASE_PREDICTION_TIME = 0.15 -- seconds of predicted motion, on top of ping compensation
EggGuardsConfig.CHASE_MAX_PREDICTION = 12 -- studs; clamp so a sharp turn can't fling the aim point wide
EggGuardsConfig.CHASE_MAX_SAMPLE_GAP = 0.5 -- a longer gap between samples means a stall - reset the history
EggGuardsConfig.CHASE_TELEPORT_DISTANCE = 30 -- a single-frame jump this big is a teleport, not running - reset

-- Wander: with nothing to chase, a guard walks to a random point on its
-- area's floor, stands for a random pause, then picks the next one.
-- Strolling speed (studs/s) on its own floor, the same for every species - the
-- template's WalkSpeed is its chase speed, far too fast for a patrol. Off the
-- floor (heading home after a chase) it walks at that chase speed instead.
EggGuardsConfig.WANDER_SPEED = 20
EggGuardsConfig.WANDER_EDGE_MARGIN = 6 -- studs; wander points stay this far in from the floor's edges
EggGuardsConfig.WANDER_MIN_DISTANCE = 15 -- studs; prefer points at least this far from where the guard stands
EggGuardsConfig.WANDER_PAUSE_MIN = .5 -- seconds stood at each point (random between MIN and MAX)
EggGuardsConfig.WANDER_PAUSE_MAX = 1
-- Seconds a guard keeps walking toward one wander point before giving up on it
-- and pausing anyway - a prop in the way would otherwise pin it there forever.
-- Only counted while the guard is on its own floor, so the walk home after a
-- chase isn't cut short.
EggGuardsConfig.WANDER_MAX_WALK_TIME = 8

-- Territory: a guard wanders its own area's floor
-- (workspace.Functional.SpawnEggFloors.<Area>). This is how far (studs) above
-- the floor's top surface it still counts as standing on it.
EggGuardsConfig.AREA_MAX_HEIGHT = 15

-- Seconds after a guard locks onto a carrier before that player hears the
-- ChaseStart cue - skipped if the guard isn't still chasing them by then.
EggGuardsConfig.CHASE_START_SOUND_DELAY = .01

-- Catch: while Chasing, a guard within this distance (studs) of its target
-- ragdolls/shoves the player and force-drops whatever animal they're
-- carrying. Guards only chase players carrying one of their area's animals.
EggGuardsConfig.CATCH_DISTANCE = 4
EggGuardsConfig.STUN_DURATION = .5
-- The catch shove (KnockbackService.RagdollAndPush) is a fixed distance in a
-- fixed direction rather than a force, so it lands the same every time. +Z is
-- toward the bases (ZoneTrackerService: Z past the AnimalsBasesAreas border is
-- Bases), the one way that doesn't risk throwing them off the map.
EggGuardsConfig.KNOCKBACK_DIRECTION = Vector3.new(0, 0, 1)
EggGuardsConfig.KNOCKBACK_DISTANCE = 60 -- studs pushed horizontally
-- The shove is one arc: off the ground, ARC_HEIGHT studs up exactly halfway
-- through PUSH_TIME, and back down to the starting height as it ends.
EggGuardsConfig.KNOCKBACK_ARC_HEIGHT = 10 -- studs up at the arc's peak
EggGuardsConfig.KNOCKBACK_PUSH_TIME = 0.3 -- seconds the whole arc takes; keep <= STUN_DURATION

-- Seconds a guard ignores the player it just caught. Presence alone starts a
-- chase, so without this the victim - still standing in the area, still a
-- valid target the frame they hit the ground - would be re-acquired and
-- re-ragdolled forever. Long enough to shake off the stun (STUN_DURATION) and
-- run for the border. Per guard, not global: another area's guard is
-- unaffected.
EggGuardsConfig.CATCH_COOLDOWN = 4

-- Alert cue (client, GuardAlertController): a red Highlight over the rig plus
-- the Shared/Assets/BillBoards/NoticeGui "!" billboard above its head,
-- shown while the guard's replicated Mode is Chasing.
EggGuardsConfig.ALERT_HIGHLIGHT_COLOR = Color3.fromRGB(255, 45, 45)
EggGuardsConfig.ALERT_HIGHLIGHT_FILL_TRANSPARENCY = 0.6
EggGuardsConfig.ALERT_HIGHLIGHT_OUTLINE_TRANSPARENCY = 0

-- The "!" is sized per species from its bounding box - the guards span a ~10x
-- range (Chicken ~4.6 studs overall, T-Rex ~48), so one fixed size either
-- drowns the chicken or vanishes over the T-Rex. Side length in studs =
-- ModelUtils.GetOverallSize(boundingBox) * SIZE_FACTOR, clamped to MIN/MAX.
-- The factor keeps the Chicken at the template's authored 5x5; the clamp is
-- what stops the T-Rex from wearing a 50-stud mark.
EggGuardsConfig.ALERT_NOTICE_SIZE_FACTOR = 1.1
EggGuardsConfig.ALERT_NOTICE_MIN_SIZE = 4
EggGuardsConfig.ALERT_NOTICE_MAX_SIZE = 24

-- Clearance between the top of the bounding box and the bottom edge of the
-- "!", as a fraction of the mark's own side length so it stays proportional
-- across that same size range.
EggGuardsConfig.ALERT_NOTICE_GAP_FRACTION = 0.2

-- Seconds the "!" takes to pop in (0 -> full size, Back easing) on each alert.
EggGuardsConfig.ALERT_NOTICE_POP_TIME = 0.25

-- Freeze (FreezeGuards dev product -> EggGuardsService.FreezeAll): every
-- guard sits in Mode "Frozen" - root anchored, whatever clip it was playing
-- paused mid-pose, think/locomote/stepChase all skipping it - under an
-- IceCrystal (Shared/Assets/IceCrystal) sized to its bounding box.
EggGuardsConfig.FREEZE_DURATION = 15 -- seconds; a purchase mid-freeze restarts this window

-- Crystal Size = guard bounding box * PADDING, per axis rather than one
-- uniform scale: the guards span Chicken ~3x5x6 to T-Rex ~31x46x83 and
-- Kraken ~50x20x51, so scaling the 5x10x5 mesh uniformly to fit the longest
-- axis would bury the T-Rex in a 100-stud spire. Y gets a little extra since
-- the mesh tapers to a tip. Never smaller than MIN_SIZE so the Chicken's
-- still reads as a crystal rather than a shard.
EggGuardsConfig.FREEZE_CRYSTAL_PADDING = Vector3.new(1.15, 1.2, 1.15)
EggGuardsConfig.FREEZE_CRYSTAL_MIN_SIZE = Vector3.new(5, 8, 5)

-- Pop-in: the crystal starts at POP_START_SCALE of its final size at the
-- guard's centre and grows out with Back easing over POP_TIME seconds.
EggGuardsConfig.FREEZE_CRYSTAL_POP_TIME = 0.35
EggGuardsConfig.FREEZE_CRYSTAL_POP_START_SCALE = 0.05

-- Seconds the crystal takes to fade to fully transparent on thaw, after
-- which it's destroyed.
EggGuardsConfig.FREEZE_CRYSTAL_FADE_TIME = 0.6

return EggGuardsConfig
