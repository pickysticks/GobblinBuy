-- Run from the addon directory with Lua 5.1.
local ns = {}
for file in io.lines("GobblinBuy.toc") do
	if file:match("%.lua$") then
		local chunk = assert(loadfile(file))
		if file ~= "Game.lua" then chunk("GobblinBuy", ns) end
	end
end
local settings = {minGold = 1, minPercent = 20}
assert(ns.ClassifyPayout(settings, 100, 40000, 500))
assert(not ns.ClassifyPayout(settings, 100, 40001, 500))
assert(not ns.ClassifyPayout(settings, 100, 390000, 4000))
assert(not ns.ClassifyPayout(settings, 100, nil, 500))
assert(not ns.ClassifyPayout(settings, 100, 40000, nil))

local fired, balance, total = 0, 10000
local env = {stamp=function() return "test" end, now=function() return 100 end, gold=function() return balance end,
	purchaseCoins=function(q, paid, steady)
		assert(q == 100 and steady == 500)
		fired, total = fired+1, paid
	end}
local engine = ns.NewEngine(env, {})
engine.drops.Steady = function() return 500 end
engine.Note = function() end
engine.Try = function() end
engine.TakeBought = function() end
local function arm()
	engine.phase = "buying"
	engine.ask = {itemID=14047, confirmed=true, confirmAt=0, quantity=100, goldBefore=50000, quoteTotal=40000}
end
engine.dryRun = false
arm()
engine:OnPurchaseResult(true)
engine:OnPurchaseResult(true)
assert(fired == 1 and total == 40000)
arm()
engine:OnPurchaseResult(false)
arm()
engine:PurchaseEnded(100, true, "gold")
engine:OnPurchaseResult(true)
assert(fired == 1)
engine.dryRun = true
arm()
engine:OnPurchaseResult(true)
assert(fired == 1)
engine.dryRun = false
balance = 50000
arm()
engine:OnPurchaseResult(true)
assert(fired == 2 and total == nil)

local noop = function() end
local widgets, actions = 0, {}
local function widget()
	widgets = widgets+1
	local obj = {shown=true}
	local methods = {GetFont=function() return "font" end,GetWidth=function() return 690 end,
		GetHeight=function() return 420 end,GetFrameLevel=function() return 10 end,
		Show=function(o) o.shown=true end, Hide=function(o) o.shown=false end,
		IsShown=function(o) return o.shown end, SetText=function(o,s) o.caption=s end,
		SetScript=function(o,_,fn) actions[o.caption]=fn end,
		CreateFontString=widget,CreateTexture=widget}
	return setmetatable(obj,{__index=function(_,key) return methods[key] or noop end})
end
CreateFrame=widget
local sounds, stops, bursts = 0, 0, 0
PlaySoundFile=function() sounds=sounds+1; return true, sounds end
StopSound=function() stops=stops+1 end
local db={}
local player=ns.NewPayout(widget(),widget(),db,function() bursts=bursts+1 end,noop)
actions["Preview standard"]()
assert(bursts==1 and sounds==1)
actions["Preview jackpot"]()
local allocated=widgets
for i=1,4 do player:Update(1.4); player:Play(true,20000) end
assert(widgets==allocated and sounds==6 and stops==5)
player:Update(5)
assert(stops==6)
db.payout.sound=false
player:Play(true,20000)
assert(sounds==6)
db.payout.reduced=true
player:Play(false)
assert(bursts==1)
db.payout.enabled=false
db.payout.sound=true
player:Play(true,20000)
assert(sounds==6)
player:Close()
player:Update(1)
print("Purchase events, payout thresholds, previews, settings, pool reuse and cleanup passed.")
