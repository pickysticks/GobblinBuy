-- Buy mode engine: the press cycle, its guards and timeouts, and the idle refresh.
-- Uses no game API: Game.lua hands it an env table:
--   now() ms, gold() copper, ahOpen(), throttleReady(), stamp(),
--   searchItem(itemID), searchList(itemIDs), start(itemID, qty), confirm(itemID, qty), cancel(),
--   changed() (optional, refreshes the panel), alert(searches) (optional: chat line and sound),
--   baitAlert(list of { itemID, price }) (optional: screen line, sound, chat),
--   newUnits(itemID, n) (optional: a short click), ahBusy() (optional: the game's auction window shows
--   something other than its Buy-tab list: an item's listings, the Sell tab, the Auctions tab)
--
-- The watch: one search of every listed item (env.searchList). The idle refresh sends it every idle
-- interval while the auction house is open, buy mode on or off (user, 2026-12-08), and stops
-- idleStopMin after the last input. With buy mode off it steps aside while the user uses the auction
-- window (WatchWaits). A press always reads the selected item, never the whole list (user, 2026-12-08).
--
-- Bait: a checked item with a cap whose lowest price comes to or under the cap, or falls further
-- while under it. Seen in the watch, in the user's reads, and in list updates the addon did not ask
-- for (only the items those show). The first price seen after the auction house opens marks bait
-- without an alert (kept, user 2026-12-08).
--
-- New units (user, 2026-12-08): a short click when a read of the selected item shows more units at or
-- under its cap than its last read did, less what the addon bought since. See NewUnits().
--
-- Rules (see BUY-PATH-DESIGN.md and the buy-panel brief):
--   * A purchase is started only from Press(), which Game/Panel call only from the user's own
--     click or wheel-notch handler. Nothing else in this file calls env.start.
--   * env.confirm is called only from Confirm(), only when every guard in ConfirmGuard() holds,
--     once per ask, and never with dry run on. The quote must come within the ask's allowance:
--     Rule A (user, 2026-12-08), never over the gold at the ask.
--   * One press, one request; a press while the game has not answered is dropped, never queued.
--   * Changing the selected item (name click, rotation keys) sends nothing to the game, except the
--     cancel of a quote that waits for its own press. See SwitchTo().
--   * Ghost listings (legacy gap #11): rows a read still shows unchanged after a price said every unit
--     under the cap was gone are left out of plans and allowances for GHOST_HOLD. See WatchGhosts().
--
-- Log only (user, 2026-12-08, "fix it"): presses that send nothing are folded (Quiet), a typed or
-- wheeled cap change is logged (SetCap), rows the game sends for an item while its ask or purchase is
-- awaited are logged (OnItemRows), and so is the game's auction house error (OnAuctionError). None of
-- them changes what a press sends.
--
-- Log only (user, 2026-12-08, "do 1 2 3 4"): the settings at every load and every time the auction
-- house opens (Settings), the user's own note (Mark), one record for each ask in db.tries (Try), and
-- what the game tells the client while an ask or purchase is awaited (OnSignal). None of them sends
-- anything to the game or changes what a press sends.
local _, ns = ...
local W, LIM = ns.WAITS, ns.LIMITS
local Order = ns.Order

local Engine = {}
Engine.__index = Engine

local BUSY = { reading = true, asking = true, buying = true, settling = true }

function ns.NewEngine(env, db)
	db.items = db.items or {}
	db.orderPct = db.orderPct or 100
	db.idleInterval = db.idleInterval or LIM.IDLE_INTERVAL_MIN
	if not db.idleOneSec then -- once: the watch's default went from 1.5 s to 1 s (user, 2026-12-08)
		db.idleOneSec = true
		if db.idleInterval == 1.5 then db.idleInterval = LIM.IDLE_INTERVAL_MIN end
	end
	-- held to the limits on every load, so a saved 3 s shows as 1 s (0.1.27.5, user 2026-12-11: the background search every 1 s when on)
	db.idleInterval = math.min(LIM.IDLE_INTERVAL_MAX, math.max(LIM.IDLE_INTERVAL_MIN, tonumber(db.idleInterval) or LIM.IDLE_INTERVAL_MIN))
	db.idleStopMin = db.idleStopMin or 5
	db.confirmMode = db.confirmMode or "self"     -- "self" | "press"
	db.autoSelect = nil                             -- auto-select was removed in 0.1.6 (user, 2026-12-08): the rotation keys replace it
	-- the "next" key goes to baits only (user, 2026-12-08: it went on to Dreamfoil with no bait there): /gb keylist on
	if db.keyList == nil then db.keyList = false end
	-- Pace (filling the minute to 99 in buy mode) is off from 0.1.29, also in a saved file that had it on: once
	-- the user stops scrolling for 3 s the watch goes back to the slow idle rate (user, 2026-12-08). /gb pace on
	-- brings it back.
	if db.paceV ~= 2 then db.pace = false; db.paceV = 2 end
	-- no retries of any kind (0.1.27.6, user 2026-12-11: "i dont like the laddering down", "build it no retries"):
	-- the step-down, its steps and the reject switch are removed, and their saved values cleared. After a refused
	-- price or a failed purchase the next press searches.
	db.steps, db.stepDown, db.rejectMode = nil, nil, nil
	-- direct buy was removed in 0.1.27.6 (user 2026-12-11: "get rid of direct buy all together"); the quick ask
	-- (REQ-61) replaces it, and a saved switch is cleared
	db.direct = nil
	-- drop detection (0.1.27.7, REQ-63/64): the search menu's choice, and the prospects with their ignore list
	if not ns.Group(db.searchGroup or "") then db.searchGroup = "list" end
	-- [itemID] = { group, ticked, price, steady, profit, listed, seen, last }: the prospects window (REQ-65).
	-- price..last are its last drop (last: epoch seconds); none until it drops.
	db.prospects = db.prospects or {}
	db.prospectIgnore = db.prospectIgnore or {} -- [itemID] = true: never a prospect again until cleared
	if not db.prospectsSeeded then -- once: the 33 items of the 17:30 run (user 2026-12-11: "keep all 33 prospects")
		for _, g in ipairs(ns.GROUPS) do
			for _, id in ipairs(g.ids) do
				if not db.prospectIgnore[id] then db.prospects[id] = db.prospects[id] or { seen = 0 } end
			end
		end
		db.prospectsSeeded = true
	end
	for id, p in pairs(db.prospects) do -- every prospect has a group and starts unticked
		p.group = p.group or ns.GroupOf(id)
		if p.ticked == nil then p.ticked = false end
		p.seen = p.seen or 0
	end
	db.log = db.log or {}
	db.tries = db.tries or {}
	local now = env.now()
	local stamp = env.stamp()
	local self = setmetatable({
		env = env, db = db,
		buyMode = false,      -- session only: off at every load
		watchOn = db.watchOn == true, -- the background search (REQ-59): remembered over a reload since 0.1.27.7 (user 2026-12-11, Q6 "Ok")
		dryRun = true,        -- session only: on at every load
		selected = nil,       -- item id (the locked item)
		readingID = nil,      -- item id of the press read in flight (it may no longer be the selected one)
		phase = "ready",
		phaseAt = now,
		ask = nil,            -- { itemID, quantity, planned, allow, rows, cap, readAt, confirmed }
		reads = {},           -- [itemID] = { rows, at }
		lowest = {},          -- [itemID] = { price, quantity, at } from the summary search
		plan = nil,           -- { itemID, quantity, total, allow, rows, ghosts, first, readAt, step, fresh }
		step = 1,
		notBefore = 0,        -- presses before this send nothing
		askNotBefore = 0,     -- asks before this send nothing
		holdUntilReady = false,
		lastPressAt = -math.huge,
		lastInputAt = now,
		lastListAt = -math.huge,  -- the watch's last list search
		lastSearchAt = -math.huge, -- the last search of any kind
		listSentAt = nil,         -- the watch's list search awaiting its answer: when it went
		units = {},               -- [itemID] = { [unitPrice] = quantity } from its last own read
		otherUseUntil = -math.huge, -- with buy mode off the watch sends nothing before this
		watchWait = nil,          -- why the watch waits now (logged when it changes)
		goldCheck = nil,      -- { at, before }
		lastResult = "",
		alertAt = nil,        -- when the search-count alert last went off
		bait = {},            -- [itemID] = { price, at } while its lowest price is at or under its cap
		quick = {},           -- [itemID] = { readAt, rows, bought }: after a purchase from that read ended (REQ-61)
		lastBait = {},        -- [itemID] = { price, at }: its last bait price, kept after the bait went (panel only)
		lastDrop = {},        -- [itemID] = { price, profit, at }: the price of its last drop alert (REQ-66, panel only)
		alertSeq = 0,         -- counts drop alerts: the panel scrolls to the top on a new one
		pile = {},            -- [itemID] = the last price seen above its cap: the next price up (panel only)
		seen = {},            -- [itemID] = true once a price was seen since the auction house opened
		drops = ns.NewDrops(), -- the steady prices (REQ-63)
		dropState = {},       -- [itemID] = { at, kind }: an item's drop under way and when it last alerted
		soundAt = nil,        -- when the last drop alert sounded (a new-units click for the same moment is left out)
		ghosts = {},          -- [itemID] = { [unitPrice] = { quantity, untilAt } }: rows left out of plans
		ghostWatch = {},      -- [itemID] = { [unitPrice] = quantity }: rows the item's next own read checks
		keyRun = nil,         -- { press, baits, visited, from, last }: the "next" key's run of presses (see Rotate)
		baitSeq = 0,          -- counts new baits
		quiet = nil,          -- { key, at, last, n }: presses that sent nothing, counted since their logged line
		lastEnd = nil,        -- { at, itemID, quantity, ok }: the last purchase that ended (for OnAuctionError)
		budget = ns.NewBudget(LIM),
	}, Engine)
	self.log = ns.NewLog(db.log, LIM.LOG_LINES, now, stamp)
	self.session = stamp:gsub(" ", "T")
	if db.items[1] then
		self.selected = db.items[1].id
	end
	self:Settings(now)
	return self
end

-- Items ----------------------------------------------------------------------------------------

function Engine:Item(id)
	for i, it in ipairs(self.db.items) do
		if it.id == id then return it, i end
	end
end

function Engine:AddItem(id)
	if self:Item(id) then return false end
	self.db.items[#self.db.items + 1] = { id = id, checked = true, cap = nil, min = 1 }
	if not self.selected then self.selected = id end
	self:Changed()
	return true
end

function Engine:RemoveItem(id)
	local _, i = self:Item(id)
	if not i then return end
	table.remove(self.db.items, i)
	if self.selected == id then
		self:SwitchTo(self.db.items[1] and self.db.items[1].id or nil)
	end
	self:Changed()
end

-- A click on an item's name.
function Engine:Select(id)
	if self.selected ~= id and self:Item(id) then
		self:SwitchTo(id)
		self:Aside(self.env.now(), "select", "item=" .. id) -- log only (user, 2026-12-08)
	end
end

-- Every change of the selected item goes through here: a name click, the rotation keys, removing
-- the selected item. A step the game is still answering for the old item is let go safely:
--   * a read in flight still frees the button when its rows land (see OnItemRows);
--   * a quote in flight is never confirmed and starts no retry (see ConfirmGuard, Refused);
--   * a quote waiting for its own press is cancelled now;
--   * a confirmed purchase ends for the old item and steps nothing down on the new one.
-- Nothing is sent to the game here except that cancel.
function Engine:SwitchTo(id)
	local now = self.env.now()
	if self.phase == "quoted" then
		self.env.cancel()
		self:Note(now, "cancel", "why=item-changed")
		self:Try(now, self.ask, "cancel", "item-changed")
		self.ask = nil
		self:SetPhase("ready", now)
	end
	self.selected = id
	self.plan = nil
	self.step = 1
	self:Changed()
end

-- Rotation (user, 2026-12-08): the next (dir 1) or previous (dir -1) item that is checked and has a
-- cap, in list order, wrapping round. Items without a cap are skipped (user, 2026-12-08). It sends
-- nothing to the game: the next press reads the new item.
--
-- Bait first (user, 2026-12-08: "yes", after the old addon's T key): "next" goes to the checked item
-- with the newest bait that is still bait now, then to older baits, then on through the list after
-- the item it started from. In a run of presses of the key each item is visited once, then round
-- again. A run ends at the user's next press of the buy button, a name click, or a new bait.
-- "previous" stays plain list order. Still nothing is sent to the game.
function Engine:Rotate(dir)
	dir = (dir or 1) < 0 and -1 or 1
	local now = self.env.now()
	self.lastInputAt = now
	local items = self.db.items
	local n = #items
	local _, at = self:Item(self.selected)
	at = at or (dir > 0 and 0 or n + 1)
	if dir > 0 then
		local run = self.keyRun
		if not run or run.press ~= self.lastPressAt or run.baits ~= self.baitSeq or run.last ~= self.selected then
			run = { press = self.lastPressAt, baits = self.baitSeq, visited = {}, from = at }
			if self.selected then run.visited[self.selected] = true end
			self.keyRun = run
		end
		local function pick()
			local best, bestAt, bestPos
			for i, it in ipairs(items) do
				local b = self.bait[it.id]
				if b and it.checked and it.cap and not run.visited[it.id] and (not bestAt or b.at > bestAt) then
					best, bestAt, bestPos = it, b.at, i
				end
			end
			if best then return best, bestPos, now - bestAt end
			if not self.db.keyList then return nil end -- baits only: with none, the key stays where it is
			for k = 1, n do
				local i = (run.from - 1 + k) % n + 1
				local it = items[i]
				if it.checked and it.cap and not run.visited[it.id] then return it, i end
			end
		end
		local it, i, age = pick()
		if not it then
			-- every item was visited: round again, from the item the key is on
			run.visited = {}
			if self.selected then run.visited[self.selected] = true end
			run.from = at
			it, i, age = pick()
		end
		if not it then
			self:Note(now, "rotate", self.db.keyList and "result=none" or "result=no-bait")
			self:Changed()
			return nil
		end
		run.visited[it.id] = true
		run.last = it.id
		self:SwitchTo(it.id)
		self:Note(now, "rotate", string.format("item=%d pos=%d/%d dir=next", it.id, i, n)
			.. (age and string.format(" why=bait age=%d", age) or " why=list"))
		return it.id
	end
	for k = 1, n do
		local i = (at - 1 + dir * k) % n + 1
		local it = items[i]
		if it.checked and it.cap then
			if it.id == self.selected then break end -- round to itself: no other item
			self:SwitchTo(it.id)
			self:Note(now, "rotate", string.format("item=%d pos=%d/%d dir=%s", it.id, i, n, dir > 0 and "next" or "prev"))
			return it.id
		end
	end
	self:Note(now, "rotate", "result=none")
	self:Changed()
	return nil
end

function Engine:SetChecked(id, on)
	local it = self:Item(id)
	if it then
		it.checked = on and true or false
		self:Aside(self.env.now(), "check", string.format("item=%d %s", id, it.checked and "on" or "off")) -- REQ-65
		self:Changed()
	end
end

-- cap: copper, or nil for "monitored only". Only ever set from the user's own typing or wheel.
function Engine:SetCap(id, cap)
	local it = self:Item(id)
	if not it then return end
	if cap ~= nil and (cap ~= math.floor(cap) or cap < 1) then return end
	if it.cap ~= cap then
		self:Note(self.env.now(), "cap", string.format("item=%d cap=%s was=%s", id, tostring(cap or "-"), tostring(it.cap or "-")))
	end
	it.cap = cap
	if self.plan and self.plan.itemID == id then self.plan = nil end
	self:Changed()
end

-- With buy mode on, the wheel changes a cap or the ORDER % only with Shift held (user, 2026-12-08:
-- scroll presses that landed on the cap box moved a cap four times in a live run). One log line a
-- second at most. Returns true when the wheel is locked.
function Engine:WheelLocked(now, box, shift)
	if not self.buyMode or shift then return false end
	if not self.wheelLockAt or now - self.wheelLockAt >= W.QUIET_PRESS_LINE then
		self.wheelLockAt = now
		self:Aside(now, "wheel-locked", "box=" .. box)
	end
	return true
end

-- The wheel over the cap box: 5 percent of the cap a notch. Ignored for CAP_WHEEL_LOCK after a press,
-- and with buy mode on unless Shift is held.
function Engine:WheelCap(id, delta, shift)
	local it = self:Item(id)
	local now = self.env.now()
	if not it or not it.cap then return false end
	if self:WheelLocked(now, "cap", shift) then return false end
	if now - self.lastPressAt < W.CAP_WHEEL_LOCK then
		self:Note(now, "cap-wheel-ignored", "item=" .. id)
		return false
	end
	local step = math.max(1, math.floor(it.cap * 5 / 100 + 0.5))
	self:SetCap(id, math.max(1, it.cap + (delta > 0 and step or -step)))
	return true
end

function Engine:SetMin(id, n)
	local it = self:Item(id)
	if it and n and n >= 1 and n == math.floor(n) then
		if it.min ~= n then
			self:Aside(self.env.now(), "min", string.format("item=%d min=%d was=%s", id, n, tostring(it.min or "-")))
		end
		it.min = n
		self:Changed()
	end
end

function Engine:SetOrderPct(p)
	if p and p >= 5 and p <= 100 then
		p = math.floor(p)
		if p ~= self.db.orderPct then
			self:Aside(self.env.now(), "order", string.format("pct=%d was=%s", p, tostring(self.db.orderPct)))
		end
		self.db.orderPct = p
		self:Changed()
	end
end

function Engine:WheelOrderPct(delta, shift)
	if self:WheelLocked(self.env.now(), "order", shift) then return false end
	self:SetOrderPct(math.min(100, math.max(5, self.db.orderPct + (delta > 0 and 5 or -5))))
end

-- Switches ---------------------------------------------------------------------------------------

function Engine:SetBuyMode(on)
	on = on and true or false
	if self.buyMode == on then return end
	self.buyMode = on
	self:Note(self.env.now(), on and "buy-mode-on" or "buy-mode-off")
	if not on then self:FreeAll("buy mode off") end
	self.lastInputAt = self.env.now()
	self:Changed()
end

function Engine:SetDryRun(on)
	self.dryRun = on and true or false
	self:Note(self.env.now(), "dry-run", tostring(self.dryRun))
	self:Changed()
end

-- A lowest price seen for an item (nil: none listed). Marks bait, and queues an alert for new bait.
function Engine:SeeLowest(now, id, price)
	local it = self:Item(id)
	local was = self.bait[id]
	local first = not self.seen[id]
	self.seen[id] = true
	if it and it.cap and price and price > it.cap and self.pile[id] ~= price then
		self.pile[id] = price
		self:Changed()
	end
	if not it or not it.checked or not it.cap or not price or price > it.cap then
		if was then
			self.bait[id] = nil
			self:Note(now, "bait-gone", "item=" .. id)
			self:Changed()
		end
		return
	end
	if was and price >= was.price then
		was.price = price
		self.lastBait[id] = { price = price, at = now }
		return
	end
	self.bait[id] = { price = price, at = now, since = was and was.since or now } -- since: for the try record only
	if not was then self.baitSeq = self.baitSeq + 1 end -- a new bait: the key's run starts over (see Rotate)
	self.lastBait[id] = { price = price, at = now }
	if first then
		self:Note(now, "bait-first", string.format("item=%d price=%d cap=%d", id, price, it.cap))
	else
		-- bait for buying only: it makes no sound since 0.1.27.7 (REQ-64, user 2026-12-11 Q9b); drops do
		self:Note(now, "bait", string.format("item=%d price=%d cap=%d", id, price, it.cap))
	end
	self:Changed()
end

function Engine:SetConfirmMode(m)
	if m == "self" or m == "press" then self.db.confirmMode = m; self:Changed() end
end

-- The background search (REQ-59): the panel's switch and /gb watch. Session only, off at every load; logged as
-- a "watch-switch on|off" line.
function Engine:SetWatch(on)
	self.watchOn = on and true or false
	self.db.watchOn = self.watchOn
	self.watchWait = nil
	self:Aside(self.env.now(), "watch-switch", self.watchOn and "on" or "off")
	self:Changed()
end

-- The refresh key (REQ-60): one search of every listed item, by the user's own key press or /gb refresh. It
-- works with the background search on or off, buy mode on or off, and while scrolling. It sends nothing while
-- the auction house is shut, the list is empty, the last list search is still unanswered, a purchase step is in
-- flight (so it never takes the queue's turn from an ask or a confirm), the game's queue is not ready, or the
-- minute's 99 searches are spent. Its answer is the watch's own: it fills the lowest prices and raises bait.
function Engine:Refresh()
	local now = self.env.now()
	local why
	if not self.env.ahOpen() then why = "ah-closed"
	elseif #self:SearchIDs() == 0 then why = "no-items"
	elseif self.listSentAt and now - self.listSentAt < W.LIST_NO_ANSWER then why = "waiting"
	elseif self.phase ~= "ready" then why = "busy phase=" .. self.phase
	elseif not self.env.throttleReady() then why = "not-ready"
	elseif not self.budget:Allows(now, "refresh") then why = "budget searches=" .. self.budget:Count(now)
	end
	if why then
		self:Note(now, "refresh", "result=" .. why)
		return nil
	end
	local ids = self:SearchIDs()
	self.lastListAt = now
	self.listSentAt = now
	self:Spend(now, "refresh")
	self:Note(now, "refresh", "items=" .. #ids)
	self.env.searchList(ids)
	return "refresh"
end

-- Helpers ----------------------------------------------------------------------------------------

function Engine:Changed()
	if self.env.changed then self.env.changed() end
end

-- For the panel's "last bait" column: the item's last bait price (nil before its first bait this
-- session), whether it is bait now, and the % profit of a unit bought at that price and resold one
-- copper under the next price up after the cut (nil while no price above the cap was seen, or when
-- the next price up is 1 copper; see Order.ProfitPct).
function Engine:LastBait(id)
	local b = self.lastBait[id]
	if not b then return nil end
	return b.price, self.bait[id] ~= nil, Order.ProfitPct(b.price, self.pile[id])
end

-- Log only (user, 2026-12-08, "yes": the dearer-price investigation). The units at each price at or
-- under the cap in a read of an item (the first LIMITS.LEVELS_LOGGED prices), and the first price
-- above the cap: `levels item=.. under=price:units,.. next=price:units`. Nothing when none is under.
function Engine:Levels(now, id, rows)
	local it = self:Item(id)
	if not it or not it.cap then return end
	local under, nextUp, more = {}, nil, 0
	for _, r in ipairs(Order.sortedRows(rows)) do
		if r.unitPrice > it.cap then
			if nextUp and nextUp.price ~= r.unitPrice then break end
			nextUp = nextUp or { price = r.unitPrice, units = 0 }
			nextUp.units = nextUp.units + r.quantity
		else
			local last = under[#under]
			if last and last.price == r.unitPrice then
				last.units = last.units + r.quantity
			elseif #under < LIM.LEVELS_LOGGED then
				under[#under + 1] = { price = r.unitPrice, units = r.quantity }
			else
				more = more + r.quantity
			end
		end
	end
	if not under[1] then return end
	local parts = {}
	for i, u in ipairs(under) do parts[i] = u.price .. ":" .. u.units end
	return self:Aside(now, "levels", string.format("item=%d under=%s%s next=%s", id, table.concat(parts, ","),
		more > 0 and (" more=" .. more) or "", nextUp and (nextUp.price .. ":" .. nextUp.units) or "-"))
end

-- A log line that leaves the panel's status line as it is.
function Engine:Aside(now, kind, text, ms)
	self:FlushQuiet()
	return self.log:Add(now, kind, text, ms)
end

-- The settings a run was made with: the addon's version, ORDER %, the step-down steps, the modes, the
-- gold, and each item as id:cap:min:on|off ("-" for no cap). Written at every load and every time the
-- auction house opens. No names.
function Engine:Settings(now)
	local db, parts = self.db, {}
	for i, it in ipairs(db.items) do
		parts[i] = string.format("%d:%s:%s:%s", it.id, it.cap and tostring(it.cap) or "-", tostring(it.min or 1),
			it.checked and "on" or "off")
	end
	return self:Aside(now, "settings", string.format("ver=%s order=%s confirm=%s idle=%s search=%s watch=%s pace=%s keylist=%s gold=%s items=%s",
		tostring(self.env.version and self.env.version() or "?"), tostring(db.orderPct),
		tostring(db.confirmMode), tostring(db.idleInterval), tostring(db.searchGroup), self.watchOn and "on" or "off",
		db.pace and "on" or "off", db.keyList and "on" or "off",
		tostring(self.env.gold()),
		table.concat(parts, ",")))
end

-- The user's own note in the log (/gb mark <text>, or the mark key). Control characters, quotes,
-- backslashes and the game's colour marks are taken out; cut at LIMITS.MARK_CHARS.
function Engine:Mark(text)
	text = (tostring(text or ""):gsub('[%c|"\\]', " ")):sub(1, LIM.MARK_CHARS)
	return self:Aside(self.env.now(), "mark", text)
end

-- One record for an ask that ended, kept in db.tries over reloads (newest LIMITS.TRY_RECORDS):
--   s      the session's start time        at     ms into the session when the ask ended
--   seen   units at or under the cap in the read the ask came from ("-" for a sized retry)
--   out    bought | failed | refused | dry-run | cancel | dropped | timeout | freed, with why
--   price-ms  from the ask to its price    end-ms  from the ask to its end
function Engine:Try(now, a, out, why)
	if not a or a.recorded then return end
	a.recorded = true
	local t = self.db.tries
	t[#t + 1] = string.format(
		"s=%s at=%d item=%d cap=%s seen=%s qty=%d planned=%d allow=%d unit=%s total=%s out=%s why=%s step=%s retry=%s price-ms=%s end-ms=%d"
			.. " read-ms=%s bait-ms=%s own-ms=%s",
		self.session, math.floor(now - self.log.t0 + 0.5), a.itemID, tostring(a.cap or "-"), tostring(a.seen or "-"),
		a.quantity, a.planned, a.allow, tostring(a.quoteUnit or "-"), tostring(a.quoteTotal or "-"), out, tostring(why or "-"),
		tostring(a.step or "-"), tostring(a.retry or 0), a.priceMs and tostring(math.floor(a.priceMs + 0.5)) or "-",
		math.floor(now - a.at + 0.5), a.readMs and tostring(math.floor(a.readMs + 0.5)) or "-",
		a.baitMs and tostring(math.floor(a.baitMs + 0.5)) or "-", a.ownMs and tostring(math.floor(a.ownMs + 0.5)) or "-")
	local extra = #t - LIM.TRY_RECORDS
	if extra > 0 then
		for i = 1, #t - extra do t[i] = t[i + extra] end
		for i = #t, #t - extra + 1, -1 do t[i] = nil end
	end
end

-- What the addon was waiting for when the game said something: the ask in flight, or the purchase
-- that ended within ERROR_AFTER_END before it. Returns the text to add and the ms, or "" and nil.
function Engine:BuyContext(now)
	local a, e = self.ask, self.lastEnd
	if a then
		return string.format(" item=%d qty=%d", a.itemID, a.quantity), now - (a.confirmAt or a.at)
	elseif e and now - e.at < W.ERROR_AFTER_END then
		return string.format(" after=%s item=%d qty=%d", e.ok and "bought" or "failed", e.itemID, e.quantity), now - e.at
	end
	return "", nil
end

-- Something the game told the client (an event Game.lua only listens to). Log only: it frees nothing,
-- ends nothing and starts nothing. buyOnly: logged only with an ask in flight or just after a
-- purchase ended (the game's red and yellow lines and its message pacing would flood the log otherwise).
function Engine:OnSignal(name, text, buyOnly)
	local now = self.env.now()
	local with, ms = self:BuyContext(now)
	if buyOnly and with == "" then return end
	return self:Aside(now, "signal", name .. ((text and text ~= "") and (" " .. text) or "") .. " phase=" .. self.phase .. with, ms)
end

function Engine:Note(now, kind, text, ms)
	self:FlushQuiet()
	local line = self.log:Add(now, kind, text, ms)
	self.lastResult = line
	return line
end

-- A press that sent nothing. The first of its kind is logged as before. The same kind again within
-- QUIET_PRESS_LINE of that line is only counted; the count goes out as one `presses more=N` line
-- (timed at the last of them) before the next log line of any kind, or when the time is up (Tick).
-- key: the result without its changing numbers. Returns the line, logged or not.
function Engine:Quiet(now, key, text)
	local q = self.quiet
	if q and q.key == key and now - q.at < W.QUIET_PRESS_LINE then
		q.n = q.n + 1
		q.last = now
		return "press " .. text
	end
	local line = self:Note(now, "press", text)
	self.quiet = { key = key, at = now, last = now, n = 0 }
	return line
end

function Engine:FlushQuiet()
	local q = self.quiet
	if not q then return end
	self.quiet = nil
	if q.n > 0 then
		self.log:Add(q.last, "presses", string.format("more=%d %s", q.n, q.key), q.last - q.at)
	end
end

function Engine:SetPhase(p, now)
	self.phase = p
	self.phaseAt = now
	self:Changed()
end

function Engine:FreeAll(why)
	local now = self.env.now()
	if self.phase == "quoted" then
		self.env.cancel()
		self:Note(now, "cancel", "why=" .. why)
	end
	self:Try(now, self.ask, "freed", why)
	self.ask = nil
	self.plan = nil
	self.step = 1
	self:SetPhase("ready", now)
end

function Engine:Busy()
	return BUSY[self.phase] == true
end

-- The plan for the selected item at the current step, from its last read.
function Engine:MakePlan(now, fresh)
	local id = self.selected
	local it = id and self:Item(id)
	local read = id and self.reads[id]
	if not it or not read then return nil, "no-read" end
	local rows, ghosts = self:Unghosted(id, read.rows, now, it.cap)
	local p, why = Order.Plan(rows, {
		cap = it.cap, orderPct = self.db.orderPct, min = it.min, funds = self.env.gold(),
	})
	if not p then
		self.plan = nil
		if why == "none-under-cap" and ghosts > 0 then why = "all-ghosts" end
		return nil, why
	end
	p.itemID, p.readAt, p.step, p.fresh, p.cap = id, read.at, self.step, fresh, it.cap
	p.rows, p.ghosts = rows, ghosts
	p.allow = Order.Allowance(rows, it.cap, p.quantity)
	self.plan = p
	return p
end

-- The cheapest unit price in rows after the cheapest `skip` units (gone or bought), or nil.
local function lowestAfter(rows, skip)
	for _, r in ipairs(Order.sortedRows(rows)) do
		if skip < r.quantity then return r.unitPrice end
		skip = skip - r.quantity
	end
end

-- The quick ask (REQ-61, 0.1.27.6; user 2026-12-11: "i just want the accurate buy orders out asap"). After a
-- purchase from a full read of the item went through, and while the item is still bait with no
-- cheaper price seen since that read, the next press asks at once from that same read, with no search: the
-- order % of the units it saw under the cap, less the units bought from it since. Only after a purchase
-- that went through: after a refused price or a failed purchase the next press searches (no retries). A bait price from a list search alone (the refresh
-- key, the background search) never starts one: that press searches first. The strict check in OnPrice keeps
-- every unit at or under the cap; a refused price clears the bait (see Refused).
function Engine:QuickPlan(now, id, it)
	local b, q = self.bait[id], self.quick[id]
	if not b or not q or q.readAt < b.at then return nil end -- no bait, no purchase from a read yet, or a cheaper price since
	local rows = q.rows
	local p = Order.Plan(rows, {
		cap = it.cap, orderPct = self.db.orderPct, min = it.min, funds = self.env.gold(),
		skip = q.bought,
	})
	if not p then return nil end
	p.itemID, p.readAt, p.step, p.fresh, p.cap = id, q.readAt, 1, true, it.cap
	-- the strict check's floor: the cheapest unit of the read still there after those bought
	p.rows, p.ghosts, p.quick, p.lowest = rows, 0, true, lowestAfter(rows, q.bought)
	p.allow = Order.Allowance(rows, it.cap, p.quantity)
	self.plan = p
	return p
end

-- Why the selected item's last read gives no order, for the panel (user, 2026-12-08: "show why
-- nothing is calculated"). Reads only; it changes nothing. Returns nil when an order can be made or
-- there is nothing to say yet, else a reason and its numbers:
--   "unchecked" | "no-cap" | "none-under-cap", lowest | "under-min", units, min | "all-ghosts", units
--   | "no-gold"
function Engine:NoOrder(now)
	local id = self.selected
	local it = id and self:Item(id)
	if not it then return nil end
	if not it.checked then return "unchecked" end
	if not it.cap then return "no-cap" end
	local read = self.reads[id]
	if not read then return nil end
	local rows, ghosts = self:Unghosted(id, read.rows, now, it.cap)
	local p, why = Order.Plan(rows, { cap = it.cap, orderPct = self.db.orderPct, min = it.min, funds = self.env.gold() })
	if p then return nil end
	if why == "none-under-cap" then
		if ghosts > 0 then return "all-ghosts", ghosts end
		local cheapest = Order.sortedRows(read.rows)[1]
		return why, cheapest and cheapest.unitPrice
	end
	if why == "under-min" then
		local units = 0
		for _, r in ipairs(rows) do
			if r.unitPrice <= it.cap then units = units + r.quantity end
		end
		return why, units, it.min or 1
	end
	return why
end

-- Press: the only way a purchase starts. Call it only from the user's click or wheel handler.
function Engine:Press()
	local now = self.env.now()
	self.lastInputAt = now -- input for the watch's stop, buy mode on or off (user, 2026-12-08)
	if not self.buyMode then
		return self:Quiet(now, "result=buy-mode-off", "result=buy-mode-off")
	end
	local sinceLast = now - self.lastPressAt
	self.lastPressAt = now
	if self:Busy() then
		return self:Quiet(now, "result=dropped-waiting phase=" .. self.phase, "result=dropped-waiting phase=" .. self.phase)
	end
	if not self.env.ahOpen() then
		return self:Note(now, "press", "result=ah-closed")
	end
	if self.phase == "quoted" then
		return self:Confirm(now)
	end
	if now < self.notBefore then
		return self:Quiet(now, "result=too-soon", "result=too-soon wait=" .. math.floor(self.notBefore - now))
	end
	if self.holdUntilReady then
		if not self.env.throttleReady() then
			return self:Quiet(now, "result=not-ready", "result=not-ready")
		end
		self.holdUntilReady = false
	end
	local id = self.selected
	local it = id and self:Item(id)
	if not it then
		return self:Note(now, "press", "result=no-item")
	end
	local plan = self.plan
	if not (plan and plan.itemID == id and (plan.fresh or plan.dropped)) and it.checked and it.cap then
		plan = self:QuickPlan(now, id, it) or plan -- a follow-up on the same bait: no search (REQ-61)
	end
	if plan and plan.itemID == id and plan.dropped then
		-- after a dropped ask: same ask from the same read only if that read is young enough
		plan.fresh = (now - plan.readAt) < W.DROP_REUSE_READ
		plan.dropped = nil
	end
	if plan and plan.itemID == id and plan.fresh and it.checked and it.cap and plan.cap == it.cap then
		if now < self.askNotBefore then
			return self:Quiet(now, "result=too-soon-ask", "result=too-soon-ask wait=" .. math.floor(self.askNotBefore - now))
		end
		plan.fresh = false
		-- the allowance: Rule A from the read, never over the gold now (user, 2026-12-08)
		local allow = math.min(plan.allow or plan.total, self.env.gold())
		self.ask = {
			itemID = id, quantity = plan.quantity, planned = plan.total, allow = allow, cap = it.cap,
			readAt = plan.readAt, step = plan.step, confirmed = false, at = now, retry = plan.retry or 0,
			seen = plan.seen, -- for the try record only, as are the next three:
			readMs = now - plan.readAt,                              -- the age of the read asked from
			baitMs = self.bait[id] and (now - self.bait[id].since),  -- how long the item has been bait
			ownMs = self.lastEnd and self.lastEnd.ok and self.lastEnd.itemID == id and (now - self.lastEnd.at) or nil,
			                                                         -- since the addon's last purchase of it
			rows = plan.rows, -- what the plan was made from: the read without its ghosts
			quick = plan.quick, lowest = plan.lowest, -- a quick ask (REQ-61) and its read's lowest price under the cap
		}
		self:SetPhase("asking", now)
		self:Note(now, "ask", string.format("item=%d qty=%d planned=%d allow=%d step=%d", id, plan.quantity, plan.total,
			allow, plan.step) .. (plan.quick and string.format(" quick read-ms=%d", now - plan.readAt) or ""))
		self.env.start(id, plan.quantity)
		return "ask"
	end
	-- otherwise: read the locked item
	if not self.budget:Allows(now, "press") then
		return self:Note(now, "press", "result=budget searches=" .. self.budget:Count(now))
	end
	if not self.env.throttleReady() then
		return self:Quiet(now, "result=not-ready", "result=not-ready")
	end
	self:Spend(now, "press")
	self.readingID = id
	self:SetPhase("reading", now)
	self:Note(now, "read", "item=" .. id .. " since-press=" .. (sinceLast == math.huge and -1 or math.floor(sinceLast)))
	self.env.searchItem(id)
	return "read"
end

-- The watch's search: every listed item at once.
function Engine:SendList(now)
	local ids = self:SearchIDs()
	self.lastListAt = now
	self.listSentAt = now
	self:Spend(now, self:Pacing() and "pace" or "idle")
	self:Note(now, "idle-read", "items=" .. #ids)
	self.env.searchList(ids)
end

-- Counts a search; at ALERT_AT in the minute, tells the user once (at most once every ALERT_EVERY).
function Engine:Spend(now, kind)
	self.budget:Spend(now, kind)
	self.lastSearchAt = now
	local n = self.budget:Count(now)
	-- with the pace on the minute is full on purpose: no alert
	if not self:Pacing() and n >= LIM.ALERT_AT and (not self.alertAt or now - self.alertAt >= LIM.ALERT_EVERY) then
		self.alertAt = now
		self:Note(now, "alert", "searches=" .. n .. " limit=" .. LIM.SEARCHES_PER_MINUTE)
		if self.env.alert then self.env.alert(n) end
	end
end

-- Every condition the brief sets for a confirm. Returns true or false, reason.
function Engine:ConfirmGuard(total)
	local a = self.ask
	if not a then return false, "no-ask" end
	if a.confirmed then return false, "already-confirmed" end
	-- before the price: a quote for an item the user has switched away from is cancelled, never retried
	if self.selected ~= a.itemID then return false, "item-changed" end
	if total == nil or total > a.allow then return false, "over-allowance" end
	if not self.env.ahOpen() then return false, "ah-closed" end
	if not self.buyMode then return false, "buy-mode-off" end
	local it = self:Item(a.itemID)
	if not it or not it.checked then return false, "unchecked" end
	if not it.cap or it.cap ~= a.cap then return false, "cap-changed" end
	if self.dryRun then return false, "dry-run" end
	return true
end

function Engine:Confirm(now)
	local a = self.ask
	local ok, why = self:ConfirmGuard(a and a.quoteTotal)
	if not ok then
		if self.phase == "quoted" then
			self.env.cancel()
			self:Note(now, "cancel", "why=" .. why)
			self:Try(now, a, "cancel", why)
			self.ask = nil
			self.plan = nil
			self:SetPhase("ready", now)
		end
		return "no-confirm:" .. why
	end
	a.confirmed = true
	a.goldBefore = self.env.gold()
	a.confirmAt = now
	self:SetPhase("buying", now)
	self:Note(now, "confirm", string.format("item=%d qty=%d total=%d planned=%d allow=%d", a.itemID, a.quantity,
		a.quoteTotal, a.planned, a.allow))
	self.env.confirm(a.itemID, a.quantity)
	return "confirm"
end

-- Ghost listings (legacy gap #11, user 2026-12-08) ----------------------------------------------

-- The rows plans and allowances are made from: a read without its ghosts. Returns those rows and how
-- many ghost rows at or under the cap were left out.
function Engine:Unghosted(id, rows, now, cap)
	local marks = self.ghosts[id]
	if not marks or next(marks) == nil then return rows, 0 end
	local levels = Order.ByPrice(rows)
	local out, n = {}, 0
	for _, r in ipairs(rows) do
		local m = marks[r.unitPrice]
		if m and now < m.untilAt and levels[r.unitPrice] == m.quantity then
			if cap and r.unitPrice <= cap then n = n + 1 end
		else
			out[#out + 1] = r
		end
	end
	return out, n
end

-- A refused price that shows every unit the ask's rows held at or under the cap gone: the item's next
-- own read checks which of those rows it still shows unchanged (CheckGhosts). A price-unavailable has
-- no total, says nothing about which units are gone, and watches nothing.
function Engine:WatchGhosts(now, a)
	if not a.quoteTotal or not a.rows then return end
	local gone, seen = Order.Gone(a.rows, a.cap, a.quantity, a.quoteTotal)
	if seen == 0 or gone < seen then return end
	local watch, n = Order.ByPrice(a.rows, a.cap), 0
	for _ in pairs(watch) do n = n + 1 end
	self.ghostWatch[a.itemID] = watch
	self:Note(now, "ghost-watch", string.format("item=%d rows=%d", a.itemID, n))
end

-- A read the addon asked for. Marks whose row changed or is gone are dropped: that row is real again.
-- With a watch, the watched rows it still shows unchanged become ghosts for GHOST_HOLD.
function Engine:CheckGhosts(now, id, rows)
	local levels = Order.ByPrice(rows)
	local marks = self.ghosts[id]
	if marks then
		for price, m in pairs(marks) do
			local q = levels[price]
			if q ~= m.quantity then
				marks[price] = nil
				self:Note(now, "ghost-gone", string.format("item=%d price=%d why=%s", id, price, q and "changed" or "absent"))
			end
		end
	end
	local watch = self.ghostWatch[id]
	if not watch then return end
	self.ghostWatch[id] = nil
	local found = {}
	for price, q in pairs(watch) do
		if levels[price] == q then found[#found + 1] = price end
	end
	if #found == 0 then
		self:Note(now, "ghost-none", "item=" .. id)
		return
	end
	table.sort(found)
	marks = self.ghosts[id] or {}
	self.ghosts[id] = marks
	local parts = {}
	for i, price in ipairs(found) do
		marks[price] = { quantity = watch[price], untilAt = now + W.GHOST_HOLD }
		parts[i] = price .. ":" .. watch[price]
	end
	self:Note(now, "ghost", string.format("item=%d rows=%s hold=%d", id, table.concat(parts, " "), W.GHOST_HOLD))
end

-- An item's ghosts for the preview: { [unitPrice] = quantity }, or nil. Marks past GHOST_HOLD go at
-- the next Tick (every frame).
function Engine:Ghosts(id)
	local marks = self.ghosts[id]
	if not marks or next(marks) == nil then return nil end
	local out = {}
	for price, m in pairs(marks) do out[price] = m.quantity end
	return out
end

-- Marks older than GHOST_HOLD go (Tick).
function Engine:PruneGhosts(now)
	for id, marks in pairs(self.ghosts) do
		for price, m in pairs(marks) do
			if now >= m.untilAt then
				marks[price] = nil
				self:Note(now, "ghost-gone", string.format("item=%d price=%d why=expired", id, price))
			end
		end
		if next(marks) == nil then self.ghosts[id] = nil end
	end
end

-- Game answers -----------------------------------------------------------------------------------

-- rows for one item, from the item search (a press read) or any later update of it.
function Engine:OnItemRows(id, rows)
	local now = self.env.now()
	self.reads[id] = { rows = rows, at = now }
	if self.phase == "reading" and id == self.readingID then
		self:CheckGhosts(now, id, rows) -- only reads the addon asked for
	end
	local sorted = Order.sortedRows(rows)
	local cheapest = sorted[1]
	self:SeeLowest(now, id, cheapest and cheapest.unitPrice)
	if cheapest then
		local listed = 0
		for _, r in ipairs(sorted) do listed = listed + r.quantity end
		local e = self:SeeDrop(now, id, cheapest.unitPrice, listed)
		if e then self:DropAlerts(now, { [e.kind] = { e } }) end
	end
	-- the next price up, from the rows themselves: the first one above the cap
	local it = self:Item(id)
	if it and it.cap then
		for _, r in ipairs(sorted) do
			if r.unitPrice > it.cap then
				self.pile[id] = r.unitPrice
				break
			end
		end
	end
	if self.phase == "reading" and id == self.readingID and id ~= self.selected then
		-- the user switched items while this read was in flight: its rows are kept, the button is
		-- free, and nothing is planned; the next press reads the selected item
		local ms = now - self.phaseAt
		self.readingID = nil
		self:SetPhase("ready", now)
		self:Note(now, "read-result", string.format("item=%d rows=%d order=none why=item-changed", id, #rows), ms)
		self:NewUnits(id, rows) -- the item's last own read, for when the user comes back to it; no click
	elseif self.phase == "reading" and id == self.selected then
		local ms = now - self.phaseAt
		self.readingID = nil
		self.step = 1
		local plan, why = self:MakePlan(now, true)
		self:SetPhase("ready", now)
		local lowest = rows[1] and Order.sortedRows(rows)[1]
		local head = string.format("item=%d rows=%d lowest=%s", id, #rows, lowest and lowest.unitPrice or "-")
		if plan then
			self:Note(now, "read-result", head .. string.format(" order=%d planned=%d seen=%d", plan.quantity, plan.total, plan.seen)
				.. (plan.ghosts > 0 and (" ghosts=" .. plan.ghosts) or ""), ms)
		else
			self:Note(now, "read-result", head .. " order=none why=" .. why, ms)
		end
		self:Levels(now, id, rows)
		local n = self:NewUnits(id, rows)
		if n > 0 then
			self:Note(now, "new-units", string.format("item=%d n=%d", id, n))
			-- a drop alert for this same read already made its sound
			if self.db.click ~= false and self.soundAt ~= now and self.env.newUnits then
				self.env.newUnits(id, n)
			end
		end
	else
		-- rows the addon did not ask for. While this item's price or purchase is awaited they show what
		-- the game saw meanwhile: logged, nothing else.
		local a = self.ask
		if a and a.itemID == id and (self.phase == "asking" or self.phase == "buying" or self.phase == "settling") then
			local it = self:Item(id)
			local under = 0
			if it and it.cap then
				for _, r in ipairs(rows) do
					if r.unitPrice <= it.cap then under = under + r.quantity end
				end
			end
			self:Note(now, "rows-during", string.format("item=%d phase=%s rows=%d lowest=%s under-cap=%d", id, self.phase, #rows,
				cheapest and cheapest.unitPrice or "-", under), now - a.at)
			self:Levels(now, id, rows)
		end
		self:Changed()
	end
end

-- New units (user, 2026-12-08): units at or under the item's cap in these rows (its own read) that its
-- last own read did not show, counted per price. Keeps these rows for the next read. Only a checked
-- item with a cap counts; an item's first read since the auction house opened counts none. Compared
-- with the last read's quantities, so a cap raised over units already seen adds none.
function Engine:NewUnits(id, rows)
	local levels = Order.ByPrice(rows)
	local before = self.units[id]
	self.units[id] = levels
	local it = self:Item(id)
	if not before or not it or not it.checked or not it.cap then return 0 end
	local n = 0
	for price, q in pairs(levels) do
		local was = before[price] or 0
		if price <= it.cap and q > was then n = n + q - was end
	end
	return n
end

-- Units the addon bought are no longer in the item's last read: taken from its cheapest prices, so
-- units posted after at those prices count as new.
function Engine:TakeBought(id, quantity)
	local levels = self.units[id]
	if not levels then return end
	local prices = {}
	for price in pairs(levels) do prices[#prices + 1] = price end
	table.sort(prices)
	for _, price in ipairs(prices) do
		if quantity <= 0 then break end
		local take = math.min(levels[price], quantity)
		levels[price] = levels[price] - take
		quantity = quantity - take
	end
end

-- results: { [itemID] = { price, quantity } }: the listed items in an update of the game's list of
-- lowest prices (the browse list). The answer to the addon's own list search, within LIST_NO_ANSWER,
-- covers every listed item: one it does not show has none listed. Any other update changes only the
-- items it shows: the game refreshing its list during the addon's own read (side-result), or someone
-- else's search, such as the user's own in the auction window (other-result), which with buy mode off
-- makes the watch wait OTHER_USE_HOLD.
-- The search menu (REQ-63): what the list search covers besides the user's own list. Saved; logged.
function Engine:SetSearchGroup(key)
	if not ns.Group(key) then return false end
	self.db.searchGroup = key
	self:Aside(self.env.now(), "search-group", key)
	self:Changed()
	return true
end

-- The items a list search asks for: the user's list, then the chosen group's items not on it.
function Engine:SearchIDs()
	local ids, have = {}, {}
	for _, it in ipairs(self.db.items) do
		if not have[it.id] then ids[#ids + 1] = it.id; have[it.id] = true end
	end
	for _, id in ipairs(self:GroupIDs(self.db.searchGroup)) do
		if not have[id] then ids[#ids + 1] = id; have[id] = true end
	end
	return ids
end

-- A group's items: its fixed list, or for "other" the prospects in it.
function Engine:GroupIDs(key)
	if key == "other" then
		local ids = {}
		for id, p in pairs(self.db.prospects) do
			if p.group == "other" then ids[#ids + 1] = id end
		end
		table.sort(ids)
		return ids
	end
	local g = ns.Group(key)
	return g and g.ids or {}
end

-- True when the list search covers this item (its answer is read for it).
function Engine:Searched(id)
	if self:Item(id) then return true end
	for _, x in ipairs(self:GroupIDs(self.db.searchGroup)) do if x == id then return true end end
	return false
end

-- Drops (REQ-63/64, 0.1.27.7; user 2026-12-11). Every lowest price seen feeds the item's steady price; a
-- price that resells 1c under it for at least DROP_PROFIT_PCT after the cut is a drop. What a drop does:
--   checked on the list, at or under its cap: "bait", an alert with the bait sound
--   checked on the list, over its cap or with none: "cap-low", an alert with its own sound
--   anything else with more than PROSPECT_MIN_LISTED listed: "prospect", saved for the prospects window, silent
--   anything else: "thin", logged only
-- An item alerts at most every DROP_REALERT, and again every DROP_REALERT while its drop lasts. Buying, caps
-- and the "next" key do not use drops: they still use the cap (bait, SeeLowest). Returns the alert, or nil.
function Engine:SeeDrop(now, id, price, listed)
	if not price then return nil end
	self.drops:Add(id, now, price)
	local steady = self.drops:Steady(id, now)
	local st = self.dropState[id]
	if not steady or not ns.Drops.IsDrop(price, steady) then
		if st then
			self.dropState[id] = nil
			self:Note(now, "drop-gone", string.format("item=%d price=%d steady=%s", id, price, tostring(steady)))
			self:Changed()
		end
		return nil
	end
	local profit = ns.Drops.ProfitPct(price, steady)
	if st then -- the drop goes on: what the rows show is kept up to date, the alert waits for its 10 s
		st.seenAt, st.price, st.steady, st.profit = now, price, steady, profit
		if now - st.at < LIM.DROP_REALERT then return nil end
	end
	local it = self:Item(id)
	local p = self.db.prospects[id]
	local kind
	if it and it.checked then
		kind = (it.cap and price <= it.cap) and "bait" or "cap-low"
	elseif p and p.ticked then
		kind = "cap-low" -- a ticked prospect (REQ-65): it has no cap, so the cap-too-low / no-cap sound
	elseif self.db.prospectIgnore[id] then
		kind = "ignored"
	elseif p or (listed or 0) > LIM.PROSPECT_MIN_LISTED then
		kind = "prospect"
	else
		kind = "thin"
	end
	-- seenAt: the last answer that showed the drop; rows flash while it is recent (Dropping)
	self.dropState[id] = { at = now, seenAt = now, kind = kind, price = price, steady = steady, profit = profit }
	self.lastDrop[id] = { price = price, profit = profit, at = now }
	self.alertSeq = self.alertSeq + 1
	self:Note(now, "drop", string.format("item=%d price=%d steady=%d profit=%d listed=%s cap=%s kind=%s", id, price,
		steady, profit, tostring(listed or "-"), tostring(it and it.cap or "-"), kind))
	if kind == "prospect" and not p then -- found by a drop: added to the window, unticked
		p = { group = ns.GroupOf(id), ticked = false, seen = 0 }
		self.db.prospects[id] = p
		self:Aside(now, "prospect-add", string.format("item=%d group=%s", id, p.group))
	end
	if p and kind ~= "ignored" then -- its last drop, for the window
		p.price, p.steady, p.profit, p.listed = price, steady, profit, listed
		p.seen = p.seen + 1
		p.last = self.env.epoch and self.env.epoch() or 0
	end
	self:Changed()
	if kind ~= "bait" and kind ~= "cap-low" then return nil end
	return { kind = kind, itemID = id, price = price, steady = steady, profit = profit, cap = it and it.cap or nil }
end

-- The item's drop under way, while an answer within DROP_STALE showed it: { price, steady, profit, kind }, or
-- nil. Its rows flash meanwhile, ticked or not (REQ-65, user 2026-12-11 Q4).
function Engine:Dropping(id, now)
	local st = self.dropState[id]
	if st and now - st.seenAt <= LIM.DROP_STALE then return st end
	return nil
end

-- The list in the order the panel shows it (REQ-66, user 2026-12-11: "recent baits need to go to the top"):
-- the items with a bait or a drop under way first, newest alert first, then the rest in the user's order.
function Engine:Shown(now)
	local hot, rest = {}, {}
	for i, it in ipairs(self.db.items) do
		local b, d = self.bait[it.id], self:Dropping(it.id, now)
		local at = math.max(b and b.at or -math.huge, d and d.at or -math.huge)
		if at > -math.huge then hot[#hot + 1] = { it = it, at = at, i = i } else rest[#rest + 1] = it end
	end
	table.sort(hot, function(a, b)
		if a.at ~= b.at then return a.at > b.at end
		return a.i < b.i
	end)
	local out = {}
	for _, h in ipairs(hot) do out[#out + 1] = h.it end
	for _, it in ipairs(rest) do out[#out + 1] = it end
	return out
end

-- The checked-item key (REQ-66, user 2026-12-11: "I need a key to rotate through checked items"): the next
-- checked item in the panel's order, cap or not, wrapping round. After a new alert the next press starts at
-- the top, where the alert is. Sends nothing to the game.
function Engine:RotateChecked()
	local now = self.env.now()
	self.lastInputAt = now
	local shown = self:Shown(now)
	local n, at = #shown, 0
	local seq = self.alertSeq .. ":" .. self.baitSeq
	if seq == self.checkedSeq then
		for i, it in ipairs(shown) do
			if it.id == self.selected then at = i end
		end
	end
	self.checkedSeq = seq
	for k = 1, n do
		local i = (at - 1 + k) % n + 1
		local it = shown[i]
		if it.checked and (it.id ~= self.selected or at == 0) then
			self:SwitchTo(it.id)
			self:Note(now, "rotate", string.format("item=%d pos=%d/%d dir=checked", it.id, i, n))
			return it.id
		end
	end
	self:Note(now, "rotate", "result=none dir=checked")
	self:Changed()
	return nil
end

-- The list column's price (REQ-66): the price of the item's last drop alert, with its profit after the cut,
-- and whether the drop is under way. Else its last cap bait (profit against the pile). nil before either.
function Engine:LastAlert(id, now)
	local d = self:Dropping(id, now)
	if d then return d.price, d.profit, true end
	local ld, lb = self.lastDrop[id], self.lastBait[id]
	if lb and (not ld or lb.at > ld.at) then
		return lb.price, Order.ProfitPct(lb.price, self.pile[id]), self.bait[id] ~= nil
	end
	if ld then return ld.price, ld.profit, false end
	return nil
end

-- Prospects (REQ-65) ------------------------------------------------------------------------------

-- Tick: the prospect's drops sound (as a checked item with no cap). Logged.
function Engine:SetProspectTicked(id, on)
	local p = self.db.prospects[id]
	if not p then return end
	p.ticked = on and true or false
	self:Aside(self.env.now(), "prospect-tick", string.format("item=%d %s", id, p.ticked and "on" or "off"))
	self:Changed()
end

-- Remove: gone from the window and ignored until the ignore list is cleared.
function Engine:RemoveProspect(id)
	if not self.db.prospects[id] then return end
	self.db.prospects[id] = nil
	self.db.prospectIgnore[id] = true
	self:Aside(self.env.now(), "prospect-remove", "item=" .. id)
	self:Changed()
end

-- Move to the user's list, unchecked and with no cap; gone from the window (not ignored). max: how many items
-- the list holds. Returns true, or false and why ("full").
function Engine:MoveProspect(id, max)
	if not self.db.prospects[id] then return false, "none" end
	if not self:Item(id) then
		if max and #self.db.items >= max then return false, "full" end
		self:AddItem(id)
		self:Item(id).checked = false
	end
	self.db.prospects[id] = nil
	self:Aside(self.env.now(), "prospect-move", "item=" .. id)
	self:Changed()
	return true
end

-- Clear the ignore list. Returns how many were on it.
function Engine:ClearProspectIgnores()
	local n = 0
	for _ in pairs(self.db.prospectIgnore) do n = n + 1 end
	self.db.prospectIgnore = {}
	self:Aside(self.env.now(), "prospect-clear-ignores", "n=" .. n)
	self:Changed()
	return n
end

-- The window's rows for a group filter ("all" or a group key): { id, p, live, steady, drop } sorted by the
-- drop under way's profit, then the last drop's, then item id.
function Engine:ProspectRows(filter, now)
	local rows = {}
	for id, p in pairs(self.db.prospects) do
		if filter == "all" or p.group == filter then
			local low = self.lowest[id]
			rows[#rows + 1] = { id = id, p = p, live = low and low.price, steady = self.drops:Steady(id, now), drop = self:Dropping(id, now) }
		end
	end
	table.sort(rows, function(a, b)
		local pa, pb = a.drop and a.drop.profit or -math.huge, b.drop and b.drop.profit or -math.huge
		if pa ~= pb then return pa > pb end
		local la, lb = a.p.profit or -math.huge, b.p.profit or -math.huge
		if la ~= lb then return la > lb end
		return a.id < b.id
	end)
	return rows
end

-- How many prospects have a drop under way (the panel's Prospects button).
function Engine:ProspectCount(now)
	local n = 0
	for id in pairs(self.db.prospects) do
		if self:Dropping(id, now) then n = n + 1 end
	end
	return n
end

-- One alert per kind for the drops found in one answer: the bait sound, or the cap-too-low sound.
function Engine:DropAlerts(now, alerts)
	for _, kind in ipairs({ "bait", "cap-low" }) do
		local list = alerts[kind]
		if list and #list > 0 then
			self.soundAt = now
			if self.env.dropAlert then self.env.dropAlert(kind, list) end
		end
	end
end

function Engine:OnSummary(results)
	local now = self.env.now()
	local own = self.listSentAt ~= nil and now - self.listSentAt < W.LIST_NO_ANSWER
	if own then self.listSentAt = nil end
	local parts = {}
	for id, r in pairs(results) do
		self.lowest[id] = { price = r.price, quantity = r.quantity, at = now }
		parts[#parts + 1] = id .. ":" .. tostring(r.price) .. (r.quantity and (":" .. r.quantity) or "")
	end
	table.sort(parts)
	local text = #parts > 0 and table.concat(parts, " ") or "none"
	if not own then
		local side = self.phase == "reading"
		if not side then self:OnOtherUse() end
		if #parts == 0 then return end
		self:Note(now, side and "side-result" or "other-result", text)
	else
		self:Note(now, "idle-result", text)
	end
	for _, it in ipairs(self.db.items) do
		local r = results[it.id]
		if r or own then self:SeeLowest(now, it.id, r and r.price) end
	end
	local ids = {}
	for id in pairs(results) do ids[#ids + 1] = id end
	table.sort(ids)
	local alerts = {}
	for _, id in ipairs(ids) do
		local e = self:SeeDrop(now, id, results[id].price, results[id].quantity)
		if e then
			alerts[e.kind] = alerts[e.kind] or {}
			table.insert(alerts[e.kind], e)
		end
	end
	self:DropAlerts(now, alerts)
	self:Changed()
end

-- Someone else used the auction house (an update of the list the addon did not ask for): with buy
-- mode off the watch waits OTHER_USE_HOLD, so the user's own search is not replaced at once.
function Engine:OnOtherUse()
	self.otherUseUntil = self.env.now() + W.OTHER_USE_HOLD
end

-- After a refused price: plan what is left from the refused price itself, with no read, if the read
-- is young and the retries from it are not used up. The next press asks it; the confirm guard still
-- checks its price against this new plan.
-- The rows it is sized from: the ask's own. When the game sent rows for the item while the price was
-- awaited, those newer rows instead, without their ghosts (user, 2026-12-08: the retry used to give up
-- then as read-old, 10 times in the day's live runs, with reads about 0.7 s old). The old addon retries
-- there too.

function Engine:Refused(now, why, ms)
	local a = self.ask
	self:Note(now, "refused", string.format("item=%d qty=%d why=%s", a.itemID, a.quantity, why), ms)
	self:Try(now, a, "refused", why)
	self.ask = nil
	self.askNotBefore = now + W.ASK_AFTER_REFUSED
	-- no retries (0.1.27.6): nothing is resized or stepped down; the next press searches
	self.quick[a.itemID] = nil
	self.step = 1
	self.plan = nil
	if a.quick and why == "over-cap-unit" then
		-- a quick ask whose price could hold a unit over the cap: its bait price and alert are cleared (REQ-61)
		if self.bait[a.itemID] then
			self.bait[a.itemID] = nil
			self:Note(now, "bait-gone", "item=" .. a.itemID .. " why=quick-" .. why)
		end
	else
		self:WatchGhosts(now, a)
	end
	self:SetPhase("ready", now)
	self:Changed()
end

function Engine:OnPrice(unitPrice, totalPrice)
	local now = self.env.now()
	local a = self.ask
	if self.phase ~= "asking" or not a then
		self:Note(now, "price-unasked", "unit=" .. tostring(unitPrice) .. " total=" .. tostring(totalPrice))
		return
	end
	local ms = now - a.at
	a.quoteTotal = totalPrice
	a.quoteUnit, a.priceMs = unitPrice, ms
	-- the strict check for a quick ask (REQ-61): no unit in it can cost more than the cap. Every unit costs at
	-- least the read's cheapest unit left after those bought from it (a.lowest), so the dearest costs at most
	-- total - (n - 1) x lowest. Units listed cheaper after the read would lower that floor: not covered.
	local dearest = a.quick and totalPrice and (totalPrice - (a.quantity - 1) * a.lowest) or nil
	self:Note(now, "price", string.format("item=%d qty=%d unit=%s total=%s planned=%d allow=%d", a.itemID, a.quantity,
		tostring(unitPrice), tostring(totalPrice), a.planned, a.allow)
		.. (dearest and string.format(" dearest=%d cap=%d", dearest, a.cap) or ""), ms)
	local ok, why = self:ConfirmGuard(totalPrice)
	if ok and dearest and dearest > a.cap then ok, why = false, "over-cap-unit" end
	if ok then
		if self.db.confirmMode == "press" then
			self:SetPhase("quoted", now)
			return
		end
		self:Confirm(now)
		return
	end
	if why == "dry-run" then
		self.env.cancel()
		self:Note(now, "dry-run", "would-confirm=yes cancelled")
		self:Try(now, a, "dry-run")
		self.ask = nil
		self.plan = nil
		self:SetPhase("ready", now)
		return
	end
	if why == "over-allowance" or why == "over-cap-unit" then
		self:Refused(now, why)
		return
	end
	-- a guard other than the price failed: cancel the quote and read again on the next press
	self.env.cancel()
	self:Note(now, "cancel", "why=" .. why)
	self:Try(now, a, "cancel", why)
	self.ask = nil
	self.plan = nil
	self:SetPhase("ready", now)
end

function Engine:OnPriceUnavailable()
	local now = self.env.now()
	if self.phase ~= "asking" or not self.ask then
		self:Note(now, "unavailable-unasked")
		return
	end
	self:Refused(now, "price-unavailable", now - self.ask.at)
end

function Engine:PurchaseEnded(now, ok, how)
	local a = self.ask
	self:Note(now, ok and "bought" or "failed",
		string.format("item=%d qty=%d how=%s", a.itemID, a.quantity, how), a.confirmAt and (now - a.confirmAt) or nil)
	self:Try(now, a, ok and "bought" or "failed", how)
	self.ask = nil
	self.lastEnd = { at = now, itemID = a.itemID, quantity = a.quantity, ok = ok }
	self.notBefore = now + W.AFTER_PURCHASE_END
	-- the quick ask (REQ-61): what the next press on this item may ask from the same read, while its bait lasts
	-- the quick ask (REQ-61): after a purchase that went through, what the next press on this item may ask
	-- from the same read while its bait lasts. After a failed one, nothing: the next press searches.
	local q = self.quick[a.itemID]
	if ok and a.readAt and a.rows then
		self.quick[a.itemID] = {
			readAt = a.readAt,
			rows = a.rows, -- that read without its ghosts: rows the game sends during a buy replace reads[], not these
			bought = ((q and q.readAt == a.readAt) and q.bought or 0) + a.quantity,
		}
	else
		self.quick[a.itemID] = nil
	end
	self.step = 1
	self.plan = nil
	if ok then
		self.askNotBefore = now + W.ASK_AFTER_BOUGHT
		self:TakeBought(a.itemID, a.quantity)
	end
	self:SetPhase("ready", now)
end

function Engine:OnPurchaseResult(ok)
	local now = self.env.now()
	if (self.phase ~= "buying" and self.phase ~= "settling") or not self.ask then
		self:Note(now, ok and "bought-late" or "failed-late")
		return
	end
	self:PurchaseEnded(now, ok, "event")
end

-- The game's auction house error (AUCTION_HOUSE_SHOW_ERROR): logged with what the addon was waiting
-- for, or the purchase that ended within ERROR_AFTER_END before it. Log only: it frees nothing, ends
-- nothing and starts nothing. code: the game's number; name: its name for it, when the game has one.
function Engine:OnAuctionError(code, name)
	local now = self.env.now()
	local with, ms = self:BuyContext(now)
	self:Note(now, "ah-error", "code=" .. tostring(code) .. (name and (" name=" .. tostring(name)) or "") .. " phase="
		.. self.phase .. with, ms)
end

function Engine:OnMessageDropped()
	local now = self.env.now()
	local a = self.ask
	if self.phase == "asking" and a then
		self:Note(now, "drop", "of=ask item=" .. a.itemID, now - a.at)
		self:Try(now, a, "dropped")
		if self.plan then self.plan.dropped = true end
		self.ask = nil
		self.askNotBefore = now + W.ASK_AFTER_DROP
		if not self.env.throttleReady() then self.holdUntilReady = true end
		self:SetPhase("ready", now)
	elseif self.phase == "buying" and a and now - a.confirmAt <= W.DROP_IS_CONFIRM then
		self:Note(now, "drop", "of=confirm taken-as-sent", now - a.confirmAt)
		a.settleAt = now + W.DROP_CONFIRM_SETTLE
		self:SetPhase("settling", now)
	elseif self.phase == "reading" then
		self:Note(now, "drop", "of=read", now - self.phaseAt)
		if not self.env.throttleReady() then self.holdUntilReady = true end
		self:SetPhase("ready", now)
	else
		self:Note(now, "drop", "of=other phase=" .. self.phase)
		if not self.env.throttleReady() then self.holdUntilReady = true end
	end
end

function Engine:OnThrottleReady()
	if self.holdUntilReady then
		self.holdUntilReady = false
		self:Note(self.env.now(), "ready")
	end
end

-- Settles a purchase from the gold: it went through when the gold fell.
function Engine:SettleByGold(now, before)
	local after = self.env.gold()
	local bought = after < before
	self:Note(now, "gold-check", string.format("before=%d after=%d bought=%s", before, after, tostring(bought)))
	return bought
end

-- Timeouts and the idle refresh. Runs every frame, panel shown or not.
function Engine:Tick()
	local now = self.env.now()
	if self.goldCheck and now >= self.goldCheck.at then
		self:SettleByGold(now, self.goldCheck.before)
		self.goldCheck = nil
	end
	local a = self.ask
	if self.phase ~= "ready" and now - self.phaseAt >= W.LAST_GUARD then
		self:Note(now, "timeout", "last-guard phase=" .. self.phase, now - self.phaseAt)
		if self.phase == "quoted" then
			self.env.cancel()
		end
		self:Try(now, a, "timeout", "last-guard")
		self.ask = nil
		self.plan = nil
		self.step = 1
		self:SetPhase("ready", now)
	elseif self.phase == "reading" and now - self.phaseAt >= W.READ_NO_ANSWER then
		-- a read the game never answered (user, 2026-12-08): the button is free again; a late answer is
		-- still kept as the item's read, and the next press reads again
		self:Note(now, "timeout", "of=read item=" .. tostring(self.readingID), now - self.phaseAt)
		self.readingID = nil
		if not self.env.throttleReady() then self.holdUntilReady = true end
		self:SetPhase("ready", now)
	elseif self.phase == "asking" and a and now - a.at >= W.ASK_NO_PRICE then
		self:Note(now, "timeout", "of=ask item=" .. a.itemID, now - a.at)
		self:Try(now, a, "timeout", "ask")
		self.ask = nil
		self.plan = nil
		self:SetPhase("ready", now)
	elseif self.phase == "buying" and a and now - a.confirmAt >= W.CONFIRM_NO_ANSWER then
		self:Note(now, "timeout", "of=confirm item=" .. a.itemID, now - a.confirmAt)
		self.goldCheck = { at = now + W.GOLD_CHECK_AFTER, before = a.goldBefore }
		self:Try(now, a, "timeout", "confirm")
		self.ask = nil
		self.plan = nil
		self.step = 1
		self.notBefore = now + W.AFTER_PURCHASE_END
		self:SetPhase("ready", now)
	elseif self.phase == "settling" and a and now >= a.settleAt then
		local bought = self:SettleByGold(now, a.goldBefore)
		self:PurchaseEnded(now, bought, "gold")
	end
	if self.quiet and now - self.quiet.at >= W.QUIET_PRESS_LINE then self:FlushQuiet() end
	self:PruneGhosts(now)
	self:IdleRefresh(now)
end

-- The watch by itself: while the auction house is open, buy mode on or off (user, 2026-12-08), and
-- between the user's presses too (user, 2026-12-08: "every 1s is fine even when spamming"; it used
-- to stop for 3 s after a press, so nothing was watched while pressing). Only ever in "ready": never
-- with a read, an ask or a purchase unanswered. The budget keeps IDLE_RESERVE searches for presses.
--
-- Pace (user, 2026-12-08: "keeping a pace of 99 searches per minute always", on with buy mode, the
-- default; /gb pace off). With buy mode on the watch fills every turn the user's presses leave: one
-- search PACE_GAP after the last of any kind, up to the minute's limit. It adapts to the presses:
-- while the user is pressing (a press in the last PACE_PRESSING) the watch sends nothing, pace on or
-- off, and it goes on when the pressing stops (user, 2026-12-08: "if i am scrolling the background
-- searches stop. and resume when i stop scrolling"; in the 21:37 log the watch took the turn before
-- 62 Runecloth appeared, and the read came 0.7 s later). It stops with the watch (no input for the
-- typed minutes) and with buy mode. Nothing but searches is sent.
function Engine:Pacing()
	return self.buyMode and self.db.pace and true or false
end

function Engine:IdleRefresh(now)
	if not self.watchOn then return end -- the background search is switched off (REQ-59): only the refresh key searches the list
	if self.phase ~= "ready" or not self.env.ahOpen() then return end
	if now < (self.notBefore or 0) then return end
	if now - self.lastInputAt >= self.db.idleStopMin * 60000 then return end
	if self.buyMode and now - self.lastPressAt < W.PACE_PRESSING then return end
	if self:Pacing() then
		if now - self.lastSearchAt < W.PACE_GAP then return end
		if #self:SearchIDs() == 0 or not self.env.throttleReady() or not self.budget:Allows(now, "pace") then return end
		return self:SendList(now)
	end
	local interval = math.min(LIM.IDLE_INTERVAL_MAX, math.max(LIM.IDLE_INTERVAL_MIN, self.db.idleInterval)) * 1000
	if now - self.lastListAt < interval then return end
	if #self:SearchIDs() == 0 or not self.env.throttleReady() or not self.budget:Allows(now, "idle") then return end
	if not self.buyMode then
		local why = self:WatchWaits(now)
		if why ~= self.watchWait then
			self.watchWait = why
			self:Note(now, "watch", why and ("wait why=" .. why) or "go")
		end
		if why then return end
	end
	self:SendList(now)
end

-- With buy mode off the watch steps aside while the user uses the game's auction window: for
-- OTHER_USE_HOLD after a list update the addon did not ask for (so a search the user just made is not
-- replaced at once: the watch's answer fills the same list), and while the window shows anything but
-- its Buy-tab list (an item's listings, the Sell tab, the Auctions tab). Returns why, or nil.
function Engine:WatchWaits(now)
	if now < self.otherUseUntil then return "other-search" end
	if self.env.ahBusy and self.env.ahBusy() then return "window-in-use" end
	return nil
end

-- The user touched the panel (typing, wheel on a box): counts as input for the idle stop.
function Engine:Input()
	self.lastInputAt = self.env.now()
end

-- The auction house opened: counts as input for the watch's stop.
function Engine:OnAuctionHouseShown()
	local now = self.env.now()
	self.lastInputAt = now
	self:Note(now, "ah-open")
	self:Settings(now)
end

function Engine:OnBlocked(kind, func)
	local now = self.env.now()
	self:Note(now, "blocked", "kind=" .. kind .. " func=" .. tostring(func))
	self:SetBuyMode(false)
end

function Engine:OnAuctionHouseClosed()
	if self.buyMode then
		self:SetBuyMode(false)
	end
	-- the next open starts fresh: what is listed then is "first sight", not new bait
	self.bait, self.seen, self.quick = {}, {}, {}
	self.drops:Reset()
	self.dropState = {}
	self.ghosts, self.ghostWatch = {}, {}
	-- ... and a first read, with nothing to compare its units with
	self.units = {}
	self.listSentAt, self.otherUseUntil, self.watchWait = nil, -math.huge, nil
	self:Changed()
end
