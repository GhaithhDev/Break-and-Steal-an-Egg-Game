--[[
	TutorialController

	Walks a new player through TutorialConfig.Sections, in order, showing the banner
	(Main.Frames.Tutorial) and guiding them to each step's target with both the 3D
	TutorialBeam (character -> target) and an ObjectiveIndicator arrow with the focus
	overlay. The server (TutorialService) owns progress: it tells us which sections are
	done over TutorialInfoUpdated and we show the first one that isn't.

	Targets that can change under the player (the nearest unbroken egg, the nearest
	animal waiting to be stolen) are re-picked every TutorialConfig.TargetRefreshInterval
	seconds from one RenderStepped loop.

	The UI sections (BuyPickaxe, DailyReward) are "flows": while
	their frame is closed the arrow + beam lead to the shop stand (DailyRewards has no
	stand, so it is opened outright and reopened if closed early); once it is open the
	3D pointer stops and UIHighlightController spotlights the button to press. When the
	server marks the section done while the frame is still open, the X is spotlit
	instead and the next section waits for the frame to close.
]]

--//Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

--//References
local tutorialBeam = ReplicatedStorage.Shared.Assets.Tutorial.TutorialBeam

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local Tags = require(ReplicatedStorage.Shared.Configs.Tags)
local TutorialConfig = require(ReplicatedStorage.Shared.Configs.TutorialConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Controllers
local DailyRewardsController = require(script.Parent.DailyRewardsController)
local ObjectiveIndicatorController = require(script.Parent.ObjectiveIndicatorController)
local PopupController = require(script.Parent.PopupController)
local SoundController = require(script.Parent.Parent.Sound.SoundController)
local TreadmillController = require(script.Parent.Parent.Plot.TreadmillController)
local UIHighlightController = require(script.Parent.UIHighlightController)
local UIRef = require(script.Parent.UIRef)

local localPlayer = Players.LocalPlayer
local sectionsOrder = TutorialConfig.Sections

local TutorialController = {}

--//UI
local tutorialFrame: Frame
local tutorialText: TextLabel
local framesFolder: Instance

--//Cache
local tutorialInfo = nil
local activeTutorial: string? = nil
local character: Model? = nil
local renderConnection: RBXScriptConnection? = nil
local playerBase: Instance? = nil
local currentTarget: Instance? = nil -- what the beam and the indicator point at right now
local nextTargetRefresh = 0
local reopenAt: number? = nil -- when a flow's self-opened frame gets reopened after being closed early
local closing: { frame: Frame, connection: RBXScriptConnection }? = nil -- the close phase, while a done section's frame is still open

------------------------------------------------------------------------
-- Lookups
------------------------------------------------------------------------

local function CharacterPosition(): Vector3?
	return if character then character:GetPivot().Position else nil
end

local function GetPlayerBase(): Instance?
	for _, base in Workspace:WaitForChild("Functional"):WaitForChild("Spawns"):WaitForChild("Plots"):GetChildren() do
		if base:GetAttribute("Owner") == localPlayer.UserId and base:IsA("Folder") then
			return base
		end
	end
	return nil
end

local function WaitUntilBase()
	while not playerBase do
		playerBase = GetPlayerBase()
		if not playerBase then
			task.wait()
		end
	end
end

-- The PlotLevelN model (the pen itself), not the UpgradeSign that sits next to it.
local function GetBaseModel(): Model?
	if not playerBase then
		return nil
	end
	for _, child in playerBase:GetChildren() do
		if child:IsA("Model") and child.Name:match("^PlotLevel") then
			return child
		end
	end
	return playerBase:FindFirstChildWhichIsA("Model")
end

-- The closest area egg (SpawnsEggsService tags them) that can still be broken.
local function NearestEgg(): Model?
	local origin = CharacterPosition()
	if not origin then
		return nil
	end
	local best: Model? = nil
	local bestDistance = math.huge
	for _, egg in CollectionService:GetTagged(Tags.AreaEgg) do
		if not egg:IsA("Model") or not egg:IsDescendantOf(Workspace) or egg:GetAttribute("Breaking") then
			continue
		end
		local distance = (egg:GetPivot().Position - origin).Magnitude
		if distance < bestDistance then
			best, bestDistance = egg, distance
		end
	end
	return best
end

-- The closest animal lying on the ground waiting to be stolen - carried ones live
-- under their thief's character, so only Spawns.AreaAnimals is looked at.
local function NearestGroundAnimal(): Model?
	local origin = CharacterPosition()
	local functional = Workspace:FindFirstChild("Functional")
	local spawns = functional and functional:FindFirstChild("Spawns")
	local animalsFolder = spawns and spawns:FindFirstChild("AreaAnimals")
	if not origin or not animalsFolder then
		return nil
	end
	local best: Model? = nil
	local bestDistance = math.huge
	for _, animal in animalsFolder:GetChildren() do
		if animal:IsA("Model") then
			local distance = (animal:GetPivot().Position - origin).Magnitude
			if distance < bestDistance then
				best, bestDistance = animal, distance
			end
		end
	end
	return best
end

-- The client-spawned treadmill model, or its marker part before it exists.
local function TreadmillTarget(): Instance?
	local model = TreadmillController.GetTreadmillModel()
	if model then
		return model
	end
	local plotNumber = playerBase and playerBase.Name:match("%d+")
	local functional = Workspace:FindFirstChild("Functional")
	local markersFolder = functional and functional:FindFirstChild("BaseItemsSpawnCFrames")
	local markers = plotNumber and markersFolder and markersFolder:FindFirstChild(plotNumber)
	return markers and markers:FindFirstChild("TreadmillCFrame")
end

-- A Hub shop's model (Map.Hub.<shop>.<shop>, the thing AffordNoticeController hangs the
-- "!" on) to walk to. It streams, so while it is out the walk-up marker part
-- (Functional.OpenFrames.<frame>, an invisible box) stands in, unframed.
local function ShopTarget(shopName: string, frameName: string): (Instance?, boolean)
	local map = Workspace:FindFirstChild("Map")
	local hub = map and map:FindFirstChild("Hub")
	local folder = hub and hub:FindFirstChild(shopName)
	local model = folder and folder:FindFirstChild(shopName)
	if model and model:IsA("Model") then
		return model, true
	end
	local functional = Workspace:FindFirstChild("Functional")
	local openFrames = functional and functional:FindFirstChild("OpenFrames")
	return openFrames and openFrames:FindFirstChild(frameName), false
