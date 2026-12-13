# GobblinBuy flip workflow and acceptance audit

Local feature/resizable-toolbar, base 714f55b. The TOC still reports 0.1.27.10, interface 16001. No client build verified. Existing uncommitted Steady persistence, panel, settings, tests and docs were present. Baseline auction-prices and payout passed via Lua 5.1. No live orders, posts, pushes or publishing. This is a local experiment. Existing Auto confirmation and Watch remain, so the deliberate-click release gate in blizzard-addon-policy.md is open.

## Operation

- Global headers set Discount, Leave Behind and Min net (copper per transaction). Arrows or typed amounts override per row, Reset inherits. Grey means inherited. Discount starts at the existing 5% minimum. Leave Behind starts at 1 and cannot go below 1. Old Min and Order % values are ignored. Min net starts at 1c. Relist c is a global reserve per transaction, initially 0c because no deposit amount was supplied. Set it for your expected lost deposits. Max is in copper under History / Max, 0 disables the warning.
- Current Low is the most recent observed ask, including yours. Alert Price freezes at a dispatched drop alert. Steady remains the five-minute median after 30 seconds of observations. The existing drop alert tests for 5% resale profit after fees. A buy independently checks the discount cap and minimum net, without requiring an alert. Expected net is quantity times (Steady minus 1c), less a 5% fee rounded up on the transaction, total purchase cost and relist reserve. This is an estimate. The ledger forecast excludes the reserve.
- Read the item and use the existing buy control. The plan uses only the cheapest price, combines equal prices, subtracts the greater of owned units and Leave Behind, then caps by available funds. A stale read (2s), changed quote, replacement detail, contradictory summary or unsupported plan requires a new read on the next press. No follow-up reuse after buying. A server change invisible to the client can still remove the reserve before execution. The quote has no remaining-depth guarantee.
- Price filter toggles a 10s minimum Current Low on the watchlist. It does not rank volume or change buy rules. Default order is the saved list. Click a header again to reverse. Five completed minute buckets of observed Steady supply trend. At least three of four moves including the last must agree with the net direction. A gap over a minute resets the signal. Falling dims the row only.
- Select the item and type `/gb repost 4 19s60c` for four units costing 19s60c total, or `/gb lot 1 4` for four bag units from lot 1. Review quantity, unit ask and Hold in the title bar. `/gb bait 10` saves a 10% discount from Steady and previews one unit. Bait x1 reuses it. Only the separate Post click submits, after rechecking Steady, limits, selection, AH readiness and one unlocked stack. Preview expires after 15s. Dry Run blocks posting. Duration argument 1 selects the shortest Forever listing (2 hours). The preview uses the client label when available. No automatic second confirmation or retry. Verify in My Auctions before recording a post. Mine and Undercut use the lowest owned price from item details for 15 seconds. They cannot distinguish a deliberately posted bait from another owned unit.
- `/gb flips` shows commands. `/gb ledger` prints numbered purchase lots, sales, session-buy and all-buy totals. Sessions start on addon load and group by purchase session. Success plus matching debit verifies cost, including a wallet update within 2s before another confirmation. Unknown costs leave totals partial. `/gb ledger cost 1 1960` fills an unknown cost from a verified receipt. Gold-only timeout inference does not create a confirmed lot.
- `/gb inbox` inspects visible invoices without collecting. Seller cash less returned deposit is already net. Treat unlinked invoices as candidates, never add a second fee. The ledger requires explicit reconciliation. Enter each movement once, when observed. Times are entry times. Multiple indistinguishable active posting times leave post-to-sale unknown. Unmatched entries are separate, never automatically allocated. This is a record of tracked purchases, not a census of untracked inventory.
- Example for lot 1, in order, after each corresponding event

```
/gb ledger mail 1 4
/gb ledger bags 1 4
/gb lot 1 4
/gb ledger post 1 4
/gb ledger returned 1 1
/gb ledger loss 1 10
/gb ledger reclaim 1 1
/gb ledger sale 1 2 1100
/gb ledger collect 1 1
/gb ledger unmatched 900
```

The last two numbers for sale are units and net copper. Collect takes a lot and its sale index. Loss is actual forfeited copper. Unmatched is a separate unrelated payout. Exposure is the remaining unsold share of purchase cost, including pending delivery. Sale removes exposure immediately. Collection realizes the matched cost and net. Cumulative integer allocations avoid copper drift. Recorded losses are charged to the lot once.

## External context

