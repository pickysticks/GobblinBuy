-- Run from the addon directory with Lua 5.1.
local ns = {}
for file in io.lines("GobblinBuy.toc") do
	if file:match("%.lua$") then
		local chunk = assert(loadfile(file))
		if file ~= "Game.lua" then chunk("GobblinBuy", ns) end
	end
end

local now, wall = 0, 1000000
local searches, purchases, confirms, alerts = 0, 0, 0, 0
local market = "Realm:Alliance"
local env = {
	now = function() return now end,
	epoch = function() return math.floor(wall / 1000) end,
	market = function() return market end,
	stamp = function() return "test" end,
	gold = function() return 1000000 end,
	ahOpen = function() return true end,
	throttleReady = function() return true end,
	searchItem = function() searches = searches + 1 end,
	searchList = function() searches = searches + 1 end,
	start = function() purchases = purchases + 1 end,
	confirm = function() confirms = confirms + 1 end,
	cancel = function() end,
	dropAlert = function() alerts = alerts + 1 end,
}
local first, second = 14047, 8170
local db = { items = {
	{ id = first, checked = true, discount = 10 },
	{ id = second, checked = true, discount = 10 },
} }
local function advance(ms)
	now, wall = now + ms, wall + ms
end
local function summary(engine, id, price, quantity)
	engine:OnSummary({ [id] = { price = price, quantity = quantity } })
end
local function loadVisit()
	local engine = ns.NewEngine(env, db)
	engine:OnAuctionHouseShown()
	assert(next(engine.reads) == nil, "display snapshots never become purchase reads")
	return engine
end

local engine = loadVisit()
for _ = 1, 300 do
	summary(engine, first, 500, 80)
	advance(1000)