end

-- The cheapest item still for sale, by the same rule the server grants cash for
-- (lowest CashCost, ties on id): `isForSale(id)` reads the card, since a card's buy
-- button is only shown while the item is unowned.
local function CheapestForSale(items: { [string]: { CashCost: number } }, isForSale: (string) -> boolean): string?
	local bestId: string?, bestCost: number?
	for id, item in items do
		if not isForSale(id) then
			continue
		end
		if not bestCost or item.CashCost < bestCost or (item.CashCost == bestCost and id < bestId :: string) then
			bestId, bestCost = id, item.CashCost
		end
	end
	return bestId
end

-- PickaxesFrame.ScrollingFrame.<pickaxeId>.PurchaseButtons.Cash (PickaxesController
-- hides the purchase buttons once owned).
local function NextPickaxeButton(frame: Instance): GuiObject?
	local list = frame:FindFirstChild("ScrollingFrame")
	local function cashButton(id: string): GuiObject?
		local card = list and list:FindFirstChild(id)
		local buttons = card and card:FindFirstChild("PurchaseButtons")
		local cash = buttons and buttons:FindFirstChild("Cash")
		return if cash and cash:IsA("GuiObject") then cash else nil
	end
	local id = CheapestForSale(PickaxesConfig.Items, function(pickaxeId)
		local cash = cashButton(pickaxeId)
		return cash ~= nil and cash.Visible
	end)
	return id and cashButton(id)
end

-- The frame's registered close button (PopupController's CloseButton ObjectValue), or
-- Header.X for frames registered in code (DailyRewards).
local function CloseButtonOf(frame: Instance): GuiObject?
	local value = frame:FindFirstChild("CloseButton")
	local button = if value and value:IsA("ObjectValue") then value.Value else nil
	if not button then
		local header = frame:FindFirstChild("Header")
		button = header and header:FindFirstChild("X")
	end
	return if button and button:IsA("GuiObject") then button else nil
end

------------------------------------------------------------------------
-- Beam + indicator
------------------------------------------------------------------------

local function ClearBeam()
	local beam = character and character:FindFirstChild("TutorialBeam")
	if beam then
		beam:Destroy()
	end
end

