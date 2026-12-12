-- The buy panel: its own small window beside the auction house. It never parents into, hooks,
-- covers or changes Blizzard's auction house frame; it only reads that frame's position once, to
-- place itself the first time. Boxes take the keyboard only while clicked; Enter or Escape gives it
-- back. A press never goes out while one of its boxes has the keyboard.
local _, ns = ...
local L, Money = ns.L, ns.Money

local Panel = {}
ns.Panel = Panel

local WIDTH = 750
local CAP_READOUT_WIDTH = 130
local DEFAULT_ROWS = 8
local visibleRows = DEFAULT_ROWS
local PREVIEW_ROWS = 6
local FONT = "GameFontHighlightSmall"

local engine, db, f
local dirty = true
local armedUntil = 0       -- ms: a shift-clicked item before this is added
local ARM_MS = 15000
local addMsg = nil         -- the last answer to an add
local listOffset = 0       -- the list's scroll: rows hidden above the first shown
local focusCount = 0 -- how many of the panel's boxes have the keyboard (0 or 1)

local function color(tex, r, g, b, a)
	tex:SetColorTexture(r, g, b, a or 1)
	return tex
end

local function text(parent, template, size)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or FONT)
	if size then
		local font, _, flags = fs:GetFont()
		fs:SetFont(font, size, flags)
	end
	return fs
end

local function boxHasKeyboard()
	return focusCount > 0
end

-- A plain single-line box. onCommit(text) runs on Enter; Escape reverts. Both give the keyboard back.
local function editBox(parent, width, onCommit, onWheel)
	local e = CreateFrame("EditBox", nil, parent)
	e:SetSize(width, 16)
	e:SetAutoFocus(false)
	e:SetFontObject(FONT)
	e:SetJustifyH("RIGHT")
	e:SetTextInsets(3, 3, 0, 0)
	color(e:CreateTexture(nil, "BACKGROUND"), 0, 0, 0, 1):SetAllPoints()
	local border = color(e:CreateTexture(nil, "BORDER"), 0.35, 0.35, 0.35, 1)
	border:SetPoint("TOPLEFT", -1, 1)
	border:SetPoint("BOTTOMRIGHT", 1, -1)
	e:SetScript("OnEnterPressed", function(self)
		onCommit(self:GetText())
		self:ClearFocus()
	end)
	e:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
	end)
	e:SetScript("OnEditFocusLost", function()
		focusCount = math.max(0, focusCount - 1)
		dirty = true
	end)
	e:SetScript("OnEditFocusGained", function()
		focusCount = focusCount + 1
		engine:Input()
	end)
	if onWheel then
		e:EnableMouseWheel(true)
		e:SetScript("OnMouseWheel", function(_, delta)
			if not e:HasFocus() then
				engine:Input()
				onWheel(delta)
			end
		end)
	end
	return e
end

