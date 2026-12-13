local ns = {}
for file in io.lines("GobblinBuy.toc") do
	if file:match("%.lua$") and file~="Game.lua" then assert(loadfile(file))("GobblinBuy",ns) end
end
local now, cash, confirmations, posts, searches = 40000,100000,0,0,0
local env={
	now=function() return now end, epoch=function() return 1700000000+math.floor(now/1000) end,
	stamp=function() return "test" end, gold=function() return cash end,
	throttleReady=function() return true end, ahOpen=function() return true end,
	searchItem=function(id) assert(id==1); searches=searches+1 end,
	start=function(id,q) assert(id==1 and q==4) end,
	cancel=function() end,
	confirm=function(id,q) assert(id==1 and q==4); confirmations=confirmations+1 end,
	post=function(id,q,p) assert(id==1 and q==4 and p==599); posts=posts+1 end
}
local db={items={{id=1,checked=true}},watchOn=false}
local e=ns.NewEngine(env,db)
e:OnAuctionHouseShown()
e:SetBuyMode(true)
local steady=600
e.drops.Steady=function() return steady end
local function request()
	now=now+3000
	assert(e:Press()=="read")
	e:OnItemRows(1,{{unitPrice=490,quantity=5},{unitPrice=700,quantity=10,owned=1}})
	assert(e.ownedLow[1].price==700 and e.lowest[1].price==490)
	assert(e:Press()=="ask")
end
request()
e:OnPrice(490,1960)
assert(confirmations==0 and #e.ledger.book.lots==0)
e:SetDryRun(false)
request()
e:OnPrice(491,1964)
assert(confirmations==0)
request()
e:OnSummary({[1]={price=490,quantity=14}})
e:OnPrice(490,1960)
assert(confirmations==0)
request()
e:OnPrice(490,1960)
assert(confirmations==1 and searches==4)
e:OnPurchaseResult(true)
e:OnPurchaseResult(true)
local book=e.ledger
local l=book.book.lots[1]
assert(l and not l.cost and #book.book.lots==1)
cash=cash-1960
e:Tick()
assert(l.cost==1960 and l.forecast==316 and l.steady==600)
local t=env.epoch()
local function record(op,n,m)
	t=t+1
	assert(book:Record(op,1,n,m,t))
end
record("mail",4)
assert(book:Totals(1).exposure==1960)
record("bags",4)
assert(not book:Record("bags",1,4,nil,t))
local p=e:PreparePost(4,1960)
assert(p.net==316 and not p.hold)
e:Post()
assert(posts==1)
record("post",4)
record("returned",1)
assert(book:Totals(1).exposure==1960)
record("loss",10)
record("reclaim",1)
record("sale",2,1100)
local a=book:Totals(1)
assert(a.exposure==980 and a.uncollected==1100 and a.realized==-10)
record("collect",1)
assert(not book:Record("collect",1,1,nil,t))
assert(book:Record("unmatched",900,nil,nil,t))
local b=book:Totals(nil,true)
assert(b.unmatched==900 and b.spent==1960 and b.forecast==316)
assert(b.realized==110 and b.matched==158 and b.uncollected==0 and b.exposure==980)
assert(l.sales[1].postAt and l.sales[1].collected>l.sales[1].at)
steady=400
assert(l.steady==600 and l.forecast==316)
e:SetLimit(nil,"max",980)
assert(e:Column(db.items[1],"exposure",now)==e:Limit(db.items[1],"max"))
e:SetLimit(1,"max",2000)
assert(e:Limit(db.items[1],"max")==2000)
e:SetLimit(1,"max",nil)
assert(e:Limit(db.items[1],"max")==980)
book:Report(print)
local nextVisit=ns.NewEngine(env,db)
assert(nextVisit.ledger:Totals(nil,true).spent==0 and nextVisit.ledger:Totals(1).exposure==980)
print("Captured buy -> purchase mail -> bags -> repost -> return -> partial sale -> collection passed")
