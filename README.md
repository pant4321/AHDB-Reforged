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

AHDB asks once per character whether to share prices. If you opt in without a guild, sharing starts when you join one. Change your choice in **/ahdb > Advanced** or use `/ahdb guild on` and `/ahdb guild off`.

Anyone running RC4 or later with sharing on can contribute their latest faction AH scan. AHDB broadcasts item IDs, minimums, medians and quantities over the hidden guild addon channel. It never sends your hover activity, shopping lists or sales records. Everyone in the guild can receive the broadcasts.

Use `/ahdb guild` to check progress. Transfers can take several minutes. You can close the AH and keep playing. AHDB requests missing packets and keeps the previous prices until a complete snapshot passes validation. Logging out interrupts a transfer. Completed snapshots survive reloads for up to 24 hours.

The newer price wins for each item. **Guild AH** in tooltips and **G** beside the age in `/ah` mark guild prices. Shopping lists and crafting estimates use them too. Guildmates can supply inaccurate prices, so check listings before buying or selling. Your price history, neutral AH and suffix-specific prices stay separate. Turning sharing off or leaving the guild clears the cache.

## Troubleshooting

Open Diagnostics in settings or run `/ahdb diagnostics`. Press Ctrl+C to copy the selected report. It contains version, storage and scan metrics without raw log messages.

Normal keeps routine messages and errors. Detailed adds timings and storage details to the saved log. Developer also records internal events and prints debug output in chat. Use `/ahdb debug normal` to return to normal logging. Review `/ahdb bug raw` for private details before sharing. Use `/ahdb clearlog` to erase the log.

## Build

Run `python installer/package.py` to build the Forever ZIP in dist. On Windows run `python installer/build.py` for the installer and `installer/test.ps1` to test it in a temporary directory. Run the Lua 5.1 tests in tests from the repository root.

The GitHub workflow builds artifacts on manual dispatch or version tags matching the TOC with a leading v. Attach the inner Forever ZIP to a release manually. Publishing and distribution project registration are separate steps.
