-- The prospects window (0.1.27.7 part 2, REQ-65; user 2026-12-11). One row per prospect: tick, name, live
-- and steady price, its last drop, Move (to the user's list, unchecked, no cap) and Remove (ignored until
-- cleared). Ten rows at a time, scrolled with the wheel or the arrows; filtered by group; a row flashes while
-- its drop is under way, ticked or not. Only ticked prospects make a sound (the engine decides that).
local _, ns = ...
local L, Money = ns.L, ns.Money

local Prospects = {}
ns.Prospects = Prospects

local WIDTH, ROWS, ROW_H = 470, 10, 20
local GREY_AFTER = 1800 -- seconds: a last drop older than 30 minutes is shown grey (user 2026-12-11 Q5)
local engine, f
local filter, offset = "all", 0
local message

local function color(tex, r, g, b, a)
	tex:SetColorTexture(r, g, b, a)
	return tex
end

local function text(parent)
	return parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
end

local function button(parent, label, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(10, 14)
	b.text = text(b)
	b.text:SetPoint("LEFT")
	b.text:SetText(label)
	b.width = b.text:GetStringWidth() + 6
	b:SetWidth(b.width)
	b:SetScript("OnClick", function()
		engine:Input()
		onClick()
	end)
	b:SetHighlightTexture("Interface\\Buttons\\UI-Listbox-Highlight", "ADD")
	return b
end

local function itemName(id)
	return C_Item.GetItemNameByID(id) or ("item " .. id)
end

local function scroll(delta)
	offset = offset - delta * 3
	Prospects:Refresh()
end

function Prospects:Build(e)
	engine = e
	f = CreateFrame("Frame", "GobblinBuyProspects", UIParent)
	f:SetSize(WIDTH, 22 + 20 + 16 + ROWS * ROW_H + 26)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function(_, delta) scroll(delta) end)
	f:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
	f:Hide()
	color(f:CreateTexture(nil, "BACKGROUND"), 0.04, 0.04, 0.05, 0.93):SetAllPoints()

	local bar = CreateFrame("Frame", nil, f)
	bar:SetPoint("TOPLEFT")
	bar:SetPoint("TOPRIGHT")
	bar:SetHeight(22)
	color(bar:CreateTexture(nil, "ARTWORK"), 0.2, 0.16, 0.1, 1):SetAllPoints()
	bar:EnableMouse(true)
	bar:RegisterForDrag("LeftButton")
	bar:SetScript("OnDragStart", function() f:StartMoving() end)
	bar:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)
	local title = text(bar)
	title:SetPoint("LEFT", 8, 0)
	title:SetText(L.P_TITLE)
	local close = button(bar, "|cffcc3333x|r", function() f:Hide() end)
	close:SetPoint("RIGHT", -6, 0)

	-- group filter
	f.filters = {}
	local x = 8
	local keys = { { key = "all", name = L.P_ALL } }
	for _, g in ipairs(ns.GROUPS) do
		if g.key ~= "list" then keys[#keys + 1] = { key = g.key, name = g.name } end
	end
	for _, k in ipairs(keys) do
		local b = button(f, k.name, function()
			filter, offset = k.key, 0
			Prospects:Refresh()
		end)
		b:SetPoint("TOPLEFT", x, -26)
		b.key, b.name = k.key, k.name
		x = x + b.width + 8
		f.filters[#f.filters + 1] = b
	end

	-- header and the scroll arrows
	local head = text(f)
	head:SetPoint("TOPLEFT", 26, -44)
	head:SetText("|cff999999" .. L.P_HEAD .. "|r")
	f.range = text(f)
	f.range:SetPoint("TOPRIGHT", -40, -44)
	local up = button(f, "^", function() scroll(1) end)
	up:SetPoint("TOPRIGHT", -24, -42)
	local down = button(f, "v", function() scroll(-1) end)
	down:SetPoint("TOPRIGHT", -8, -42)

	f.rows = {}
	for i = 1, ROWS do
		local row = CreateFrame("Frame", nil, f)
		row:SetPoint("TOPLEFT", 4, -58 - (i - 1) * ROW_H)
		row:SetSize(WIDTH - 8, ROW_H)
		-- a drop under way: an orange bar that pulses behind the row
		row.flash = color(row:CreateTexture(nil, "BORDER"), 1, 0.65, 0.1, 1)
		row.flash:SetAllPoints()
		row.flash:Hide()
		row.pulse = row.flash:CreateAnimationGroup()
		row.pulse:SetLooping("BOUNCE")
		local fade = row.pulse:CreateAnimation("Alpha")
		fade:SetFromAlpha(0.08)
		fade:SetToAlpha(0.45)
		fade:SetDuration(0.4)
		row.tick = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
		row.tick:SetSize(20, 20)
		row.tick:SetPoint("LEFT", 0, 0)
		row.tick:SetScript("OnClick", function(self)
			engine:Input()
			engine:SetProspectTicked(row.id, self:GetChecked())
		end)
		row.name = text(row)
		row.name:SetPoint("LEFT", 22, 0)
		row.name:SetWidth(128)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.price = text(row)
		row.price:SetPoint("LEFT", 152, 0)
		row.price:SetWidth(118)
		row.price:SetJustifyH("LEFT")
		row.last = text(row)
		row.last:SetPoint("LEFT", 272, 0)
		row.last:SetWidth(122)
		row.last:SetJustifyH("LEFT")
		row.last:SetWordWrap(false)
		row.move = button(row, L.P_MOVE, function()
			local ok, why = engine:MoveProspect(row.id, ns.LIMITS.LIST_MAX)
			message = (not ok and why == "full") and L.P_FULL:format(ns.LIMITS.LIST_MAX) or nil
			Prospects:Refresh()
		end)
		row.move:SetPoint("LEFT", 400, 0)
		row.remove = button(row, "|cffcc3333x|r", function()
			engine:RemoveProspect(row.id)
			Prospects:Refresh()
		end)
		row.remove:SetPoint("LEFT", 442, 0)
		f.rows[i] = row
	end

	f.clear = button(f, L.P_CLEAR:format(0), function()
		engine:ClearProspectIgnores()
		Prospects:Refresh()
	end)
	f.clear:SetPoint("BOTTOMLEFT", 8, 6)
	f.msg = text(f)
	f.msg:SetPoint("BOTTOMLEFT", 150, 7)
	f.msg:SetPoint("RIGHT", -8, 0)
	f.msg:SetJustifyH("LEFT")
end

function Prospects:Toggle()
	f:SetShown(not f:IsShown())
	self:Refresh()
end

function Prospects:IsShown()
	return f and f:IsShown()
end

function Prospects:Refresh()
	if not f or not f:IsShown() then return end
	local e = engine
	local now = e.env.now()
	local epoch = e.env.epoch and e.env.epoch() or 0
	local rows = e:ProspectRows(filter, now)
	offset = math.max(0, math.min(offset, #rows - ROWS))
	for _, b in ipairs(f.filters) do
		b.text:SetText(b.key == filter and ("|cffffd100" .. b.name .. "|r") or b.name)
	end
	f.range:SetText(#rows == 0 and "0" or L.P_RANGE:format(offset + 1, math.min(offset + ROWS, #rows), #rows))
	for i, row in ipairs(f.rows) do
		local r = rows[offset + i]
		if r then
			row.id = r.id
			row:Show()
			row.tick:SetChecked(r.p.ticked)
			row.name:SetText(itemName(r.id))
			row.price:SetText(Money.Format(r.live) .. " |cff999999/ " .. Money.Format(r.steady) .. "|r")
			if r.drop then
				row.last:SetText("|cff33ff33+" .. r.drop.profit .. "% " .. Money.Format(r.drop.price) .. "|r")
				row.flash:Show()
				if not row.pulse:IsPlaying() then row.pulse:Play() end
			else
				row.pulse:Stop()
				row.flash:Hide()
				if r.p.last then
					local t = L.P_LAST:format(r.p.profit or 0, Money.Format(r.p.price), r.p.seen or 0)
					row.last:SetText(epoch - r.p.last > GREY_AFTER and ("|cff777777" .. t .. "|r") or t)
				else
					row.last:SetText("|cff777777" .. L.P_NO_DROP .. "|r")
				end
			end
		else
			row.id = nil
			row.pulse:Stop()
			row:Hide()
		end
	end
	local n = 0
	for _ in pairs(e.db.prospectIgnore) do n = n + 1 end
	f.clear.text:SetText(L.P_CLEAR:format(n))
	f.clear:SetWidth(f.clear.text:GetStringWidth() + 6)
	f.msg:SetText(message and ("|cffffaa00" .. message .. "|r") or "")
end
