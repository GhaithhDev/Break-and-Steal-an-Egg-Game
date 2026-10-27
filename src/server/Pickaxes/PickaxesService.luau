--[[
	PickaxesService

	The Pickaxe Shop (Main.Frames.PickaxesFrame, driven by PickaxesController):
	pickaxes bought with Cash or Robux and one equipped at a time. Port of Build
	Ladder's AxesService. Owns three things:

	  1. Buying and equipping. Ownership rides on the generic
	     MonetizationService.OwnsPass store under the "Pickaxes" category, exactly
	     like TrailsAndAurasService, so a Robux purchase through
	     MonetizationConfig.GamePasses.Pickaxes needs no fulfilment code of its
	     own. The default pickaxe (PickaxesConfig.DEFAULT_PICKAXE) is free and
	     always owned. Buying one (Cash or Robux) equips it on the spot, through
	     the same pass-granted hook that refreshes the "!".
	  2. Granting: every player holds exactly one pickaxe Tool, cloned from
	     ReplicatedStorage.Shared.Assets.Pickaxes and re-derived from their
	     profile on join, on every respawn and on every equip - the same shape as
	     BatsService.giveBat. The clone is renamed to PickaxesConfig.Tool.ToolName
	     so PickaxeController/BreakEggsService recognise it, tagged with a
	     "PickaxeId" attribute so the client can look up its damage, and a
	     "Rarity" attribute the Satchel hotbar colours its name by.
	  3. Tool setup: the Tools are authored with Anchored parts and no welds,
	     which would freeze the character on equip, so every part gets welded to
	     the Handle, unanchored and made massless (PrepareTool). StarterPack and
	     players' Backpacks and characters are watched too, so a pickaxe dropped
	     straight into StarterPack while testing still works.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPack = game:GetService("StarterPack")

--//Configs
local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local NumberFormat = require(ReplicatedStorage.Shared.Packages.NumberFormat)

--//Modules
local BigNumber = require(ReplicatedStorage.Shared.Modules.BigNumber)
local Notify = require(ReplicatedStorage.Shared.Modules.Notify)

--//Services
local AffordabilityService = require(ServerScriptService.Server.Currency.AffordabilityService)
local DataManager = require(ServerScriptService.Server.Data.Manager)
local MonetizationService = require(ServerScriptService.Server.Monetization.MonetizationService)
local PainPointOffersService = require(ServerScriptService.Server.Monetization.PainPointOffersService)
local TutorialService = require(ServerScriptService.Server.Tutorial.TutorialService)
-- Injected in Start() from the Services table rather than require()d directly,
-- the same way TrailsAndAurasService takes it.
local CurrencyService

-- FindFirstChild rather than a direct index so a place without the folder still
-- boots (with a warning per grant) instead of failing every service's require.
local PICKAXE_ASSETS = ReplicatedStorage.Shared.Assets:FindFirstChild("Pickaxes")

-- MonetizationService.OwnsPass category - also the MonetizationConfig.GamePasses
-- key, which is what lets ProcessReceipt map a Robux purchase back here.
local OWNED_CATEGORY = "Pickaxes"
local PICKAXE_ID_ATTRIBUTE = "PickaxeId"
-- Read by the Satchel hotbar to pick the Assets.Gradients gradient for the tool's name.
local RARITY_ATTRIBUTE = "Rarity"
-- How long an equip-into-hand waits for the avatar to finish applying before it
-- equips anyway (see equipWhenReady).
local APPEARANCE_WAIT_SECONDS = 10
-- Set on a pickaxe givePickaxe is taking back, so its loss watch knows the
-- Destroy was deliberate and doesn't re-grant.
local REPLACING_ATTRIBUTE = "PickaxeReplacing"

local PickaxesService = {}

local function isOwned(player: Player, pickaxeId: string): boolean
	return pickaxeId == PickaxesConfig.DEFAULT_PICKAXE or MonetizationService.OwnsPass(player, OWNED_CATEGORY, pickaxeId)
end

local function getEquipped(player: Player): string
	return PickaxesConfig.Resolve(DataManager.Get(player, "EquippedPickaxe"))
end

local function getStatus(player: Player)
	local owned = {}
	for id in PickaxesConfig.Items do
		owned[id] = isOwned(player, id)
	end
	return {
		Owned = owned,
		Equipped = getEquipped(player),
	}
end

-- The cheapest pickaxe the player doesn't own yet, for the "You can now buy a
-- new pickaxe!" cue - nil once they own them all. Ties break on id so the
-- target is stable.
function PickaxesService.GetCheapestUnowned(player: Player): (string?, number?)
	local bestId: string?, bestCost: number?
	for id, item in PickaxesConfig.Items do
		if isOwned(player, id) then
			continue
		end
		if not bestCost or item.CashCost < bestCost or (item.CashCost == bestCost and id < (bestId :: string)) then
			bestId, bestCost = id, item.CashCost
		end
	end
	return bestId, bestCost
end

------------------------------------------------------------------------
-- Tool setup
------------------------------------------------------------------------

function PickaxesService.IsPickaxe(instance: Instance): boolean
	return instance:IsA("Tool") and instance.Name == PickaxesConfig.Tool.ToolName
end

-- Every part joined to the Handle, directly or through other joints inside the tool.
local function ConnectedToHandle(tool: Tool, handle: BasePart): { [BasePart]: boolean }
	local links: { [BasePart]: { BasePart } } = {}
	local function link(a: BasePart, b: BasePart)
		links[a] = links[a] or {}
		table.insert(links[a], b)
	end
	for _, descendant in tool:GetDescendants() do
		if descendant:IsA("JointInstance") or descendant:IsA("WeldConstraint") then
			local joint = descendant :: any
			local a, b = joint.Part0, joint.Part1
			if a and b and a:IsA("BasePart") and b:IsA("BasePart") then
				link(a, b)
				link(b, a)
			end
		end
	end

	local reached: { [BasePart]: boolean } = { [handle] = true }
	local queue: { BasePart } = { handle }
	while #queue > 0 do
		local part = table.remove(queue) :: BasePart
		local neighbours = links[part]
		if neighbours then
			for _, other in neighbours do
				if not reached[other] then
					reached[other] = true
					table.insert(queue, other)
				end
			end
		end
	end
	return reached
end

-- Makes a pickaxe holdable. Tools that are already set up properly are left alone.
local function PrepareTool(tool: Tool)
	local handle = tool:FindFirstChild("Handle")
	if not (handle and handle:IsA("BasePart")) then
		warn(`PickaxesService: {tool:GetFullName()} has no Handle part - it can't be held`)
		return
	end

	local parts: { BasePart } = {}
	local anyAnchored = false
	for _, descendant in tool:GetDescendants() do
		if descendant:IsA("BasePart") then
			table.insert(parts, descendant)
			anyAnchored = anyAnchored or descendant.Anchored
		end
	end
	if not anyAnchored then
		return
	end

	local connected = ConnectedToHandle(tool, handle)
	for _, part in parts do
		if not connected[part] then
			local weld = Instance.new("Weld")
			weld.Name = "PickaxeWeld"
			weld.Part0 = handle
			weld.Part1 = part
			weld.C0 = handle.CFrame:ToObjectSpace(part.CFrame)
			weld.Parent = part
		end
		part.Anchored = false
		part.Massless = true
		if part ~= handle then
			part.CanCollide = false -- the Handle keeps its collision, so a dropped pickaxe lands on the ground
		end
	end
end

local function WatchContainer(container: Instance)
	local function Check(child: Instance)
		if PickaxesService.IsPickaxe(child) then
			PrepareTool(child :: Tool)
		end
	end
	for _, child in container:GetChildren() do
		Check(child)
	end
	container.ChildAdded:Connect(Check)
end

------------------------------------------------------------------------
-- Granting
------------------------------------------------------------------------

local function hasPickaxe(player: Player): boolean
	for _, container in { player:FindFirstChildOfClass("Backpack"), player.Character } do
		for _, child in container:GetChildren() do
			if PickaxesService.IsPickaxe(child) then
				return true
			end
		end
	end
	return false
end

-- An equipped tool hangs off nothing but the engine's RightGrip on RightHand. If
-- the avatar's body parts land after the equip, RightHand is replaced, the grip
-- goes with it and the unanchored tool falls out of the world. So an equip into
-- the hand waits for the appearance first (capped), and only equips if nothing
-- has moved on meanwhile.
local function equipWhenReady(player: Player, character: Model, tool: Tool)
	local deadline = os.clock() + APPEARANCE_WAIT_SECONDS
	while not player:HasAppearanceLoaded() and os.clock() < deadline do
		task.wait(0.1)
	end

	if player.Character ~= character or tool.Parent ~= player:FindFirstChildOfClass("Backpack") then
		return -- respawned, replaced by a newer givePickaxe, or already equipped
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		humanoid:EquipTool(tool)
	end
end

local givePickaxe

-- The backstop for anything else that loses the pickaxe (a fall through the
-- map, the grip case above): once it's gone from both the Backpack and the
-- character, hand a new one over. givePickaxe's own take-backs are marked and skipped.
local function watchForLoss(player: Player, tool: Tool)
	tool.AncestryChanged:Connect(function(_, parent)
		if parent or tool:GetAttribute(REPLACING_ATTRIBUTE) then
			return
		end
		task.defer(function()
			if player:IsDescendantOf(Players) and not hasPickaxe(player) then
				givePickaxe(player)
			end
		end)
	end)
end

function givePickaxe(player: Player)
	DataManager.YieldUntilLoadedOrReleased(player)
	if not player:IsDescendantOf(Players) then
		return
	end

	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end

	-- Take back whatever pickaxe they have, remembering whether it was in hand
	-- so a switch made from the shop mid-swing puts the new one straight into the hand.
	local character = player.Character
	local wasHolding = false
	for _, container in { backpack, character } do
		if not container then
			continue
		end
		for _, tool in container:GetChildren() do
			if PickaxesService.IsPickaxe(tool) then
				wasHolding = wasHolding or container == character
				tool:SetAttribute(REPLACING_ATTRIBUTE, true)
				tool:Destroy()
			end
		end
	end

	local pickaxeId = getEquipped(player)
	local item = PickaxesConfig.Items[pickaxeId]
	local template = PICKAXE_ASSETS and PICKAXE_ASSETS:FindFirstChild(pickaxeId)
	if not (template and template:IsA("Tool")) then
		warn(`PickaxesService: no Tool named {pickaxeId} under ReplicatedStorage.Shared.Assets.Pickaxes`)
		return
	end

	local tool = template:Clone()
	tool.Name = PickaxesConfig.Tool.ToolName
	tool.TextureId = item.Image
	tool:SetAttribute(PICKAXE_ID_ATTRIBUTE, pickaxeId)
	tool:SetAttribute(RARITY_ATTRIBUTE, item.Rarity)
	-- Like the bat: Backspace would otherwise throw it on the ground, and a loose
	-- pickaxe falls through the map.
	tool.CanBeDropped = false
	PrepareTool(tool)
	tool.Parent = backpack
	watchForLoss(player, tool)

	-- The tutorial's first step is breaking an egg, which reads as broken with the
	-- pickaxe sitting unselected in the hotbar - so that step gets it put in the
	-- hand too. Checked here as well as in TutorialService's activation hook so a
	-- death mid-step doesn't drop it back to the backpack: this runs on every
	-- CharacterAdded.
	if character and (wasHolding or TutorialService.GetActiveSection(player) == "BreakEgg") then
		task.spawn(equipWhenReady, player, character, tool)
	end
end

-- Puts the pickaxe they already have into their hand, for TutorialService's
-- BreakEgg hook. Separate from givePickaxe because the hook can land either side
-- of it: whichever of the two runs second is the one that equips.
function PickaxesService.EquipToHand(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (character and humanoid and humanoid.Health > 0) then
		return -- no character yet; givePickaxe's CharacterAdded pass covers it
	end
	for _, tool in character:GetChildren() do
		if PickaxesService.IsPickaxe(tool) then
			return -- already in hand
		end
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end
	for _, tool in backpack:GetChildren() do
		if PickaxesService.IsPickaxe(tool) then
			task.spawn(equipWhenReady, player, character, tool)
			return
		end
	end
end

-- Moves a pickaxe they're holding back into the Backpack - AreaAnimalCarry keeps
-- it there while they carry an animal. Any other tool in hand is left alone.
function PickaxesService.PutAway(player: Player)
	local character = player.Character
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not (character and backpack) then
		return
	end
	for _, tool in character:GetChildren() do
		if PickaxesService.IsPickaxe(tool) then
			tool.Parent = backpack
		end
	end
end

------------------------------------------------------------------------
-- Buying and equipping
------------------------------------------------------------------------

local function onBuyWithCash(player: Player, pickaxeId: any): boolean
	local item = typeof(pickaxeId) == "string" and PickaxesConfig.Items[pickaxeId]
	if not item then
		Notify.Send(player, "error", "That pickaxe doesn't exist.")
		return false
	end

	if isOwned(player, pickaxeId) then
		Notify.Send(player, "error", `You already own the {item.Name}!`)
		return false
	end

	-- Cash is a BigNumber, so the affordability compare and the deduction both
	-- go through TrySpend - same as TrailsAndAurasService.
	if not CurrencyService.TrySpend(player, BigNumber.New(item.CashCost)) then
		Notify.Send(player, "error", `You need ${NumberFormat.Format(item.CashCost)} to buy the {item.Name}!`)
		PainPointOffersService.OfferCash(player, item.CashCost)
		return false
	end

	MonetizationService.GrantPass(player, OWNED_CATEGORY, pickaxeId)
	Notify.Send(player, "success", `Purchased the {item.Name}!`)
	return true
end

local function onRequestRobuxPurchase(player: Player, pickaxeId: any)
	local item = typeof(pickaxeId) == "string" and PickaxesConfig.Items[pickaxeId]
	if not item then
		Notify.Send(player, "error", "That pickaxe doesn't exist.")
		return
	end

	local passes = MonetizationConfig.GamePasses[OWNED_CATEGORY]
	local productId = passes and passes[pickaxeId]
	if not productId or productId == 0 then
		Notify.Send(player, "error", "That pickaxe isn't purchasable with Robux yet.")
		return
	end

	if isOwned(player, pickaxeId) then
		Notify.Send(player, "error", `You already own the {item.Name}!`)
		return
	end

	MonetizationService.PromptPurchaseById(player, productId)
end

-- Equipping replaces whatever pickaxe is held (givePickaxe takes the old one
-- back), so there's no separate unequip. Shared by the shop's Equip button and
-- the auto-equip on purchase; callers check ownership first.
local function equip(player: Player, pickaxeId: string): boolean
	if getEquipped(player) == pickaxeId then
		return false
	end

	if not DataManager.Set(player, "EquippedPickaxe", pickaxeId) then
		return false
	end
	givePickaxe(player)
	return true
end

local function onEquip(player: Player, pickaxeId: any): boolean
	local item = typeof(pickaxeId) == "string" and PickaxesConfig.Items[pickaxeId]
	if not item then
		Notify.Send(player, "error", "That pickaxe doesn't exist.")
		return false
	end

	if not isOwned(player, pickaxeId) then
		Notify.Send(player, "error", `You don't own the {item.Name} yet!`)
		return false
	end

	if not equip(player, pickaxeId) then
		return false
	end
	Notify.Send(player, "success", `Equipped the {item.Name}!`)
	return true
end

------------------------------------------------------------------------

-- Connected before the first grant: givePickaxe yields on the profile, and a
-- character that spawns during that wait still gets a pickaxe.
local function setupPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		WatchContainer(character)
		givePickaxe(player)
	end)
	givePickaxe(player)
end

function PickaxesService.Start(Services)
	CurrencyService = Services.CurrencyService

	Net:Handle(RemoteConfig.Pickaxes.GetStatus.Name, getStatus)
	Net:Handle(RemoteConfig.Pickaxes.BuyWithCash.Name, onBuyWithCash)
	Net:Connect(RemoteConfig.Pickaxes.RequestRobuxPurchase.Name, onRequestRobuxPurchase)
	Net:Handle(RemoteConfig.Pickaxes.Equip.Name, onEquip)

	AffordabilityService.Register("Pickaxe", "You can now buy a new pickaxe!", PickaxesService.GetCheapestUnowned)
	-- One hook per pickaxe covers both onBuyWithCash's GrantPass and a Robux
	-- grant out of ProcessReceipt, so a new pickaxe goes straight into use and
	-- the "!" moves on to the next one either way. Equip runs first so a Cash
	-- purchase's reply already reports the new pickaxe as equipped.
	for id in PickaxesConfig.Items do
		MonetizationService.RegisterPassGrantedHandler(OWNED_CATEGORY, id, function(player)
			equip(player, id)
			AffordabilityService.Refresh(player, "Pickaxe")
			TutorialService.CompleteSection(player, "BuyPickaxe")
		end)
	end

	WatchContainer(StarterPack)
	for _, player in Players:GetPlayers() do
		task.spawn(setupPlayer, player)
	end
	Players.PlayerAdded:Connect(setupPlayer)
end

return PickaxesService
