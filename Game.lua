-- Game glue: the only file that talks to the auction house. It holds the addon's purchase calls:
--   C_AuctionHouse.StartCommoditiesPurchase   (from env.start, reached only through Engine:Press)
--   C_AuctionHouse.ConfirmCommoditiesPurchase (from env.confirm, reached only through Engine:Confirm)
--   C_AuctionHouse.CancelCommoditiesPurchase  (from env.cancel)
-- Seller names (the owners field of a result row) are never read. Of the game's auction window it only
-- reads which part is on screen (env.ahBusy); it never hooks or changes it.
-- Signals (user, 2026-12-08): it also listens to events the game raises by itself about purchases,
-- notices and message pacing, and logs them. Listening calls no game function that asks the server
-- for anything; the only call is GetGameMessageInfo, which reads a name from the client's own table.
local addonName, ns = ...
local L = ns.L
local BAIT_COLOR = { r = 0.2, g = 1, b = 0.2 }
local CAP_LOW_COLOR = { r = 1, g = 0.6, b = 0.1 } -- a drop over the cap (REQ-64)

local STARTING_LIST = { 14047, 8170, 4304, 4338, 13463 } -- Runecloth, Rugged Leather, Thick Leather, Mageweave Cloth, Dreamfoil

local ahOpen = false
local events = CreateFrame("Frame")

local function priceSorts()
	return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
end

