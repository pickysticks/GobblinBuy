-- Search groups (0.1.27.7, REQ-63/65; user 2026-12-11): what the background search and the refresh key search
-- besides the user's own list, picked from the panel's search menu. The first pool came from TSM's region data
-- (3s+, 500+ sold a day, no gear, meat or fish); the user's 17:30 run kept the 33 items that always had more
-- than 4000 listed ("keep all 33 prospects"). These 33 also start the prospects window. "Other" holds the
-- prospects found later (Engine:GroupIDs). Names are for reading only; the game gives the real ones.
local _, ns = ...

ns.GROUPS = {
	{ key = "list", name = "My list", ids = {} },
	{ key = "herbs", name = "Herbs", ids = {
		13463, -- Dreamfoil
		13465, -- Mountain Silversage
		13466, -- Plaguebloom
		13467, -- Icecap
		8846,  -- Gromsblood
		8839,  -- Blindweed
		8845,  -- Ghost Mushroom (over 4000 listed in 94% of answers)
		8838,  -- Sungrass
		4625,  -- Firebloom
		8836,  -- Arthas' Tears
		3356,  -- Kingsblood
		2452,  -- Swiftthistle
		3821,  -- Goldthorn
		3369,  -- Grave Moss
		249274, -- Stranglevine (Forever)
	} },
	{ key = "leather", name = "Leather & cloth", ids = {
		14047, -- Runecloth
		4338,  -- Mageweave Cloth
		4234,  -- Heavy Leather
		4304,  -- Thick Leather
		8170,  -- Rugged Leather
		248825, -- Fel Leather (Forever)
		15408, -- Heavy Scorpid Scale
	} },
	{ key = "ore", name = "Ore, bars & stone", ids = {
		2772,  -- Iron Ore
		10620, -- Thorium Ore
		3575,  -- Iron Bar
		3859,  -- Steel Bar
		3860,  -- Mithril Bar
		12359, -- Thorium Bar
		2838,  -- Heavy Stone
	} },
	{ key = "enchanting", name = "Enchanting", ids = {
		16204, -- Illusion Dust
		11137, -- Vision Dust
		11176, -- Dream Dust
		11083, -- Soul Dust
	} },
	{ key = "other", name = "Other", ids = {} }, -- prospects found later; filled from the saved prospects
}

function ns.Group(key)
	for _, g in ipairs(ns.GROUPS) do
		if g.key == key then return g end
	end
end

-- The group an item starts in, or "other".
function ns.GroupOf(id)
	for _, g in ipairs(ns.GROUPS) do
		for _, x in ipairs(g.ids) do
			if x == id then return g.key end
		end
	end
	return "other"
end
