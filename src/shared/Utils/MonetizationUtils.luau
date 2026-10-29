local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MonetizationConfig = require(ReplicatedStorage.Shared.Configs.MonetizationConfig)

local MonetizationUtils = {}

-- Searches every GamePass category plus DevProducts for a matching ProductId
-- and returns its key name, or nil if not found. Display-purposes only
-- (toasts, warnings) - NOT used for Pass-vs-DevProduct grant dispatch, since
-- it doesn't distinguish which side a match came from.
function MonetizationUtils.GetNameFromId(id: number): string?
	for _, category in MonetizationConfig.GamePasses do
		for name, productId in category do
			if productId == id then
				return name
			end
		end
	end

	-- DevProducts entries can be a bare ProductId (e.g. RebirthSkip) or a nested
	-- table of ProductIds (e.g. SkipToStage, keyed per stage) - walk both shapes.
	for name, value in MonetizationConfig.DevProducts do
		if type(value) == "table" then
			for subKey, productId in value do
				if productId == id then
					return `{name} {subKey}`
				end
			end
		elseif value == id then
			return name
		end
	end

	return nil
end

function MonetizationUtils.GetProductPriceInRobux(productId: number) : number | nil
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(productId, Enum.InfoType.Product)
	end)
	if ok and info and info.PriceInRobux then
		return info.PriceInRobux
	end
end

-- The Developer Product sold for upgrading into `level`, from a per-level
-- DevProducts table (TreadmillUpgrade, BaseUpgrade). nil while it's missing or
-- still a 0 placeholder, so callers can treat "not for sale" as one case.
function MonetizationUtils.GetLevelProductId(products: { [number]: number }?, level: number): number?
	local productId = products and products[level]
	if typeof(productId) ~= "number" or productId <= 0 then
		return nil
	end
	return productId
end

-- Latest request per label, so a slow price lookup never overwrites a newer one.
local priceRequests: { [TextLabel]: number } = setmetatable({}, { __mode = "k" }) :: any

-- Shows `productId`'s Robux price on `label`, looked up in the background (it
-- yields). `fallbackText` shows while there's no product (nil id) or the lookup
-- fails. Every call supersedes the label's previous one.
function MonetizationUtils.ShowProductPrice(label: TextLabel, productId: number?, fallbackText: string)
	local token = (priceRequests[label] or 0) + 1
	priceRequests[label] = token
	if not productId then
		label.Text = fallbackText
		return
	end

	task.spawn(function()
		local price = MonetizationUtils.GetProductPriceInRobux(productId)
		if priceRequests[label] == token then
			label.Text = if price then tostring(price) else fallbackText
		end
	end)
end

return MonetizationUtils
