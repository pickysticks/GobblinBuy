-- The order worked out from a read's rows. Pure Lua, no game API.
-- rows: { { unitPrice = copper, quantity = n }, ... } (includes owned units)
local _, ns = ...

local Order = {}
ns.Order = Order

local function sortedRows(rows)
	local copy = {}
	for i = 1, #rows do
		local r = rows[i]
		if r.quantity and r.quantity > 0 then
			copy[#copy + 1] = r
		end
	end
	table.sort(copy, function(a, b) return a.unitPrice < b.unitPrice end)
	return copy
end
Order.sortedRows = sortedRows

-- Preview lines: price each, quantity, units to here, cost to here, blocked (above the cap), ghost.
-- With no cap every row is shown unblocked (monitored only). ghosts: { [unitPrice] = quantity } or nil;
-- a ghost row (legacy gap #11) is left out of plans, so it is not counted to here.
function Order.Preview(rows, cap, ghosts)
	local out, units, cost = {}, 0, 0
	local levels = ghosts and Order.ByPrice(rows)
	for _, r in ipairs(sortedRows(rows)) do
		local ghost = ghosts ~= nil and ghosts[r.unitPrice] ~= nil and ghosts[r.unitPrice] == levels[r.unitPrice]
		if not ghost then
			units = units + r.quantity
			cost = cost + r.quantity * r.unitPrice
		end
		out[#out + 1] = {
			unitPrice = r.unitPrice, quantity = r.quantity, units = units, cost = cost,
			blocked = cap ~= nil and r.unitPrice > cap, ghost = ghost,
		}
	end
	return out
end

-- Conservative rounding: round the transaction fee up to whole copper.
function Order.Margin(steady, quantity, cost, allowance)
	if not steady or steady <= 1 or not cost then return end
	local gross = (steady - 1) * quantity
	return gross - math.ceil(gross * ns.LIMITS.AH_CUT_PCT / 100) - cost - (allowance or 0)
end

function Order.Plan(rows, p)
	if not p.cap or not p.steady then return nil, "discount-unavailable" end
	local tiers, byPrice = {}, {}
	local count, owned = 0, 0
	for _, row in ipairs(rows) do
		if row.quantity > 0 and row.unitPrice > 0 and row.unitPrice <= p.cap then
			local tier = byPrice[row.unitPrice]
			if not tier then
				tier = {price=row.unitPrice, count=0, owned=0}
				byPrice[row.unitPrice] = tier
				tiers[#tiers+1] = tier
			end
			local mine = math.min(row.quantity, row.owned or 0)
			tier.count, tier.owned = tier.count + row.quantity, tier.owned + mine
			count, owned = count + row.quantity, owned + mine
		end
	end
	if count == 0 then return nil, "none-under-cap" end
	local available = count - math.max(owned, p.leave or 1)
	if available <= 0 then return nil, "reserved" end
	if p.requested and available < p.requested then return nil, "insufficient-tier" end
	table.sort(tiers, function(a,b) return a.price < b.price end)
	local target = p.requested or available
	local qty, total, low = 0, 0, nil
	for _, tier in ipairs(tiers) do
		if qty == target then break end
		if p.ghosts and p.ghosts[tier.price] == tier.count then
			return nil, "all-ghosts", tier.count
		end
		local wanted = math.min(target - qty, tier.count - tier.owned)
		local take = math.min(wanted, math.floor((p.funds - total) / tier.price))
		if take > 0 then
			low = low or tier.price
			qty, total = qty + take, total + take * tier.price
		end
		if take < wanted then break end
	end
	if qty == 0 or (p.requested and qty < p.requested) then return nil, "no-gold" end
	local profit = Order.Margin(p.steady, qty, total, p.relist)
	if not profit or profit < p.floor then return nil, "profit" end
	return {quantity=qty, total=total, seen=count, lowest=low, profit=profit}
end

-- Quantity at each price, summed (rows at or under the cap only, when a cap is given).
function Order.ByPrice(rows, cap)
	local out = {}
	for _, r in ipairs(rows) do
		if r.quantity and r.quantity > 0 and (not cap or r.unitPrice <= cap) then
			out[r.unitPrice] = (out[r.unitPrice] or 0) + r.quantity
		end
	end
	return out
end

-- Cost of n units starting after the first `skip` units of the sorted ladder; nil if the ladder runs out.
local function costFrom(sorted, skip, n)
	local total, need = 0, n
	for _, r in ipairs(sorted) do
		local q = r.quantity
		if skip >= q then
			skip = skip - q
		else
			local take = math.min(q - skip, need)
			total = total + take * r.unitPrice
			need = need - take
			skip = 0
			if need == 0 then return total end
		end
	end
	return nil
end
Order.costFrom = costFrom

-- What a refused price says: the game priced `asked` units at quoteTotal. Others took units from the
-- cheapest end: the smallest number gone whose next `asked` units cost at least the quote.
-- Returns gone, seen (the units at or under the cap), and the rows sorted.
function Order.Gone(rows, cap, asked, quoteTotal)
	local sorted = sortedRows(rows)
	local seen = 0
	for _, r in ipairs(sorted) do
		if r.unitPrice > cap then break end
		seen = seen + r.quantity
	end
	-- costFrom(g, asked) never falls as g grows, so search for the smallest g that reaches the quote
	local lo, hi = 0, seen
	while lo < hi do
		local mid = math.floor((lo + hi) / 2)
		local c = costFrom(sorted, mid, asked)
		if c == nil or c >= quoteTotal then hi = mid else lo = mid + 1 end
	end
	return lo, seen, sorted
end

-- Profit of a unit bought at `buy` and resold one copper under `nextPrice` (the next price up),
-- after the auction house's 5% cut, as a whole percentage of `buy`. nil when either is unknown.
Order.CUT = 0.05
function Order.ProfitPct(buy, nextPrice)
	if not buy or not nextPrice or buy <= 0 or nextPrice <= 1 then return nil end
	local back = math.floor((nextPrice - 1) * (1 - Order.CUT))
	local pct = (back - buy) / buy * 100
	return pct >= 0 and math.floor(pct + 0.5) or -math.floor(-pct + 0.5)
end

return Order
