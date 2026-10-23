--!strict
--[[
	EggHighlighter

	The soft white outline on the egg you're close enough to hit, and the white flash
	when you hit it. One Highlight at a time, faded in and out, parented to the camera so
	the egg itself is never touched. Port of the mining system's Highlighter.

	The permanent rarity Highlight SpawnsEggsService puts on Secret/Eternal eggs is
	switched off for as long as the egg is the target: two Highlights sharing one
	adornee is undefined, and only one of them would render.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

--//Configs
local PickaxesConfig = require(ReplicatedStorage.Shared.Configs.PickaxesConfig)

local EggHighlighter = {}

--//Cache
local currentEgg: Instance? = nil
local current: Highlight? = nil

local function tween(highlight: Highlight, time: number, goal: { [string]: any }): Tween
	local t = TweenService:Create(highlight, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end

local function ColorOf(_egg: Instance): Color3
	return PickaxesConfig.Highlight.Color
end

-- The permanent rarity Highlight on the egg, if its rarity has one.
local function OwnOutlineOf(egg: Instance): Highlight?
	return egg:FindFirstChildOfClass("Highlight")
end

-- Outline this egg (or nothing). Cheap to call every frame.
function EggHighlighter.SetTarget(egg: Instance?)
	if egg == currentEgg then
		return
	end
	local cfg = PickaxesConfig.Highlight

	local old = current
	if old then
		tween(old, cfg.FadeTime, { OutlineTransparency = 1, FillTransparency = 1 }).Completed:Once(function()
			old:Destroy()
		end)
	end
	-- Hand the old target its own outline back (gone already if the model was
	-- destroyed - a break or a stage swap - which is fine, the new clone has one).
	local previous = currentEgg and OwnOutlineOf(currentEgg)
	if previous then
		previous.Enabled = true
	end
	currentEgg = egg
	current = nil

	if egg and cfg.Enabled then
		local own = OwnOutlineOf(egg)
		if own then
			own.Enabled = false
		end

		local color = ColorOf(egg)
		local highlight = Instance.new("Highlight")
		highlight.Name = "EggHighlight"
		highlight.Adornee = egg
		highlight.FillColor = color
		highlight.OutlineColor = color
		highlight.FillTransparency = 1
		highlight.OutlineTransparency = 1
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Parent = workspace.CurrentCamera
		tween(highlight, cfg.FadeTime, { OutlineTransparency = cfg.InRange })
		current = highlight
	end
end

local lastFlash = -math.huge
local lastFill = 1

-- Flash the outlined egg white, then settle back to the outline. fill: how solid the white
-- is (0 = solid); defaults to PickaxesConfig.Highlight.HitFill.
function EggHighlighter.Flash(egg: Instance, fill: number?)
	local highlight = current
	if egg ~= currentEgg or not highlight then
		return
	end
	local cfg = PickaxesConfig.Highlight
	local amount = fill or cfg.HitFill
	-- a hit and a stage swap land in the same moment: keep whichever flash is brighter
	local now = os.clock()
	if now - lastFlash < 0.05 and amount > lastFill then
		return
	end
	lastFlash, lastFill = now, amount

	highlight.FillTransparency = amount
	highlight.OutlineTransparency = 0
	tween(highlight, cfg.HitTime, { FillTransparency = 1, OutlineTransparency = cfg.InRange })
end

return EggHighlighter
