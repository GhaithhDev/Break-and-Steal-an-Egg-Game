--!strict
--[[
	EggLuck

	The show on a lucky break (PickaxesConfig.Luck), before the egg poofs: it
	shakes hard while slowly growing to its LuckMultiplier (EggBounce.Luck),
	glows with a white highlight, and wears a clone of
	ReplicatedStorage.Shared.Assets.BillBoards.LuckGui on its top that counts
	up from x1 to the area's display number (PickaxesConfig.LuckDisplayValue).
	The counter is read off the egg's real size every frame, so the number lands
	exactly when the growing does.

	Played on every device, like the rest of the egg effects; EggBreakFXController
	calls the returned stop function when the break proper starts.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)

--//Packages
local BillboardUtils = require(ReplicatedStorage.Shared.Packages.BillboardUtils)
local NumberFormat = require(ReplicatedStorage.Shared.Packages.NumberFormat)
local PartUtils = require(ReplicatedStorage.Shared.Packages.PartUtils)

--//Controllers
local EggBounce = require(script.Parent.EggBounce)

local HIGHLIGHT_NAME = "LuckHighlight"
local MARKER_NAME = "LuckGuiAnchor" -- the invisible part the LuckGui hangs on

local EggLuck = {}

-- Small numbers keep their decimals (x2.5), big ones are abbreviated (x5K).
-- Rounded first: Format floors, and 100 * 0.91 comes out as 90.999...
local function FormatValue(value: number): string
	return if value < 10 then NumberFormat.FormatDecimal(value) else NumberFormat.Format(math.round(value))
end

local function AddHighlight(egg: Model): Highlight
	local highlight = Instance.new("Highlight")
	highlight.Name = HIGHLIGHT_NAME
	highlight.FillColor = Color3.new(1, 1, 1)
	highlight.OutlineColor = Color3.new(1, 1, 1)
	highlight.FillTransparency = PickaxesConfig.Luck.HighlightFillTransparency
	highlight.OutlineTransparency = 0
	highlight.Adornee = egg
	highlight.Parent = egg
	return highlight
end

-- Switches off what would compete with the luck show on this device - the
-- rarity highlight and the name/health billboard. For good: the egg only
-- breaks after this, it never comes back.
local function HideOwnExtras(egg: Model)
	for _, descendant in egg:GetDescendants() do
		if descendant:IsA("Highlight") or descendant:IsA("BillboardGui") then
			descendant.Enabled = false
		end
	end
end

-- Starts the show; returns the function that ends it.
function EggLuck.Play(egg: Model, multiplier: number): () -> ()
	local template = ReplicatedStorage.Shared.Assets.BillBoards:FindFirstChild("LuckGui") :: BillboardGui?
	if not template then
		warn("EggLuck: no Assets.BillBoards.LuckGui template - lucky eggs grow without a counter")
	end

	-- Measured before it starts growing (and shaking): the counter's root sits
	-- on top of the egg, straight above its pivot, rising as it grows
	local pivot = egg:GetPivot().Position
	local boxCFrame, boxSize = egg:GetBoundingBox()
	local bottom = Vector3.new(pivot.X, boxCFrame.Position.Y - boxSize.Y / 2, pivot.Z)
	local height = boxSize.Y

	HideOwnExtras(egg)
	local highlight = AddHighlight(egg)
	EggBounce.Luck(egg, multiplier)

	local marker = PartUtils.createInvisiblePart()
	marker.Name = MARKER_NAME
	marker.Size = Vector3.one * 0.1
	marker.Position = bottom + Vector3.new(0, height, 0)

	local label: TextLabel? = nil
	if template then
		local gui = template:Clone()
		gui.Adornee = marker
		-- its bottom edge on the root, the way the animal stats billboard sits
		BillboardUtils.SitOnAdornee(gui)
		gui.Parent = marker
		label = gui:FindFirstChildWhichIsA("TextLabel", true)
	end

	local displayValue = PickaxesConfig.LuckDisplayValue(multiplier, egg:GetAttribute("Area"))
	local format = PickaxesConfig.Luck.TextFormat
	local connection: RBXScriptConnection
	local function Stop()
		connection:Disconnect()
		marker:Destroy()
		highlight:Destroy()
	end
	connection = RunService.Heartbeat:Connect(function()
		if not egg.Parent then
			Stop() -- a night reset cleared it mid-show
			return
		end
		local scale = EggBounce.ScaleOf(egg)
		marker.Position = bottom + Vector3.new(0, height * scale, 0)
		if label then
			local progress = math.clamp((scale - 1) / math.max(multiplier - 1, 1e-3), 0, 1)
			label.Text = string.format(format, FormatValue(1 + (displayValue - 1) * progress))
		end
	end)
	return Stop
end

return EggLuck