[TSM 4.15](https://tradeskillmaster.com/news/tsm-4-15-brings-wow-forever-support-plus-new-desktop-app-1180) supports Forever. [Realm price sources](https://support.tradeskillmaster.com/en_US/custom-strings/which-price-sources-can-i-use-and-what-do-they-mean) describe snapshot buyout and modeled market data that can lag by 30 minutes or more. [Regional sales](https://support.tradeskillmaster.com/custom-strings/which-value-sources-can-i-use-and-what-do-they-mean) are pooled averages. No verified seven daily house counts or exact local AppSync freshness. No TSM input to buy logic.

[TK's feed](https://auctionhouse.tk.gg/data/) already provides hourly series and UTC candles. No scanning daemon. History / Max displays TK us-2-113 (US PvP Horde) even when viewed from another market. The age is the latest item snapshot, not an individual sale age. The proposed 24h and 7d prices divide summed inferred trade value by summed inferred units over available hours in each rolling window, rounded to copper. Zero volume gives missing. Est. Sold/Day uses daily vol for the previous seven completed UTC days. Require 24 hourly observations per day and seven numeric counts. Incomplete coverage shows missing, observed zero stays zero. /gb history lists the seven slots. No interpolation. The bundled four-item snapshot at 2026-12-12 23:30:02 UTC has two incomplete days per item. Runecloth prices were 505c and 503c, with daily slots 99733, 121913, 109441, missing, 114459, missing, 96821. No numeric seven-day average claimed.

Run the importer outside WoW from the repository with the whole desired item list. It replaces History.lua only after all responses validate. Copy the refreshed file into the installed addon and reload. No schedule is installed. Respect TK's hourly limit. No game traffic.

## Reproduction

PowerShell from the workspace. The history import uses the network and is separate from offline tests.

```powershell
Set-Location GobblinBuy
& 'C:/Program Files/Blender Foundation/Blender 5.1/5.1/python/bin/python.exe' tools/history.py 8170 4304 13463 14047
& 'C:/Program Files/Blender Foundation/Blender 5.1/5.1/python/bin/python.exe' tools/check.py
git diff --check
```

The runner uses Lua 5.1 or the local OBS lua51.dll and executes all five tests/*.lua suites independently plus tests/history.py. Baseline failures none. During implementation a panel syntax error was corrected and the direct Python HTTP request returned 403. The Windows client succeeded. Final checks passed with only a Git line-ending warning for the existing Drops.lua work.

## Final audit after fixes

Passed means demonstrated by the cited fixture or inspection within the stated scope. No in-game claim. A = auction-prices.lua, F = flips.lua, G = game.lua, P = payout.lua, W = walkthrough.lua, H = history.py under tests.

| Requirement | Result | Evidence |
|---|---|---|
| Version, tree, existing settings and tests, local-only work | Passed | Initial status and TOC, A and P before and after, old values ignored in F |
| Current Low, frozen Alert Price, median, 30s warmup, five-minute persistence | Passed | A, F, W and unchanged Drops median |
| One unit, two units, other eligible tiers, lone undercut and own units | Passed | F, G, W, Order.Plan |
| Freshness, changed quote, contradictory market, no follow-up reuse, Dry Run | Passed | A, F, G, W capture searches, confirmations and posts |
| Last-moment undisclosed tier depletion, live quote semantics | Not verified | No server-side reserve capability established |
| Discount, Leave Behind, profit, resets, inactive styling | Passed | F, A widget assertions and shared limit controls |
| Fees, copper rounding, allowance, floor, no Steady, Hold and changed repost | Passed | F, G, W and A |
| Separate drop rule and 10s watchlist view | Passed | Drops.IsDrop, Engine.Shown and F |
| Manual repost, exact one bait, saved discount, preview expiry and close guard | Passed | G, F, Engine.Post and Panel.Post button inspection |
| Live ownership indicator and post result | Not verified | G proves ownership input only. Requires actual client, duration and additional confirmation checks |
| Sort, reverse, numeric missing last, persisted choice | Passed | F and shared Engine.Column comparator |
| Sustained trend, dim and recover, advisory only | Passed | F and A |
| TSM scope and TK gap research | Passed | Linked publications and live four-item import |
| Local TSM freshness and complete seven-day coverage | Not verified | No local snapshot validation, two incomplete days |
| Context prices, attribution, age, estimated sales and missing days | Passed | H, F, G, History.lua and panel source label |
| Per-buy freeze, spending, forecast and duplicate suppression | Passed | W and P, matching delayed debit in W |
| Partial sales, actual losses, unmatched, net collected vs pending, timing | Passed | W and G, explicit ledger records |
| Automatic mail, auction and bag reconciliation | Not verified | Manual entry required. Invoice lookup is read-only. No automatic linkage claimed |
| Exposure once across locations, no sold mail, inherited Max, reset and advisory warning | Passed | W, F, A and Panel.Refresh |
| Live panel fit, protected actions, client events, real fee rounding, turnover profit | Not verified | No live testing. Not measured |
| Full regression and dry walkthrough | Passed | Five Lua suites plus H. Four bought for 1960c, 316c forecast. Two sold for 1100c net, 158c comparable forecast, 110c realized after 10c loss, 980c remaining, 900c unmatched |

## Research only

Offload vs Hold remains separate. Explore only for an actual estimated loss at Steady minus one, using the loss, fee-adjusted break-even, trend and historical volume. Price-floor resets remain separate research into clearing quantities, capital at risk, fees, lost deposits, refill and sales rate. Neither changes the reserve or normal posting path.
