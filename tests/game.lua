-- No game client. All outbound APIs except a captured PostCommodity are absent.
local ns,frame,lines,posted={},{},{},{}
local function noop() end
CreateFrame=function() return frame end
frame.RegisterEvent=noop
frame.SetScript=function(self,event,fn) self[event]=fn end
time=function() return 1800000000 end
date=function() return "test" end
debugprofilestop=function() return 1000 end
UnitGUID=function() return "test-character" end
local realm
GetRealmName=function() return realm end
UnitFactionGroup=function() return "Horde" end
GetMoney=function() return 100000 end
SlashCmdList={}
strtrim=function(s) return s end
DEFAULT_CHAT_FRAME={AddMessage=function(_,s) lines[#lines+1]=s end}
GobblinBuyDB={seeded=true,items={{id=14047,checked=true}}}
C_AuctionHouse={
	IsThrottledMessageSystemReady=function() return true end,
	PostCommodity=function(...) posted[#posted+1]={...}; return false end,
	GetNumCommoditySearchResults=function() return 2 end,
	GetCommoditySearchResultInfo=function(_,i)
		if i==1 then return {quantity=1,unitPrice=490,numOwnerItems=0} end
		return {quantity=8,unitPrice=500,numOwnerItems=1}
	end,
}
NUM_BAG_SLOTS=0
Enum={BagIndex={ReagentBag=5}}
C_Container={GetContainerNumSlots=function(bag) return bag==5 and 1 or 0 end,
	GetContainerItemInfo=function() return {itemID=14047,stackCount=12} end}
ItemLocation={CreateFromBagAndSlot=function(_,bag) assert(bag==5); return "bag" end}
for file in io.lines("GobblinBuy.toc") do
	if file:match("%.lua$") then assert(loadfile(file))("GobblinBuy",ns) end
end
ns.Panel={Build=noop,KeysChanged=noop,Open=noop,MarkDirty=noop,Close=noop}
ns.Prospects={Build=noop}
frame:OnEvent("ADDON_LOADED","GobblinBuy")
assert(ns.engine and GobblinBuyDB.auctionPrices["test-character"])
frame:OnEvent("AUCTION_HOUSE_SHOW")
local e=ns.engine
e.drops.Steady=function() return 600 end
e.drops.CanAlert=function() return false end
frame:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED",14047)
assert(e:TierPlan(14047,1000).quantity==8 and e.ownedLow[14047].price==500)
local cmd=SlashCmdList.GOBBLINBUY
cmd("bait 10")
assert(e.postPreview.price==540 and #posted==0)
e:Post()
assert(#posted==0)
e:SetDryRun(false)
cmd("bait 10")
e:Post()
assert(#posted==1 and posted[1][2]==1 and posted[1][3]==1 and posted[1][4]==540)
cmd("repost 2 12s")
assert(e.postPreview.hold)
e:Post()
assert(#posted==1)
e.ledger:Buy(14047,2,800,600,time())
cmd("ledger mail 1 2")
cmd("ledger bags 1 2")
cmd("lot 1 2")
assert(e.postPreview.net==338 and not e.postPreview.hold)
e:Post()
assert(#posted==2 and posted[2][3]==2 and posted[2][4]==599)
cmd("history")
GetInboxNumItems=function() return 1 end
GetInboxInvoiceInfo=function() return "seller","Runecloth",nil,nil,nil,20,50,nil,nil,nil,2 end
GetInboxHeaderInfo=function() return nil,nil,nil,nil,970 end
cmd("inbox")
assert(lines[#lines]:find("unlinked payout 950c"))
cmd("ledger unmatched 950")
assert(e.ledger:Totals().unmatched==950)
cmd("bait")
frame:OnEvent("AUCTION_HOUSE_CLOSED")
e:Post()
assert(#posted==2)
print("Game adapter, dry-run, undercut, bait, Hold, lot repost, invoice and close passed")
