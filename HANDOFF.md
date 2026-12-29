# AltLedger: developer handoff

AltLedger shows every World of Warcraft: Forever character from several game accounts in one place: in game, and on a private website. This repository holds the current code for both, plus made-up sample data so the website can be worked on without the game. The website's files sit at the top level, and the addon is in `addon/`. (In the zip package the website is in a `website/` folder instead.)

| Part | Version | Folder |
|---|---|---|
| In-game addon and PC sync program | 0.3.0 | `addon/` |
| Website (Cloudflare Worker) | 1.5.0 | top level (`website/` in the zip) |

The owner likes a version number on every page and in the addon, raised with each change (see "Versions" below).

## How the pieces fit

```
WoW Forever (one or more game accounts)
  └─ AltLedger addon (Lua)          records each character as you play
       └─ SavedVariables\AltLedger.lua   written by the game at logout or /reload
            └─ AltLedgerSync.ps1 (Windows PowerShell, runs in the background)
                 ├─ merges every account's characters and writes them back for the addon
                 ├─ writes AltLedger-AllCharacters.json next to itself
                 └─ POST /api/upload  ──►  Cloudflare Worker (website/src/index.js)
                                              ├─ Workers KV: latest upload, gold history, Legacy ticks
                                              └─ GET /  (password sign-in)  ──►  the page (website/src/app.html)
```

## Website

### Run it locally (Windows, Mac or Linux; Node 18 or later)

```
npm install
cp dev/dev.vars.example .dev.vars      (Windows: copy dev\dev.vars.example .dev.vars)
npx wrangler dev
```

Then, in a second terminal, send the sample characters to it:

- Windows PowerShell: `powershell -ExecutionPolicy Bypass -File .\dev\upload-sample.ps1`
- Mac or Linux: `curl -X POST -H "Authorization: Bearer dev-token" --data-binary @dev/sample-data.json http://localhost:8787/api/upload`

Open http://localhost:8787 and sign in with the password `dev`. `wrangler dev` keeps its storage on your machine, so no Cloudflare account is needed for this. Run the upload again whenever you change the sample data.

### Files

- `src/index.js`: the Worker. Routes, sign-in, upload, storage. `VERSION` near the top is the site version.
- `src/app.html`: the whole page: CSS at the top, then plain JavaScript with no build step and no libraries. Each tab is one render function: `renderChars`, `renderItems`, `renderProfs`, `renderGold`, `renderTalents`, `renderLegacy`, and `renderChar` for one character's page. `tidy()` cleans each uploaded character before anything else reads it (see "Data quirks").
- `src/login.html`: the sign-in page.
- `{{VERSION}}` in either HTML file is replaced with `VERSION` when the page is served.
- `wrangler.toml`: the Worker's name, its web address (altledger.crankyape.space), its KV storage id and two settings. These belong to the owner's Cloudflare account.
- `dev/`: sample data, an example secrets file and the upload script. Not used by the live site.

You're free to restructure the front end, for example into separate CSS and JS files, a framework or a build step. Two things need to stay as they are:

1. **The page and its data stay private.** Today the Worker only serves the page to a signed-in browser. If you move the page to static assets (which Cloudflare serves to anyone), keep `/api/data` and `/api/legacy` behind the sign-in check.
2. **The API below keeps working**, because the sync program on the owner's PC posts to `/api/upload`.

### API

| Route | Who | What |
|---|---|---|
| `POST /api/upload` | AltLedger Sync, with `Authorization: Bearer <UPLOAD_TOKEN>` | Body is `AltLedger-AllCharacters.json`. Replaces the stored snapshot and updates the daily gold history. An upload with no characters is refused. |
| `GET /api/data` | signed-in browser | `{ snapshot, history, legacy, itemLinkBase }` |
| `POST /api/legacy` | signed-in browser, JSON | `{ id, done, by }`: a Legacy challenge or part the owner ticked by hand. `by` is a character key or `""`. |
| `GET/POST /login`, `GET /logout` | browser | Password sign-in. The cookie lasts 30 days and is signed with the site password. |
| `GET /health` | anyone | `ok <version>` |

Secrets (set with `npx wrangler secret put NAME`, never committed): `SITE_PASSWORD` and `UPLOAD_TOKEN`. Locally they come from `.dev.vars`.

### Stored data (Workers KV, binding `DATA`)

