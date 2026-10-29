--[[
	TreadmillUpgradeService

	Buying the next treadmill level from the plot's UpgradeTreadmillSign
	(TreadmillController wires its CashFrame and RobuxFrame buttons):

	  RequestTreadmillUpgrade       - pays the next level's TreadmillConfig
	                                  UpgradeCost in Cash.
	  RequestTreadmillRobuxUpgrade  - prompts MonetizationConfig.DevProducts
	                                  .TreadmillUpgrade[next level]; the receipt
	                                  is fulfilled by the consumable registered
	                                  here.

	Either way the upgrade itself is one shared step: PlayerData.TreadmillLevel
	goes up by one (the client swaps the model off the synced value - no response
	remote needed) and the "You can now upgrade your treadmill!" cue moves on to
	the next level (AffordabilityService, which also drives the sign's "!").

	A Robux purchase always raises the treadmill one level from wherever it is
	when the receipt lands, so buying level 4 after reaching it with Cash in the
	meantime gives level 5 rather than nothing.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local TreadmillConfig = require(ReplicatedStorage.Shared.Configs.TreadmillConfig)

--//Modules
local BigNumber = require(ReplicatedStorage.Shared.Modules.BigNumber)
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Utils
local MonetizationUtils = require(ReplicatedStorage.Shared.Utils.MonetizationUtils)

--//Services
local AffordabilityService = require(ServerScriptService.Server.Currency.AffordabilityService)
local CurrencyService = require(ServerScriptService.Server.Currency.CurrencyService)
local DataManager = require(ServerScriptService.Server.Data.Manager)
local MonetizationService = require(ServerScriptService.Server.Monetization.MonetizationService)
local PainPointOffersService = require(ServerScriptService.Server.Monetization.PainPointOffersService)
local TreadmillService = require(ServerScriptService.Server.Plot.TreadmillService)

local AFFORDABILITY_KEY = "TreadmillUpgrade"

local TreadmillUpgradeService = {}

-- The level the player would upgrade into, or nil at MAX_LEVEL.
local function getNextLevel(player: Player): number?
	local currentLevel = DataManager.Get(player, "TreadmillLevel") or 1
	if currentLevel >= TreadmillConfig.MAX_LEVEL then
		return nil
	end
	return currentLevel + 1
end

-- The next level's Developer Product ID, or nil while it's still a 0 placeholder.
local function getRobuxProductId(level: number): number?
	return MonetizationUtils.GetLevelProductId(MonetizationConfig.DevProducts.TreadmillUpgrade, level)
end

-- The one upgrade step both payment paths share. False at MAX_LEVEL.
local function applyUpgrade(player: Player): boolean
	local nextLevel = getNextLevel(player)
	if not nextLevel then
		return false
	end
	DataManager.Set(player, "TreadmillLevel", nextLevel)
	AffordabilityService.Refresh(player, AFFORDABILITY_KEY)
	Notify.Send(player, "success", "Successfully upgraded your treadmill!")
	return true
end

------------------------------------------------------------------------
-- Cash
------------------------------------------------------------------------

local function onRequestUpgrade(player: Player)
	if not TreadmillService.GetOwnedPlotFolder(player) then
		return
	end
	local nextLevel = getNextLevel(player)
	local levelConfig = nextLevel and TreadmillConfig.Levels[nextLevel]
	if not (levelConfig and levelConfig.UpgradeCost) then
		return
	end

	if not CurrencyService.TrySpend(player, BigNumber.New(levelConfig.UpgradeCost)) then
		Notify.Send(player, "error", "Not Enough Money")
		PainPointOffersService.OfferCash(player, levelConfig.UpgradeCost)
		return
	end
	applyUpgrade(player)
end

-- The next level's cost, for the "You can now upgrade your treadmill!" cue -
-- nil at MAX_LEVEL so the "!" goes away for good.
local function getNextUpgrade(player: Player): (string?, number?)
	local nextLevel = getNextLevel(player)
	if not nextLevel then
		return nil
	end
	local levelConfig = TreadmillConfig.Levels[nextLevel]
	return tostring(nextLevel), levelConfig and levelConfig.UpgradeCost
end

------------------------------------------------------------------------
-- Robux
------------------------------------------------------------------------

local function onRequestRobuxUpgrade(player: Player)
	if not TreadmillService.GetOwnedPlotFolder(player) then
		return
	end
	local nextLevel = getNextLevel(player)
	if not nextLevel then
		Notify.Send(player, "error", "Your treadmill is already maxed out!")
		return
	end

	local productId = getRobuxProductId(nextLevel)
	if not productId then
		Notify.Send(player, "error", "That upgrade isn't purchasable with Robux yet.")
		return
	end
	MonetizationService.PromptPurchaseById(player, productId)
end

-- One handler per configured level; each raises the treadmill one level from
-- wherever it is. confirmSave: a paid permanent upgrade must not be lost to a
-- crash before the next autosave.
local function registerRobuxProducts()
	for level in MonetizationConfig.DevProducts.TreadmillUpgrade or {} do
		local productId = getRobuxProductId(level)
		if productId then
			MonetizationService.RegisterConsumable(productId, function(player: Player)
				applyUpgrade(player)
			end, true)
		end
	end
end

function TreadmillUpgradeService.Start()
	Net:Connect(RemoteConfig.Treadmill.RequestUpgrade.Name, onRequestUpgrade)
	Net:Connect(RemoteConfig.Treadmill.RequestRobuxUpgrade.Name, onRequestRobuxUpgrade)
	AffordabilityService.Register(AFFORDABILITY_KEY, "You can now upgrade your treadmill!", getNextUpgrade)
	registerRobuxProducts()
end

return TreadmillUpgradeService
