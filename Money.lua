-- Money text: parse what the user types, format copper for display. Pure Lua.
local _, ns = ...

local Money = {}
ns.Money = Money

-- Accepts "1g 2s 3c", "48s50c", "1g", "12.5s"? (no: whole numbers only), or a bare number = copper.
-- Returns copper (integer >= 1) or nil. Empty text returns false (means: clear the cap).
function Money.Parse(text)
	text = (text or ""):lower():gsub("%s+", "")
	if text == "" then
		return false
	end
	if text:match("^%d+$") then
		local n = tonumber(text)
		return n >= 1 and n or nil
	end
	local total, rest = 0, text
	for _, unit in ipairs({ { "g", 10000 }, { "s", 100 }, { "c", 1 } }) do
		local n, after = rest:match("^(%d+)" .. unit[1] .. "(.*)$")
		if n then
			total = total + tonumber(n) * unit[2]
			rest = after
		end
	end
	if rest ~= "" or total < 1 then
		return nil
	end
	return total
end

-- 4850 -> "48s 50c", 1234567 -> "123g 45s 67c", 10000 -> "1g"
function Money.Format(copper)
	if not copper then
		return "-"
	end
	copper = math.floor(copper + 0.5)
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = g .. "g" end
	if s > 0 or (g > 0 and c > 0) then parts[#parts + 1] = (g > 0 and string.format("%02d", s) or s) .. "s" end
	if c > 0 or copper == 0 then parts[#parts + 1] = ((g > 0 or s > 0) and string.format("%02d", c) or c) .. "c" end
	return table.concat(parts, " ")
end

return Money
