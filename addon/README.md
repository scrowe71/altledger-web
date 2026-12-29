# AltLedger for WoW Forever

AltLedger shows every character on all of your WoW Forever accounts in one
in-game window: level, zone, rested XP, gold, gear, bags, bank, mailbox,
profession levels and known recipes. Type part of an item name to see which
characters hold it and where, or part of a recipe name to see who can make it.
Item tooltips also show how many of that item each character holds.

It has two parts:

- **The addon** (`AltLedger` folder) records each character as you play:
  when you log in, open your bags, visit the bank, open a mailbox or open a
  profession window.
- **AltLedger Sync** (`AltLedgerSync.ps1`) runs quietly on your PC. When the
  game saves an account's data (log out or `/reload`), it merges every account
  and writes the full list into each account's addon file.

## Install

1. Close WoW Forever.
2. Unzip into `C:\github`. That makes a `C:\github\altledger` folder (any location works).
3. Open PowerShell and run:

   ```powershell
   cd C:\github\altledger
   Get-ChildItem -Recurse | Unblock-File
   powershell -ExecutionPolicy Bypass -File .\Install-AltLedger.ps1
   ```

   That copies the addon into `_forever_\Interface\AddOns`, adds an
   "AltLedger Sync" shortcut to your Windows Startup folder so the sync starts
   when you sign in to Windows, and starts the sync now.

   If it can't find the game, add the path:
   `.\Install-AltLedger.ps1 -WowPath "D:\Games\World of Warcraft\_forever_"`.
   To install without the Startup shortcut, add `-NoStartup`.

4. Start the game and log in on each character once, then log out. After that,
   every account sees every character.

## Using it

- Click the book button on the edge of the minimap, or type `/alts`, to open or
  close the window. Drag the button to move it around the minimap.
- `/alts minimap` hides or shows the minimap button.
- Minimap button collectors (like One For All) leave the AltLedger button alone.
  If you'd rather have it inside your collector, type `/alts minimap collector`
  (this needs another addon that loads LibDBIcon).
- `/alts minimap free` lets you drag the button anywhere on the screen. Type it
  again to put it back on the minimap edge.
- `/alts minimap reset` puts the button back on the minimap and shows it.
- `/alts account Main` gives this account a friendly name (letters, numbers,
  spaces, `#`, `-`, `_`). Otherwise the window shows the account folder name,
  like `12345678#1`.
- `/alts remove Name` forgets a deleted character. Run it on the account the
  character belonged to.
- `/alts tooltip` turns the item tooltip counts on or off.

## Good to know

- Bank and mailbox contents appear after you've opened them on that character.
  Recipes appear after you've opened that profession's window.
- When two accounts are logged in at the same time:
  1. On the account that changed, log out or `/reload` so the game saves it.
  2. On the other account, log out to the character screen, wait about
     3 seconds, then log back in.
  `/reload` alone can't pick up the other account's changes: the game saves
  and reads the file in the same instant, before the sync can add them.
  The window never goes back to older data, so a quick relog just shows
  what it showed before.
- The sync writes a log to `AltLedgerSync.log` in this folder, and a combined
  `AltLedger-AllCharacters.json` that a web page could read later.
- To sync once by hand: `powershell -ExecutionPolicy Bypass -File .\AltLedgerSync.ps1 -Once`
- To stop the sync and remove it from Startup:
  `powershell -ExecutionPolicy Bypass -File .\Install-AltLedger.ps1 -Uninstall`

## Legacy points

AltLedger reads each character's Legacy trees (what they spent their points on)
and the account's Legacy challenges, with each challenge's parts, such as the
dungeons for Novice Spelunker. Log in once on each character to record its trees.
They show on your AltLedger website's Legacy tab.

## Talents

AltLedger records each character's talents when you log in and whenever you change
them: the points in each tree, the talents taken, and the game's build code. Both
talent groups are kept once dual spec is bought. They show on your AltLedger
website's Talents tab.

## Your AltLedger website

AltLedger Sync can also send every character to your own private website, so you
can look through them in a browser. Once the site is set up, install with the two
extra settings it needs:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-AltLedger.ps1 -UploadUrl "https://altledger.crankyape.space" -UploadToken "<your upload token>"
```

They are saved in `%APPDATA%\AltLedger\upload.json`, so later versions keep
using them without adding them again. Each upload adds a line like
`Uploaded 5 characters to altledger.crankyape.space` to `AltLedgerSync.log`.
If the site can't be reached, the sync tries again every minute; your in-game
data is never held up by it. `-NoUpload` turns the website upload off.

## If the addon shows as out of date

The addon is built for interface `16001` (client 1.60.1). If the AddOns list
says "out of date", type this in game and put the number it prints on the
`## Interface:` line of `AltLedger\AltLedger.toc`:

```
/dump select(4, GetBuildInfo())
```