local env = {
	now = debugprofilestop,
	gold = GetMoney,
	ahOpen = function() return ahOpen end,
	throttleReady = function() return C_AuctionHouse.IsThrottledMessageSystemReady() end,
	stamp = function() return date("%Y-%m-%d %H:%M:%S") end,
	version = function()
		local ok, v = pcall(function() return C_AddOns.GetAddOnMetadata(addonName, "Version") end)
		return ok and v or "?"
	end,
	searchItem = function(itemID)
		C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(itemID), priceSorts(), true)
	end,
	searchList = function(itemIDs)
		local keys = {}
		for i, id in ipairs(itemIDs) do keys[i] = C_AuctionHouse.MakeItemKey(id) end
		C_AuctionHouse.SearchForItemKeys(keys, priceSorts())
	end,
	post = function(id,quantity,price)
		if not C_Container or not ItemLocation or not C_AuctionHouse.PostCommodity then return "Posting unavailable" end
		local bags = {}
		for bag = 0, NUM_BAG_SLOTS do
			bags[#bags + 1] = bag
		end
		local reagentBag = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag
		if reagentBag and reagentBag > NUM_BAG_SLOTS then
			bags[#bags + 1] = reagentBag
		end
		for _, bag in ipairs(bags) do
			for slot=1,C_Container.GetContainerNumSlots(bag) do
				local info=C_Container.GetContainerItemInfo(bag,slot)
				if info and info.itemID==id and not info.isLocked and info.stackCount>=quantity then
					local loc=ItemLocation:CreateFromBagAndSlot(bag,slot)
					-- Duration index 1 is the shortest Forever listing (2 hours).
					local ok, extra=pcall(C_AuctionHouse.PostCommodity,loc,1,quantity,price)
					if not ok then return "Posting unavailable" end
					return extra and "Additional confirmation required. Check native AH." or "Submitted. Verify in My Auctions."
				end
			end
		end
		return "Need one unlocked stack with enough units"
	end,
	start = function(itemID, quantity)
		C_AuctionHouse.StartCommoditiesPurchase(itemID, quantity)
	end,
	confirm = function(itemID, quantity)
		C_AuctionHouse.ConfirmCommoditiesPurchase(itemID, quantity)
	end,
	cancel = function()
		C_AuctionHouse.CancelCommoditiesPurchase()
	end,
	purchaseCoins = function(quantity, total, steady)
		if ns.Panel then ns.Panel:CelebratePurchase(quantity, total, steady) end
	end,
	changed = function()
		if ns.Panel then ns.Panel:MarkDirty() end
	end,
	alert = function(n)
		DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99GobblinBuy|r: |cffff8800" .. L.ALERT:format(n, ns.LIMITS.SEARCHES_PER_MINUTE) .. "|r")
		C_Sound.PlaySound(SOUNDKIT.RAID_WARNING)
	end,
	epoch = function() return time() end,
	owner = function() return UnitGUID("player") end,
	market = function()
		local realm = GetRealmName()
		if (not realm or realm == "") and GetNormalizedRealmName then realm = GetNormalizedRealmName() end
		local faction = UnitFactionGroup("player")
		if realm and realm ~= "" then return realm .. ":" .. (faction or "") end
		local guid = UnitGUID("player")
		return guid or "forever-local"
	end,
	-- one drop alert (REQ-64): a big centre-screen line, a chat line, one sound, and the taskbar icon flashes.
	-- kind "bait": checked items at or under their cap, the bait sound. kind "cap-low": checked items whose
	-- drop is over their cap, an orange line and a different sound.
	dropAlert = function(kind, list)
		local parts = {}
		for i, b in ipairs(list) do
			local name = C_Item.GetItemNameByID(b.itemID) or ("item " .. b.itemID)
			if kind == "bait" then
				parts[i] = L.DROP_PART:format(name, ns.Money.Format(b.price), ns.Money.Format(b.steady), b.profit)
			else
				parts[i] = L.CAP_LOW_PART:format(name, ns.Money.Format(b.price), b.cap and ns.Money.Format(b.cap) or L.NO_CAP,
					ns.Money.Format(b.steady), b.profit)
			end
		end
		local line = (kind == "bait" and L.BAIT_LINE or L.CAP_LOW_LINE):format(table.concat(parts, "  |  "))
		local color = kind == "bait" and BAIT_COLOR or CAP_LOW_COLOR
		pcall(function()
			if RaidWarningUtil and RaidWarningUtil.AddMessage then
				RaidWarningUtil.AddMessage(line, color)
			elseif RaidNotice_AddMessage and RaidWarningFrame then
				RaidNotice_AddMessage(RaidWarningFrame, line, color)
			end
		end)
		DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99GobblinBuy|r: " .. (kind == "bait" and "|cff33ff33" or "|cffff9919") .. line .. "|r")
		C_Sound.PlaySound(kind == "bait" and SOUNDKIT.READY_CHECK or (SOUNDKIT.ALARM_CLOCK_WARNING_3 or SOUNDKIT.RAID_WARNING))
		if FlashClientIcon then FlashClientIcon() end
	end,
	-- new units under the cap on the selected item (user, 2026-12-08): a short click, the game's menu
	-- checkbox sound (the old addon's "catch click" used it too)
	newUnits = function()
		C_Sound.PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	end,
	-- the game's auction window shows something other than its Buy-tab list: an item's listings, the
	-- Sell tab or the Auctions tab. With buy mode off the watch waits meanwhile. Reads only.
	ahBusy = function()
		local f = AuctionHouseFrame
		local list = f and f.BrowseResultsFrame
		return list ~= nil and f:IsVisible() and not list:IsVisible()
	end,
}

-- Rows of one commodity, include own units to reserve them at the true low.
local function readRows(itemID)
	local rows = {}
	for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
		local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
		if r then
			local qty = r.quantity
			if qty > 0 then
				rows[#rows + 1] = { unitPrice = r.unitPrice, quantity = qty, owned = r.numOwnerItems or 0 }
			end
		end
	end
	return rows
end

local function inList(id)
	return ns.engine and ns.engine:Item(id) ~= nil
end

local handlers = {}

-- The game's name for a number of one of its enumerations, or the number.
local function enumName(enum, value)
	local names = Enum and Enum[enum]
	if type(names) == "table" then
		for k, v in pairs(names) do
			if v == value then return k end
		end
	end
	return tostring(value)
end

-- The game's own text for the log: colour marks, quotes and line breaks out, cut at 80.
local function clean(text)
	return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub('[%c|"\\]', " ")):sub(1, 80)
end

-- Signals: events the addon only listens to. Each gives the text of its log line. No auction
-- number and no player name is written.
local SIGNALS = {
	AUCTION_HOUSE_SHOW_NOTIFICATION = function(n) return "kind=" .. enumName("AuctionHouseNotification", n) end,
	AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION = function(n, text)
		return "kind=" .. enumName("AuctionHouseNotification", n) .. " text=" .. clean(text)
	end,
	AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION = function(_, quantity) return "qty=" .. tostring(quantity) end,
	COMMODITY_PURCHASED = function(itemID, quantity) return "item=" .. tostring(itemID) .. " qty=" .. tostring(quantity) end,
	AUCTION_HOUSE_PURCHASE_COMPLETED = function() return "" end,
	AUCTION_HOUSE_BROWSE_FAILURE = function() return "" end,
}
-- ... and these only while an ask or purchase is awaited or has just ended (Engine:OnSignal).
local function gameMessage(kind, text)
	local name
	if GetGameMessageInfo then
		local ok, n = pcall(GetGameMessageInfo, kind)
		if ok then name = n end
	end
	return "type=" .. tostring(kind) .. (name and (" name=" .. tostring(name)) or "") .. " text=" .. clean(text)
end
local BUY_SIGNALS = {
	AUCTION_HOUSE_THROTTLED_MESSAGE_SENT = function() return "" end,
	AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED = function() return "" end,
	AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED = function() return "" end,
	UI_ERROR_MESSAGE = gameMessage,
	UI_INFO_MESSAGE = gameMessage,
}
local signalOff = {} -- events this client did not take

function handlers.ADDON_LOADED(name)
	if name ~= addonName then return end
	GobblinBuyDB = GobblinBuyDB or {}
	local db = GobblinBuyDB
	db.suggestPct, db.refPrice = nil, nil -- the TSM suggestion, removed in 0.1.27.8 (REQ-66): the steady price replaced it
	local engine = ns.NewEngine(env, db)
	ns.engine = engine
	if not db.seeded then
		for _, id in ipairs(STARTING_LIST) do engine:AddItem(id) end
		db.seeded = true
	end
	table.sort(signalOff)
	engine:Aside(env.now(), "signals", "off=" .. (signalOff[1] and table.concat(signalOff, ",") or "none"))
	ns.Panel:Build(engine, db)
	ns.Prospects:Build(engine)
end

-- The default key for "next checked item" (user, 2026-12-08: T). It holds only while the auction
-- house is open and only when the user bound no key of their own; the user's saved key bindings are
-- never changed. The game allows neither call in combat, so it is skipped then.
ns.DEFAULT_NEXT_KEY = "T"
local function defaultKey(on)
	ns.defaultKeyOn = false
	if not (SetOverrideBinding and ClearOverrideBindings) or (InCombatLockdown and InCombatLockdown()) then return end
	ClearOverrideBindings(events)
	if on and not GetBindingKey("GOBBLINBUY_NEXT") then
		SetOverrideBinding(events, false, ns.DEFAULT_NEXT_KEY, "GOBBLINBUY_NEXT")
		ns.defaultKeyOn = true
	end
end

function handlers.AUCTION_HOUSE_SHOW()
	ahOpen = true
	defaultKey(true)
	ns.Panel:KeysChanged()
	ns.engine:OnAuctionHouseShown()
	ns.Panel:Open()
end

function handlers.AUCTION_HOUSE_CLOSED()
	ahOpen = false
	defaultKey(false)
	ns.engine:OnAuctionHouseClosed()
	ns.Panel:Close()
end

function handlers.PLAYER_LOGOUT()
	if ns.engine and ahOpen then ns.engine.drops:EndVisit(env.now()) end
end

function handlers.COMMODITY_SEARCH_RESULTS_UPDATED(itemID)
	if inList(itemID) then
		ns.engine:OnItemRows(itemID, readRows(itemID))
	end
end

-- Every update of the list goes to the engine, even with no listed item in it: it may answer the
-- watch's own search (an item missing from that has none listed) or be the user's own search.
function handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
	local results = {}
	for _, r in ipairs(C_AuctionHouse.GetBrowseResults()) do
		local id = r.itemKey and r.itemKey.itemID
		if id and ns.engine and ns.engine:Searched(id) then -- the user's list and the search menu's group (REQ-63)
			results[id] = { price = r.minPrice, quantity = r.totalQuantity }
		end
	end
	ns.engine:OnSummary(results)
end

-- more results of a search the addon did not make (the user scrolling the window's list)
function handlers.AUCTION_HOUSE_BROWSE_RESULTS_ADDED()
	ns.engine:OnOtherUse()
end

function handlers.COMMODITY_PRICE_UPDATED(unitPrice, totalPrice)
	ns.engine:OnPrice(unitPrice, totalPrice)
end

function handlers.COMMODITY_PRICE_UNAVAILABLE()
	ns.engine:OnPriceUnavailable()
end

function handlers.COMMODITY_PURCHASE_SUCCEEDED()
	ns.engine:OnPurchaseResult(true)
end

function handlers.COMMODITY_PURCHASE_FAILED()
	ns.engine:OnPurchaseResult(false)
end

-- The game's own auction house error, such as the reason a purchase failed. Logged only. The name is
-- the key of Enum.AuctionHouseError with this number, when the client has that table.
function handlers.AUCTION_HOUSE_SHOW_ERROR(code)
	local name
	local names = Enum and Enum.AuctionHouseError
	if type(names) == "table" then
		for k, v in pairs(names) do
			if v == code then name = k break end
		end
	end
	ns.engine:OnAuctionError(code, name)
end

function handlers.AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED()
	ns.engine:OnMessageDropped()
end

function handlers.AUCTION_HOUSE_THROTTLED_SYSTEM_READY()
	ns.engine:OnThrottleReady()
end

function handlers.ADDON_ACTION_BLOCKED(source, func)
	if source == addonName then ns.engine:OnBlocked("blocked", func) end
end

function handlers.ADDON_ACTION_FORBIDDEN(source, func)
	if source == addonName then ns.engine:OnBlocked("forbidden", func) end
end

function handlers.GET_ITEM_INFO_RECEIVED()
	if ns.Panel then ns.Panel:MarkDirty() end
end

-- the user changed a key in the game's Key Bindings menu: show the rotation keys again
function handlers.UPDATE_BINDINGS()
	defaultKey(ahOpen)
	ns.Panel:KeysChanged()
end

events:SetScript("OnEvent", function(_, event, ...)
	if event ~= "ADDON_LOADED" and not ns.engine then return end
	local signal = SIGNALS[event] or BUY_SIGNALS[event]
	if signal then
		local ok, text = pcall(signal, ...)
		ns.engine:OnSignal(event, ok and text or "unreadable", BUY_SIGNALS[event] ~= nil)
		return
	end
	handlers[event](...)
end)
-- AUCTION_HOUSE_SHOW_ERROR is in the Forever source but was not seen in game yet: if this client does
-- not know it, the addon loads without it.
local OPTIONAL = { AUCTION_HOUSE_SHOW_ERROR = true }
for event in pairs(handlers) do
	if OPTIONAL[event] then
		pcall(events.RegisterEvent, events, event)
	else
		events:RegisterEvent(event)
	end
end
for _, list in ipairs({ SIGNALS, BUY_SIGNALS }) do
	for event in pairs(list) do
		if not pcall(events.RegisterEvent, events, event) then
			signalOff[#signalOff + 1] = event
		end
	end
end

-- Timeouts and the idle refresh run here, whether the panel is shown or not.
events:SetScript("OnUpdate", function()
	if ns.engine then ns.engine:Tick() end
end)

local function say(text)
	DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99GobblinBuy|r: " .. text)
end

-- Rotation (user, 2026-12-08): the key bindings in Bindings.xml and /gb next, /gb prev call this.
-- dir 1 = next, -1 = previous checked item with a cap. It changes the selection only.
function GobblinBuy_Rotate(dir)
	if ns.engine then ns.engine:Rotate(dir) end
end

function GobblinBuy_RotateChecked()
	if ns.engine then ns.engine:RotateChecked() end
end

-- The refresh key (REQ-60, 0.1.27.5): the binding in Bindings.xml (unbound by default) and /gb refresh.
-- One search of every listed item; see Engine:Refresh.
function GobblinBuy_Refresh()
	if ns.engine then ns.engine:Refresh() end
end

-- The user's note in the log: the mark key (no text) or /gb mark <text>.
function GobblinBuy_Mark(text)
	if not ns.engine then return end
	ns.engine:Mark(text or "key")
	say(L.MARKED:format(text or "key"))
end

SLASH_GOBBLINBUY1 = "/gb"
SlashCmdList.GOBBLINBUY = function(msg)
	if not ns.engine then return end
	local db = GobblinBuyDB
	local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
	cmd = cmd:lower()
	if cmd == "" then
		ns.Panel:Toggle()
	elseif cmd == "steady" then
		local engine = ns.engine
		local id = tonumber(rest) or engine.selected
		if not id then return say("Select an item or use /gb steady ITEM_ID") end
		local drops = engine.drops
		local loaded = drops.loaded[id]
		local saved = drops.history and drops.history[id]
		local now = env.now()
		local price, remaining, latest = drops:Steady(id, now)
		local name = C_Item and C_Item.GetItemNameByID(id) or tostring(id)
		say(("%s | At startup %d saved, %d restored | Current saved samples %d | Storage %s"):format(
			name, loaded and loaded.saved or 0, loaded and loaded.restored or 0,
			saved and #saved.samples or 0, drops.history and "active" or "unavailable"))
		if price then
			say(("Steady %s | Latest sample %ds ago"):format(ns.Money.Format(price), math.floor((now - latest) / 1000)))
		elseif remaining then
			say(("Steady warming up | %ds remaining"):format(math.ceil(remaining / 1000)))
		else
			say("Steady unavailable | No usable samples in the last five minutes")
		end
	elseif cmd == "flips" then
		say("/gb repost QTY TOTAL_COST or /gb lot LOT QTY | /gb bait DISCOUNT_PERCENT | review, then click Post")
		say("/gb steady | /gb history | /gb inbox | /gb ledger | /gb ledger mail/bags/post/returned/reclaim LOT QTY")
		say("/gb ledger sale LOT QTY NET_COPPER | collect LOT SALE_INDEX | loss/cost LOT COPPER | unmatched COPPER")
	elseif cmd == "inbox" then
		if not GetInboxInvoiceInfo or not GetInboxNumItems then return say("Invoice API unavailable") end
		for i=1,GetInboxNumItems() do
			local kind,name,_,_,_,deposit,_,_,_,_,count=GetInboxInvoiceInfo(i)
			if kind=="seller" or kind=="buyer" then
				local cash=select(5,GetInboxHeaderInfo(i))
				local net=kind=="seller" and cash and deposit and (cash-deposit)
				say(("#%d %s %s x%s"):format(i,kind,name or "?",tostring(count or "?"))..
					(kind=="seller" and (" | unlinked payout "..tostring(net or "?").."c") or " | purchase mail"))
			end
		end
	elseif cmd == "lot" then
		local index,q=rest:match("^(%d+)%s+(%d+)$")
		index,q=tonumber(index),tonumber(q)
		local lot=ns.engine.ledger.book.lots[index]
		if not lot or lot.id~=ns.engine.selected or not lot.cost or q<1 or q>lot.bags then
			return say("Select the lot item and check cost and bag quantity")
		end
		local p,why=ns.engine:PreparePost(q,math.ceil(lot.cost*q/lot.q))
		if not p then return say(why) end
		p.lot=index
		say((p.hold and "Hold" or "Preview").." net "..p.net.."c. Check the title bar.")
	elseif cmd == "ledger" then
		if rest=="" then return ns.engine.ledger:Report(say) end
		local action,lot,n,amount=rest:match("^(%a+)%s+(%d+)%s*(%d*)%s*(%d*)$")
		if not action or not ns.engine.ledger:Record(action,tonumber(lot),tonumber(n),tonumber(amount),time()) then
			return say("Invalid ledger entry. Check lot, quantity, location and sale number.")
		end
		ns.engine:Changed()
		say("Recorded "..action.." "..lot)
	elseif cmd == "history" then
		local h=ns.history[ns.engine.selected]
		if not h then return say("Missing TK us-2-113 history") end
		say("TK us-2-113 estimated units sold by UTC day")
		for i=1,7 do
			say(date("!%Y-%m-%d",h.endDay-(8-i)*86400).." "..tostring(h.counts[i] or "missing"))
		end
	elseif cmd == "repost" or cmd == "bait" then
		local q,c = rest:match("^(%d+)%s+(.+)$")
		if cmd=="bait" and rest~="" then
			local n=tonumber(rest)
			if not n or n<1 or n>99 or n~=math.floor(n) then return say("Use /gb bait 1-99") end
			db.baitDiscount=n
		end
		local p,why=ns.engine:PreparePost(tonumber(q),ns.Money.Parse(c),cmd=="bait")
		if not p then return say(why) end
		say((p.hold and "Hold " or "Preview ")..p.quantity.." @ "..ns.Money.Format(p.price)..
			(p.net and (" net "..p.net.."c") or " bait")..". Check the title bar.")
	elseif cmd == "idle" and tonumber(rest) then
		db.idleInterval = math.min(ns.LIMITS.IDLE_INTERVAL_MAX, math.max(ns.LIMITS.IDLE_INTERVAL_MIN, tonumber(rest)))
		say(L.SET:format("idle refresh interval", db.idleInterval .. " s"))
	elseif cmd == "idlestop" and tonumber(rest) and tonumber(rest) >= 1 then
		db.idleStopMin = math.floor(tonumber(rest))
		say(L.SET:format("idle stop", db.idleStopMin .. " min"))
	elseif cmd == "checked" then
		if ns.engine then ns.engine:RotateChecked() end
	elseif cmd == "add" and rest ~= "" then
		local msg = ns.Panel:AddFromText(rest)
		if msg then say(msg) end
	elseif cmd == "keylist" and (rest == "on" or rest == "off") then
		db.keyList = rest == "on"
		ns.engine:Aside(env.now(), "keylist", rest)
		say(L.SET:format(L.KEYLIST_NAME, db.keyList and L.ON or L.OFF))
	elseif cmd == "pace" and (rest == "on" or rest == "off") then
		db.pace = rest == "on"
		ns.engine:Aside(env.now(), "pace", rest)
		say(L.SET:format(L.PACE_NAME, db.pace and L.ON or L.OFF))
	elseif cmd == "watch" and (rest == "on" or rest == "off") then
		ns.engine:SetWatch(rest == "on")
		say(L.SET:format(L.WATCH_NAME, ns.engine.watchOn and L.ON or L.OFF))
	elseif cmd == "search" and ns.Group(rest) then
		ns.engine:SetSearchGroup(rest)
		say(L.SET:format(L.SEARCH_NAME, ns.Group(rest).name))
	elseif cmd == "prospects" then
		ns.Prospects:Toggle()
	elseif cmd == "refresh" then
		GobblinBuy_Refresh()
	elseif cmd == "click" and (rest == "on" or rest == "off") then
		db.click = rest == "on"
		say(L.SET:format(L.CLICK_NAME, db.click and L.ON or L.OFF))
	elseif cmd == "mark" then
		GobblinBuy_Mark(rest ~= "" and rest or nil)
	elseif cmd == "next" then
		GobblinBuy_Rotate(1)
	elseif cmd == "prev" then
		GobblinBuy_Rotate(-1)
	elseif cmd == "resetpos" then
		db.pos = nil
		ns.Panel:Place()
	else
		say(L.HELP)
	end
end