local function toggle(parent, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(10, 14)
	local t = text(b)
	t:SetPoint("LEFT")
	b.text = t
	b:SetScript("OnClick", function()
		engine:Input()
		onClick()
	end)
	b:SetHighlightTexture("Interface\\Buttons\\UI-Listbox-Highlight", "ADD")
	return b
end

local function itemName(id)
	local name = C_Item.GetItemNameByID(id) -- may be nil until GET_ITEM_INFO_RECEIVED
	return name or ("item " .. id)
end

-- The one press: called only from the button's own click and wheel handlers.
local function press()
	if boxHasKeyboard() then
		engine:Note(engine.env.now(), "press", "result=box-has-keyboard")
		return
	end
	engine:Press()
end

local COIN_COUNT, COIN_DURATION = 14, 0.85

function Panel:CelebratePurchase(quantity, total, steady)
	if not f or not f:IsVisible() then return end
	local jackpot, saved = ns.ClassifyPayout(db.payout, quantity, total, steady)
	f.payout:Play(jackpot, saved)
end

function Panel:PlayPurchaseCoins()
	if not f or not f:IsVisible() then return end
	f.coinTime = 0
	for i, coin in ipairs(f.coins) do
		local spread = (i - 1) / (COIN_COUNT - 1) * 2 - 1
		coin.vx = spread * 170 + math.random(-12, 12)
		coin.vy = math.random(105, 180)
		coin:SetAlpha(1)
		coin:ClearAllPoints()
		coin:SetPoint("CENTER", f.button)
		coin:Show()
	end
end

local function updatePurchaseCoins(elapsed)
	if not f.coinTime then return end
	local t = f.coinTime + elapsed
	if t >= COIN_DURATION then
		f.coinTime = nil
		for _, coin in ipairs(f.coins) do coin:Hide() end
		return
	end
	f.coinTime = t
	for _, coin in ipairs(f.coins) do
		coin:ClearAllPoints()
		coin:SetPoint("CENTER", f.button, "CENTER", coin.vx * t, coin.vy * t - 260 * t * t)
		coin:SetAlpha(math.min(1, (COIN_DURATION - t) / 0.28))
	end
end

function Panel:Build(e, saved)
	engine, db = e, saved
	f = CreateFrame("Frame", "GobblinBuyPanel", UIParent)
	f:SetSize(WIDTH, 420)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:Hide()
	color(f:CreateTexture(nil, "BACKGROUND"), 0.04, 0.04, 0.05, 0.93):SetAllPoints()
	local edge = color(f:CreateTexture(nil, "BORDER"), 0.42, 0.35, 0.23, 1)
	edge:SetPoint("TOPLEFT", -2, 2)
	edge:SetPoint("BOTTOMRIGHT", 2, -2)
	edge:SetDrawLayer("BACKGROUND", -1)

	-- title bar: drag to move
	local bar = CreateFrame("Frame", nil, f)
	bar:SetPoint("TOPLEFT")
	bar:SetPoint("TOPRIGHT")
	bar:SetHeight(22)
	color(bar:CreateTexture(nil, "ARTWORK"), 0.2, 0.16, 0.1, 1):SetAllPoints()
	bar:EnableMouse(true)
	bar:RegisterForDrag("LeftButton")
	bar:SetScript("OnDragStart", function() f:StartMoving() end)
	bar:SetScript("OnDragStop", function()
		f:StopMovingOrSizing()
		db.pos = { x = f:GetLeft(), y = f:GetTop() }
	end)
	local title = text(bar, "GameFontNormal")
	title:SetPoint("LEFT", 8, 0)
	title:SetText(L.TITLE)
	local close = CreateFrame("Button", nil, bar, "UIPanelCloseButton")
	close:SetSize(22, 22)
	close:SetPoint("RIGHT", 2, 0)
	local hint = text(bar)
	hint:SetPoint("RIGHT", close, "LEFT", -2, 0)
	hint:SetTextColor(0.6, 0.6, 0.6)
	hint:SetText("Drag title to move, corner to resize")

	-- top left: item, button, cap, order %
	f.item = text(f, "GameFontNormalLarge")
	f.item:SetPoint("TOPLEFT", 8, -58)
	f.item:SetWidth(190)
	f.item:SetJustifyH("LEFT")
	f.item:SetWordWrap(false)

	local b = CreateFrame("Button", "GobblinBuyButton", f)
	b:SetSize(190, 56)
	b:SetPoint("TOPLEFT", 8, -80)
	b.bg = color(b:CreateTexture(nil, "BACKGROUND"), 0.6, 0.08, 0.08, 1)
	b.bg:SetAllPoints()
	color(b:CreateTexture(nil, "HIGHLIGHT"), 1, 1, 1, 0.12):SetAllPoints()
	b.label = text(b, "GameFontHighlightLarge", 18)
	b.label:SetPoint("CENTER", 0, 6)
	b.hint = text(b)
	b.hint:SetPoint("CENTER", 0, -14)
	b.hint:SetTextColor(1, 0.82, 0.82)
	b.hint:SetText(L.BUTTON_HINT)
	b:RegisterForClicks("LeftButtonDown")
	b:SetScript("OnClick", press)
	b:EnableMouseWheel(true)
	b:SetScript("OnMouseWheel", press)
	f.button = b
	local coinLayer = CreateFrame("Frame", nil, f)
	coinLayer:SetAllPoints(f)
	coinLayer:SetFrameLevel(b:GetFrameLevel() + 1)
	f.coins = {}
	for i = 1, COIN_COUNT do
		local coin = coinLayer:CreateTexture(nil, "OVERLAY")
		coin:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
		coin:SetSize(16, 16)
		coin:Hide()
		f.coins[i] = coin
	end

	local capFrame = CreateFrame("Frame", nil, f)
	capFrame:SetSize(CAP_READOUT_WIDTH, 38)
	capFrame:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -6)
	color(capFrame:CreateTexture(nil, "BACKGROUND"), 0, 0, 0, 1):SetAllPoints()
	f.steadyFill = color(capFrame:CreateTexture(nil, "ARTWORK"), 0.42, 0.27, 0.10, 0.8)
	f.steadyFill:SetPoint("TOPLEFT")
	f.steadyFill:SetPoint("BOTTOMLEFT")
	f.steadyFill:Hide()
	local capLabel = text(capFrame)
	f.capLabel = capLabel
	capLabel:SetPoint("TOPLEFT", 4, -2)
	capLabel:SetTextColor(0.65, 0.65, 0.65)
	capLabel:SetText("Effective cap")
	f.capBig = text(capFrame, "GameFontNormalLarge", 17)
	f.capBig:SetPoint("BOTTOMLEFT", 4, 3)

	local orderLabel = text(f)
	orderLabel:SetPoint("TOPLEFT", capFrame, "TOPRIGHT", 10, -2)
	orderLabel:SetTextColor(0.65, 0.65, 0.65)
	orderLabel:SetText(L.ORDER_LABEL)
	f.order = editBox(f, 46, function(t) engine:SetOrderPct(tonumber(t)) end,
		function(delta) engine:WheelOrderPct(delta, IsShiftKeyDown()) end)
	f.order:SetPoint("TOPLEFT", orderLabel, "BOTTOMLEFT", 0, -4)

	-- top right: preview of the selected item's listing
	local pv = CreateFrame("Frame", nil, f)
	pv:SetPoint("TOPLEFT", 206, -58)
	pv:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -58)
	pv:SetHeight(118)
	color(pv:CreateTexture(nil, "BACKGROUND"), 0.02, 0.02, 0.02, 1):SetAllPoints()
	local cols = { { L.COL_EACH, 4, 135, "LEFT" }, { L.COL_QTY, 146, 65 }, { L.COL_UNITS, 225, 92 }, { L.COL_COST, 328, 132 } }
	f.preview = {}
	for r = 0, PREVIEW_ROWS do
		local row = {}
		for c, col in ipairs(cols) do
			local fs = text(pv)
			fs:SetPoint("TOPLEFT", col[2], -3 - r * 16)
			fs:SetWidth(col[3])
			fs:SetJustifyH(col[4] or "RIGHT")
			if r == 0 then
				fs:SetText(col[1])
				fs:SetTextColor(0.6, 0.6, 0.6)
			end
			row[c] = fs
		end
		f.preview[r] = row
	end

	-- the checklist
	local listTop = -184
	local heads = { { "", 8 }, { L.LIST_ITEM, 26 }, { L.LIST_LOW, 160 }, { L.LIST_STEADY, 236 }, { "Discount", 396 }, { "Effective cap", 492 }, { L.LIST_MIN, 608 } }
	for _, h in ipairs(heads) do
		local fs = text(f)
		fs:SetPoint("TOPLEFT", h[2], listTop)
		fs:SetTextColor(0.6, 0.6, 0.6)
		fs:SetText(h[1])
	end
	-- scroll: the wheel over a row (not over its cap box, which steps the cap) or the arrows
	local function scrollList(delta)
		listOffset = listOffset - delta
		dirty = true
	end
	local function arrow(label, delta, x)
		local b = CreateFrame("Button", nil, f)
		b:SetSize(14, 14)
		b:SetPoint("TOPRIGHT", x - WIDTH, listTop + 2)
		local t = text(b)
		t:SetAllPoints()
		t:SetText(label)
		b:SetScript("OnClick", function() engine:Input(); scrollList(delta) end)
		return b
	end
	f.listUp = arrow("^", 1, WIDTH - 22)
	f.listDown = arrow("v", -1, WIDTH - 10)
	f.listRange = text(f)
	f.listRange:SetPoint("TOPRIGHT", f, "TOPRIGHT", -40, listTop)
	f.listRange:SetJustifyH("RIGHT")
	f.rows = {}
	for i = 1, ns.LIMITS.LIST_MAX do
		local y = listTop - 14 - (i - 1) * 20
		local row = CreateFrame("Button", nil, f)
		row:SetPoint("TOPLEFT", 4, y)
		row:SetPoint("TOPRIGHT", -4, y)
		row:SetHeight(20)
		row:RegisterForClicks("LeftButtonUp")
		row:SetScript("OnClick", function()
			engine:Input()
			engine:Select(row.id)
		end)
		row:EnableMouseWheel(true)
		row:SetScript("OnMouseWheel", function(_, delta) scrollList(delta) end)
		row.sel = color(row:CreateTexture(nil, "BACKGROUND"), 1, 0.82, 0, 0.12)
		row.sel:SetAllPoints()
		-- bait: a green bar that pulses behind the row while the item is at or under its cap
		row.baitBar = color(row:CreateTexture(nil, "BORDER"), 0.1, 1, 0.1, 1)
		row.baitBar:SetAllPoints()
		row.baitBar:Hide()
		row.baitPulse = row.baitBar:CreateAnimationGroup()
		row.baitPulse:SetLooping("BOUNCE")
		local fade = row.baitPulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(0.08)
		fade:SetToAlpha(0.4)
		fade:SetDuration(0.5)
		-- a drop under way (REQ-65): an orange bar that pulses behind the row, ticked or not
		row.dropBar = color(row:CreateTexture(nil, "BORDER"), 1, 0.65, 0.1, 1)
		row.dropBar:SetAllPoints()
		row.dropBar:Hide()
		row.dropPulse = row.dropBar:CreateAnimationGroup()
		row.dropPulse:SetLooping("BOUNCE")
		local dfade = row.dropPulse:CreateAnimation("Alpha")
		dfade:SetFromAlpha(0.08)
		dfade:SetToAlpha(0.45)
		dfade:SetDuration(0.4)
		row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
		row.check:SetSize(20, 20)
		row.check:SetPoint("LEFT", 0, 0)
		row.check:SetScript("OnClick", function(self)
			engine:Input()
			engine:SetChecked(row.id, self:GetChecked())
		end)
		row.name = text(row)
		row.name:SetPoint("LEFT", 22, 0)
		row.name:SetWidth(130)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.low = text(row)
		row.low:SetPoint("LEFT", 156, 0)
		row.low:SetWidth(78)
		row.low:SetWordWrap(false)
		row.low:SetJustifyH("LEFT")
		row.suggest = text(row)
		row.suggest:SetPoint("LEFT", 232, 0)
		row.suggest:SetWidth(74)
		row.suggest:SetJustifyH("LEFT")
		row.discount = text(row)
		row.discount:SetPoint("LEFT", 416, 0)
		row.discount:SetWidth(38)
		for _, step in ipairs({ { -1, 390, "<" }, { 1, 458, ">" } }) do
			local delta, x, label = step[1], step[2], step[3]
			local button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			button:SetSize(20, 18)
			button:SetPoint("LEFT", x, 0)
			button:SetText(label)
			button:SetScript("OnClick", function()
				engine:Input()
				engine:StepDiscount(row.id, delta)
			end)
		end
		row.effectiveCap = text(row)
		row.effectiveCap:SetPoint("LEFT", 488, 0)
		row.effectiveCap:SetWidth(106)
		row.effectiveCap:SetJustifyH("LEFT")
		row.min = editBox(row, 34, function(t) engine:SetMin(row.id, tonumber(t)) end)
		row.min:SetPoint("LEFT", 604, 0)
		row.remove = CreateFrame("Button", nil, row)
		row.remove:SetSize(16, 16)
		row.remove:SetPoint("LEFT", 645, 0)
		local x = text(row.remove)
		x:SetAllPoints()
		x:SetText("|cffcc3333x|r")
		row.remove:SetScript("OnClick", function()
			engine:Input()
			engine:RemoveItem(row.id)
		end)
		f.rows[i] = row
	end

	-- add an item: typed number or name, a shift-click while armed, or the item the auction house shows
	local footer = CreateFrame("Frame", nil, f)
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetHeight(90)
	local addLabel = text(f)
	addLabel:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -2)
	addLabel:SetText(L.ADD)
	f.add = editBox(f, WIDTH - 170, function(t)
		Panel:AddFromText(t)
		f.add:SetText("")
	end)
	f.add:SetPoint("TOPRIGHT", footer, "TOPRIGHT", -100, 0)
	f.add:SetJustifyH("LEFT")
	f.add:SetPoint("TOPLEFT", addLabel, "TOPRIGHT", 6, 2)
	-- clicking into the box arms it: a shift-clicked item in the next ARM_MS is added at once, even if
	-- Blizzard's link code has moved the keyboard to the auction house search box by then
	f.add:HookScript("OnEditFocusGained", function()
		armedUntil = engine.env.now() + ARM_MS
		dirty = true
	end)
	f.addAH = CreateFrame("Button", "GobblinBuyAddAHButton", f, "UIPanelButtonTemplate")
	f.addAH:SetSize(80, 20)
	f.addAH:SetPoint("LEFT", f.add, "RIGHT", 6, 0)
	f.addAH:SetText(L.ADD_AH)
	f.addAH:SetScript("OnClick", function()
		engine:Input()
		Panel:AddShownInAuctionHouse()
	end)
	f.addMsg = text(f)
	f.addMsg:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -18)
	f.addMsg:SetWidth(WIDTH - 16)
	f.addMsg:SetJustifyH("LEFT")
	f.addMsg:SetWordWrap(false)
	local function takeLink(link)
		local id = link and tonumber(link:match("item:(%d+)"))
		if not id or not f:IsShown() then return end
		if not (f.add:HasFocus() or engine.env.now() < armedUntil) then return end
		armedUntil = 0
		f.add:SetText("")
		f.add:ClearFocus()
		Panel:AddID(id)
	end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then
		hooksecurefunc(ChatFrameUtil, "InsertLink", takeLink)
	elseif ChatEdit_InsertLink then
		hooksecurefunc("ChatEdit_InsertLink", takeLink)
	end

	-- status line
	f.last = text(f)
	f.last:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -34)
	f.last:SetWidth(WIDTH - 16)
	f.last:SetJustifyH("LEFT")
	f.last:SetWordWrap(false)

	-- temporary switches
	f.swBuy = toggle(f, function() engine:SetBuyMode(not engine.buyMode) end)
	f.swDry = toggle(f, function() engine:SetDryRun(not engine.dryRun) end)
	f.swConfirm = toggle(f, function()
		engine:SetConfirmMode(engine.db.confirmMode == "self" and "press" or "self")
	end)
	-- the search menu (REQ-63, 0.1.27.7): what the list search covers besides the user's list. A click opens
	-- the list of groups under it; a click on one picks it and closes the list.
	f.swSearch = toggle(f, function() f.searchMenu:SetShown(not f.searchMenu:IsShown()) end)
	local menu = CreateFrame("Frame", nil, f)
	menu:SetFrameStrata("DIALOG")
	menu:SetPoint("TOPLEFT", f.swSearch, "BOTTOMLEFT", 0, -2)
	menu:SetSize(140, #ns.GROUPS * 16 + 4)
	local bg = menu:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.9)
	menu.options = {}
	for i, g in ipairs(ns.GROUPS) do
		local o = toggle(menu, function()
			engine:SetSearchGroup(g.key)
			menu:Hide()
		end)
		o:SetPoint("TOPLEFT", 4, -2 - (i - 1) * 16)
		o.key = g.key
		o.text:SetText(g.name)
		o:SetWidth(132)
		menu.options[i] = o
	end
	menu:Hide()
	f.searchMenu = menu
	-- the prospects window (REQ-65): how many prospects have a drop under way; a click opens or closes it
	f.swProspects = toggle(f, function() ns.Prospects:Toggle() end)
	-- the background search (REQ-59, 0.1.27.5): remembered over a reload since 0.1.27.7, every 1 s when on
	f.swWatch = toggle(f, function() engine:SetWatch(not engine.watchOn) end)
	-- the rotation keys, as bound in the game's Key Bindings menu (refreshed on UPDATE_BINDINGS)
	f.keys = text(f)
	f.keys:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -51)
	f.keys:SetWidth(WIDTH - 16)
	f.keys:SetJustifyH("LEFT")
	f.keys:SetWordWrap(false)
	self:KeysChanged()
	local baseHeight = -listTop + 20 + DEFAULT_ROWS * 20 + 90
	f.diagnostics = CreateFrame("Frame", nil, f)
	f.diagnostics:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -89)
	f.diagnostics:SetSize(WIDTH - 16, 50)
	f.diagnostics:Hide()
	f.status = text(f.diagnostics)
	f.status:SetPoint("TOPLEFT")
	f.rawEvent = text(f.diagnostics)
	f.rawEvent:SetPoint("TOPLEFT", f.status, "BOTTOMLEFT", 0, -5)
	f.rawEvent:SetWidth(WIDTH - 16)
	f.rawEvent:SetJustifyH("LEFT")
	f.rawEvent:SetWordWrap(true)
	f.diagnosticsToggle = toggle(f, function()
		local expanded = not f.diagnostics:IsShown()
		f.diagnostics:SetShown(expanded)
		f.diagnosticsToggle.text:SetText(expanded and "v Diagnostics" or "> Diagnostics")
		local extra = expanded and 50 or 0
		footer:SetHeight(90 + extra)
		f:SetHeight(f:GetHeight() + (expanded and 50 or -50))
		dirty = true
	end)
	f.diagnosticsToggle:SetPoint("TOPLEFT", footer, "TOPLEFT", 8, -70)
	f.diagnosticsToggle:SetWidth(100)
	f.diagnosticsToggle.text:SetText("> Diagnostics")
	local previous
	for _, control in ipairs({ f.swBuy, f.swDry, f.swConfirm, f.swWatch, f.swSearch, f.swProspects }) do
		if previous then control:SetPoint("LEFT", previous, "RIGHT", 4, 0)
		else control:SetPoint("TOPLEFT", 6, -25) end
		control:SetHeight(22)
		control.tint = color(control:CreateTexture(nil, "BACKGROUND"), .16, .16, .19)
		control.tint:SetAllPoints()
		control.text:ClearAllPoints()
		control.text:SetPoint("CENTER")
		previous = control
	end
	f:SetResizable(true)
	local minHeight = baseHeight - 4 * 20
	if f.SetResizeBounds then f:SetResizeBounds(WIDTH, minHeight)
	else f:SetMinResize(WIDTH, minHeight) end
	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(20, 20)
	grip:SetPoint("BOTTOMRIGHT")
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetScript("OnMouseDown", function(_, key)
		if key == "LeftButton" then f:StartSizing("BOTTOMRIGHT") end
	end)
	grip:SetScript("OnMouseUp", function()
		f:StopMovingOrSizing()
		db.panelWidth = f:GetWidth()
		db.panelHeight = f:GetHeight() - (f.diagnostics:IsShown() and 50 or 0)
		db.pos = { x = f:GetLeft(), y = f:GetTop() }
	end)
	local function layout(_, width, height)
		visibleRows = math.min(#f.rows, math.max(1, math.floor((height + listTop - 20 - footer:GetHeight()) / 20)))
		local previewScale = (width - 214) / 476
		for r = 0, PREVIEW_ROWS do
			for c, col in ipairs(cols) do
				local cell = f.preview[r][c]
				cell:SetPoint("TOPLEFT", col[2] * previewScale, -3 - r * 16)
				cell:SetWidth(col[3] * previewScale)
			end
		end
		f.last:SetWidth(width - 16)
		f.rawEvent:SetWidth(width - 16)
		dirty = true
	end
	f:SetScript("OnSizeChanged", layout)
	f:SetSize(math.max(WIDTH, tonumber(db.panelWidth) or WIDTH),
		math.max(minHeight, tonumber(db.panelHeight) or baseHeight))
	layout(f, f:GetWidth(), f:GetHeight())

	-- refresh on change, and four times a second for the search count and the waits
	f.payout = ns.NewPayout(f, bar, db, function() Panel:PlayPurchaseCoins() end,
		function() updatePurchaseCoins(COIN_DURATION) end)
	f:SetScript("OnHide", function() f.payout:Close() end)
	local since = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		updatePurchaseCoins(elapsed)
		f.payout:Update(elapsed)
		since = since + elapsed
		if dirty or since >= 0.25 then
			since = 0
			Panel:Refresh()
		end
	end)
	self:Place()
