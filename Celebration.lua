local addon, ns = ...
local gold = 10000
local fountainSize = 216
local lightsPerSide = 24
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
	-- Keep the screen-sized effect tied to the addon's visibility.
	local screen = CreateFrame("Frame", nil, panel)
	screen:SetAllPoints(UIParent)
	screen:SetFrameStrata("FULLSCREEN_DIALOG")
	screen:EnableMouse(false)
	screen:Hide()
	local glow = paint(screen, "BACKGROUND", 1, .51, .08)
	glow:SetAllPoints()
	local backdrop = paint(screen, "BACKGROUND", .075, .005, .13, .72)
	backdrop:SetDrawLayer("BACKGROUND", -2)
	backdrop:SetAllPoints()
	local edgeLights = {}
	for i = 1, 4 * lightsPerSide do
		local edge = paint(screen, "ARTWORK", 1, .62, .15)
		edge:SetSize(14, 14)
		edgeLights[i] = edge
	end
	local cabinet = CreateFrame("Frame", nil, screen)
	cabinet:SetPoint("CENTER")
	cabinet:SetSize(760, 444)
	cabinet:EnableMouse(false)
	local dance = CreateFrame("Frame", nil, screen)
	dance:SetAllPoints(screen)
	dance:SetFrameLevel(cabinet:GetFrameLevel() + 3)
	dance:EnableMouse(false)
	dance:Hide()
	local art = "Interface\\AddOns\\" .. addon .. "\\Art\\"
	local spotlight = dance:CreateTexture(nil, "BACKGROUND")
	spotlight:SetTexture(art .. "soft-light.tga")
	spotlight:SetBlendMode("ADD")
	spotlight:SetVertexColor(.27, 1, .49, .75)
	local shadow = dance:CreateTexture(nil, "ARTWORK")
	shadow:SetTexture(art .. "soft-light.tga")
	shadow:SetVertexColor(.02, .005, .04)
	local leprechaun = dance:CreateTexture(nil, "OVERLAY")
	local dancePoses = {}
	for i = 1, 4 do dancePoses[i] = art .. "dancer-" .. (i - 1) .. ".tga" end
	local lastPose
	local function trim(inset, r, g, b, depth)
		local plate = paint(cabinet, "BACKGROUND", r, g, b)
		plate:SetDrawLayer("BACKGROUND", depth)
		plate:SetPoint("TOPLEFT", inset, -inset)
		plate:SetPoint("BOTTOMRIGHT", -inset, inset)
	end
	trim(0, .32, .07, .13, -6)
	trim(5, 1, .72, .20, -5)
	trim(12, .56, .20, .03, -4)
	trim(19, 1, .87, .40, -3)
	trim(23, .13, .006, .16, -2)
	trim(39, .35, .018, .14, -1)
	trim(43, .12, .008, .12, 0)
	for i = 1, 3 do
		local x = (i - 2) * 177
		local bezel = paint(cabinet, "BORDER", .94, .56, .11)
		bezel:SetSize(166, 166)
		bezel:SetPoint("CENTER", x, -17)
		local tile = paint(cabinet, "ARTWORK", 1, .92, .68)
		tile:SetSize(151, 151)
		tile:SetPoint("CENTER", x, -17)
		for row = 1, 7 do
			local shade = paint(cabinet, "ARTWORK", .40, .16, .04, .055 * (row - 1))
			shade:SetDrawLayer("ARTWORK", 1)
			shade:SetSize(151, 22)
			shade:SetPoint("CENTER", x, 71 - row * 22)
		end
		reels[i] = label(cabinet, 116, x, -17)
		reels[i]:SetTextColor(.86, .045, .14)
		reels[i]:SetShadowColor(1, .55, .05, 1)
		reels[i]:SetShadowOffset(4, -4)
	end
	local banner = label(cabinet, 102, 0, 121)
	banner:SetText("JACKPOT")
	banner:SetTextColor(1, .87, .25)
	banner:SetShadowColor(.94, .16, .05, 1)
	banner:SetShadowOffset(5, -6)
	local detail = label(cabinet, 29, 0, -147)
	for i = 1, 32 do
		local lamp = cabinet:CreateTexture(nil, "ARTWORK")
		lamp:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
		lamp:SetSize(18, 18)
		local top = i <= 16
		lamp:SetPoint(top and "TOP" or "BOTTOM", ((i-1)%16-7.5)*44, top and -26 or 26)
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
	settings:SetFrameLevel(panel:GetFrameLevel() + 25)
	settings:EnableMouse(true)
	paint(settings, "BACKGROUND", .09, .075, .07):SetAllPoints()
	settings:Hide()
	local function stop()
		if soundHandle then StopSound(soundHandle); soundHandle = nil end
		elapsed = nil
		cabinet:Hide()
		dance:Hide()
		screen:Hide()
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
			local width, height = screen:GetWidth(), screen:GetHeight()
			cabinet:SetScale(math.min(width * .83 / 760, height * .74 / 444))
			backdrop:SetAlpha(cfg.reduced and 0 or 1)
			glow:SetAlpha(0)
			for i, edge in ipairs(edgeLights) do
				local side = math.floor((i - 1) / lightsPerSide)
				local along = ((i - 1) % lightsPerSide + .5) / lightsPerSide
				local x = side == 0 and along * width or side == 2 and (1 - along) * width
					or side == 1 and width - 14 or 14
				local y = side == 1 and along * height or side == 3 and (1 - along) * height
					or side == 0 and 14 or height - 14
				edge:ClearAllPoints()
				edge:SetPoint("CENTER", screen, "TOPLEFT", x, -y)
				edge:SetAlpha(0)
			end
			screen:Show()
			cabinet:Show()
			banner:SetAlpha(cfg.reduced and 1 or 0)
			for _, reel in ipairs(reels) do reel:SetText("7") end
			for _, lamp in ipairs(lamps) do lamp:SetAlpha(1) end
			for _, coin in ipairs(coins) do coin:Hide() end
			if not cfg.reduced and #coins == 0 then
				for i = 1, fountainSize do
					local coin = screen:CreateTexture(nil, "OVERLAY", nil, 5)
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
		local fade = math.min(1, (4.6 - elapsed) * 2)
		if elapsed >= 1.05 then
			local beat = (elapsed - 1.05) * 3.15
			local hop = math.abs(math.sin(beat * math.pi))
			local size = math.min(screen:GetHeight() * .42, screen:GetWidth() * .26)
			local x = screen:GetWidth() * (.77 + .047 * math.sin(beat * 1.25))
			local y = screen:GetHeight() * .13
			local pose = math.floor(beat * 2) % #dancePoses + 1
			if pose ~= lastPose then
				lastPose = pose
				leprechaun:SetTexture(dancePoses[pose])
			end
			dance:SetAlpha(fade * math.min(1, (elapsed - 1.05) * 7))
			spotlight:SetSize(size * 1.9, size * 2.1)
			spotlight:SetPoint("CENTER", screen, "BOTTOMLEFT", x, y + size * .55)
			shadow:SetSize(size * (.87 - .22 * hop), size * .25)
			shadow:SetPoint("CENTER", screen, "BOTTOMLEFT", x, y)
			shadow:SetAlpha(.93 - .55 * hop)
			leprechaun:SetSize(size, size * (1 + .06 * hop))
			leprechaun:SetPoint("BOTTOM", screen, "BOTTOMLEFT", x, y - size * .1 + hop * size * .18)
			dance:Show()
		end
		local reveal = math.exp(-((elapsed - 1.2) / .43)^2)
		backdrop:SetAlpha(fade)
		glow:SetAlpha(.60 * reveal)
		for i, edge in ipairs(edgeLights) do
			local chase = .5 + .5 * math.cos((i / #edgeLights - elapsed * .52) * 2 * math.pi)
			edge:SetAlpha(fade * (.19 + .81 * chase^5))
		end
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
				local width = screen:GetWidth()
				local x = side*width*(-.42 + (.16+(i*37%79)/100)*t)
				local y = 4*t*(1-t)*screen:GetHeight()*(.40+(i*17%65)/100)
				local size = 16 + (i * 17 % 49)
				coin:SetSize(size * (.25 + .75 * math.abs(math.cos(i + t * 9))), size)
				coin:SetAlpha(math.min(1, (1 - t) * 5) * fade)
				coin:ClearAllPoints()
				coin:SetPoint("CENTER", screen, "BOTTOM", x, y-10)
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
