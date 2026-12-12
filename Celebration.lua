local addon, ns = ...
local gold = 10000
local fountainSize = 120
local function threshold(value, fallback, maximum)
	return math.max(1, math.min(maximum, math.floor(tonumber(value) or fallback)))
end

function ns.ClassifyPayout(settings, quantity, total, steady)
	if not quantity or quantity <= 0 or not total or total <= 0 or not steady or steady <= 0 then
		return false
	end
	local value = steady * quantity
	local saved = value - total
	return saved >= threshold(settings.minGold, 1, 1000000) * gold
		and saved * 100 >= value * threshold(settings.minPercent, 20, 100), saved
end

local function button(parent, label, x, y, width, click)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetPoint("TOPLEFT", x, y)
	b:SetText(label)
	b:SetScript("OnClick", click)
	return b
end

local function label(parent, size, x, y)
	local t = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	local font = t:GetFont()
	t:SetFont(font, size, "OUTLINE")
	t:SetPoint("CENTER", x, y)
	return t
end

local function paint(parent, layer, r, g, b, a)
	local tex = parent:CreateTexture(nil, layer)
	tex:SetColorTexture(r, g, b, a or 1)
	return tex
end

function ns.NewPayout(panel, bar, db, standardCoins, clearCoins)
	if type(db.payout) ~= "table" then db.payout = {} end
	local cfg = db.payout
	cfg.minGold = threshold(cfg.minGold, 1, 1000000)
	cfg.minPercent = threshold(cfg.minPercent, 20, 100)
	local player = {}
	local elapsed, jackpot, soundHandle
	local reels, lamps, coins = {}, {}, {}
	local cabinet = CreateFrame("Frame", nil, panel)
	cabinet:SetPoint("TOPLEFT", 0, -23)
	cabinet:SetPoint("BOTTOMRIGHT")
	cabinet:SetFrameLevel(panel:GetFrameLevel() + 20)
	cabinet:EnableMouse(false)
	cabinet:SetClipsChildren(true)
	paint(cabinet, "BACKGROUND", .18, .025, .13):SetAllPoints()
	local band = paint(cabinet, "BORDER", .33, .05, .17)
	band:SetPoint("LEFT")
	band:SetPoint("RIGHT")
	band:SetHeight(174)
	for i = 1, 3 do
		local x = (i - 2) * 67
		local tile = paint(cabinet, "ARTWORK", 1, .84, .49)
		tile:SetSize(58, 62)
		tile:SetPoint("CENTER", x, 51)
		reels[i] = label(cabinet, 46, x, 51)
		reels[i]:SetTextColor(.70, .06, .16)
	end
	local banner = label(cabinet, 60, 0, -22)
	banner:SetText("JACKPOT")
	banner:SetTextColor(1, .85, .28)
	local detail = label(cabinet, 16, 0, -72)
	for i = 1, 32 do
		local lamp = cabinet:CreateTexture(nil, "ARTWORK")
		lamp:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
		lamp:SetSize(18, 18)
		local top = i <= 16
		lamp:SetPoint(top and "TOP" or "BOTTOM", ((i-1)%16-7.5)*38, top and -10 or 10)
		lamps[i] = lamp
	end
	cabinet:Hide()
	local receipt = label(panel, 16, 0, 0)
	receipt:ClearAllPoints()
	receipt:SetPoint("TOP", bar, "BOTTOM", 0, -5)
	receipt:Hide()

	local settings = CreateFrame("Frame", nil, panel)
	settings:SetSize(325, 166)
	settings:SetPoint("TOPRIGHT", -5, -24)
	settings:SetFrameLevel(cabinet:GetFrameLevel() + 5)
	settings:EnableMouse(true)
	paint(settings, "BACKGROUND", .09, .075, .07):SetAllPoints()
	settings:Hide()
	local function stop()
		if soundHandle then StopSound(soundHandle); soundHandle = nil end
		elapsed = nil
		cabinet:Hide()
		receipt:Hide()
		clearCoins()
	end
	function player:Close()
		stop()
		settings:Hide()
	end
	function player:Play(big, saved, preview)
		stop()
		elapsed = 0
		jackpot = big and cfg.enabled ~= false
		if cfg.enabled == false or not jackpot then
			receipt:SetText(preview and "Preview: purchase confirmed" or "Purchase confirmed")
			receipt:Show()
			if cfg.enabled ~= false and not cfg.reduced then standardCoins() end
		else
			detail:SetText((preview and "Preview  •  " or "") .. "Estimated savings  " .. ns.Money.Format(saved))
			cabinet:Show()
			banner:SetAlpha(cfg.reduced and 1 or 0)
			for _, reel in ipairs(reels) do reel:SetText("7") end
			for _, lamp in ipairs(lamps) do lamp:SetAlpha(1) end
			for _, coin in ipairs(coins) do coin:Hide() end
			if not cfg.reduced and #coins == 0 then
				for i = 1, fountainSize do
					local coin = cabinet:CreateTexture(nil, "OVERLAY", nil, 5)
					coin:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
					coin:Hide()
					coins[i] = coin
				end
			end
		end
		if cfg.enabled ~= false and cfg.sound ~= false then
			local file = jackpot and "jackpot" or "chime"
			local _, handle = PlaySoundFile("Interface\\AddOns\\" .. addon .. "\\Sounds\\" .. file .. ".ogg", "SFX")
			soundHandle = handle
		end
	end
	function player:Update(dt)
		if not elapsed then return end
		elapsed = elapsed + dt
		if elapsed >= (jackpot and (cfg.reduced and 1.9 or 4.6) or .95) then stop(); return end
		if not jackpot or cfg.reduced then return end
		for i, reel in ipairs(reels) do
			local lock = .54 + (i-1)*.24
			reel:SetText(elapsed >= lock and "7" or tostring((math.floor(elapsed*11)+i*3)%10))
		end
		banner:SetAlpha(math.min(1, math.max(0, (elapsed-1)*4)))
		for i, lamp in ipairs(lamps) do
			local distance = math.abs(((i-1)%16)/15 - math.min(1, elapsed/1.25))
			lamp:SetAlpha(.42 + .58*math.max(0, 1-distance*4))
		end
		for i, coin in ipairs(coins) do
			local t = (elapsed - 1 - (i%35)*.052) / (1.12 + (i%6)*.11)
			if t >= 0 and t < 1 then
				local side = i%2 == 0 and 1 or -1
				local width = cabinet:GetWidth()
				local x = side*width*(-.42 + (.16+(i*37%79)/100)*t)
				local y = 4*t*(1-t)*cabinet:GetHeight()*(.40+(i*17%65)/100)
				coin:SetSize(5+14*math.abs(math.cos(i+t*9)), 19)
				coin:ClearAllPoints()
				coin:SetPoint("CENTER", cabinet, "BOTTOM", x, y-10)
				coin:Show()
			elseif coin:IsShown() then coin:Hide() end
		end
	end
	local function switch(key, name, x, y, width)
		local b
		local function refresh()
			local on = cfg[key] ~= false
			if key == "reduced" then on = cfg.reduced == true end
			b:SetText(name .. (on and ": On" or ": Off"))
		end
		b = button(settings, "", x, y, width, function()
			stop()
			if key == "reduced" then cfg.reduced = not cfg.reduced else cfg[key] = cfg[key] == false end
			refresh()
		end)
		refresh()
	end
	switch("enabled", "Casino effects", 8, -8, 150)
	switch("sound", "Sound", 164, -8, 150)
	switch("reduced", "Reduced motion", 8, -35, 150)
	local function step(key, title, suffix, max, y)
		local caption = settings:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		caption:SetPoint("TOPLEFT", 12, y-5)
		local function change(delta)
			cfg[key] = threshold(cfg[key]+delta, 1, max)
			caption:SetText(title .. cfg[key] .. suffix)
		end
		button(settings, "-", 240, y, 33, function() change(-1) end)
		button(settings, "+", 280, y, 33, function() change(1) end)
		change(0)
	end
	step("minGold", "Minimum estimated savings: ", "g", 1000000, -64)
	step("minPercent", "Minimum discount: ", "%", 100, -90)
	local function preview(big)
		settings:Hide()
		player:Play(big, big and cfg.minGold*gold, true)
	end
	button(settings, "Preview standard", 8, -130, 150, function() preview(false) end)
	button(settings, "Preview jackpot", 164, -130, 150, function() preview(true) end)
	button(bar, "Settings", 120, 0, 80, function() settings:SetShown(not settings:IsShown()) end)
	return player
end
