-- Drop detection (0.1.27.7, REQ-63; user 2026-12-11: "Baits should be drops from the current steady price").
-- Pure Lua, no game API. Each item keeps the lowest listed prices seen in the last STEADY_WINDOW; its steady
-- price is their median, once the oldest of them is STEADY_WARMUP old. A drop is a price that buys and resells
-- 1c under the steady price, after the auction house's cut, for at least DROP_PROFIT_PCT profit.
local _, ns = ...

local LIM = ns.LIMITS
local RECONNECT_GRACE = 30000
local RESULT_SPACING = 1000

local Drops = {}
Drops.__index = Drops
ns.Drops = Drops

local function validPrice(price)
	return type(price) == "number" and price > 0 and price < math.huge
end

function ns.NewDrops(history, epoch, now)
	local self = setmetatable({ samples = {}, history = history, epoch = epoch, reconnect = {}, loaded = {} }, Drops)
	if not history or not epoch then return self end
	local wall = epoch()
	for id, saved in pairs(history) do
		local samples, retained = {}, {}
		if type(saved) == "table" and type(saved.samples) == "table" then
			for _, sample in ipairs(saved.samples) do
				if type(sample) == "table" and type(sample.at) == "number" and validPrice(sample.price) then
					local age = (wall - sample.at) * 1000
					if age >= 0 and age < LIM.STEADY_WINDOW then
						samples[#samples + 1] = { at = now - age, price = sample.price }
						retained[#retained + 1] = sample
					end
				end
			end
		end
		self.loaded[id] = {
			saved = type(saved) == "table" and type(saved.samples) == "table" and #saved.samples or 0,
			restored = #samples,
		}
		if #samples > 0 then
			table.sort(samples, function(a, b) return a.at < b.at end)
			table.sort(retained, function(a, b) return a.at < b.at end)
			self.samples[id] = samples
			saved.samples = retained
		else
			history[id] = nil
		end
	end
	return self
end

local function prune(samples, now, window)
	local keep = 1
	while samples[keep] and now - samples[keep].at >= window do keep = keep + 1 end
	if keep == 1 then return samples end
	local retained = {}
	for i = keep, #samples do retained[#retained + 1] = samples[i] end
	return retained
end

-- A lowest listed price seen at `now`. Age within a visit uses the monotonic clock.
function Drops:Add(id, now, price)
	if not validPrice(price) then return end
	local samples = prune(self.samples[id] or {}, now, LIM.STEADY_WINDOW)
	samples[#samples + 1] = { at = now, price = price }
	self.samples[id] = samples
	if not self.history then return end
	local saved = self.history[id] or { samples = {} }
	local wall = self.epoch()
	local retained = prune(saved.samples, wall, LIM.STEADY_WINDOW / 1000)
	if #retained == 0 or retained[#retained].at > wall then
		retained = {}
		saved.warmed = nil
	end
	retained[#retained + 1] = { at = wall, price = price }
	saved.samples = retained
	self.history[id] = saved
	if now - samples[1].at >= LIM.STEADY_WARMUP then saved.warmed = true end
end

-- Return the steady price and latest sample time, or the remaining warmup as the second value.
function Drops:Steady(id, now)
	local s = self.samples[id]
	if not s or #s == 0 then return nil end
	local cut = now - LIM.STEADY_WINDOW
	local list = {}
	for _, x in ipairs(s) do
		if x.at > cut then list[#list + 1] = x end
	end
	if #list == 0 then return nil end
	local remaining = LIM.STEADY_WARMUP - (now - list[1].at)
	if remaining > 0 then return nil, remaining end
	local prices = {}
	for i, x in ipairs(list) do prices[i] = x.price end
	table.sort(prices)
	return prices[math.floor((#prices + 1) / 2)], nil, list[#list].at
end

function Drops:Prune(now)
	local wall = self.epoch and self.epoch()
	for id, samples in pairs(self.samples) do
		samples = prune(samples, now, LIM.STEADY_WINDOW)
		self.samples[id] = #samples > 0 and samples or nil
		local saved = self.history and self.history[id]
		if saved then
			saved.samples = prune(saved.samples, wall, LIM.STEADY_WINDOW / 1000)
			if #saved.samples == 0 or saved.samples[#saved.samples].at > wall then
				self.history[id] = nil
			end
		end
	end
end

function Drops:EndVisit(now)
	self:Prune(now)
	if not self.history then return end
	for id, saved in pairs(self.history) do
		if self:Steady(id, now) then saved.warmed = true end
	end
end

function Drops:BeginVisit(now)
	self:Prune(now)
	self.reconnect = {}
	for id, samples in pairs(self.samples) do
		local newest = samples[#samples].at
		local saved = self.history and self.history[id]
		local warmed = saved and saved.warmed or newest - samples[1].at >= LIM.STEADY_WARMUP
		self.reconnect[id] = { last = newest, ready = warmed and now - newest <= RECONNECT_GRACE }
	end
end

-- Restored observations are enough to show Steady. A longer gap needs two new
-- observations before alerting. The second one may have the same price.
function Drops:CanAlert(id, now)
	local visit = self.reconnect[id]
	if not visit then return true end
	if now - visit.last >= LIM.STEADY_WINDOW then
		self.reconnect[id] = nil
		return true
	end
	if not visit.ready then
		visit.first = visit.first or now
		if now - visit.first < RESULT_SPACING then return false end
	end
	self.reconnect[id] = nil
	return true, true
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