local function HookBeamTo(part: BasePart)
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	local rootAttachment = rootPart and rootPart:FindFirstChildWhichIsA("Attachment")
	if not character or not rootAttachment then
		return
	end
	local beam = character:FindFirstChild("TutorialBeam") or tutorialBeam:Clone()
	beam.Parent = character
	beam.Attachment0 = rootAttachment
	beam.Attachment1 = part:FindFirstChildWhichIsA("Attachment") or Instance.new("Attachment", part)
end

local function PartOf(target: Instance): BasePart?
	if target:IsA("BasePart") then
		return target
	elseif target:IsA("Model") then
		return target.PrimaryPart or target:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function ClearTarget()
	if currentTarget then
		ObjectiveIndicatorController.Stop(currentTarget)
		currentTarget = nil
	end
	ClearBeam()
end

local function ClearHighlight()
	if UIHighlightController.IsHighlighting() then
		UIHighlightController.Clear()
	end
end

local function SetTarget(target: Instance?, sectionName: string, focusBounds: boolean)
	if target == currentTarget then
		return
	end
	ClearTarget()
	if not target then
		return
	end
	currentTarget = target
	ObjectiveIndicatorController.Point(target, {
		Label = TutorialConfig.IndicatorLabel[sectionName],
		FocusBounds = focusBounds,
		Focus = true,
	})
	local part = PartOf(target)
	if part then
		HookBeamTo(part)
	end
end

local function SetHighlight(button: GuiObject?)
	if not button then
		ClearHighlight()
	elseif not UIHighlightController.IsHighlighting(button) then
		UIHighlightController.Highlight(button)
	end
end

-- What each section points at, and whether the focus hole should frame it (the base is
-- the whole floor, so the hole stays on the arrow there).
local sectionTargets: { [string]: () -> (Instance?, boolean) } = {
	BreakEgg = function()
		return NearestEgg(), true
	end,
	Steal = function()
		return NearestGroundAnimal(), true
	end,
	Escape = function()
		return GetBaseModel().PrimaryPart, false
	end,
	PlacePet = function()
		return GetBaseModel().PrimaryPart, false
	end,
	Treadmill = function()
		return TreadmillTarget(), true
	end,
}

-- The UI sections. Frame = the Main.Frames popup the step happens in (nil for a
-- button that is always on screen); Stand = where to walk while it is closed; Open =
-- open it ourselves instead; Button = what to spotlight once it is open; the X is
-- CloseButtonOf(frame).
type Flow = {
	Frame: string?,
	Stand: (() -> (Instance?, boolean))?,
	Open: boolean?,
	Button: (frame: Instance?) -> GuiObject?,
}

local sectionFlows: { [string]: Flow } = {
	BuyPickaxe = {
		Frame = "PickaxesFrame",
		Stand = function()
			return ShopTarget("PickaxesShop", "PickaxesFrame")
		end,
		Button = function(frame)
			return frame and NextPickaxeButton(frame)
		end,
	},
	DailyReward = {
		Frame = "DailyRewards",
		Open = true,
		Button = function()
			return DailyRewardsController.GetClaimButton()
		end,
	},
}

local function FlowFrame(flow: Flow): Frame?
	local frame = flow.Frame and framesFolder:FindFirstChild(flow.Frame)
	return if frame and frame:IsA("Frame") then frame else nil
end

-- Frame closed: lead to the stand (or open it ourselves); frame open: spotlight the button.
local function RefreshFlow(sectionName: string, flow: Flow)
	local frame = FlowFrame(flow)
	if flow.Frame and not (frame and frame.Visible) then
		ClearHighlight()
		if flow.Open and frame then
			local now = os.clock()
			if not reopenAt then
				reopenAt = now + TutorialConfig.ReopenDelay
			elseif now >= reopenAt then
				reopenAt = nil
				PopupController.Open(frame)
			end
		end
		local target, focusBounds = nil, false
		if flow.Stand then
			target, focusBounds = flow.Stand()
		end
		SetTarget(target, sectionName, focusBounds)
		return
	end
	ClearTarget()
	SetHighlight(flow.Button(frame))
end

local function RefreshTarget()
	if closing then
		return -- the X is spotlit; nothing else to point at until the frame closes
	end
	local flow = activeTutorial and sectionFlows[activeTutorial]
	if flow then
		RefreshFlow(activeTutorial :: string, flow)
		return
	end
	local pick = activeTutorial and sectionTargets[activeTutorial]
	if not pick then
		ClearTarget()
		return
	end
	local target, focusBounds = pick()
	SetTarget(target, activeTutorial :: string, focusBounds)
