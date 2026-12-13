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
	e.reads[1]={at=now,rows={{unitPrice=700,quantity=40,owned=1},{unitPrice=490,quantity=n,owned=owned}}}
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
e.ask={itemID=1,quantity=3,planned=1470,readAt=now,rows=p.rows,cap=p.cap,discount=5,allow=1470,quoteUnit=490}
assert(e:ConfirmGuard(1470))
assert(not e:ConfirmGuard(1469))
plan(5)
assert(e:ConfirmGuard(1470))
plan(9)
assert(e:ConfirmGuard(1470))
plan(4)
assert(not e:ConfirmGuard(1470))
plan(6,4)
assert(not e:ConfirmGuard(1470))
plan(8)
e:SetLimit(1,"profit",300)
assert(not e:ConfirmGuard(1470))
e:SetLimit(1,"profit",nil)
assert(e:ConfirmGuard(1470))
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
e.dropState[1]=nil
e.watchOn=true
e.listSentAt=now
e.lastInputAt=now
e.lastPressAt=now-10000
local listCalls,detailCalls=0,0
env.searchList=function() listCalls=listCalls+1 end
env.searchItem=function() detailCalls=detailCalls+1 end
e:IdleRefresh(now)
assert(listCalls==0)
e.listSentAt=nil
e:IdleRefresh(now)
assert(listCalls==1)
e.listSentAt=nil
e.ask=nil
e.plan=nil
e.tierPreviewID=1
e.phase="ready"
assert(e:ReadSelectedPreview(now))
assert(e:Press()=="read" and detailCalls==1)
e:OnItemRows(1,{{unitPrice=490,quantity=8}})
assert(e.plan and e.phase=="ready" and not e.ask and detailCalls==1)
print("Watch deduplication and pending preview reuse passed")

local sungrass = {{unitPrice=1869,quantity=1},{unitPrice=2198,quantity=25},{unitPrice=2397,quantity=2}}
local settings={steady=2496,cap=2246,funds=999999,leave=1,floor=1}
local sweep=assert(ns.Order.Plan(sungrass,settings))
assert(sweep.quantity==25 and sweep.total==54621)
settings.requested=25
assert(ns.Order.Plan(sungrass,settings).total==54621)
sungrass[2].quantity=24
assert(not ns.Order.Plan(sungrass,settings))
sungrass[2].quantity=25
sungrass[1].owned=1
assert(ns.Order.Plan(sungrass,settings).total==54950)
print("Under-cap sweep, exact total and cross-tier reserve passed")
sungrass[1].owned=nil
e.reads[1]={at=now,rows=sungrass}
steady=2496
e:SetLimit(nil,"leave",1)
e.dryRun=false
env.gold=function() return 999999 end
e.ask={itemID=1,quantity=25,planned=54621,lowest=1869,readAt=now,
	cap=e:EffectiveCap(e:Item(1),now),discount=e:DiscountPercent(e:Item(1)),allow=54621,quoteUnit=2185}
assert(e:ConfirmGuard(54621))
assert(not e:ConfirmGuard(54620))
sungrass[2].quantity=24
assert(not e:ConfirmGuard(54621))

local nav=ns.NewEngine(env,{items={{id=1,checked=true},{id=2,checked=true},{id=3,checked=true}}})
nav.drops.Steady=function() return 600 end
nav:SeeLowest(now-100,2,490)
nav:SeeLowest(now-10,3,490)
nav:DropAlerts(now,{bait={{itemID=2}}})
assert(nav:Rotate(1)==2)
assert(nav:Rotate(1)==3)
nav:DropAlerts(now,{bait={{itemID=2}}})
assert(nav:Rotate(1)==2)
nav.drops.CanAlert=function() return false end
nav:OnItemRows(3,{{unitPrice=490,quantity=2}})
nav:OnItemRows(3,{{unitPrice=490,quantity=3,owned=1}})
assert(not nav.opportunities[3])
nav:OnItemRows(3,{{unitPrice=490,quantity=6,owned=1}})
assert(nav.opportunities[3].added==3 and nav:Rotate(1)==3)
print("Latest alert, cycling, and same-price restock passed")
