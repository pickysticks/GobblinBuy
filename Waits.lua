-- Every named wait and limit in one place (milliseconds unless named otherwise).
-- The numbers are the old addon's, measured on the user's client: starting points, change them here.
local _, ns = ...

ns.WAITS = {
	READ_NO_ANSWER = 2500,      -- no rows within this of a press's read: the read is given up (the old addon: 0.8 to 2.5 s)
	ASK_NO_PRICE = 3000,        -- no price within this of an ask: the ask is given up
	CONFIRM_NO_ANSWER = 4000,   -- no answer within this of a confirm: the button is free
	GOLD_CHECK_AFTER = 2000,    -- after a confirm timeout, the gold says whether it went through
	LAST_GUARD = 12000,         -- anything still busy after this is freed
	DROP_REUSE_READ = 2000,     -- after a dropped ask, the next press re-asks from a read younger than this
	DROP_IS_CONFIRM = 1500,     -- a drop within this of a confirm is taken as the confirm
	DROP_CONFIRM_SETTLE = 1500, -- ... and the gold settles it after this
	AFTER_PURCHASE_END = 450,   -- a press within this of a purchase's end sends nothing
	ASK_AFTER_BOUGHT = 600,     -- an ask waits this after a purchase that went through
	ASK_AFTER_DROP = 500,       -- an ask waits this after a dropped ask
	ASK_AFTER_REFUSED = 250,    -- an ask waits this after a refused price
	GHOST_HOLD = 120000,        -- a row still shown unchanged after a price said every unit under the cap was gone
	                            -- is left out of plans this long (legacy gap #11, user 2026-12-08)
	CAP_WHEEL_LOCK = 1500,      -- the cap box ignores the wheel this long after a press
	LIST_NO_ANSWER = 3000,      -- the watch's list search is answered within this long; a later update is someone else's
	QUIET_PRESS_LINE = 1000,    -- presses that send nothing: one line, then a count of the same kind for this long
	ERROR_AFTER_END = 2000,     -- an auction house error this soon after a purchase ended is logged with that purchase
	PACE_GAP = 607,             -- pace (see Engine:IdleRefresh): one search this long after the last, 99 in a minute
	PACE_PRESSING = 3000,       -- the user is "pressing" this long after a press: with buy mode on the watch sends
	                            -- nothing, only the user's own click-buy-refresh cycle runs (0.1.29, user 2026-12-08:
	                            -- "when i stop for 3 seconds, resume the background slow idle rate for passive ah
	                            -- scanning"; "nothing should change when you first detect a notch, idle rate stops,
	                            -- manual click-buy-refresh cycle only"). Was 300 ms.
	OTHER_USE_HOLD = 10000,     -- with buy mode off the watch sends nothing this long after a list update it did not ask
	                            -- for (the user's own search in the auction window)
}

ns.LIMITS = {
	SEARCHES_PER_MINUTE = 99,   -- all searches, every mode (user, 2026-12-08: raised from 80; the game states 100)
	IDLE_PER_MINUTE = 60,       -- of those, the watch's list search (user, 2026-12-08: raised from 40 for one a second)
	IDLE_RESERVE = 0,           -- none kept back from the watch: it stops while the user presses, so presses come first
	                            -- anyway, and a reserve left it silent for seconds after heavy pressing (user,
	                            -- 2026-12-08: the watch never slower than one a second when not pressing)
	ALERT_AT = 98,              -- searches in the minute that raise one chat line and a sound (user, 2026-12-08)
	ALERT_EVERY = 60000,        -- ms: at most one alert a minute
	-- drop detection and alerts (0.1.27.7, REQ-63/64; user 2026-12-11)
	STEADY_WINDOW = 300000,     -- ms: the steady price is the median lowest price of the last 5 minutes ("Median over the last 5 yes")
	PREVIEW_ROWS = 6,          -- listing tiers kept per item for the price pane
	STEADY_WARMUP = 30000,      -- ms: no steady price (so no drop) until an item has 30 s of prices in that window
	AH_CUT_PCT = 5,             -- the auction house's cut on a resale
	DROP_PROFIT_PCT = 5,        -- a drop resells 1c under the steady price for at least this much profit after the cut
	DROP_REALERT = 10000,       -- ms: each item alerts again every 10 s while its drop lasts ("never stops alerting when detected")
	DROP_STALE = 15000,         -- ms: a row stops flashing when no answer showed its drop for this long (group switched)
	PROSPECT_MIN_LISTED = 4000,
	LIST_MAX = 29,              -- items on the user's list (0.1.27.8, REQ-66; user 2026-12-11), 8 shown at a time -- an item not checked on the list becomes a prospect only with more than this many listed
	LOG_LINES = 20000,          -- step-log lines kept over a reload (user, 2026-12-08: raised from 3000 for long runs;
	                            -- about half an hour of pressing)
	LEVELS_LOGGED = 6,          -- a levels line names this many prices at or under the cap
	TRY_RECORDS = 2000,         -- try records kept over a reload (one for each ask)
	MARK_CHARS = 120,           -- a /gb mark note is cut at this many characters
	IDLE_INTERVAL_MIN = 1,      -- seconds (0.1.27.5, user 2026-12-11: "I'd like a toggleable background search 1s rate,
	                            -- toggled off I use hotkey". The background search is off at every load; when switched
	                            -- on it searches every 1 s. Was 3 in 0.1.27.4, 1 in 0.1.27.3; scrolling still silences
	                            -- it, see PACE_PRESSING)
	IDLE_INTERVAL_MAX = 1,      -- held at 1 s (was 3)
}
