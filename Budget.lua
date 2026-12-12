-- Search budget over a rolling 60 s window: at most 99 searches in all, at most 40 by the idle refresh.
local _, ns = ...

local Budget = {}
Budget.__index = Budget

function ns.NewBudget(limits)
	return setmetatable({ total = limits.SEARCHES_PER_MINUTE, idle = limits.IDLE_PER_MINUTE,
		reserve = limits.IDLE_RESERVE or 0, stamps = {} }, Budget)
end

function Budget:Prune(now)
	local s, keep = self.stamps, {}
	for i = 1, #s do
		if now - s[i].at < 60000 then
			keep[#keep + 1] = s[i]
		end
	end
	self.stamps = keep
end

function Budget:Count(now, kind)
	self:Prune(now)
	if not kind then
		return #self.stamps
	end
	local n = 0
	for _, s in ipairs(self.stamps) do
		if s.kind == kind then n = n + 1 end
	end
	return n
end

-- kind is "press", "idle" or "pace" (the watch filling the minute in buy mode: only the total limits it).
function Budget:Allows(now, kind)
	if self:Count(now) >= self.total then
		return false
	end
	if kind == "idle" and (self:Count(now, "idle") >= self.idle or self:Count(now) >= self.total - self.reserve) then
		return false
	end
	return true
end

function Budget:Spend(now, kind)
	self.stamps[#self.stamps + 1] = { at = now, kind = kind }
end