end
assert(engine.drops:Steady(first, now) == 500)
engine:OnItemRows(first, {
	{ unitPrice = 500, quantity = 4 },
	{ unitPrice = 500, quantity = 6 },
	{ unitPrice = 600, quantity = 8 },
	{ unitPrice = 700, quantity = 1 },
	{ unitPrice = 800, quantity = 1 },
	{ unitPrice = 900, quantity = 1 },
	{ unitPrice = 1000, quantity = 1 },
	{ unitPrice = 1100, quantity = 1 },
})
assert(#engine.pricePreview[first].detail.rows == 6)
assert(engine.pricePreview[first].detail.rows[1].quantity == 10)

engine:OnAuctionHouseClosed()
advance(10000)
engine:OnAuctionHouseShown()
assert(engine.drops:Steady(first, now) == 500, "reopen restores Steady")
engine:OnAuctionHouseClosed()
now = 0 -- a new monotonic clock after relog
engine = loadVisit()
assert(engine.drops.loaded[first].saved > 0 and engine.drops.loaded[first].restored > 0)
assert(engine.drops:Steady(first, now) == 500)
assert(engine:EffectiveCap(engine:Item(first), now) > 300)
assert(engine.pricePreview[first].summary.quantity == 80)
summary(engine, first, 300, 26)
assert(alerts == 1, "first live result should alert on a short gap")
assert(searches == 0 and purchases == 0 and confirms == 0)

-- A small sample set would change its lower median if the candidate were included first.
local baseline = loadVisit()
baseline.drops:Add(second, now, 100)
advance(31000)
baseline.drops:Add(second, now, 500)
baseline.drops:Add(second, now, 500)
baseline:OnAuctionHouseClosed()
advance(10000)
baseline:OnAuctionHouseShown()
assert(baseline.drops:Steady(second, now) == 500)
assert(baseline:SeeDrop(now, second, 200, 50), "compare the first result with the previous median")
assert(baseline.dropState[second].steady == 500 and baseline.drops:Steady(second, now) == 200)

advance(35000)
now = 10
engine = loadVisit()
local cap = engine:EffectiveCap(engine:Item(first), now)
assert(cap and cap > 300)
summary(engine, first, 300, 19)
advance(500)
summary(engine, first, 300, 19)
assert(alerts == 1, "deduplicate reconnect observations by time")

-- The deal alert gate is independent from Auto's live quote confirmation.
engine.buyMode = true
engine.dryRun = false
local function quote(price, total)
	local rows = {{unitPrice=300, quantity=2}}
	engine.reads[first] = {at=now, rows=rows}
	engine.phase = "asking"
	engine.ask = { itemID = first, at = now, cap = cap, discount = engine:DiscountPercent(engine:Item(first)),
		rows=rows, quantity = 1, planned = 300, allow = 600 }
	engine:OnPrice(price, total)
end
quote(300, 300)
assert(confirms == 1 and engine.phase == "buying")
quote(cap + 1, cap + 1)
quote(300, 601)
engine.dryRun = true
quote(300, 300)
assert(confirms == 1, "blocked and Dry Run quotes never confirm")
advance(500)
summary(engine, first, 300, 17)
assert(alerts == 2, "a second spaced result reopens alerts")

market = "Other Realm:Alliance"
assert(next(loadVisit().pricePreview) == nil, "do not share snapshots between markets")
db.auctionPrices[market].steady[first] = { warmed = true, samples = {
	{ at = env.epoch() + 1, price = 1000 },
	{ at = env.epoch() - 45, price = 0 },
	{ at = env.epoch() - 301, price = 500 },
} }
assert(loadVisit().drops:Steady(first, now) == nil, "discard future, invalid, and expired samples")
market = "Realm:Alliance"
advance(301000)
engine = loadVisit()
assert(engine.drops:Steady(first, now) == nil)
summary(engine, first, 300, 50)
local steady, remaining = engine.drops:Steady(first, now)
assert(not steady and remaining == 30000)
assert(engine.pricePreview[first].detail.rows[1].quantity == 10, "expired Steady leaves the display snapshot available")

-- Simulate the actual panel refresh and use the row buttons to change selection.
local noop = function() end
local widgets = {}
local function widget(_, name)
	local obj = { scripts = {}, name = name, width = 750, height = 470 }
	widgets[#widgets + 1] = obj
	local methods = {
		SetAlpha = function(self,a) self.alpha=a end,
		SetScript = function(self, event, fn) self.scripts[event] = fn end,
		Show = function(self) self.shown = true end,
		Hide = function(self) self.shown = false end,
		SetShown = function(self, show) self.shown = show end,
		IsShown = function(self) return self.shown end,
		SetText = function(self, label) self.label = label end,
		GetText = function(self) return self.label or "" end,
		SetTextColor = function(self, r, g, b) self.tint = { r, g, b } end,
		GetStringWidth = function(self) return #(self.label or "") * 5 end,
		GetFrameLevel = function() return 1 end,
		GetFont = function() return "test", 10, "" end,
		SetSize = function(self, w, h) self.width, self.height = w, h end,
		SetHeight = function(self, h) self.height = h end,
		GetWidth = function(self) return self.width end,
		GetHeight = function(self) return self.height end,
		CreateTexture = widget,
		CreateFontString = widget,
		CreateAnimationGroup = widget,
		CreateAnimation = widget,
	}
	return setmetatable(obj, { __index = function(_, key) return methods[key] or noop end })
end
CreateFrame = widget
C_Item = { GetItemNameByID = tostring }
GetBindingKey = noop
local panel = ns.Panel
panel:Build(engine, db)
panel:Open()
panel:Refresh()
local function labelContains(part)
	for _, item in ipairs(widgets) do
		if type(item.label) == "string" and item.label:find(part, 1, true) then return item end
	end
	error("Missing panel text: " .. part)
end
local fresh = labelContains("Total listed: 50  |  0s ago")
assert(fresh.tint[1] == 1)
local old = labelContains("Listing tiers  |  ")
assert(old.tint[1] == .5)
local row
for _, item in ipairs(widgets) do
	if rawget(item, "id") == second and item.scripts.OnClick then row = item; break end
end
assert(row, "second watchlist row is selectable")
local oldTrend=engine.Trend
engine.Trend=function() return "Falling" end
panel:Refresh()
assert(row.alpha<1)
engine.Trend=function() return "Rising" end
panel:Refresh()
assert(row.alpha==1)
engine.Trend=oldTrend
assert(row.leave.value.tint[1]<1)
engine:SetLimit(second,"leave",4)
panel:Refresh()
assert(row.leave.value.tint[1]==1)
row.leave.reset.scripts.OnClick()
assert(engine:Limit(engine:Item(second),"leave")==1)
db.context=true
panel:Refresh()
assert(row.max.shown and not row.profit.shown)
db.context=false
panel:Refresh()
summary(engine, second, 200, 61)
row.scripts.OnClick()
panel:Refresh()
assert(engine.selected == second and fresh == labelContains("Total listed: 61  |  0s ago"))
assert(searches == 0 and purchases == 0)
engine:Select(first)
engine:OnItemRows(first, {})
panel:Refresh()
assert(labelContains("No listings  |  0s ago"))
advance(300000)
panel:Refresh()
assert(labelContains("Total listed: 50  |  5m ago").tint[1] == .5)
advance(2 * 86400000)
panel:Refresh()
assert(labelContains("No listings  |  2d ago").tint[1] == .5)
print("Steady persistence, reconnect alert timing, immediate Auto confirmation, and price pane passed.")

engine:Select(second)
local before = searches
assert(engine:ReadSelectedPreview(now))
assert(searches == before + 1)
local steadyBefore, warmupBefore = engine.drops:Steady(second, now)
local samplesBefore = engine.drops.samples[second]
local countBefore = samplesBefore and #samplesBefore or 0
engine:OnItemRows(second, {{unitPrice=200, quantity=61}})
local steadyAfter, warmupAfter = engine.drops:Steady(second, now)
local samplesAfter = engine.drops.samples[second]
assert(steadyBefore == steadyAfter and warmupBefore == warmupAfter)
assert((samplesAfter and #samplesAfter or 0) == countBefore)

assert(engine.pricePreview[second].detail.rows[1].quantity == 61)
assert(not engine.reads[second] and not engine.plan and purchases == 0)
