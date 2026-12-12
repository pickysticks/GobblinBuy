-- Step-by-step log, saved over a reload and capped at LIMITS.LOG_LINES (oldest dropped). The oldest
-- are dropped a tenth of the cap at a time, so a full log is not moved on every line: it holds
-- between the cap and the cap plus a tenth.
-- Lines hold what the addon read and did: no character, realm or account names.
-- Times are whole milliseconds since the session started, so they print the same everywhere.
local _, ns = ...

local Log = {}
Log.__index = Log

function ns.NewLog(store, cap, now, stamp)
	local self = setmetatable({ lines = store, cap = cap, t0 = now }, Log)
	self:Add(now, "session", "start=" .. stamp)
	return self
end

function Log:Add(now, kind, text, ms)
	local line = string.format("+%d %s", math.floor(now - self.t0 + 0.5), kind)
	if text and text ~= "" then
		line = line .. " " .. text
	end
	if ms then
		line = line .. string.format(" ms=%d", math.floor(ms + 0.5))
	end
	local lines = self.lines
	lines[#lines + 1] = line
	local extra = #lines - self.cap
	if extra >= math.max(1, math.floor(self.cap / 10)) then
		for i = 1, #lines - extra do
			lines[i] = lines[i + extra]
		end
		for i = #lines, #lines - extra + 1, -1 do
			lines[i] = nil
		end
	end
	return line
end
