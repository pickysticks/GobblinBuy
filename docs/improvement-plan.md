# GobblinBuy addon and UI improvement plan

**Goal** — Help players evaluate Auction House opportunities and make deliberate commodity purchases with minimal extra Auction House traffic.

**Baseline** — GobblinBuy 0.1.27.10. Findings are from source review. The exact WoW client build and live API behavior still need verification. Use the [Blizzard policy reference](blizzard-addon-policy.md) for release review.

## Baseline and proposed changes

| Area | Current behavior | Planned change |
|---|---|---|
| Purchase flow | Click or scroll advances the flow. The default mode can confirm a qualifying quote when the server event arrives. See `Panel.lua:168` and `Engine.lua:1409`. | Separate **Request quote** and **Confirm purchase**. Require a fresh click after showing item, quantity, and total. Migrate saved self-confirm settings. Use the native purchase UI if addon confirmation is restricted. |
| Pricing and quantity | The unit cap governs buying eligibility. Order % sizes the plan from eligible supply. Steady price drives drop detection. See `Order.lua:48` and `Drops.lua`. | Label unit cap, planned quantity, estimated margin, and quoted total. Show when an estimate is warming up or stale. |
| Searches | Optional Watch polls in the background. Pace mode can use the addon's search budget. See `Engine.lua:1622`. | Baseline on manual refresh, retire pace mode, and hold Watch out of the first candidate pending separate review. |
| Outcomes and alerts | The engine logs attempts and reasons. The panel and Prospects display market signals. See `Engine.lua:541` and `Prospects.lua`. | Show the outcome and next action in the panel. Evaluate alert changes with recorded or simulated results. |

## Success scorecard

Numeric baselines are **not measured**. Run the same scenarios on the baseline and each candidate. Add evidence links as checks run.

| ID | Target | Measurement and evidence | Status |
|---|---|---|---|
| S1 | 100% of confirmation attempts follow a fresh click on a visible, valid quote. Zero from scroll, quote events, timers, retries, or Dry Run. | Simulate engine calls and exercise panel inputs. Include stale quotes, double-clicks, changed item or cap, insufficient gold, and over-allowance. Attach test results. | Release gate. Source review found a baseline failure. |
| S2 | Zero bypasses of protected actions or throttling. Blocked actions end with clear feedback and a manual path where available. | Simulate blocks and verify the supported flow on the target build. Record the build, result, and native fallback. | Release gate. Build unverified. |
| S3 | Zero background requests in the first candidate. If Watch returns, zero while disabled, closed, throttled, unready, yielding to manual browsing, or awaiting a prior request. | Count calls at the API boundary. For a Watch candidate, also report requests per useful opportunity and throttled requests per 100 searches. | Release gate. Not measured. |
| S4 | At least 90% first-attempt accuracy identifying item, cap, quantity, quoted total, and which action spends gold. First-time setup to a valid dry-run quote in under 60 seconds. | Give testers a commodity and cap. Record per-question accuracy, times, and confusion. | Usability target. Not measured. |
| S5 | Under 150 ms p95 from valid input to visible local feedback. Every scripted dry-run attempt ends in an understandable outcome. | Timestamp input and panel render. Measure server quote latency separately. Attach timings and outcome screenshots or state traces. | Quality target. Not measured. |
| S6 | After baselining, 20% fewer repeat alerts for unchanged opportunities, with all opportunities testers marked useful still surfaced. | Replay the same listings and compare repeat alerts and missed useful items. | Quality target. Not measured. |

## Buy panel draft

Keep the selected commodity, unit cap, and Order % visible across states. Label estimates explicitly and reserve **Quoted total** for the server quote.

| State | Main information | Primary action |
|---|---|---|
| Ready | Item, cap, Order %, and planned quantity when known | **Request quote** |
| Waiting | Requested quantity and waiting status | Disabled while pending |
| Quoted | Item, quoted quantity, quoted total, and Dry Run status | **Confirm purchase** or **Open Auction House** if native confirmation is required. In Dry Run, show the simulated outcome with purchase disabled. |
| Blocked or expired | Specific reason and available next step | **Request new quote** when available |
| Completed | Purchased quantity and total, or failure reason | **Done** |

## Milestones

| Milestone | Exit criteria |
|---|---|
| M0 — Establish the baseline | Reproduce auto-confirm and scroll behavior in simulation. Record the target client and build, manual-refresh traffic baseline, and first usability walkthrough. Mark remaining live checks pending. |
| M1 — Restore deliberate control | S1 and S3 pass in simulation. Saved settings cannot re-enable self-confirm or pace. S2 has target-build evidence for the supported purchase path and blocked-action handling. |
| M2 — Improve the buy panel | The panel covers every state above. S4 and S5 meet their targets, or approved revisions are recorded in the scorecard. |
| M3 — Improve discovery and review release | S6 passes against the replay baseline. Record policy sources, build, and release evidence. Any Watch proposal has a separate ship or defer decision. |

## Backlog

Use the stable IDs in issues and PRs. Track **Open → In progress → In review → Verified** and attach evidence before marking an issue verified. Sizes are relative estimates.

| ID and issue | Milestone | Priority / size | Acceptance criteria | Metric / dependencies | Status |
|---|---|---|---|---|---|
| GB-01 — Build the baseline scenario runner | M0 | P0 / M | Use a fake Auction House and clock for valid quotes, rejections, timeouts, blocked calls, and throttling. Capture API calls and reuse scenarios before and after changes. | S1–S6 | Open |
| GB-02 — Require explicit purchase confirmation | M1 | P0 / M | Remove self-confirm, migrate saved settings, make purchase controls click-only, invalidate quotes on item or purchase-setting changes, and recheck guards before one confirmation attempt per quote. | S1 · GB-01 | Open |
| GB-03 — Make manual refresh the baseline | M1 | P0 / S | Remove pace controls and ignore saved pace settings. Keep Watch disabled in the first candidate even with old settings. Manual refresh respects readiness and pending requests. | S3 · GB-01 | Open |
| GB-04 — Verify API behavior and native fallback | M1 | P0 / M | Record exact client and build. Verify the permitted purchase path, blocked-action feedback, and native handoff where required. Keep an unverified purchase path unavailable for release. | S2 · GB-02 | Open |
| GB-05 — Make purchase state and cost readable | M2 | P1 / M | Implement the panel states with visible cap, quantity, and quote total. Communicate pending, declined, expired, and completed states without relying on color alone. | S4, S5 · GB-02 | Open |
| GB-06 — Measure onboarding and local feedback | M2 | P1 / S | Run identical first-time tasks on baseline and candidate. Record accuracy, time, and local render latency. Fix the largest points of confusion. | S4, S5 · GB-05 | Open |
| GB-07 — Reduce alert repeats and clarify Prospects | M3 | P1 / M | Show observed price, estimated steady price, freshness, and reason for flagging. Suppress unchanged repeats while surfacing meaningful price changes. Verify with replay. | S6 · GB-01 | Open |
| GB-08 — Decide whether Watch returns | M3 | P2 / M if approved | Compare value against manual refresh. If retained, make Watch opt-in, verify pause and backoff scenarios, and record requests per useful opportunity. Defer if evidence is inconclusive. | S2, S3 · GB-03, GB-04, GB-07 | Open |
| GB-09 — Record release evidence | M3 | P0 / S | Attach the scorecard, target build, and release checks. Recheck the official sources and verify free distribution and publicly readable source. | Release gates · M1–M3 | Open |

Start with **GB-01**, **GB-02**, and **GB-03**.