- `snapshot`: `{ receivedAt, syncTime, characters: [ { key, account, lastUpdate, data } ] }`
- `history`: `{ days: { "YYYY-MM-DD": { "<key>": { m: copper, l: level } } } }`, up to 400 days
- `legacy`: `{ checks: { "<id>": { by, at } } }`. Ids look like `ach:<achievementId>`, `crit:<achievementId>:<partNumber>`, or the guide list's own ids such as `class:DRUID:25` and `dungeon:novice:Wailing Caverns`.

### One character's `data`

All times are Unix seconds. Money is in copper (10000 copper is 1 gold). Any field can be missing, because each part is only recorded once the player has seen it in game.

| Field | Meaning |
|---|---|
| `name, realm, class, classFile, race, faction, level, zone, guild` | Basics. `classFile` is the upper-case class token, such as `DRUID`. |
| `xp, xpMax, rested` | Experience in the current level, and rested experience. |
| `money` | Gold on the character, in copper. |
| `items.bags`, `items.bank`, `items.equipped`, `items.mail` | `{ t, list: [ { i: itemId, n: name, c: count, q: quality 0-7, x: mail expiry } ], slots, free }`. Mail also has `money`. |
| `skills` | `[ { n, r: rank, m: max, h: header, cat } ]`. `cat` 11 is professions, 9 is secondary skills. |
| `recipes` | `{ "<Profession>": { t, r, m, list: [ { n } ] } }` |
| `talents` | `{ t, active, activeIndex, specs: [ { n, total, code, trees: [ { n, spent, nodes: [ { n, r, m } ] } ] } ] }`. One spec per talent group (two once dual spec is bought). `code` is the game's build string. |
| `legacy` | Legacy (account bonus) trees this character spent points in: `{ t, points, spent, max, trees: [ { n, spent, nodes: [ { n, r, m } ] } ] }` |
| `legacyChallenges` | The account's Legacy challenges: `{ t, cats: [ { id, n, p: parentId or -1 } ], list: [ { id, n, cat, done, by, date, pts, crit: [ { n, done, q, rq } ] } ] }`. The site uses the newest copy across all characters. |

### Data quirks

- The addon's JSON writer turns an empty list into `{}`, and a list with gaps into an object with number keys. `tidy()` in `app.html` turns them back into arrays. Keep it, or do the same in whatever replaces it.
- Item names link to `ITEM_LINK_BASE` (Wowhead's WoW Forever database) plus the item id.
- Item quality colours and class colours are the standard WoW ones, at the top of the script.
- The Legacy tab has two modes: challenges read from the game (when any character has `legacyChallenges`) and a fallback list from the guides. The sample data uses the first.
- Legacy sections remember whether they're open in the browser's `localStorage` (`altledger.legacyOpen`).

## Addon (`addon/`)

- `AltLedger/AltLedger.toc`: addon metadata. `## Interface: 16001, 16002` must match the game client, and `## Version` is the addon version.
- `AltLedger/Core.lua`: storage, the JSON encoder and decoder, and the text format shared with the sync program. `AL.version` is the addon version.
- `AltLedger/Scan.lua`: records the character from game events: basics, bags, bank, mail, equipment, skills, recipes, Legacy trees and challenges, and talents.
- `AltLedger/UI.lua`: the in-game window, minimap button and `/alts` commands.
- `AltLedgerSync.ps1`: the background merge and upload. Upload settings live in `%APPDATA%\AltLedger\upload.json`.
- `Install-AltLedger.ps1`: copies the addon into the game, adds the sync to Windows Startup, and saves the upload settings (`-UploadUrl`, `-UploadToken`, `-NoUpload`).
- `README.md`: the owner's install and usage notes.

Testing the addon needs the game. The Legacy and talent readers (`S.LegacyTrees`, `S.LegacyChallenges`, `S.Talents` in `Scan.lua`) follow Blizzard's own interface code for WoW Forever, and have so far only been run against stand-in data outside the game.

The text format between the addon and the sync (`ALX1` and `ALS1`, described at the top of `Core.lua`) must stay as it is unless both sides change together.

## Versions

- Site: `VERSION` in `website/src/index.js` and `version` in `website/package.json`. The list of changes is in `website/README.md` under "Versions".
- Addon: `AL.version` in `Core.lua` and `## Version` in `AltLedger.toc`.

## Working together

The website's code lives in the owner's GitHub repository `scrowe71/altledger-web` (branch `main`). The owner deploys from his PC with `git pull origin main` and `npx wrangler deploy`. To work there directly, ask him to add you to the repository. To try a deploy on your own Cloudflare account, change `name`, the route and the KV `id` in `wrangler.toml` first, so it doesn't touch his live site.

The sample data in `website/dev/sample-data.json` is made up. It holds no real characters or account details.
