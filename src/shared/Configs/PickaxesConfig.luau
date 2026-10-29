--[[
	PickaxesConfig

	The pickaxes sold in Main.Frames.PickaxesFrame (PickaxesController /
	PickaxesService) and everything about swinging one at an area egg
	(PickaxeController + the Egg* effect modules on the client, BreakEggsService
	on the server).

	Every player holds exactly one pickaxe Tool at a time - which one is
	PlayerData.EquippedPickaxe, "" meaning DEFAULT_PICKAXE; equipping another one
	swaps it in (there's no unequip). Ownership rides on MonetizationService.OwnsPass
	under the "Pickaxes" category (the same store Trails/Auras use), so a Robux
	purchase through MonetizationConfig.GamePasses.Pickaxes needs no fulfilment
	code of its own.

	Damage and Cooldown are what an equipped pickaxe changes: Damage is what
	BreakEggsService takes off an egg's Health attribute per landed swing,
	Cooldown is how long PickaxeController waits between swings and the rate the
	server's swing allowance refills at. Everything else - range, animation,
	effects - is the same for every pickaxe.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local AnimationsConfig = require(ReplicatedStorage.Shared.Configs.Animations.AnimationsConfig)

local PickaxesConfig = {}

export type Item = {
	Name: string,
	Damage: number, -- egg health taken off per landed swing
	-- Seconds between swings (lower = faster). Anything under 0.05 is clamped
	-- by PickaxesConfig.Cooldown.
	Cooldown: number,
	CashCost: number, -- 0 = free (only sensible for DEFAULT_PICKAXE)
	Image: string, -- rbxassetid:// shown on the shop card and set as the Tool's TextureId
	-- A ReplicatedStorage.Shared.Assets.Gradients name. Colours the card's Rarity
	-- label and, through the Tool's Rarity attribute, the name in the hotbar.
	Rarity: string,
	Order: number, -- position in the shop list, top to bottom
}

-- Everyone holds this one whenever nothing is equipped. It costs nothing and
-- is always owned.
PickaxesConfig.DEFAULT_PICKAXE = "Wooden"

-- Keyed by id - must match the ReplicatedStorage.Shared.Assets.Pickaxes Tool name
-- exactly (the model handed out on equip) and the MonetizationConfig.GamePasses.Pickaxes
-- key exactly (for the Robux price). The shop card for each entry is cloned at
-- runtime from Main.Frames.PickaxesFrame's Template by PickaxesController, so
-- adding an entry here is enough for it to show up.
PickaxesConfig.Items = {
	Wooden = {
		Name = "Wooden Pickaxe",
		Damage = 10,
		Cooldown = 0.5,
		CashCost = 0,
		Image = "rbxassetid://121741623793729",
		Rarity = "Common",
		Order = 1,
	},
	Stone = {
		Name = "Stone Pickaxe",
		Damage = 20,
		Cooldown = 0.45,
		CashCost = 20_000,
		Image = "rbxassetid://83757290680324",
		Rarity = "UnCommon",
		Order = 2,
	},
	Iron = {
		Name = "Iron Pickaxe",
		Damage = 30,
		Cooldown = 0.4,
		CashCost = 250_000,
		Image = "rbxassetid://79339061676199",
		Rarity = "Rare",
		Order = 3,
	},
	Copper = {
		Name = "Copper Pickaxe",
		Damage = 50,
		Cooldown = 0.35,
		CashCost = 2_000_000,
		Image = "rbxassetid://130955540023413",
		Rarity = "Epic",
		Order = 4,
	},
	Golden = {
		Name = "Golden Pickaxe",
		Damage = 75,
		Cooldown = 0.3,
		CashCost = 20_000_000,
		Image = "rbxassetid://89179089129001",
		Rarity = "Legendary",
		Order = 5,
	},
	Emerald = {
		Name = "Emerald Pickaxe",
		Damage = 100,
		Cooldown = 0.25,
		CashCost = 150_000_000,
		Image = "rbxassetid://77490909786119",
		Rarity = "Legendary",
		Order = 6,
	},
	Sapphire = {
		Name = "Sapphire Pickaxe",
		Damage = 125,
		Cooldown = 0.2,
		CashCost = 1_200_000_000,
		Image = "rbxassetid://133596133465782",
		Rarity = "Mythic",
		Order = 7,
	},
	Ruby = {
		Name = "Ruby Pickaxe",
		Damage = 150,
		Cooldown = 0.15,
		CashCost = 8_000_000_000,
		Image = "rbxassetid://128641001862070",
		Rarity = "Cosmic",
		Order = 8,
	},
	Obsidian = {
		Name = "Obsidian Pickaxe",
		Damage = 200,
		Cooldown = 0.1,
		CashCost = 50_000_000_000,
		Image = "rbxassetid://126004116442062",
		Rarity = "Secret",
		Order = 9,
	},
	Frost = {
		Name = "Frost Pickaxe",
		Damage = 250,
		Cooldown = 0.08,
		CashCost = 300_000_000_000,
		Image = "rbxassetid://93564620815677",
		Rarity = "Eternal",
		Order = 10,
	},
} :: { [string]: Item }

PickaxesConfig.Tool = {
	-- Name every pickaxe Tool is handed out under. PickaxesService clones the
	-- equipped one out of Shared.Assets.Pickaxes, renamed to this and tagged
	-- with a "PickaxeId" attribute.
	ToolName = "Pickaxe",
	-- Fallbacks for when the held pickaxe can't be read (no PickaxeId on the Tool).
	Damage = 10,
	Cooldown = 0.5,
	Range = 12, -- studs from your character to the egg's surface (at most 60)
	-- Extra studs the server allows past Range before refusing a hit - covers
	-- latency between where the client swung from and where the server has it.
	ServerRangeSlack = 6,
	HoldToSwing = true, -- keep swinging while the click / tap / trigger is held down
	-- Keyboard shortcut for the HUD's Auto Swing toggle. Must match the "[F]" the
	-- icon's Shortcut label is authored with (HUD.AutoSwing.FreePos.Shortcut).
	-- Not R: that rides a pet (MountConfig.RIDE_KEY).
	AutoSwingKey = Enum.KeyCode.F,
}

PickaxesConfig.Swing = {
	Enabled = true,
	-- The built-in swing moves only the right arm and needs no upload.
	WindUp = 0.2, -- seconds lifting the pickaxe back over the shoulder
	Strike = 0.1, -- seconds striking down; the egg is hit when this ends
	Recover = 0.25, -- seconds bouncing off the egg and settling back

	-- Or use your own uploaded animation instead: its name in AnimationsConfig,
	-- which holds the id ("" = the built-in swing). Uploaded animations only play
	-- in games owned by whoever uploaded them.
	Animation = "PickaxeSwing",
	Speed = 1, -- playback speed of Animation
	HitDelay = 0.2, -- with Animation: seconds from click to the egg being hit
	-- With Animation: the clip's length in seconds at Speed 1, used until the
	-- track has loaded and can report its own Length.
	AnimationLength = 0.4,
}

PickaxesConfig.Highlight = {
	Enabled = true,
	Color = Color3.fromRGB(255, 255, 255),
	InRange = 0.35, -- outline transparency while you're close enough to hit (1 = only show it on hits)
	FadeTime = 0.18, -- seconds to fade the outline in and out
	HitFill = 0.55, -- white flash on hit (0 = solid white, 1 = no flash)
	HitTime = 0.3, -- seconds the flash takes to fade
}

PickaxesConfig.Bounce = {
	Enabled = true,
	Squash = 0.14, -- how much it squishes down (0.14 = 14% shorter), then springs back up
	Tilt = 6, -- degrees it leans away from you
	Frequency = 3.4, -- wobbles per second
	Damping = 0.3, -- 0..1, lower = jigglier and longer
}

PickaxesConfig.Chips = {
	PerHit = 5, -- shell chips that pop off a normal hit (0 = none)
	Size = 0.07, -- chip size, as a fraction of the egg's width
}

PickaxesConfig.Break = {
	Enabled = true, -- false = the egg just vanishes
	-- squish and shiver, pop up big and white, then spin down into nothing
	Duration = 0.55, -- seconds from the last hit landing until it's gone (the server waits this long too)
	Spin = 160, -- degrees it spins while it poofs away
	Puffs = 10, -- soft little puffs that swirl out around its base (0 = none)
	PuffSize = 0.16, -- puff size, as a fraction of the egg's width
	PuffTransparency = 0.4, -- 0 = solid white, 1 = invisible
	Chips = 12, -- shell chips (0 = none)
}

-- The burst (ReplicatedStorage.Shared.Assets.VFX["ForceField-Break"]) as a
-- breaking egg stops swelling and starts spinning away into nothing - the
-- second of PickaxesConfig.BreakTimes' beats. Seen by everyone, like the rest
-- of the break. Sized to the egg at that moment: its particles are SizePerStud x
-- the template's size for every stud of the egg's largest side.
PickaxesConfig.BreakVFX = {
	Enabled = true,
	SizePerStud = 0.3,
}

-- The lucky break: every broken egg grows bigger before it poofs, and the
-- animal that comes out is that much bigger (and earns that much more). The
-- egg shakes hard, wears a white highlight and the Assets.BillBoards.LuckGui
-- counter, grows to Multiplier x over GrowTime, holds for HoldTime, then breaks
-- as usual (the server waits all of it before spawning the animal).
PickaxesConfig.Luck = {
	Enabled = true, -- false = eggs just poof at their own size
	-- The real size boost, rolled uniformly in this range - the same for every egg
	MinMultiplier = 1.25,
	MaxMultiplier = 2,
	GrowTime = 3, -- seconds growing (and the counter counting up)
	HoldTime = 0.5, -- seconds sitting still on the final size before it poofs
	ShakeAngle = 7, -- degrees of shake while growing
	HighlightFillTransparency = 0.35, -- white fill: 0 = solid white, 1 = outline only
	-- What the LuckGui counter shows, purely for show: MaxMultiplier reads as this
	-- area's number and the rest scales down to it linearly from no boost, so a
	-- 1.5x roll in SandLands (100) counts up from x1 to x50. Areas missing here
	-- show the real multiplier.
	DisplayMax = {
		GreenFields = 5,
		WetLands = 25,
		SandLands = 100,
		WildWoods = 250,
		FrozenLands = 500,
		LavaLands = 1000,
		OceanDepths = 2500,
		AncientLands = 5000,
		CosmicLands = 10000,
		CherryBlossom = 25000,
		["Enchanted Mushroom Forest"] = 50000,
		["Stormpeak Highlands"] = 100000,
	},
	TextFormat = "x%s luck", -- %s = the counter's number
	-- Names of Sounds in SoundService.SFX, played locally for eggs near you
	-- (EggBreakFXController). "" = none.
	Sounds = {
		Riser = "Riser", -- once, as it starts growing
		Ticking = "CounterTicking", -- looped for the whole GrowTime, under the counter
		Reveal = "Reveal", -- the counter landing on its number
		Poof = "MagicPoof", -- the egg starting to fade out, after HoldTime
	},
}

-- A fresh egg rolled into an empty nest (AreaEggsService respawning a broken
-- egg's slot) grows in on this device instead of popping into existence.
PickaxesConfig.Respawn = {
	Enabled = true, -- false = it just reappears
	Gather = 0.3, -- seconds the puffs spiral in before the egg pops up (skipped when Puffs is 0)
	Puffs = 6, -- puffs that spiral in (0 = none)
	PopPuffs = 4, -- tiny puffs that pop out as it appears (0 = none)
	GrowTime = 0.6, -- seconds growing back up from nothing, with a springy overshoot
	Twist = 14, -- degrees it twists as it pops up, then wobbles back
	Glow = 0.45, -- soft white glow as it appears, fading away (0 = solid white, 1 = none)
}

-- EggBounce.Shrink (animate down to a smaller size) - unused by eggs, kept so the
-- module still works if it's ever wanted.
PickaxesConfig.Shrink = {
	Enabled = true,
	Puff = 0.14,
	PuffTime = 0.09,
	SettleTime = 0.5,
	Twist = 18,
}

PickaxesConfig.Shake = {
	Enabled = true,
	-- Preset names from Shared.Packages.CameraShakePresets, keyed by what the hit did.
	Hit = "PickaxeHit", -- a normal swing landing
	Break = "RockBreak", -- the hit that broke the egg
}

-- Particle burst where the pickaxe meets the egg (ReplicatedStorage.Shared.Assets.VFX.PickaxeHit,
-- an Attachment of ParticleEmitters; each emits its EmitCount attribute after EmitDelay
-- seconds). Only your own hits play it.
PickaxesConfig.HitVFX = {
	Enabled = true,
	-- EmitCount multipliers keyed by what the hit did
	Scale = {
		Hit = 1,
		Break = 2.2,
	},
	Jitter = 0.2, -- each hit's counts vary by up to this fraction
	-- Colour by the held pickaxe: the Assets.Gradients[<Rarity>] gradient's first colour,
	-- drifting Fade of the way to its second over each particle's life (0 = flat).
	-- An emitter with a NoTint attribute keeps its own colour. Off: the burst stays the
	-- template's own white whatever the pickaxe.
	Tint = { Enabled = false, Fade = 0.35 },
	ImpactOffset = Vector3.new(0, 0, 0), -- from the egg's centre
}

-- The red "-10" that floats off an egg on each of your landed swings: a clone of
-- ReplicatedStorage.Shared.Assets.BillBoards.DamageGui (restyle it there), showing
-- the health that swing actually took - never more than the egg had left. Only
-- your own hits show it.
PickaxesConfig.DamagePopup = {
	Enabled = true,
	TextFormat = "-%s", -- %s = the damage
	Duration = 0.8, -- seconds from popping up to gone
	Rise = 3, -- studs it floats up over Duration
	Spread = 1.5, -- studs it can start off to either side, so quick hits don't stack
	PopScale = 1.5, -- starts this many times its size and shrinks back, for a punchy pop
	PopTime = 0.15, -- seconds the pop takes to settle
}

-- All played as local, non-positional cues through SoundController.PlayLocalSound,
-- scaled by the Settings SFX slider. Only your own hits are heard.
PickaxesConfig.Sounds = {
	Enabled = true,
	Volume = 1, -- every pickaxe sound at once (the PickaxeSounds SoundGroup in SoundService)
	PitchVariation = 0.06, -- each hit and swing sounds a little higher or lower than the last

	-- Id can be "rbxassetid://123" or just the number. Ids = { ... } picks one at random.
	Swing = { Id = "138283030240531", Volume = 0.5 }, -- swinging the pickaxe
	Hit = { Ids = { "9113502506", "86043432719999" }, Volume = 0.7 }, -- the pickaxe landing on the shell
	Chips = { Id = "9120826936", Volume = 0.7 }, -- shell chips popping off as it breaks
	Respawn = { Id = "", Volume = 0.6 }, -- a new egg growing into a nest
	LastHit = { Id = "9125407239", Volume = 0.8 }, -- the hit that breaks it (plays instead of Hit)
	Break = { Id = "9125640290", Volume = 0.8 }, -- the egg bursting
	-- Speed above 1 plays a sound faster (and a little higher), below 1 slower and deeper
	Equip = { Id = "112761559587899", Volume = 0.35, Speed = 1.2 }, -- taking the pickaxe out
	Unequip = { Id = "112761559587899", Volume = 0.28, Speed = 1.05, Muffle = true },
}

PickaxesConfig.Server = {
	RelayDistance = 400, -- studs; players further from the swinger than this don't see the swing
}

------------------------------------------------------------------------
-- Lookups
------------------------------------------------------------------------

-- Returns DEFAULT_PICKAXE for "" (nothing equipped) or an unknown id.
function PickaxesConfig.Resolve(id: string?): string
	local item = id and id ~= "" and PickaxesConfig.Items[id]
	return item and id or PickaxesConfig.DEFAULT_PICKAXE
end

-- Damage of the pickaxe a player with this EquippedPickaxe is holding.
function PickaxesConfig.DamageFor(id: string?): number
	return PickaxesConfig.Items[PickaxesConfig.Resolve(id)].Damage
end

-- Seconds between swings for the pickaxe a player with this EquippedPickaxe is
-- holding. Unclamped - pass it through PickaxesConfig.Cooldown before timing anything by it.
function PickaxesConfig.CooldownFor(id: string?): number
	return PickaxesConfig.Items[PickaxesConfig.Resolve(id)].Cooldown
end

-- Ids in shop order (Order, then name so ties are stable).
function PickaxesConfig.SortedIds(): { string }
	local ids = {}
	for id in PickaxesConfig.Items do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		local itemA, itemB = PickaxesConfig.Items[a], PickaxesConfig.Items[b]
		if itemA.Order ~= itemB.Order then
			return itemA.Order < itemB.Order
		end
		return a < b
	end)
	return ids
end

------------------------------------------------------------------------
-- Numbers the client and the server have to agree on
------------------------------------------------------------------------

-- The uploaded swing's id, looked up in AnimationsConfig by Swing.Animation's
-- name; nil means the built-in swing.
function PickaxesConfig.SwingAnimationId(): string?
	return AnimationsConfig[PickaxesConfig.Swing.Animation]
end

-- Seconds from the click until the pickaxe lands on the egg.
function PickaxesConfig.ImpactTime(): number
	local cfg = PickaxesConfig.Swing
	if cfg.Enabled and not PickaxesConfig.SwingAnimationId() then
		return math.max(cfg.WindUp, 0.01) + math.max(cfg.Strike, 0.01)
	end
	return cfg.HitDelay
end

local MAX_RANGE = 60 -- studs; a bigger reach would mean a huge area search every frame

-- How far the pickaxe reaches, from the character to an egg's surface.
function PickaxesConfig.Range(): number
	return math.clamp(PickaxesConfig.Tool.Range, 0, MAX_RANGE)
end

-- Seconds between swings for a pickaxe with this cooldown (Tool.Cooldown when
-- not given), never less than a sliver so rate limits stay sane.
function PickaxesConfig.Cooldown(cooldown: number?): number
	return math.max(cooldown or PickaxesConfig.Tool.Cooldown, 0.05)
end

-- When the break animation reaches each beat, in seconds from its start:
-- charge (squish and shiver) ends, pop (stretch up big and white) ends, poof (spin away) ends.
function PickaxesConfig.BreakTimes(): (number, number, number)
	local duration = math.max(PickaxesConfig.Break.Duration, 0.2)
	return duration * 0.22, duration * 0.44, duration
end

-- Seconds a lucky egg grows and holds before its break starts.
function PickaxesConfig.LuckDuration(): number
	local cfg = PickaxesConfig.Luck
	return math.max(cfg.GrowTime, 0.1) + math.max(cfg.HoldTime, 0)
end

-- The LuckGui counter's final number for a real `multiplier` in `area`: the
-- area's DisplayMax at MaxMultiplier, scaled down linearly from no boost.
function PickaxesConfig.LuckDisplayValue(multiplier: number, area: string?): number
	local cfg = PickaxesConfig.Luck
	local displayMax = area and cfg.DisplayMax[area]
	if not displayMax then
		return multiplier
	end
	return displayMax * (multiplier - 1) / (cfg.MaxMultiplier - 1)
end

return PickaxesConfig
