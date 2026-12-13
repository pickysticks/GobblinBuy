# Blizzard addon policy reference

Sources checked December 12, 2026. Baseline reviewed from source is GobblinBuy 0.1.27.10. Use this note during planning and code review. Recheck the linked sources before releasing changes to purchases or Watch, or when adding support for a new WoW client or build.

## Blizzard's published guidance

- The Blizzard EULA prohibits unauthorized software that automates control of a game or platform feature. [Blizzard EULA, License Limitations](https://www.blizzard.com/en-us/legal/08b946df-660a-40e4-a072-1fbde65173b1/blizzard-end-user-license-agreement)
- WoW addons must be free, with source freely viewable by the public and free of obfuscation. Keep ads, in-game donation requests, and objectionable material out of the addon. Addons must follow the ToU and EULA and avoid negative effects on realms or other players. Blizzard reserves the right to disable addon functionality. [WoW UI Add-On Development Policy](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534)
- Blizzard's 2020 Auction House explanation identifies rapid addon scans and high-volume buying and relisting as behaviors the throttle targets. GobblinBuy's 99-searches-per-minute budget comes from its own code. The Blizzard post establishes no approved request rate for the target client. [Blizzard's Auction House throttling explanation](https://us.forums.blizzard.com/en/wow/t/auction-house-much-slower-today-june-16/556722/13)

## GobblinBuy release gates

These are project criteria for future releases.

| Area | Acceptance criterion |
| --- | --- |
| Purchase confirmation | Require a fresh, deliberate click after displaying a valid quote with item, quantity, and total. Scripted tests show zero confirmations from scroll, quote events, timers, retries, or Dry Run. Migrate saved self-confirm settings to explicit confirmation. |
| Client restrictions | Use the exposed in-game API and honor action restrictions and throttling. A blocked purchase action ends with a clear message. Use Blizzard's native purchase UI if addon confirmation is restricted. |
| Auction House traffic | Use manual refresh as the baseline. Drop throughput targets. Review request volume and target-client behavior before shipping background Watch. If retained, Watch is opt-in and sends zero background requests while disabled, the Auction House is closed, the client is throttled or unready, or a previous request is pending. |
| Distribution | Check that the release is free, its source is publicly readable, and its UI meets the addon policy. |

## Verification history

| Date | Scope | Status |
| --- | --- | --- |
| 2026-12-12 | Blizzard sources linked above | Reviewed |
| 2026-12-12 | GobblinBuy 0.1.27.10 source | `Engine.lua` contains event-driven self-confirm and optional pace behavior. `Panel.lua` routes the buy button's mouse wheel into the purchase flow. The release gates above are pending. |
| Pending | WoW client and build | Record the exact build and test evidence for permitted API actions, native confirmation fallback, and throttle handling. No live build has been verified. |

Open questions for the target build include which purchase actions addons may call directly and whether the proposed Watch cadence is suitable. Start purchase validation with simulated quotes and record the scenario, client build where applicable, result, and evidence.
