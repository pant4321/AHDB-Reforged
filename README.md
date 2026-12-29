# AHDB Reforged

Auction history, profession costs, sales and shopping lists for WoW Forever. Open the market with `/ah` or the minimap button.

Based on [MooreaTV's AuctionDB](https://github.com/mooreatv/AuctionDB) v2.8.4.
### Windows installer

Run `AHDB-Reforged.exe` (works while WoW Forever is open or closed). If prompted, select the game's `_forever_` directory. The installer replaces only `Interface/AddOns/AuctionDB` and leaves saved variables in `WTF` untouched. If WoW is running, run `/reload` afterward (if it was a fresh install and `/ah` doesn't appear, restart WoW once). If an addon manager manages AuctionDB, disable automatic updates for that entry.

Build locally on Windows with `python installer/build.py` and test with `./installer/test.ps1`. The installer bundles the addon and does not download code.

### Manual installation

Copy the inner `AuctionDB` folder into `Interface/AddOns`. This replaces the original addon and uses its saved data.

- **Market** — Type `/ah` or left-click the minimap button to browse saved faction prices, sales and recipes anywhere.
- **Shopping** — Open `/ahdb shopping` or the Shopping List tab in `/ah`. Paste one item per line, for example `60 Mithril Bar`. Right-click a learned recipe in the in-game profession window to enter a craft count. Right-click a Market item or Professions recipe to add it, or use **+** in the leveling window. Choose a destination from the List dropdown. Edit a target to zero to remove it.
- **Tracker** — Choose **Always**, **AH only**, or **Off** on the Shopping List tab. Click a row to search. Purchases remain manual. Cost estimates use saved faction prices and exclude unpriced materials.
- **Sales** — Open your mailbox to record completed sale invoices. Use `/ahdb sales` for character history.
- **Professions** — Open each profession to cache skill-up recipes. Hover a recipe for material costs or use `/ahdb craft` to compare recipes at saved AH minimums.
- **Scanning** — Use `/ahdb progress` to check status and `/ahdb totals` to retry corrections within 15 minutes of a full scan. Use `/ahdb partial` to inspect incomplete observations separately.

The following upstream documentation describes the original addon. For this fork, left-clicking the minimap button opens the market.

### Saved history

Existing saves migrate on logout or UI reload. Blocks preserve the exact recent and daily history strings, including gear variants. The client's compression API is optional for writing. Reading compressed saves requires the decoder. The usual history retention rules still apply.

Use `/ahdb storage` after reloading to inspect the loaded format. Older forks and external tools that expect raw item tables cannot read packed files. Before downgrading, run `/ahdb storage legacy`, exit the game immediately and back up the saved file. Legacy export is refused above the safe constant budget. Use `/ahdb storage packed` to cancel an export before logout.

## Upstream overview

AHDB scans the whole auction house, keeps a price history per item that you can see as a graph (Alt-click any item),
shows vendor and AH prices in item tooltips and warns you before you list something for less than a vendor would pay.
Your characters on other accounts can share their prices, and one parked at the AH can look up current prices for you.
Anyone in your guild or group can ask for a price with `!ahdb <item>` in chat.

The Classic / Mists / retail versions (and their MoLib based code) are on the
[legacy](https://github.com/mooreatv/AuctionDB/tree/legacy) branch.

## Price history graph

**Alt-click any item** (bags, bank, chat links, AH lists, merchant...) or use `/ahdb price <item>` (or
`/ahdb graph <item>` for just the window; a link, itemID, name or part of a name like `wool cloth`) to see its price
history, even away from the AH:

![Price history window](screenshots/price-history.png)

- Each bar goes from the lowest to the median unit price: per scan for the recent scans (side by side, a line marks the
  hours without scans), per day for the last 30 or 180 days. Hover for the values.
- The quantity listed is under the graph, the vendor price is the green line.
- 7 and 30 day median prices and the lowest price seen, for each auction house (Alliance, Horde, Neutral).
- Random suffix gear ("of the Monkey", "of the Whale"...): the prices of that suffix, or uncheck "This suffix only" for
  all the item's suffixes together. Opened from an AH list (no suffix there), it's always all of them.
- Drag the bottom right corner to make the window bigger, it keeps its size and place.
- Each auction house's last 30 scans are kept (whole days, up to 7 days), then one summary per day for 180 days, so the
  saved data stays small even when scanning every 15 minutes.

## Sharing prices between your accounts

Saved data is per WoW account. To use the prices one account scanned on another one's characters (e.g. one
character parked at the AH, another one out in the world):

