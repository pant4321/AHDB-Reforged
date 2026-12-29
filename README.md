# AHDB Reforged

Auction house prices, item history, sales, shopping lists and profession costs for WoW Forever. Maintained by pant4321, based on [AuctionDB by MooreaTV](https://github.com/mooreatv/AuctionDB). Licensed under LGPLv3. See LICENSE.

## Install or upgrade

Back up your existing AuctionDB SavedVariables with WoW closed. Extract the Forever ZIP into `_forever_/Interface/AddOns`. You should have `AuctionDB/AuctionDB.toc`. This fork uses the original folder and saved variable names. Install only one copy.

Existing history is converted automatically on the next successful save. No migration command is required. After loading the update, use `/reload` and check `/ahdb storage` for the loaded history. Capacity is an estimate of the Lua constant limit, separate from history size on disk.

Before downgrading, use `/ahdb storage legacy` and exit immediately if the export is accepted. Verify the exported data and keep a backup before switching. Large histories may exceed the legacy limit. Older tools may be unable to read packed history.

## Everyday use

- `/ah` opens saved prices anywhere. Use `/ahreforged` if another addon owns the shortcut.
- `/ahdb` opens settings. The minimap button opens the database on left-click and settings on right-click.
- `/ahdb help`, `/ahdb help advanced` and `/ahdb help debug` list commands.
- Open the auction house for a full scan. Hold Shift to skip. The server limits full scans to one per 15 minutes. Background requests refine commodity totals. Check `/ahdb progress` after an interruption. Browse recovery can update minimums without medians.
- Hover over profession recipes for cost and minimum price. Right-click to add materials to a list. Set the tracker to Off, AH only or Always.
- Chat answers, peer price requests, trusted live searches and scan-ready alerts start disabled on new installations. Upgrades preserve existing choices.

## Guild prices

Each participant needs a build with guild prices. Enable it per character under Advanced or with `/ahdb guild on`. Use `/ahdb guild` for the number of recently heard peers and the newest scan. Disable with `/ahdb guild off`. Discovery can take a few seconds. A disconnected member may appear for up to three minutes.

Participants announce their faction market and last full scan time through hidden guild addon messages. Hovering an item in the main tooltip can send its ID to one participating member with a fresher scan. Replies contain the scan time, minimum, median and quantity. Requests are limited to one per second. Only matching markets and scans from the last 24 hours qualify. Neutral prices and suffix-specific gear stay local.

A newer quote appears as **Guild AH**. Guild quotes are unverified, session-only and excluded from saved history, crafting and shopping estimates. Guild sharing grants no trusted access or live searches. You can leave chat answers and trusted peer requests disabled.

## Troubleshooting

Open Diagnostics in settings or run `/ahdb diagnostics`. Press Ctrl+C to copy the selected report. It contains version, storage and scan metrics without raw log messages.

Normal keeps routine messages and errors. Detailed adds timings and storage details to the saved log. Developer also records internal events and prints debug output in chat. Use `/ahdb debug normal` to return to normal logging. Review `/ahdb bug raw` for private details before sharing. Use `/ahdb clearlog` to erase the log.

## Build

Run `python installer/package.py` to build the Forever ZIP in dist. On Windows run `python installer/build.py` for the installer and `installer/test.ps1` to test it in a temporary directory. Run the Lua 5.1 tests in tests from the repository root.

The GitHub workflow builds artifacts on manual dispatch or version tags matching the TOC with a leading v. Attach the inner Forever ZIP to a release manually. Publishing and distribution project registration are separate steps.
