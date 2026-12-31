# AHDB Reforged

Auction house prices, item history, sales, shopping lists and profession costs for WoW Forever. Maintained by pant4321, based on [AuctionDB by MooreaTV](https://github.com/mooreatv/AuctionDB). Licensed under LGPLv3. See LICENSE.

## Install or upgrade

RC12 targets WoW Forever. Everyone sharing guild prices needs RC12. Previous versions cannot exchange prices with RC12. Your personal history and settings carry forward. A recent RC11 guild cache with a known source converts automatically.

RC12 stops recording raw auctions for AHDBapp. Existing records remain subject to the saved data size limit. Use `/ahdb pause` in place of `/ahdb pausesell` and click Full Scan in place of `/ahdb deep`.

**Upgrading from AuctionDB or RC11** — Close WoW and run AHDB-Reforged.exe before starting RC12. The installer copies account and character saves under the new filename, keeps existing Reforged saves, and moves the old addon to Interface/AHDBReforged-Backup-*.

For a manual upgrade, close WoW, copy each AuctionDB.lua and AuctionDB.lua.bak in account and character SavedVariables folders to AHDBReforged.lua and AHDBReforged.lua.bak, then move the old AuctionDB addon outside AddOns. Keep the originals. Both addons use the same saved variable names, so only enable one.

For a fresh install, extract the Forever ZIP into _forever_/Interface/AddOns. Verify AHDBReforged/AHDBReforged.toc. In WowUp use Install from URL with https://github.com/pant4321/AHDB-Reforged and select the Beta channel.

Existing history is converted automatically on the next successful save. No migration command is required. After loading the update, use `/reload` and check `/ahdb storage` for the loaded history. Capacity is an estimate of the Lua constant limit, separate from history size on disk.

Before downgrading, use `/ahdb storage legacy` and exit immediately if the export is accepted. Verify the exported data and keep a backup before switching. Large histories may exceed the legacy limit. Older tools may be unable to read packed history.

## Everyday use

- `/ah` opens saved prices anywhere. Use `/ahreforged` if another addon owns the shortcut.
- `/ahdb` opens settings. The minimap button opens the database on left-click and settings on right-click.
- `/ahdb help`, `/ahdb help advanced` and `/ahdb help debug` list commands.
- Quick Scan skips weapons and armor and updates minimum prices for other categories when local data is 10 minutes old and while the AH stays open. Hold Shift when opening to skip automatic scans for that visit. Click Quick Scan anytime while idle. Click Full Scan for history and medians, once every 15 minutes.
- Hover over profession recipes for cost and minimum price. Right-click to add materials to a list. Set the tracker to Off, AH only or Always.
- Chat answers, peer price requests, trusted live searches and scan-ready alerts start disabled on new installations. Upgrades preserve existing choices.

Use `/ahdb craft` or **AHDB Leveling** to open the Professions tab. Use `/ahdb sales` or **AHDB Sales** to open Sales. Both tabs use the same filters and prices as `/ah`.

## Guild prices

AHDB asks once per character whether to share prices. If you opt in without a guild, sharing starts when you join one. Change your choice in **/ahdb > Advanced** or use `/ahdb guild on` and `/ahdb guild off`.

AHDB shares item IDs, minimums and quantities from your own faction Quick Scans and Full Scans, plus medians from Full Scans, over the hidden guild addon channel. Everyone in the guild can receive those broadcasts. AHDB never shares hover activity, shopping lists or sales records.

Check progress with `/ahdb guild`. Updated clients validate and display each section as it arrives. Trade goods and consumables take priority over equipment. If both clients have the same starting prices, the next scan can send just the changed fields and removed items. Otherwise AHDB sends a fresh snapshot. It checks the result before replacing your last good prices. Completed snapshots last up to 24 hours. RC4 caches lack a sender and are discarded on upgrade.

A **G** in the browser or **Guild AH** on a tooltip means the guild price is newer. Crafting costs and shopping lists use it too. Quick Scan prices do not include a median. Your own price history, suffix-specific gear and neutral AH stay separate. Only original scanners publish. Guildmates can report inaccurate prices, so check listings before trading.

- **Scanning** controls automatic quick scans. Guild snapshots do not start a full scan.
- **Diagnostics** shows this session's transferred payload and the last received update. Transfers pause during raid combat. AHDB sends more slowly inside instances.
- `/ahdb untrust <name>` removes that character from your trust list, blocks guild prices from them on this character and clears their current snapshot. Use `/ahdb blocked` and `/ahdb unblock <name>` to manage blocks. Older trusted whisper history has no source tags and remains in personal history.
- Turning sharing off clears your guild cache. You can rejoin later without losing personal scans.

## Troubleshooting

Open Diagnostics in settings or run `/ahdb diagnostics`. Use `/ahdb diagnostics last` for the previous guild transfer session. Press Ctrl+C to copy the selected report. It contains version, storage and scan metrics without raw log messages.

For a slow sync, compare reports from both players before reloading. The sender's queue time measures how long ChatThrottleLib took to report each send, including any internal retries. It cannot identify the server's exact throttle limit. Packet rates omit gaps of eight seconds or longer. The last transfer time includes waiting for requests and validation. Stopped and rejected counts explain why received data may have no completed transfer. Counters reset on reload.

Normal keeps routine messages and errors. Detailed adds timings and storage details to the saved log. Developer also records internal events and prints debug output in chat. Use `/ahdb debug normal` to return to normal logging. Review `/ahdb bug raw` for private details before sharing. Use `/ahdb clearlog` to erase the log.

Guild transfers use the bundled public-domain ChatThrottleLib v32 by Mikk.

## Build

Run `python installer/package.py` to build the Forever ZIP in dist. On Windows run `python installer/build.py` for the installer and `installer/test.ps1` to test it in a temporary directory. With Python and lupa installed, run `python tests/run.py` from the repository root. The tests emulate WoW compression with raw DEFLATE and Base64.

The GitHub workflow builds artifacts on manual dispatch or version tags matching the TOC with a leading v. Attach the inner Forever ZIP to a release manually. Publishing and distribution project registration are separate steps.


## Guild networking

A guild member can request a snapshot even if their earlier announcement was missed. The sender checks the guild channel, sender block list, destination, snapshot and packet range. Each requester has a short cooldown. ChatThrottleLib handles all addon traffic. Only market data packets use BULK priority.


A scan waiting on commodity totals can publish after 30 seconds. Later corrections can follow as a delta. Receivers try another available sender for the same section after three unanswered requests. An active transfer at least 75% complete can finish before switching. AHDB holds one interrupted download in memory for up to 90 seconds. On logout or reload, it saves one partial download per character. It resumes when the same guild, sender, section, snapshot and base are available again. A changed offer may require a fresh download.

Under Advanced, use the arrows to review contributors and their scan ages. Block prices clears that player's current guild snapshot. Unblock prices lets them contribute again. These buttons affect guild prices only.
