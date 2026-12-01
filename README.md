# Identification Friend or Foe (IFF)

A personal list of players for WoW: Forever 1.60.1 (`## Interface: 16001`). Slash command `/iff`. No libraries.

Each player is **Friendly** (green), **Hostile** (orange), or **Kill on Sight / KOS** (red). You can list anyone; same-faction players can only be Friendly or Hostile (the `K` button and KOS menu entries are hidden, and KOS is clamped to Hostile). Auto-add on a kill or death is opposing-faction only, so duels and FFA are ignored.

IFF also records Kills (times you killed them) and Deaths (times they killed you) — those numbers are not editable — plus race, gender, class, level, guild, and an optional note when it sees the player.

The solo honor fallback only auto-adds an unlisted enemy when the full name matches a single cached enemy sighting from the past 60 seconds.

## Install

1. Quit the game.
2. Copy the `IFF` folder to `World of Warcraft\_forever_\Interface\AddOns\` so the result is `AddOns\IFF\IFF.toc`.
3. Start the client (a full restart; `/reload` is not enough for a new addon) and enable IFF in the AddOns list.
4. Turn on enemy nameplates (Shift+V). IFF checks them as they appear and rechecks active nameplates once a second. A player who stays visible can trigger another alert after its cooldown.

## Using the list

Add or change a player from the target buttons, the target-frame right-click **IFF** menu, the list window, or `/iff add [Name Surname] [f|h|kos]` (no name uses your current target; default Hostile). Names are first + surname, with no realm and no numbers. A name typed by hand is *(unverified)* until IFF sees that player; if they were added as KOS and then turn out to be your faction, they become Hostile.

- **Target buttons** — a row of 22 px buttons, top-center by default: `F`, `H`, `K`, and `-` (remove). For a same-faction target, `K` is hidden. The current designation is highlighted. Click sets the designation (and lists an unlisted player). `-` is dimmed when they are not listed. **Right-click** any button to edit the note, but only if they are already listed; otherwise it does nothing. Drag any button to move the row (unless locked). With **Always show** on, the row stays visible but dimmed when you have no player targeted; a left-click then opens the list. Size is Options > Size, or `/iff buttonsize <50-200|reset>` (10% steps, default 100%, per character). Position, lock, and always-show are per character and stay on-screen.
- **Target-frame menu** — right-click a player's target frame (also party, raid, focus, and chat-name menus). An **IFF** submenu at the bottom has Friendly / Hostile / KOS (KOS omitted for same-faction) and **Remove from list** when they are listed.
- **Chat** (`IFF:`) — when you target a listed player: `Name Surname (Horde) is Kill on Sight (Kills 1, Deaths 3) - Note: …`. Faction is colored like the Race column (Horde red, Alliance blue) and omitted if unknown. Kills/Deaths are omitted for same-faction players. At most once per 60 seconds per player, shared with optional nameplate chat (`/iff chatplates`, off by default). Add, remove, and designation changes also print a line.
- **Tooltip** — a colored designation line, plus Kills/Deaths for the opposing faction. Button and Recent tooltips also show race, gender, class, and level. Notes wrap with their line breaks.
- **Notes** — up to 255 characters, multi-line. Open the editor from the list's note icon (next to `x`) or by right-clicking a target button on a listed player. Enter inserts a line; Save stores the note; Esc cancels; an empty save clears it. `|` is stored as `/` so notes can't contain UI codes. In chat, line breaks show as ` / `.

## Nearby alerts

A toast just below top-center, `KOS nearby: Name Surname`, fades after about 5 seconds. Default: on for Hostile and KOS, off for Friendly (`/iff toast`). It repeats at most every 5 minutes per player (`/iff throttle`, default 300). Toast size is Options > Size or `/iff toastsize` (account-wide, default 100%).

A listed **KOS** player nearby also plays the alert sound from Options (default Whisper), at most once per player per 60 seconds, independent of the toast and of whether the toast is on. Options has a list of default Blizzard sounds plus None (selecting one plays a preview) and a 0–100% volume slider (default 100%; changing or releasing it plays a test). `/iff sound` toggles the alert off or back on.

**Targeting You:** when a listed player is targeting you, the main list shows red `< Targeting You >` after their name, and the Recent window shows the same text in place of the zone.

**Extended scanning** (`/iff ext`, off by default) also checks party and raid members' targets.

## List window (`/iff`)

Styled like Forever's character window (gold border, portrait ring, Sniper Shot icon). Default size 570×380.

Columns: **Name** (left) | **Race** (centered, with the gender icon) | **Class** (centered, class color) | **Level** (centered) | **Guild** (centered) | **Status** | **Kills** | **Deaths** | **x**. Widths follow the current data, not theoretical maximums. The window is at least 570 px wide, grows with the columns, and clamps to the screen; horizontal scroll appears only when content is actually wider than the screen.

- Race is short-form and faction-colored (Alliance blue, Horde red) from the stored faction, not from an ambiguous race token such as Skyborne. An unseen player shows a dim `?` in Race.
- Level is blank until seen as a unit; a skull is `??`. Guild is blank until seen (or if they have no guild).
- Same-faction Kills and Deaths show a dim `-` (including for 0).
- Click a header to sort: ascending, then descending, then back to the default (KOS, then Hostile, then Friendly, then name). Session-only; with **Split list by faction** (Options, off by default) the sort applies inside each section. Split view is opposing faction first, then yours, then a small Unknown section; empty sections are omitted.
- Click Status to cycle it (Friendly ↔ Hostile when same-faction). Right-click Status for a menu. `x` removes the player. The bottom box adds `Name Surname` as Hostile.

**Nuke the List...** (Options > Danger Zone) deletes every stored player but keeps settings and window positions. Type `NUKE` to enable Accept. Escape or Cancel aborts.

## Minimap button

A round button on the minimap rim (same Sniper Shot icon), shown by default. Left-click opens or closes the list. Right-click opens Options. Drag around the rim (angle saved account-wide; default lower-left). Options can hide it or lock its position.

## Recent window (`/iff recent`, off by default)

Translucent, movable, height-resizable; width follows the grid. Default position is top-center. Newest first: class icon, small level, name, zone, time-ago.

- After the name, a faction tag when known: ` (A)` (white parentheses, blue A) or ` (H)` (white parentheses, red H), same colors as the Race column. No tag if faction is unknown. Tag width is included in the name column.
- Shows only the newest N sightings. **Recent max entries** in Options or the Recent menu: 10, 25, or 50 (default 25). At most 50 sightings are stored; older `lastSeen` values are cleared on a new sighting and once on load (the players stay on the list).
- Left-click a row to target that player (`/targetexact Name Surname`). Left-click the "Recent" title to open or close the main list (works in combat). Right-click the window or a row for Lock, Click-through when locked, Include Friendly (off by default), Recent max entries, and Hide. Mouse-wheel scrolls when the list does not fit; scrolling is ignored in combat so a row never changes who it would target.
- In combat, visible rows stay as they were. If the list changes they dim, and the title says they will update after combat. Opening, closing, moving, resizing, lock, and click-through wait until combat ends.

## Kills and deaths

Counters only change when IFF detects a kill, and only for the opposing faction.

- **They killed you** — if they are unlisted, they are added as Hostile with Deaths 1 (`/iff auto`, on by default). If they are already listed, their designation is kept and Deaths increases.
- **You killed them** — same rules for Kills. Listed increments still happen when auto-add is off.
- Instance and battleground kills are ignored unless `/iff inst` is on (off by default).

## Options

The list's **Options** button, or right-click the minimap button, has:

- Toasts per designation
- KOS alert sound (None, Raid Warning, Ready Check, PvP Queue Ready, Alarm Clock, Boss Whisper, Boss Emote, Map Ping, Invite, Whisper, Battle.net Toast, Role Check) and volume 0–100%
- Auto-add unlisted enemies you kill or who kill you
- Count kills in instances/BGs
- Chat on nearby nameplate
- Split list by faction
- Target button show / always / lock / reset, and sizes for the toast and buttons
- Recent window, include Friendly, and Recent max entries (10 / 25 / 50)
- Extended scanning
- Minimap button show/hide and lock
- Danger Zone > Nuke the List...

A two-line footer, `List memory: ~12 KB` and `Addon memory: 184 KB`, refreshes when Options opens and every 2 seconds while it stays open. The list figure is an estimate (labeled `~`). Addon memory is only scanned while Options is open.

## Slash commands

```
/iff                         open or close the list (same as /iff list)
/iff add [Name Surname] [f|h|kos]   add or change a player (no name = your target; default Hostile)
/iff remove [Name Surname]   remove a player (no name = your target)
/iff button                  show or hide the target buttons
/iff button reset|always|lock   back to top-center / always show / lock position
/iff buttonsize <50-200|reset>  target button size in percent (per character)
/iff toastsize <50-200|reset>   nearby toast size in percent (account-wide)
/iff toast friendly|hostile|kos toggle toasts for that designation
/iff sound                   toggle the KOS nearby alert sound (Options has the list and volume)
/iff auto                    toggle auto-add unlisted enemies you kill or who kill you
/iff inst                    toggle counting kills in instances and battlegrounds
/iff recent [lock|click|friendly]  Recent window / lock / click-through / include Friendly
/iff ext                     toggle extended scanning (group members' targets)
/iff chatplates              also announce a listed player when their nameplate appears
/iff throttle <seconds>      seconds between repeat toasts for one player (default 300)
/iff help                    list these commands
/iff debug …                 see DEBUG.txt (these cost nothing while off)
```

No command or menu sets the kill counters.

## Saved data

Account-wide in `IFFDB`: the list (`designation, deaths, kills, name, lastGUID, lastSeen, lastZone, faction, race token, sex, class token, note, guild, level, localized race name`) and settings, including the KOS sound, volume, and Recent max entries. Per character in `IFFCharDB`: window and button positions, button lock/always/size, and Recent window state. Older saves without newer fields remain valid.
