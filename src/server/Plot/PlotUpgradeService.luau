--[[
	PlotUpgradeService

	Buying the next base level from the plot's UpgradeSign
	(PlotUpgradeController wires its CashFrame and RobuxFrame buttons):

	  RequestBaseUpgrade       - pays the next level's BaseUpgradesConfig
	                             UpgradeCost in Cash.
	  RequestBaseRobuxUpgrade  - prompts MonetizationConfig.DevProducts
	                             .BaseUpgrade[next level]; the receipt is
	                             fulfilled by the consumable registered here.

	Either way the upgrade itself is one shared step: PlayerData.BaseLevel goes
	up by one and PlotAssignment's full base setup re-runs (respawns the
	ServerAssets.Plots.PlotLevel<n> model, redoes the player sign + pen door,
	restores base animals/growing eggs - the previous base model and everything
	cloned under it get destroyed by PlotBaseSpawner.SpawnBase's own
	ClearAllChildren). The "You can now upgrade your base!" cue
	(AffordabilityService, which also drives the "!" over the sign) moves on to
	the next level.

	A Robux purchase always raises the base one level from wherever it is when
	the receipt lands, so buying a level already reached with Cash in the
	meantime gives the one after it rather than nothing.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Configs
local BaseUpgradesConfig = require(ReplicatedStorage.Shared.Configs.BaseUpgradesConfig)
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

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
local PlotAssignment = require(ServerScriptService.Server.Plot.PlotAssignment)

local AFFORDABILITY_KEY = "BaseUpgrade"

local PlotUpgradeService = {}

-- The level the player would upgrade into, or nil at MAX_LEVEL.
local function getNextLevel(player: Player): number?
	local currentLevel = DataManager.Get(player, "BaseLevel") or 1
	if currentLevel >= BaseUpgradesConfig.MAX_LEVEL then
		return nil
	end
	return currentLevel + 1
end

-- The one upgrade step both payment paths share. False at MAX_LEVEL.
local function applyUpgrade(player: Player): boolean
	local nextLevel = getNextLevel(player)
	if not nextLevel then
		return false
	end
	DataManager.Set(player, "BaseLevel", nextLevel)
	AffordabilityService.Refresh(player, AFFORDABILITY_KEY)
	PlotAssignment.RefreshPlotBase(player)
	Notify.Send(player, "success", "Successfully Upgraded your Base!")
	return true
end

------------------------------------------------------------------------
-- Cash
------------------------------------------------------------------------

-- The next level's cost, for the "You can now upgrade your base!" cue - nil at
-- MAX_LEVEL so the "!" goes away for good.
local function getNextUpgrade(player: Player): (string?, number?)
	local nextLevel = getNextLevel(player)
	if not nextLevel then
		return nil
	end
	local levelConfig = BaseUpgradesConfig.Levels[nextLevel]
	return tostring(nextLevel), levelConfig and levelConfig.UpgradeCost
end

local function onRequestUpgrade(player: Player)
	local nextLevel = getNextLevel(player)
	local levelConfig = nextLevel and BaseUpgradesConfig.Levels[nextLevel]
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

------------------------------------------------------------------------
-- Robux
------------------------------------------------------------------------

local function onRequestRobuxUpgrade(player: Player)
	local nextLevel = getNextLevel(player)
	if not nextLevel then
		Notify.Send(player, "error", "Your base is already maxed out!")
		return
	end

	local productId = MonetizationUtils.GetLevelProductId(MonetizationConfig.DevProducts.BaseUpgrade, nextLevel)
	if not productId then
		Notify.Send(player, "error", "That upgrade isn't purchasable with Robux yet.")
		return
	end
	MonetizationService.PromptPurchaseById(player, productId)
end

-- One handler per configured level; each raises the base one level from
-- wherever it is. confirmSave: a paid permanent upgrade must not be lost to a
-- crash before the next autosave.
local function registerRobuxProducts()
	local products = MonetizationConfig.DevProducts.BaseUpgrade or {}
	for level in products do
		local productId = MonetizationUtils.GetLevelProductId(products, level)
		if productId then
			MonetizationService.RegisterConsumable(productId, function(player: Player)
				applyUpgrade(player)
			end, true)
		end
	end
end

function PlotUpgradeService.Start()
	Net:Connect(RemoteConfig.Base.RequestUpgrade.Name, onRequestUpgrade)
	Net:Connect(RemoteConfig.Base.RequestRobuxUpgrade.Name, onRequestRobuxUpgrade)
	AffordabilityService.Register(AFFORDABILITY_KEY, "You can now upgrade your base!", getNextUpgrade)
	registerRobuxProducts()
end

return PlotUpgradeService