end

-- First time: beside the auction house window (its position is read, nothing else). After that, where the user left it.
function Panel:Place()
	f:ClearAllPoints()
	if db.pos then
		f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", db.pos.x, db.pos.y)
	elseif AuctionHouseFrame and AuctionHouseFrame:GetRight() then
		f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", AuctionHouseFrame:GetRight() + 8, AuctionHouseFrame:GetTop())
	else
		f:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
	end
end

function Panel:MarkDirty()
	dirty = true
end

function Panel:Open()
	if not db.pos then self:Place() end
	f:Show()
	dirty = true
end

function Panel:Close()
	f:Hide()
end

function Panel:Toggle()
	f:SetShown(not f:IsShown())
	dirty = true
end

local function setToggle(b, fmt, value)
	b.text:SetText(fmt:format(value))
	b:SetWidth(b.text:GetStringWidth() + 14)
end

local STATE = {
	ready = L.STATE_READY, reading = L.STATE_READING, asking = L.STATE_ASKING,
	buying = L.STATE_BUYING, settling = L.STATE_WAITING, quoted = L.STATE_QUOTED,
}

-- Adds one item by number; says what happened under the add box and in the log.
function Panel:AddID(id)
	local now = engine.env.now()
	local msg
	if engine:Item(id) then
		msg = L.ADD_ALREADY:format(itemName(id))
	elseif #engine.db.items >= ns.LIMITS.LIST_MAX then
		msg = L.LIST_FULL:format(ns.LIMITS.LIST_MAX)
	else
		engine:AddItem(id)
		msg = L.ADDED:format(itemName(id))
	end
	addMsg = msg
	engine:Note(now, "add", "item=" .. id .. " " .. msg)
	dirty = true
	return msg
