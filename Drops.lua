-- Drop detection (0.1.27.7, REQ-63; user 2026-12-11: "Baits should be drops from the current steady price").
-- Pure Lua, no game API. Each item keeps the lowest listed prices seen in the last STEADY_WINDOW; its steady
-- price is their median, once the oldest of them is STEADY_WARMUP old. A drop is a price that buys and resells
-- 1c under the steady price, after the auction house's cut, for at least DROP_PROFIT_PCT profit.
local _, ns = ...

local LIM = ns.LIMITS

local Drops = {}
Drops.__index = Drops
ns.Drops = Drops

function ns.NewDrops()
	return setmetatable({ samples = {} }, Drops)
end

-- A lowest listed price seen at `now`.
function Drops:Add(id, now, price)
	if not price or price <= 0 then return end
	local s = self.samples[id]
	if not s then s = {}; self.samples[id] = s end
	s[#s + 1] = { at = now, price = price }
	local cut = now - LIM.STEADY_WINDOW
	local keep = 1
	while keep <= #s and s[keep].at < cut do keep = keep + 1 end
	if keep > 1 then
		local n = {}
		for i = keep, #s do n[#n + 1] = s[i] end
		self.samples[id] = n
	end
end

-- Return the steady price and latest sample time, or the remaining warmup as the second value.
function Drops:Steady(id, now)
	local s = self.samples[id]
	if not s or #s == 0 then return nil end
	local cut = now - LIM.STEADY_WINDOW
	local list = {}
	for _, x in ipairs(s) do
		if x.at >= cut then list[#list + 1] = x end
	end
	if #list == 0 then return nil end
	local remaining = LIM.STEADY_WARMUP - (now - list[1].at)
	if remaining > 0 then return nil, remaining end
	local prices = {}
	for i, x in ipairs(list) do prices[i] = x.price end
	table.sort(prices)
	return prices[math.floor((#prices + 1) / 2)], nil, list[#list].at
end

-- Whole percent profit of buying at `price` and reselling 1c under `steady` after the cut (may be negative).
function Drops.ProfitPct(price, steady)
	local back = (steady - 1) * (100 - LIM.AH_CUT_PCT) / 100
	return math.floor((back - price) / price * 100)
end

-- True when buying at `price` makes at least DROP_PROFIT_PCT after reselling at `steady`. Whole copper
-- only: (steady - 1) x (100 - cut) >= price x (100 + profit).
function Drops.IsDrop(price, steady)
	return (steady - 1) * (100 - LIM.AH_CUT_PCT) >= price * (100 + LIM.DROP_PROFIT_PCT)
end

-- Forget everything (the auction house closed).
function Drops:Reset()
	self.samples = {}
end
