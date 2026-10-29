-- GamePasses: permanent one-time unlocks (ownership-tracked, idempotent).
-- Names must be globally unique across all GamePasses categories - they all
-- write into the same flat DataManager "OwnedPasses" store.

-- DevProducts: repeatable/consumable purchases, fulfilled dynamically via
-- MonetizationService.RegisterConsumable by whichever feature owns them.

-- Every id here is a Developer Product on this experience (universe
-- 10772593839), all priced at 1 Robux for now - set real prices in the Creator
-- Dashboard. A 0 means "not for sale yet": MonetizationService.Start() warns
-- loudly for any entry still at 0.
return {
	GamePasses = {
		SpeedPass = {
			Tier2 = 3723630400,
			Tier4 = 3723630407,
			Tier8 = 3723630415,
			Tier16 = 3723630420,
		},

		-- Permanent multiplier unlocks sold in the Shop's Gamepasses section.
		-- Keys must stay in sync with BoostPassesConfig.
		Boosts = {
			Money2x = 3723630430,
			HatchSpeed2x = 3723630436,
		},

		Trails = {
			Green = 3723630443,
			Blue = 3723630449,
			Purple = 3723630451,
			Red = 3723630454,
			Yellow = 3723630464,
		},
		-- Robux prices for the Pickaxe Shop (PickaxesService). Keys must match
		-- PickaxesConfig.Items ids; the free default (Wooden) has no entry.
		Pickaxes = {
			Stone = 3723630467,
			Iron = 3723630474,
			Copper = 3723630479,
			Golden = 3723630486,
			Emerald = 3723630491,
			Sapphire = 3723630497,
			Ruby = 3723630501,
			Obsidian = 3723630503,
			Frost = 3723630522,
		},
		Auras = {
			Purple = 3723630529,
			Red = 3723630536,
			Yellow = 3723630539,
			Green = 3723630545,
			Blue = 3723630551,
		},
	},

	DevProducts = {

		ServerBoost = {
			3723630556, -- 2x
			3723630562, -- 4x
			3723630567, -- 6x
			3723630574, -- 8x
			3723630581, -- 10x
		},

		SpeedBoost = {
			3723630585, -- 10 minutes
			3723630589, -- 30 minutes
			3723630594, -- 60 minutes
		},

		MoneyPack = {
			3723630599,
			3723630605,
			3723630613,
			3723630618,
			3723630629,
		},

		SpeedPack = { 3723630633, 3723630638, 3723630644, 3723630654, 3723630661 },

		GrowAllEggs = 3723630666,
		GrowOneEgg = 3723630671,

		-- Freezes every egg guard server-wide for EggGuardsConfig.FREEZE_DURATION
		-- (FreezeGuardsService).
		FreezeGuards = 3723630677,

		-- Robux treadmill upgrades (TreadmillUpgradeService), keyed by the level
		-- bought into - "Treadmill Upgrade 2" ... "Treadmill Upgrade 7". A
		-- purchase always raises the treadmill one level from wherever it is.
		TreadmillUpgrade = {
			[2] = 3723628486,
			[3] = 3723628490,
			[4] = 3723628495,
			[5] = 3723628499,
			[6] = 3723628504,
			[7] = 3723628510,
		},

		-- Robux base upgrades (PlotUpgradeService), keyed by the level bought into
		-- - "Base Upgrade 2" ... "Base Upgrade 15". Same rule as TreadmillUpgrade:
		-- a purchase raises the base one level from wherever it is.
		BaseUpgrade = {
			[2] = 3723628516,
			[3] = 3723628523,
			[4] = 3723628527,
			[5] = 3723628536,
			[6] = 3723628539,
			[7] = 3723628542,
			[8] = 3723628547,
			[9] = 3723628551,
			[10] = 3723628557,
			[11] = 3723628560,
			[12] = 3723628564,
			[13] = 3723628570,
			[14] = 3723628573,
			[15] = 3723628580,
		},
	},
}
