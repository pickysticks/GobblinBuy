-- The order worked out from a read's rows. Pure Lua, no game API.
-- rows: { { unitPrice = copper, quantity = n }, ... } (the addon's own units already taken out)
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

-- p = { cap, orderPct, min, funds, stepPct, skip }
-- skip (fix (b), user 2026-12-08): this many of the cheapest units are known to be gone (a refused
-- price said so, or the addon bought them): they are neither counted as seen nor priced.
-- Walk the rows cheapest first, stop at the first row above the cap, take the order percentage
-- of the units seen (rounded up), then the step percentage of that, and add up the price of the
-- cheapest units up to that size, cut off by the gold. Never fewer than the minimum.
-- Returns { quantity, total, seen, first } or nil, reason.
function Order.Plan(rows, p)
	if not p.cap then
		return nil, "no-cap"
	end
	local min = p.min or 1
	local sorted = sortedRows(rows)
	local seen = 0
	for _, r in ipairs(sorted) do
		if r.unitPrice > p.cap then
			break
		end
		seen = seen + r.quantity
	end
	if seen == 0 then
		return nil, "none-under-cap"
	end
	local skip = math.min(p.skip or 0, seen)
	seen = seen - skip
	if seen == 0 then
		return nil, "none-left"
	end
	local first = math.ceil(seen * (p.orderPct or 100) / 100)
	local want = math.ceil(first * (p.stepPct or 100) / 100)
	if want < min then
		return nil, "under-min"
	end
	local qty, total, funds = 0, 0, p.funds or math.huge
	for _, r in ipairs(sorted) do
		if qty >= want or r.unitPrice > p.cap then
			break
		end
		local avail = r.quantity
		if skip >= avail then
			skip = skip - avail
			avail = 0
		else
			avail = avail - skip
			skip = 0
		end
		if avail > 0 then
			local take = math.min(avail, want - qty)
			local afford = math.floor((funds - total) / r.unitPrice)
			local short = afford < take
			if short then
				take = afford
			end
			qty = qty + take
			total = total + take * r.unitPrice
			if short then
				break -- the gold ran out on this row
			end
		end
	end
	if qty < min then
		return nil, qty == 0 and "no-gold" or "under-min"
	end
	return { quantity = qty, total = total, seen = seen, first = first }
end

-- Price allowance, Rule A (legacy gap #4, user 2026-12-08): what the n priciest units at or under the
-- cap cost. While others only take the cheapest units, a quote for n units comes within this exactly
-- when every unit is still one the read saw at or under the cap. nil without a cap, or when fewer than
-- n units are at or under it.
function Order.Allowance(rows, cap, n)
	if not cap then return nil end
	local sorted = sortedRows(rows)
	local total, need = 0, n
	for i = #sorted, 1, -1 do
		local r = sorted[i]
		if r.unitPrice <= cap then
			local take = math.min(r.quantity, need)
			total = total + take * r.unitPrice
			need = need - take
			if need == 0 then return total end
		end
	end
	return nil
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

-- Sized retry after a refused price (legacy gap #5): from what is gone (Order.Gone), plan the order %
-- of what is left under the cap, priced from there.
-- p = { cap, orderPct, min, funds }. Returns { quantity, total, seen, first, gone, left } or nil, reason.
function Order.Sized(rows, p, asked, quoteTotal)
	if not p.cap then return nil, "no-cap" end
	local gone, seen, sorted = Order.Gone(rows, p.cap, asked, quoteTotal)
	local left = seen - gone
	if left <= 0 then return nil, "none-left" end
	local min = p.min or 1
	local want = math.ceil(left * (p.orderPct or 100) / 100)
	if want < min then return nil, "under-min" end
	local qty, total, funds, skip = 0, 0, p.funds or math.huge, gone
	for _, r in ipairs(sorted) do
		if qty >= want or r.unitPrice > p.cap then break end
		local avail = r.quantity
		if skip >= avail then
			skip = skip - avail
		else
			avail = avail - skip
			skip = 0
			local take = math.min(avail, want - qty)
			local afford = math.floor((funds - total) / r.unitPrice)
			local short = afford < take
			if short then take = afford end
			qty = qty + take
			total = total + take * r.unitPrice
			if short then break end
		end
	end
	if qty < min then return nil, qty == 0 and "no-gold" or "under-min" end
	return { quantity = qty, total = total, seen = left, first = want, gone = gone, left = left }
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
