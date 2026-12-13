-- Purchase lots stay with one character. Money is integer copper.
local _, ns = ...
local Ledger = {}
Ledger.__index = Ledger

function ns.NewLedger(db, owner)
	db.ledgers = db.ledgers or {}
	local book = db.ledgers[owner] or {lots={}, unmatched={}}
	db.ledgers[owner] = book
	book.session = (book.session or 0)+1
	return setmetatable({book=book},Ledger)
end

function Ledger:Buy(id,q,cost,steady,at)
	self.exposure=nil
	local lots = self.book.lots
	lots[#lots+1] = {id=id, q=q, cost=cost, steady=steady, at=at,
		forecast=ns.Order.Margin(steady,q,cost), session=self.book.session,
		pending=q, mail=0, bags=0, active=0, returns=0, sold=0, lost=0, events={}, sales={}}
	return #lots
end

local moves = {
	mail={"pending","mail"}, bags={"mail","bags"}, post={"bags","active"},
	returned={"active","returns"}, reclaim={"returns","bags"},
}

local function whole(n)
	return n and n>=0 and n<=999999999999 and n==math.floor(n)
end

-- Explicit lot and sale indices prevent guessing a match from an item name.
function Ledger:Record(action,index,q,money,at)
	local book = self.book
	if action=="unmatched" and whole(index) then
		book.unmatched[#book.unmatched+1]={net=index,at=at,session=book.session}
		return true
	end
	local lot = book.lots[index]
	if not lot or not whole(q) or q<1 or at < lot.at then return false end
	local move = moves[action]
	if move then
		if lot[move[1]]<q then return false end
		lot[move[1]]=lot[move[1]]-q
		lot[move[2]]=lot[move[2]]+q
		if action=="post" then
			if lot.active==q then lot.postAt=at
			elseif lot.postAt~=at then lot.postAt=nil end
		end
	elseif action=="loss" then
		lot.lost=lot.lost+q
	elseif action=="cost" and not lot.cost then
		lot.cost=q
		lot.forecast=ns.Order.Margin(lot.steady,lot.q,q)
	elseif action=="sale" and q<=lot.active and whole(money) then
		local sales=lot.sales
		sales[#sales+1]={q=q,net=money,at=at,postAt=lot.postAt,offset=lot.sold}
		lot.active,lot.sold=lot.active-q,lot.sold+q
	elseif action=="collect" then
		local sale=lot.sales[q]
		if not sale or sale.collected or at<sale.at then return false end
		sale.collected=at
	else
		return false
	end
	self.exposure=nil
	lot.events[#lot.events+1]={action=action,n=q,at=at,money=money}
	return true
end

-- Cumulative allocation telescopes, even when a lot cannot divide evenly.
local function share(total,n,start,q)
	return math.floor(total*(start+q)/n)-math.floor(total*start/n)
end

-- Rebuild once per ledger change instead of rescanning all sales per visible row.
function Ledger:Exposure(id)
	if not self.exposure then
		local totals={}
		for _,lot in ipairs(self.book.lots) do
			if lot.sold<lot.q and totals[lot.id]~=false then
				if lot.cost then
					totals[lot.id]=(totals[lot.id] or 0)+share(lot.cost,lot.q,lot.sold,lot.q-lot.sold)
				else totals[lot.id]=false end
			end
		end
		self.exposure=totals
	end
	if self.exposure[id]==false then return nil end
	return self.exposure[id] or 0
end

function Ledger:Totals(id,sessionOnly)
	local t={spent=0,forecast=0,matched=0,realized=0,uncollected=0,exposure=0,lost=0,unmatched=0}
	for _,lot in ipairs(self.book.lots) do
		if (not id or id==lot.id) and (not sessionOnly or lot.session==self.book.session) then
			if lot.cost then
				t.spent=t.spent+lot.cost
				t.exposure=t.exposure+share(lot.cost,lot.q,lot.sold,lot.q-lot.sold)
			else t.unknown=true end
			if lot.forecast then t.forecast=t.forecast+lot.forecast else t.incomplete=true end
			t.lost=t.lost+lot.lost
			t.realized=t.realized-lot.lost
			for _,s in ipairs(lot.sales) do
				if not s.collected then
					t.uncollected=t.uncollected+s.net
				elseif lot.cost then
					t.realized=t.realized+s.net-share(lot.cost,lot.q,s.offset,s.q)
					if lot.forecast then t.matched=t.matched+share(lot.forecast,lot.q,s.offset,s.q) end
				end
			end
		end
	end
	for _,u in ipairs(self.book.unmatched) do
		if not sessionOnly or u.session==self.book.session then t.unmatched=t.unmatched+u.net end
	end
	return t
end

function Ledger:Report(say)
	local function value(n) return n and (n.."c") or "unknown" end
	for i,l in ipairs(self.book.lots) do
		say(("#%d item %d x%d paid %s Steady %s forecast %s | pending/mail/bags/posted/return %d/%d/%d/%d/%d"):format(
			i,l.id,l.q,value(l.cost),value(l.steady),value(l.forecast),l.pending,l.mail,l.bags,l.active,l.returns))
		for j,s in ipairs(l.sales) do
			say(("Sale %d x%d net %dc | post to sale %s | sale to collection %s"):format(j,s.q,s.net,
				s.postAt and ((s.at-s.postAt).."s") or "unknown",s.collected and ((s.collected-s.at).."s") or "pending"))
		end
	end
	for _,u in ipairs(self.book.unmatched) do say("Unmatched payout "..value(u.net).." at "..u.at) end
	for _,session in ipairs({true,false}) do
		local t=self:Totals(nil,session)
		say((session and "Session buys" or "All buys")..(" (copper) spent %d forecast %d | collected forecast %d realized %d | lost %d uncollected %d exposure %d unmatched %d"):format(
			t.spent,t.forecast,t.matched,t.realized,t.lost,t.uncollected,t.exposure,t.unmatched)..
			((t.unknown or t.incomplete) and " (partial, missing cost or Steady)" or ""))
	end
end
