--[[
	PlotUpgradeController

	Owner-only, single-plot cosmetic setup: when the local player's own plot
	is (re)assigned, clones UpgradeSign at this plot's UpgradeBaseSignCFrame
	marker, purely client-side - this Instance only ever exists in the local
	player's own Instance tree, never replicated or visible to anyone else
	(same convention as TreadmillController's UpgradeTreadmillSign). Wires
	its two buttons (the SurfaceGui lives on the sign's Anchor part) -
	CashFrame to the Cash base-upgrade remote, RobuxFrame to the Robux one,
	both handled by PlotUpgradeService - hangs the "you can afford this" "!" off that same
	Anchor through AffordNoticeController, and refreshes the price/level
	text whenever PlayerData.BaseLevel changes. The base model itself needs
	no client handling here - PlotBaseSpawner.SpawnBase respawns a real,
	server-owned Workspace model that replicates to everyone automatically.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

--//Configs
local AffordabilityConfig = require(ReplicatedStorage.Shared.Configs.AffordabilityConfig)
local BaseUpgradesConfig = require(ReplicatedStorage.Shared.Configs.BaseUpgradesConfig)
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local PlotConfig = require(ReplicatedStorage.Shared.Configs.PlotConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local NumberFormat = require(ReplicatedStorage.Shared.Packages.NumberFormat)

--//Utils
local MonetizationUtils = require(ReplicatedStorage.Shared.Utils.MonetizationUtils)

--//Controllers
local AffordNoticeController = require(script.Parent.Parent.UI.AffordNoticeController)
local PlayerDataClient = require(script.Parent.Parent.Data.PlayerDataClient)

local BaseModels = ReplicatedStorage.Shared.Assets.BaseModels

local localPlayer = Players.LocalPlayer

local PlotUpgradeController = {}

local setupContainer: Folder? = nil -- holds this session's cloned sign; recreated on every (re)assignment
local upgradeSignGui: { Price: TextLabel, Counter: TextLabel, RobuxFrame: GuiObject, RobuxPrice: TextLabel } | nil = nil
local ownedPlotFolder: Instance? = nil -- the plot setupContainer currently belongs to, if any

local function ClearSetup()
	if setupContainer then
		setupContainer:Destroy()
		setupContainer = nil
	end
	upgradeSignGui = nil
	ownedPlotFolder = nil
end

-- The Robux button shows the next level's product price ("-" while it's a 0
-- placeholder) and hides at MAX_LEVEL.
local function RefreshSignText(level: number)
	if not upgradeSignGui then
		return
	end
	local maxed = level >= BaseUpgradesConfig.MAX_LEVEL
	local nextLevel = level + 1
	local productId = if maxed then nil else MonetizationUtils.GetLevelProductId(MonetizationConfig.DevProducts.BaseUpgrade, nextLevel)
	MonetizationUtils.ShowProductPrice(upgradeSignGui.RobuxPrice, productId, "-")
	upgradeSignGui.RobuxFrame.Visible = not maxed
	if maxed then
		upgradeSignGui.Price.Text = "MAX"
		upgradeSignGui.Counter.Text = `{level} (MAX)`
		return
	end
	upgradeSignGui.Price.Text = `${NumberFormat.Format(BaseUpgradesConfig.Levels[nextLevel].UpgradeCost)}`
	upgradeSignGui.Counter.Text = `{level} > {nextLevel}`
end

local function SpawnUpgradeSignSetup(plotFolder: Instance)
	ClearSetup()

	local plotNumber = plotFolder.Name:match("%d+")
	local markers = plotNumber
		and Workspace:WaitForChild("Functional"):WaitForChild("BaseItemsSpawnCFrames"):FindFirstChild(plotNumber)
	if not markers then
		warn(`PlotUpgradeController: no BaseItemsSpawnCFrames markers found for plot '{plotFolder.Name}'`)
		return
	end

	local container = Instance.new("Folder")
	container.Name = "ClientPlotUpgradeSetup"
	container.Parent = plotFolder
	setupContainer = container

	local upgradeSign = BaseModels.UpgradeSign:Clone()
	upgradeSign:PivotTo((markers:WaitForChild("UpgradeBaseSignCFrame") :: BasePart).CFrame)
	upgradeSign.Parent = container

	local signAnchor = upgradeSign.Anchor :: BasePart
	local frame = signAnchor.SurfaceGui.Frame
	local cashButton = frame.CashFrame.UpgradeButton :: TextButton
	local robuxButton = frame.RobuxFrame.UpgradeButton :: TextButton
	upgradeSignGui = {
		Price = cashButton.UpgradePrice :: TextLabel,
		Counter = cashButton.UpgradeCounter :: TextLabel,
		RobuxFrame = frame.RobuxFrame :: GuiObject,
		RobuxPrice = robuxButton.UpgradePrice :: TextLabel,
	}
	cashButton.Activated:Connect(function()
		Net:RemoteEvent(RemoteConfig.Base.RequestUpgrade.Name):FireServer()
	end)
	robuxButton.Activated:Connect(function()
		Net:RemoteEvent(RemoteConfig.Base.RequestRobuxUpgrade.Name):FireServer()
	end)
	-- Goes away with the sign (it's parented under the Anchor), so ClearSetup
	-- needs nothing extra.
	AffordNoticeController.Attach(signAnchor, { "BaseUpgrade" }, AffordabilityConfig.NOTICE_SIZE_PLOT_SIGN)

	RefreshSignText(localPlayer.PlayerData.BaseLevel.Value)
end

local function SetupPlot(plotFolder: Instance)
	local isOwner = plotFolder:GetAttribute(PlotConfig.OWNER_ATTRIBUTE) == localPlayer.UserId
	if not isOwner then
		-- Start() calls this for every plot, not just the one we own - only
		-- tear down if this plot is the one our setup actually belongs to,
		-- otherwise every other player's unowned plot would wipe it out.
		if ownedPlotFolder == plotFolder then
			ClearSetup()
		end
		return
	end
	ownedPlotFolder = plotFolder
	SpawnUpgradeSignSetup(plotFolder)
end

function PlotUpgradeController.Start()
	local baseLevelValue = PlayerDataClient.Await("BaseLevel") :: NumberValue

	baseLevelValue:GetPropertyChangedSignal("Value"):Connect(function()
		RefreshSignText(baseLevelValue.Value)
	end)

	local plotsFolder = Workspace:WaitForChild("Functional"):WaitForChild("Spawns"):WaitForChild("Plots")

	local function ListenToPlot(plotFolder: Instance)
		local function Refresh()
			SetupPlot(plotFolder)
		end
		Refresh()
		plotFolder:GetAttributeChangedSignal(PlotConfig.OWNER_ATTRIBUTE):Connect(Refresh)
	end

	for _, plotFolder in plotsFolder:GetChildren() do
		ListenToPlot(plotFolder)
	end
	plotsFolder.ChildAdded:Connect(ListenToPlot)
end

return PlotUpgradeController
