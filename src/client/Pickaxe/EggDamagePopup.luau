--!strict
--[[
	EggDamagePopup

	The "-<damage>" that floats off an egg when your swing lands
	(PickaxesConfig.DamagePopup). The look is the
	ReplicatedStorage.Shared.Assets.BillBoards.DamageGui template - restyle it
	there in Studio. This only clones it, fills in the number and hangs it on an
	invisible part at the top of the egg, a little to one side: it pops in big,
	settles, then rises and fades out.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)

--//Packages
local ModelUtils = require(ReplicatedStorage.Shared.Packages.ModelUtils)
local NumberFormat = require(ReplicatedStorage.Shared.Packages.NumberFormat)
local PartUtils = require(ReplicatedStorage.Shared.Packages.PartUtils)

local MARKER_NAME = "DamageGuiAnchor" -- the invisible part the DamageGui hangs on

--//Cache
local random = Random.new()
local warned = false

local EggDamagePopup = {}

local function Template(): BillboardGui?
	local template = ReplicatedStorage.Shared.Assets.BillBoards:FindFirstChild("DamageGui")
	if template and template:IsA("BillboardGui") then
		return template
	end
	if not warned then
		warned = true
		warn("EggDamagePopup: no Assets.BillBoards.DamageGui template - hits show no damage number")
	end
	return nil
end

-- Top of the egg, nudged sideways along the camera's right so it reads as left/right
-- rather than towards or away from you.
local function StartPosition(egg: Model): Vector3
	local spread = PickaxesConfig.DamagePopup.Spread
	local camera = workspace.CurrentCamera
	local right = if camera then camera.CFrame.RightVector else Vector3.xAxis
	return ModelUtils.GetModelTop(egg) + right * random:NextNumber(-spread, spread)
end

local function Pop(gui: BillboardGui)
	local cfg = PickaxesConfig.DamagePopup
	local size = gui.Size
	gui.Size = UDim2.new(size.X.Scale * cfg.PopScale, size.X.Offset, size.Y.Scale * cfg.PopScale, size.Y.Offset)
	local info = TweenInfo.new(cfg.PopTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	TweenService:Create(gui, info, { Size = size }):Play()
end

local function Rise(marker: BasePart)
	local cfg = PickaxesConfig.DamagePopup
	local info = TweenInfo.new(cfg.Duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(marker, info, { Position = marker.Position + Vector3.yAxis * cfg.Rise }):Play()
end

-- Fades every text, image and stroke in the template over the second half of the
-- popup, so whatever it's restyled with goes with it.
local function FadeOut(gui: BillboardGui)
	local duration = PickaxesConfig.DamagePopup.Duration
	local info = TweenInfo.new(duration / 2, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, duration / 2)
	for _, descendant in gui:GetDescendants() do
		if descendant:IsA("TextLabel") then
			TweenService:Create(descendant, info, { TextTransparency = 1 }):Play()
		elseif descendant:IsA("ImageLabel") then
			TweenService:Create(descendant, info, { ImageTransparency = 1 }):Play()
		elseif descendant:IsA("UIStroke") then
			TweenService:Create(descendant, info, { Transparency = 1 }):Play()
		end
	end
end

function EggDamagePopup.Play(egg: Model, damage: number)
	local cfg = PickaxesConfig.DamagePopup
	local template = cfg.Enabled and Template()
	if not template or damage <= 0 then
		return
	end

	local marker = PartUtils.createInvisiblePart()
	marker.Name = MARKER_NAME
	marker.Size = Vector3.one * 0.1
	marker.Position = StartPosition(egg)

	local gui = template:Clone()
	gui.Adornee = marker
	local label = gui:FindFirstChildWhichIsA("TextLabel", true)
	if label then
		label.Text = string.format(cfg.TextFormat, NumberFormat.Format(damage))
	end
	gui.Parent = marker

	Pop(gui)
	Rise(marker)
	FadeOut(gui)
	task.delay(cfg.Duration, marker.Destroy, marker)
end

return EggDamagePopup
