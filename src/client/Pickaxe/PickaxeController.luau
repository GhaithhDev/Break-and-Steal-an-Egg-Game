--!strict
--[[
	PickaxeController

	The local player's pickaxe: while it's equipped, outline the area egg in reach; on
	click, swing (and keep swinging every cooldown while the button is held, with
	PickaxesConfig.Tool.HoldToSwing, or while Auto Swing is on and an egg is in reach),
	and when the swing lands tell the server which egg it hit, pop the damage number
	off it (EggDamagePopup), bounce and flash it here,
	play the matching sound, burst the PickaxeHit VFX at the top of the egg (sized by
	what the hit did and coloured by the pickaxe's rarity), and shake the camera a
	little. Port of Build Ladder's AxeController.

	Eggs are shared by the whole server, so their health lives there (BreakEggsService,
	the egg's replicated Health attribute). The feedback here is a prediction from that
	attribute - it shows on the very frame the swing lands rather than a round trip
	later - and the break itself is played for everyone off the egg's Breaking
	attribute (EggBreakFXController).

	Aiming: the egg under your mouse if it's in reach, otherwise the closest egg in
	reach (so touch and gamepad players can break eggs too).
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)
local Trove = require(ReplicatedStorage.Shared.Packages.Trove)

--//Controllers
local PickaxeHitVFX = require(script.Parent.PickaxeHitVFX)
local PickaxeSwing = require(script.Parent.PickaxeSwing)
local CameraShakeController = require(script.Parent.Parent.Camera.CameraShakeController)
local EggBounce = require(script.Parent.EggBounce)
local EggChips = require(script.Parent.EggChips)
local EggDamagePopup = require(script.Parent.EggDamagePopup)
local EggHighlighter = require(script.Parent.EggHighlighter)
local PickaxeSounds = require(script.Parent.PickaxeSounds)
local SwingRelayController = require(script.Parent.SwingRelayController)
local EggTargeting = require(script.Parent.EggTargeting)

local MOUSE_RAY_LENGTH = 250
local SWITCH_MARGIN = 0.75 -- studs closer another egg has to be before the outline jumps to it
local RANGE_SLACK = 0.5 -- the outlined egg stays outlined this far past the range (no flicker at the edge)

--//Cache
local localPlayer: Player
local characterTrove = Trove.new()
local equippedTrove = Trove.new()
local equipped: Tool? = nil
local targetEgg: Model? = nil
local targetPart: BasePart? = nil
local lastSwing = -math.huge
local holding = false -- the click / tap / trigger is held down
local autoSwing = false -- mirrors PlayerData.AutoSwing; pushed in by AutoSwingController
local announcedEquipped = false -- what EquippedChanged last told listeners

local PickaxeController = {}

local equippedChanged = Instance.new("BindableEvent")
equippedChanged.Name = "EquippedChanged"
-- Fires (isEquipped: boolean) when the local player takes a pickaxe out or puts it away.
PickaxeController.EquippedChanged = equippedChanged.Event

local hitEggEvent: RemoteEvent

local function IsPickaxe(instance: Instance): boolean
	return instance:IsA("Tool") and instance.Name == PickaxesConfig.Tool.ToolName
end

-- PickaxesService tags every pickaxe it hands out with the PickaxesConfig id it was
-- cloned from. An untagged Tool (one dropped straight into StarterPack while testing)
-- has no id and swings with the PickaxesConfig.Tool fallbacks.
local function PickaxeIdOf(tool: Tool): string?
	local pickaxeId = tool:GetAttribute("PickaxeId")
	return if typeof(pickaxeId) == "string" then pickaxeId else nil
end

-- Damage this pickaxe does per landed swing.
local function DamageOf(tool: Tool): number
	local pickaxeId = PickaxeIdOf(tool)
	return if pickaxeId then PickaxesConfig.DamageFor(pickaxeId) else PickaxesConfig.Tool.Damage
end

-- Seconds this pickaxe waits between swings: the swing animation has to play out first,
-- then the pickaxe's own cooldown counts from where it ends.
local function CooldownOf(tool: Tool, character: Model): number
	local pickaxeId = PickaxeIdOf(tool)
	local base = PickaxesConfig.Cooldown(if pickaxeId then PickaxesConfig.CooldownFor(pickaxeId) else nil)
	return PickaxeSwing.SwingLength(character) + base
end

-- Gradient name (Shared.Assets.Gradients) of this pickaxe's rarity, or nil for an untagged Tool.
local function RarityOf(tool: Tool): string?
	local pickaxeId = PickaxeIdOf(tool)
	return if pickaxeId then PickaxesConfig.Items[PickaxesConfig.Resolve(pickaxeId)].Rarity else nil
end

-- An egg that can still take a hit: not already breaking, not hidden mid-animation here,
-- and with health left.
local function IsBreakable(egg: Model): boolean
	if egg:GetAttribute("Breaking") or EggBounce.IsHidden(egg) then
		return false
	end
	local health = egg:GetAttribute("Health")
	return typeof(health) == "number" and health > 0
end

-- Centre of the egg's box - where the hit burst plays.
local function CenterOf(egg: Model): Vector3
	return egg:GetBoundingBox().Position
end

-- The pickaxe this character is holding right now (an equipped Tool lives inside the character).
local function FindEquipped(character: Model): Tool?
	for _, child in character:GetChildren() do
		if IsPickaxe(child) then
			return child :: Tool
		end
	end
	return nil
end

-- The part under the mouse (nil on touch screens, and when a gamepad is being used even if a
-- mouse is plugged in: the hidden cursor would aim at whatever it was last left over).
local function PointedPart(character: Model): BasePart?
	if not UserInputService.MouseEnabled then
		return nil
	end
	local lastInput = UserInputService:GetLastInputType()
	if lastInput == Enum.UserInputType.Touch or string.sub(lastInput.Name, 1, 7) == "Gamepad" then
		return nil
	end
	local camera = workspace.CurrentCamera
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local result = workspace:Raycast(ray.Origin, ray.Direction * MOUSE_RAY_LENGTH, params)
	local part = result and result.Instance
	return if part and part:IsA("BasePart") then part else nil
end

local function FindTarget(character: Model, root: BasePart): (Model?, BasePart?)
	local range = PickaxesConfig.Range()

	-- what the mouse points at wins straight away: that's a clear choice
	local part = PointedPart(character)
	if part and EggTargeting.DistanceToPart(part, root.Position) <= range then
		local egg = EggTargeting.FromPart(part)
		if egg and IsBreakable(egg) then
			return egg, part
		end
	end

	local nearest, nearestPart = EggTargeting.FindNearest(root.Position, range, { character }, IsBreakable)

	-- otherwise stick with the egg already outlined unless another is clearly closer, so
	-- standing between two eggs or at the edge of reach doesn't make the outline flicker
	local current, currentPart = targetEgg, targetPart
	if current and currentPart and current ~= nearest and currentPart.Parent and IsBreakable(current) then
		local currentDistance = EggTargeting.DistanceToPart(currentPart, root.Position)
		if currentDistance <= range + RANGE_SLACK then
			if not (nearest and nearestPart) then
				return current, currentPart
			end
			if EggTargeting.DistanceToPart(nearestPart, root.Position) + SWITCH_MARGIN >= currentDistance then
				return current, currentPart
			end
		end
	end
	return nearest, nearestPart
end

local function Swing(tool: Tool, character: Model)
	local now = os.clock()
	if now - lastSwing < CooldownOf(tool, character) then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not (root and root:IsA("BasePart")) then
		return
	end
	lastSwing = now
	PickaxeSwing.Play(character, true)
	PickaxeSounds.Play("Swing")
	SwingRelayController.SendSwing()

	local egg, part = targetEgg, targetPart
	if not (egg and part) then
		return
	end

	local point = EggBounce.RestPosition(part)
	local direction = point - root.Position
	local damage = DamageOf(tool)

	task.delay(PickaxesConfig.ImpactTime(), function()
		if tool.Parent ~= character or not egg:IsDescendantOf(workspace) or not IsBreakable(egg) then
			return
		end
		hitEggEvent:FireServer(egg)

		-- Predicted from the replicated health: the server takes the same damage off it
		local health = egg:GetAttribute("Health") :: number
		local outcome = if health - damage <= 0 then "break" else "hit"
		EggDamagePopup.Play(egg, math.min(damage, health))

		if outcome == "hit" then
			EggBounce.Hit(egg, direction)
			EggHighlighter.Flash(egg)
			EggChips.Burst(egg, direction)
			PickaxeSounds.Play("Hit")
		else
			-- the break itself (squish, poof, chips) plays off the Breaking attribute
			-- for everyone - EggBreakFXController
			PickaxeSounds.Play("LastHit")
		end

		local vfxScale = PickaxesConfig.HitVFX.Scale
		local scale = if outcome == "break" then vfxScale.Break else vfxScale.Hit
		PickaxeHitVFX.Play(CenterOf(egg) + PickaxesConfig.HitVFX.ImpactOffset, Vector3.yAxis, scale, RarityOf(tool))
		if PickaxesConfig.Shake.Enabled then
			CameraShakeController.Shake(if outcome == "break" then PickaxesConfig.Shake.Break else PickaxesConfig.Shake.Hit)
		end
	end)
end

-- playSound: false when it's just cleanup, like respawning, where nothing was really put away
local function Unequip(playSound: boolean)
	if equipped and playSound then
		PickaxeSounds.Play("Unequip")
	end
	equippedTrove:Clean()
	equipped = nil
	holding = false
	targetEgg, targetPart = nil, nil
	EggHighlighter.SetTarget(nil)
end

local function Equip(tool: Tool, character: Model)
	Unequip(false)
	equipped = tool
	PickaxeSounds.Play("Equip")
	PickaxeSwing.Prepare(character) -- load the swing clip now so its length is known on the first swing

	equippedTrove:Connect(tool.Activated, function()
		holding = PickaxesConfig.Tool.HoldToSwing
		Swing(tool, character)
	end)
	equippedTrove:Connect(tool.Deactivated, function()
		holding = false
	end)

	equippedTrove:Connect(RunService.Heartbeat, function()
		local currentRoot = character:FindFirstChild("HumanoidRootPart")
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if currentRoot and currentRoot:IsA("BasePart") and humanoid and humanoid.Health > 0 then
			targetEgg, targetPart = FindTarget(character, currentRoot)
		else
			targetEgg, targetPart = nil, nil -- no outline while dead
		end
		EggHighlighter.SetTarget(targetEgg)

		-- Held down, or Auto Swing with an egg actually in reach: swing again as soon as
		-- the cooldown allows, at whatever is in reach now. Auto Swing is the stricter of
		-- the two - holding swings into empty air, so an idle auto-swinger must not.
		local shouldRepeat = holding or (autoSwing and targetEgg ~= nil)
		if shouldRepeat and os.clock() - lastSwing >= CooldownOf(tool, character) then
			Swing(tool, character)
		end
	end)
end

-- Only on a real change, and only once the swap has settled: Equip runs through
-- Unequip first, and a pickaxe swapped for another never reads as put away.
local function AnnounceEquipped()
	local isEquipped = equipped ~= nil
	if isEquipped ~= announcedEquipped then
		announcedEquipped = isEquipped
		equippedChanged:Fire(isEquipped)
	end
end

local function OnCharacterAdded(character: Model)
	characterTrove:Clean()
	Unequip(false)

	local function Refresh()
		local tool = FindEquipped(character)
		if tool ~= equipped then
			if tool then
				Equip(tool, character)
			else
				Unequip(true)
			end
		end
		AnnounceEquipped()
	end

	characterTrove:Connect(character.ChildAdded, Refresh)
	characterTrove:Connect(character.ChildRemoved, Refresh)
	Refresh()
end

-- Driven by AutoSwingController, which owns the HUD toggle and follows
-- PlayerData.AutoSwing. Held here rather than read back out of that controller so the
-- swing loop keeps no dependency on the UI layer.
--
-- Deliberately not cleared in Unequip the way `holding` is: `holding` is transient input
-- state, this is a saved preference that has to outlive unequipping, dying and respawning.
function PickaxeController.SetAutoSwing(enabled: boolean)
	autoSwing = enabled
end

function PickaxeController.IsEquipped(): boolean
	return equipped ~= nil
end

function PickaxeController.Start()
	localPlayer = Players.LocalPlayer
	if not localPlayer then
		warn("Player isn't found, can't start PickaxeController")
		return
	end

	hitEggEvent = Net:RemoteEvent(RemoteConfig.Pickaxe.HitEgg.Name)
	PickaxeSounds.Start()
	PickaxeHitVFX.Start()
	CameraShakeController.Start()

	if localPlayer.Character then
		OnCharacterAdded(localPlayer.Character)
	end
	localPlayer.CharacterAdded:Connect(OnCharacterAdded)
	localPlayer.CharacterRemoving:Connect(function()
		characterTrove:Clean()
		Unequip(false)
		AnnounceEquipped()
	end)
end

return PickaxeController
