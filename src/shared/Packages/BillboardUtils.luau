--[[
	BillboardUtils

	Placing billboard templates (Assets.BillBoards) on top of things the same
	way everywhere: the billboard hangs on a root at the top of the model, and
	is lifted so the bottom of its content sits right on that root.
]]

local BillboardUtils = {}

-- Where a billboard's content sits in it: the top and bottom edges of its Frame
-- (the whole billboard when it has none), billboard-relative, y-down, in
-- fractions of the billboard's height. Read off the template's own layout, so
-- restyling it in Studio moves everything placed off it along with it.
function BillboardUtils.GetContentBounds(gui: BillboardGui): (number, number)
	local frame = gui:FindFirstChildWhichIsA("Frame")
	if not frame then
		return 0, 1
	end
	local top = frame.Position.Y.Scale - frame.AnchorPoint.Y * frame.Size.Y.Scale
	return top, top + frame.Size.Y.Scale
end

-- The billboard is centred on its adornee; lift it so the bottom of its content
-- sits on the adornee instead. Call it once, on a fresh clone. Model:ScaleTo
-- scales the lift along with the billboard's Size.
function BillboardUtils.SitOnAdornee(gui: BillboardGui)
	local _, contentBottom = BillboardUtils.GetContentBounds(gui)
	gui.StudsOffsetWorldSpace += Vector3.new(0, (contentBottom - 0.5) * gui.Size.Y.Scale, 0)
end

return BillboardUtils