end

-- Typed text: an item link, an item number, or an item name the client already knows.
function Panel:AddFromText(t)
	t = strtrim(t or "")
	if t == "" then return nil end
	local id = tonumber(t:match("item:(%d+)") or t:match("^(%d+)$"))
	if not id and C_Item and C_Item.GetItemInfoInstant then
		id = C_Item.GetItemInfoInstant(t)
	end
	if not id then
		addMsg = L.ADD_NOT_FOUND:format(t)
		engine:Note(engine.env.now(), "add", "not-found " .. addMsg)
		dirty = true
		return addMsg
	end
	return self:AddID(id)
end

-- The commodity Blizzard's auction house is showing (read only; nothing in its window is changed).
function Panel:AddShownInAuctionHouse()
	local ah = AuctionHouseFrame
	local buy = ah and ah.CommoditiesBuyFrame
	local id = buy and buy:IsShown() and buy.GetItemID and buy:GetItemID()
	if not id then
		local items = ah and ah.ItemBuyFrame
		addMsg = (items and items:IsShown()) and L.ADD_NOT_COMMODITY or L.ADD_AH_NONE
		dirty = true
		return addMsg
	end
	return self:AddID(id)
end

function Panel:Refresh()
	dirty = false
	local e = engine
	local items = e.db.items
	local now = e.env.now()
	local sel, selIndex = nil, 0
	if e.selected then sel, selIndex = e:Item(e.selected) end

	-- header and button
	if sel then
		f.item:SetText("|cff1eff00" .. itemName(sel.id) .. "|r  |cffaaaaaa" .. L.OF:format(selIndex, #items) .. "|r")
	else
		f.item:SetText("|cffaaaaaa" .. L.NO_ITEM .. "|r")
	end
	local state
	if not e.buyMode then
		state = L.STATE_OFF
	elseif e.phase == "ready" and (now < e.notBefore or now < e.askNotBefore or e.holdUntilReady) then
		state = L.STATE_WAITING
	else
		state = STATE[e.phase] or e.phase
	end
	f.button.label:SetText(state)
	if e.buyMode then f.button.bg:SetColorTexture(0.6, 0.08, 0.08, 1) else f.button.bg:SetColorTexture(0.25, 0.25, 0.25, 1) end

	local steady, remaining, sampledAt
	if sel then steady, remaining, sampledAt = e.drops:Steady(sel.id, now) end
	local effective = steady and e:EffectiveCap(sel, now, steady)
	local progress, caption = 0, "Effective cap"
	if remaining then
		progress = 1 - remaining / ns.LIMITS.STEADY_WARMUP
		caption = "Steady warmup"
	elseif sampledAt and e.watchOn then
		local interval = math.min(ns.LIMITS.IDLE_INTERVAL_MAX, math.max(ns.LIMITS.IDLE_INTERVAL_MIN, e.db.idleInterval))
		local age = math.max(0, now - sampledAt)
		progress = math.min(1, age / (interval * 1000))
		caption = progress < 1 and "Cap / Steady refresh" or ("Cap / Sample " .. math.floor(age / 1000) .. "s ago")
	end
	if progress > 0 then f.steadyFill:SetWidth(CAP_READOUT_WIDTH * progress) end
	f.steadyFill:SetShown(progress > 0)
	f.capLabel:SetText(caption)
	f.capBig:SetText(remaining and (math.ceil(remaining / 1000) .. "s") or (effective and Money.Format(effective) or "-"))
	if not f.order:HasFocus() then f.order:SetText(tostring(e.db.orderPct)) end

	-- preview
	local read = sel and e.reads[sel.id]
	local pv = read and ns.Order.Preview(read.rows, effective, e:Ghosts(sel.id)) or {}
	for i, row in ipairs(f.preview) do
		local p = pv[i]
		if p then
			local r, g, b = 1, 1, 1
			local tag = ""
			if p.ghost then -- left out of plans (legacy #11): grey, not counted to here
				r, g, b, tag = 0.5, 0.5, 0.5, " " .. L.GHOST
			elseif p.blocked then
				r, g, b, tag = 1, 0.23, 0.23, " " .. L.BLOCKED
			end
			row[1]:SetText(Money.Format(p.unitPrice) .. tag)
			row[2]:SetText(p.quantity)
			row[3]:SetText(p.ghost and "-" or p.units)
			row[4]:SetText(p.ghost and "-" or Money.Format(p.cost))
			for _, fs in ipairs(row) do fs:SetTextColor(r, g, b) end
		else
			for _, fs in ipairs(row) do fs:SetText("") end
		end
	end

	-- Keep the watchlist and scroll position stable as market signals change.
	local shown = e:Shown()
	listOffset = math.max(0, math.min(listOffset, #shown - visibleRows))
	f.listRange:SetText(#shown > visibleRows and L.LIST_RANGE:format(listOffset + 1, listOffset + visibleRows, #shown) or "")
	for i, row in ipairs(f.rows) do
		local it = i <= visibleRows and shown[listOffset + i]
		if it then
			row.id = it.id
			row:Show()
			row.sel:SetShown(it.id == e.selected)
			row.check:SetChecked(it.checked)
			local bait = e.bait[it.id]
			local low = e.lowest[it.id]
			local fromRead = e.reads[it.id] and ns.Order.sortedRows(e.reads[it.id].rows)[1]
			-- the "alert price" column (REQ-66, user 2026-12-11): the price of the item's last alert and its % profit
			-- after the cut, green while the bait or drop is under way, plain once it went. Before the item's
			-- first alert of the session: the lowest price now, in grey. The steady column sits next to it.
			local lastPrice, pct, under = e:LastAlert(it.id, now)
			local lowText
			if lastPrice then
				lowText = Money.Format(lastPrice)
				if pct then
					lowText = lowText .. (pct >= 0 and " |cff33ff33+" or " |cffff5555") .. pct .. "%|r"
				end
			else
				lowText = "|cff777777" .. Money.Format((fromRead and fromRead.unitPrice) or (low and low.price)) .. "|r"
			end
			if bait or under then
				row.name:SetText(bait and ("|cff33ff33" .. itemName(it.id) .. "|r") or itemName(it.id))
				row.low:SetText("|cff33ff33" .. Money.Format(lastPrice or bait.price) .. "|r" .. (lowText:match(" |c.*$") or ""))
			else
				row.name:SetText(itemName(it.id))
				row.low:SetText(lowText)
			end
			if bait then
				row.baitBar:Show()
				if not row.baitPulse:IsPlaying() then row.baitPulse:Play() end
			else
				row.baitPulse:Stop()
				row.baitBar:Hide()
			end
			local dropping = not bait and e:Dropping(it.id, now)
			if dropping then
				row.dropBar:Show()
				if not row.dropPulse:IsPlaying() then row.dropPulse:Play() end
			else
				row.dropPulse:Stop()
				row.dropBar:Hide()
			end
			local steady, remaining = e.drops:Steady(it.id, now)
			local pending = remaining and (math.ceil(remaining / 1000) .. "s") or "-"
			row.suggest:SetText(steady and Money.Format(steady) or ("|cff999999" .. pending .. "|r"))
			local effective = e:EffectiveCap(it, now, steady)
			row.discount:SetText(string.format("%d%%", e:DiscountPercent(it)))
			row.effectiveCap:SetText(effective and Money.Format(effective) or "-")
			if not row.min:HasFocus() then row.min:SetText(tostring(it.min or 1)) end
		else
			row.id = nil
			row.baitPulse:Stop()
			row.dropPulse:Stop()
			row:Hide()
		end
	end

	-- add box: armed hint, last answer
	local armed = now < armedUntil
	if armed and f.add:GetText() == "" and not f.add:HasFocus() then
		f.addMsg:SetText("|cffffd100" .. L.ADD_ARMED:format(math.ceil((armedUntil - now) / 1000)) .. "|r")
	elseif armed and f.add:GetText() == "" then
		f.addMsg:SetText("|cffffd100" .. L.ADD_HINT .. "|r")
	else
		f.addMsg:SetText(addMsg or ("|cff888888" .. L.ADD_HINT .. "|r"))
	end

	-- status and switches
	f.status:SetText(L.SEARCHES:format(e.budget:Count(now), ns.LIMITS.SEARCHES_PER_MINUTE))
	-- Keep order status visible while diagnostics are collapsed.
	local why, a, b = e:NoOrder(now)
	local text = why and L.WHY[why]
	if why == "none-under-cap" then
		text = a and text:format(Money.Format(a)) or L.WHY["none-listed"]
	elseif why == "under-min" then
		text = text:format(a, b)
	elseif why == "all-ghosts" then
		text = text:format(a)
	end
	f.last:SetText(text and ("|cffffaa00" .. text .. "|r") or (STATE[e.phase] or ""))
	if f.diagnostics:IsShown() then
		local event = e.lastResult
		f.rawEvent:SetText(event ~= "" and event or "No event yet")
	end
	setToggle(f.swBuy, "Buy: %s", e.buyMode and L.ON or L.OFF)
	setToggle(f.swDry, "%s", e.dryRun and "Dry run" or "LIVE GOLD")
	setToggle(f.swConfirm, "Confirm: %s", e.db.confirmMode == "self" and "Auto" or "Press")
	setToggle(f.swWatch, "Watch 1s: %s", e.watchOn and L.ON or L.OFF)
	local function active(button, enabled)
		if enabled then button.tint:SetColorTexture(.09, .30, .12, 1)
		else button.tint:SetColorTexture(.16, .16, .19, 1) end
	end
	active(f.swBuy, e.buyMode)
	active(f.swWatch, e.watchOn)
	active(f.swConfirm, e.db.confirmMode == "self")
	if e.dryRun then f.swDry.tint:SetColorTexture(.10, .24, .33, 1)
	else f.swDry.tint:SetColorTexture(.56, .07, .06, 1) end
	local g = ns.Group(e.db.searchGroup) or ns.GROUPS[1]
	setToggle(f.swSearch, L.SW_SEARCH, g.name .. " (" .. #e:SearchIDs() .. ")")
	setToggle(f.swProspects, L.SW_PROSPECTS, e:ProspectCount(now))
	if ns.Prospects then ns.Prospects:Refresh() end
end

-- The key bound to a Bindings.xml action, as the game names it (e.g. "Tab"), or nil.
local function boundKey(action)
	local key = GetBindingKey(action)
	if not key then return nil end
	return "|cffffd100" .. (GetBindingText and GetBindingText(key) or key) .. "|r"
end

-- Shows the rotation keys. Called once at build and on every UPDATE_BINDINGS.
function Panel:KeysChanged()
	if not f then return end
	local nextKey, prevKey = boundKey("GOBBLINBUY_NEXT"), boundKey("GOBBLINBUY_PREV")
	if not nextKey and ns.defaultKeyOn then nextKey = ns.DEFAULT_NEXT_KEY end
	if nextKey or prevKey then
		local none = "|cff888888" .. L.NO_KEY .. "|r"
		f.keys:SetText(L.KEYS:format(nextKey or none, prevKey or none))
	else
		f.keys:SetText("|cff888888" .. L.KEYS_NONE .. "|r")
	end
end