end

------------------------------------------------------------------------
-- Sections
------------------------------------------------------------------------

local function ShowSection(sectionName: string)
	tutorialText.Text = TutorialConfig.Text[sectionName] or sectionName
	tutorialFrame.Visible = true
	nextTargetRefresh = 0
	reopenAt = os.clock() -- a flow that opens its own frame does so right away
	RefreshTarget()
end

local function Update()
	local now = os.clock()
	if now >= nextTargetRefresh then
		nextTargetRefresh = now + TutorialConfig.TargetRefreshInterval
		RefreshTarget()
	end
end

local function OnSectionCompleted()
	activeTutorial = nil
	for _, sectionName in sectionsOrder do
		if not tutorialInfo[sectionName] then
			activeTutorial = sectionName
			break
		end
	end

	ClearTarget()
	ClearHighlight()

	if not activeTutorial then
		tutorialFrame.Visible = false
		if renderConnection then
			renderConnection:Disconnect()
			renderConnection = nil
		end
	end
end

-- Re-derives the active section from the progress table and shows it if it changed.
-- A section completed out of order (a pickaxe bought during PlacePet) leaves the active
-- one alone, so it isn't shown again.
local function SyncActiveSection()
	local previous = activeTutorial
	OnSectionCompleted()
	if activeTutorial and activeTutorial ~= previous then
		ShowSection(activeTutorial)
	elseif activeTutorial then
		RefreshTarget()
	end
end

local function ExitClosePhase()
	local phase = closing
	if not phase then
		return
	end
	closing = nil
	phase.connection:Disconnect()
	ClearHighlight()
end

-- The section is done but its frame is still up: spotlight the X and hold the next
-- section until the frame closes (the X, walking out of the shop's zone, or a
-- section change while we wait all count).
local function EnterClosePhase(sectionName: string, frame: Frame)
	ExitClosePhase()
	ClearTarget()
	tutorialText.Text = TutorialConfig.CloseText[sectionName] or TutorialConfig.Text[sectionName]
	SetHighlight(CloseButtonOf(frame))
	closing = {
		frame = frame,
		connection = frame:GetPropertyChangedSignal("Visible"):Connect(function()
			if not frame.Visible then
				ExitClosePhase()
				SyncActiveSection()
			end
		end),
	}
end

function TutorialController.Start()
	local mainGui = UIRef.Main()
	framesFolder = mainGui:WaitForChild("Frames")
	tutorialFrame = framesFolder:WaitForChild("Tutorial")
	tutorialText = tutorialFrame:WaitForChild("TextLabel")

	tutorialInfo = Net:RemoteFunction(RemoteConfig.Tutorial.GetTutorialData.Name):InvokeServer()
	if not tutorialInfo then
		warn("Tutorial data cannot be found")
		return
	end
	if tutorialInfo == "Completed" then
		return
	end

	character = localPlayer.Character or localPlayer.CharacterAdded:Wait()
	localPlayer.CharacterAdded:Connect(function(newCharacter)
		character = newCharacter
		-- the beam died with the old character; re-pick on the next tick
		ClearTarget()
		nextTargetRefresh = 0
	end)

	Net:RemoteEvent(RemoteConfig.Tutorial.TutorialInfoUpdated.Name).OnClientEvent:Connect(function(newTutorialInfo)
		--SoundController.PlayLocalSound(SoundService.SFX.sparkles)
		tutorialInfo = newTutorialInfo
		if closing then
			return -- already holding for a frame to close; SyncActiveSection runs then
		end
		-- the active section just finished inside its frame: close it before moving on
		local flow = activeTutorial and newTutorialInfo[activeTutorial] and sectionFlows[activeTutorial]
		local frame = flow and FlowFrame(flow)
		if frame and frame.Visible then
			EnterClosePhase(activeTutorial :: string, frame)
			return
		end
		SyncActiveSection()
	end)

	OnSectionCompleted()
	if not activeTutorial then
		return
	end

	renderConnection = RunService.RenderStepped:Connect(Update)
	WaitUntilBase()
	if activeTutorial then
		ShowSection(activeTutorial)
	end
end

return TutorialController
