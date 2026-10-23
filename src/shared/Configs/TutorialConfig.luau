local TutorialConfig = {}

-- Order the client walks through; TutorialService builds each player's progress table
-- from this list, so adding a section here is all it takes server-side (plus a
-- CompleteSection call wherever it is achieved). The last two are UI steps: the
-- server hands the player the cash they need when each becomes active
-- (TutorialService's activation hooks) and the client spotlights the button.
TutorialConfig.Sections = {
	"BreakEgg", -- BreakEggsService: the player landed the hit that broke an area egg
	"Steal", -- AreaAnimalsService: an animal stolen
	"Escape", -- ZoneTrackerService: made it back to the bases with the animal
	"PlacePet", -- AnimalsService: animal placed in the pen
	"Treadmill", -- TreadmillService: player locked onto their treadmill
	"BuyPickaxe", -- PickaxesService: a pickaxe granted (cheapest unowned one's cost is given first)
	"DailyReward", -- DailyRewardsService: a reward claimed (skipped when none is claimable)
}

-- Banner text (Main.Frames.Tutorial).
TutorialConfig.Text = {
	BreakEgg = "Break an egg with your pickaxe!",
	Steal = "Steal the animal before it runs away!",
	Escape = "Escape back to your base before the guard catches you!",
	PlacePet = "Place your animal in your pen.",
	Treadmill = "Run on the treadmill to get faster!",
	BuyPickaxe = "Buy a better pickaxe at the Pickaxe Shop!",
	DailyReward = "Claim your daily reward!",
}

-- Banner text while a UI section is done but its frame is still open: the X is
-- spotlit and the next section waits for the frame to close.
TutorialConfig.CloseText = {
	BuyPickaxe = "Close the shop to continue",
	DailyReward = "Close the rewards to continue",
}

-- Label under the ObjectiveIndicator arrow. Sections without one get no indicator.
TutorialConfig.IndicatorLabel = {
	BreakEgg = "Break this egg",
	Steal = "Steal this animal",
	Escape = "Escape here",
	PlacePet = "Place your animal here",
	Treadmill = "Run here",
	BuyPickaxe = "Pickaxe Shop",
}

TutorialConfig.TargetRefreshInterval = 0.25 -- seconds between nearest-egg / nearest-animal re-picks
TutorialConfig.ReopenDelay = 1.5 -- seconds before a frame the tutorial opened itself (DailyRewards) is reopened after being closed early

return TutorialConfig
