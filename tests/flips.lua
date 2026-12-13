local ns = {}
for file in io.lines("GobblinBuy.toc") do
	if file:match("%.lua$") and file ~= "Game.lua" then assert(loadfile(file))("GobblinBuy", ns) end
end
local now, steady = 10000, 600
local env = {now=function() return now end, epoch=function() return 1800000000 end,
	gold=function() return 50000 end, stamp=function() return "test" end,
	ahOpen=function() return true end, throttleReady=function() return true end}
local it = {id=1, checked=true, min=99}
local db = {items={it,{id=2},{id=3}}, orderPct=5}
local e = ns.NewEngine(env,db)
e.drops.Steady=function() return steady end
local function plan(n,owned)
	e.reads[1]={at=now,rows={{unitPrice=500,quantity=40,owned=1},{unitPrice=490,quantity=n,owned=owned}}}
	return e:TierPlan(1,now)
end
assert(not plan(1))
assert(plan(2).quantity==1 and plan(4).total==1470)
assert(plan(4,2).quantity==2)
assert(not plan(1,1))
e:SetLimit(nil,"leave",2)
assert(not plan(2))
e:SetLimit(1,"leave",1)
assert(plan(2))
e:SetLimit(1,"leave",nil)
assert(not plan(2))
assert(ns.Order.Margin(600,1,490,1)==78)
e:SetLimit(nil,"profit",80)
assert(not plan(3) and e:Repost(1,1,490).hold)
e:SetLimit(1,"profit",79)
assert(plan(3) and not e:Repost(1,1,490).hold)
e:SetLimit(1,"profit",nil)
assert(not plan(3))
steady=nil
assert(not plan(5) and not e:Repost(1,1,490))
steady=600
local p=plan(5)
e.buyMode,e.dryRun=true,false
e.ask={itemID=1,quantity=3,rows=p.rows,cap=p.cap,discount=5,allow=1470,quoteUnit=490}
assert(e:ConfirmGuard(1470))
assert(not e:ConfirmGuard(1469))
now=now+2000
assert(not e:ConfirmGuard(1470))
plan(3)
assert(not e:ConfirmGuard(1470))
print("Tier reserve, ownership, fee, inheritance, Hold, stale and changed quotes passed")

e.lowest={[1]={price=990},[2]={price=10000}}
e:SortBy("low")
assert(e:Shown()[1]==it and e:Shown()[3].id==3)
e:SortBy("low")
local reload=ns.NewEngine(env,db)
reload.lowest=e.lowest
assert(reload:Shown()[1].id==2 and reload:Shown()[3].id==3)
db.volumeView=true
assert(#e:Shown()==1)
db.volumeView=false
for i=1,6 do now=i*60000; e:ObserveTrend(1,now,700-i) end
assert(e:Trend(1,now)=="Falling" and plan(8))
now=now+60000
e:ObserveTrend(1,now,705)
now=now+60000
e:ObserveTrend(1,now,710)
assert(e:Trend(1,now)=="Steady")
local posts=0
env.post=function(id,q,p)
	assert(id==1 and q==1 and p==570)
	posts=posts+1
end
e:PreparePost(99,nil,true)
e:Post()
e:Post()
assert(posts==1)
e:PreparePost(10,4000)
steady=590
e:Post()
assert(posts==1)
print("Sort, filter, trend, one bait post and changed Steady passed")

e.lastDrop[1]={price=480,profit=10,at=now}
e.dropState[1]={price=488,seenAt=now}
e.lastBait[1]={price=495,at=now+1}
assert(e:LastAlert(1,now)==480 and e:Column(it,"low",now)==990)
e:SetLimit(nil,"profit",1)
e:StepDiscount(nil,1)
assert(e:DiscountPercent(it)==6)
e:StepDiscount(1,1)
assert(e:DiscountPercent(it)==7)
e:ResetDiscount(1)
assert(e:DiscountPercent(it)==6)
e:SetLimit(nil,"relist",1000)
assert(not plan(5))
e:SetLimit(nil,"relist",0)
ns.history[1]={day=100,week=120,sold=false}
ns.history[2]={day=9,week=99,sold=5}
e:SortBy("day")
assert(e:Shown()[1].id==2 and e:Shown()[3].id==3)
e:SortBy("sold")
assert(e:Shown()[1].id==2)
print("Frozen alert, discount reset, relist and history sort passed")

assert(e:Trend(2,now)==nil)
for i=1,6 do now=now+60000; e:ObserveTrend(2,now,700+i) end
assert(e:Trend(2,now)=="Rising")
assert(not e:Trend(2,now+61000))
e:SetLimit(nil,"max",100)
e.ledger:Buy(1,2,980,590,1)
assert(e:Column(it,"exposure",now)==980 and plan(5))
e:SortBy("exposure")
assert(e:Shown()[3].id==1)
e:SortBy("exposure")
assert(e:Shown()[1].id==1)
assert(e:Column(it,"max",now)==100)
print("Trend expiry, exposure sort and warning-only max passed")