- `/ahdb trust <First Last>` (or target the character and `/ahdb trust`) on both sides, then:
- Item tooltips tell when an online trusted character has newer prices ("AH price 3h old, Alt: ask Wa"): hold Alt
  to get them. The price window gets them by itself. They're added to your price history.
- **Live** button of the price window (or `/ahdb live <item>`): a trusted character at an open AH searches the item
  right now (fresher than its last scan) and sends its current min / median price and quantity listed; both
  characters show it in chat and add it to their price history.
- Only between characters of the same faction (whispers don't cross factions): each faction has its own trusted
  characters. `/ahdb trust` lists who's trusted and online.
- Out of the game, [ahdbmerge](https://github.com/mooreatv/AHDBapp#merging-price-history-between-your-wow-accounts-and-computers-wow-forever)
  merges the price history of all the accounts of a WoW install, and keeps it in sync between your computers
  (v0.4.0 or later on all of them: earlier ones drop the prices per suffix of random suffix gear, and don't get
  them). The prices shared
  between characters in game (Alt, price window, Live) are those of all the suffixes of an item together.

## What does it do?

- Opening the auction house starts a full scan (Blizzard allows one every 15 minutes per game session; hold Shift to
  skip it). The "AHDB Scan" button above the AH shows when the next scan is possible. Away from the AH, a chat
  message tells when it's possible again, and the minimap button's tooltip (or `/ahdb next`) shows the time left
  (right-click the button for the options, drag it to move it).
- The game's full scan misses part of the stackable items' auctions (commodities: cloth, ores, herbs...; up to 70% of
  an item). Right after it, AHDB pages through the AH's own search (a few seconds) for their real quantities listed
  and min prices, the same as the AH shows. Their median is that of the auctions the scan had.
- Prices are kept separately for the Alliance, Horde and neutral (goblin) auction houses of each ruleset (Normal, PvP,
  RP, RP-PvP, Hardcore) and region, as they are separate auction houses. The price history saved before that
  (up to v2.6.1, all rulesets together) goes to the ruleset of the first character you log in with after updating: on
  each account, log in first on the ruleset you scanned the most.
- Item tooltips show the vendor price per unit (the game's own line is for the whole stack) and the last scan's
  AH min and median price, how many are listed, and the 30 day min - median. For random suffix gear these are the
  prices of that suffix (its "any suffix" line has all of them: min - median), or of all its suffixes when that one
  wasn't seen yet (prices per suffix from v2.8.0 on, on WoW Forever). Also install
  [BVP](https://www.curseforge.com/wow/addons/better-vendor-price)
  (BetterVendorPrice) for full stack and stack size vendor prices: BVP then shows the vendor lines and AHDB the AH
  ones, no duplicates.
- On the AH sell page, the price turns red with a warning when, after the AH cut, you'd get less than a vendor pays.
- Items vendors refuse even though they have a sell price are learned and get no vendor price (`/ahdb unsellable`).
- Price history graph of any item: Alt-click it or `/ahdb price <item>` (see above).
- Prices shared with your characters on other accounts, and live AH prices from one parked at the AH (see above).
- `!ahdb <item>` (link, itemID or name) in guild, party or raid chat, from anyone: AHDB answers there with the item's
  last AH prices, its 30 day min - median and its vendor price (AHDB users see it with colors and coins; a link of
  random suffix gear gets that suffix's prices when known). With several
  AHDB users around, one answers: the one with the most recent scan.
  Part of a name (`!ahdb cloth`) gets the list of the matching items to pick from. When nobody has a price, the one
  with the most recent scan says so.
- Optionally ("Record full scans" in the options) it also keeps every auction of the last scans, which
  [AHDBapp](https://github.com/mooreatv/AHDBapp) can load into a database for your own analysis of the economy
  (as the game's full scan has them: commodities are incomplete). Big auction houses fill the saved data fast: AHDB
  drops the oldest recorded scans before it gets bigger than what WoW can load.
- `/ahdb bug` shows a copyable log for bug reports. `/ahdb` lists all commands.

## More information

Get the binary release using [curseforge](https://www.curseforge.com/wow/addons/auction-house-database)
client or other addon manager or on wowinterface.

The source of the addon resides on https://github.com/mooreatv/AuctionDB

Releases detail/changes are on https://github.com/mooreatv/AuctionDB/releases
