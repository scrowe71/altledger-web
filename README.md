# altledger-web

This repository holds the AltLedger website (the files at the top level) and the AltLedger addon with its sync program (`addon/`). See `HANDOFF.md` for how the pieces fit together.

A private website for AltLedger: every WoW Forever character on all of your accounts, in one browser page.

- **Characters:** level, race and class, zone, guild, gold, XP and rested XP, free bag space, professions and when each was last seen. Sort by any column, filter by name or account.
- **One character:** professions and other skills, equipped gear, bags, bank, mailbox (with expiry times) and known recipes.
- **Items:** search every bag, bank, mailbox and equipped slot at once and see who holds how many, and where.
- **Professions:** every character's profession levels side by side, plus "who can make it?" recipe search.
- **Talents:** each character's talents, tree by tree (for example 8 / 0 / 2), with both talent groups once dual spec is bought and the game's build code to copy. Needs the AltLedger addon 0.3.0.
- **Legacy:** how each character spent their Legacy points, tree by tree, and every Legacy challenge with its parts (each dungeon, for example), read from the game by AltLedger 0.2.0. Tick boxes cover anything done since the last upload. Before 0.2.0 has run, the tab shows the 65 challenges from the guides, with class levels and profession skill filled in.
- **Gold:** total gold, gold waiting in mail, gold by account and by character, and a day-by-day chart.
- A warning appears when mailbox items expire within 3 days.

AltLedger Sync (0.1.9 or later) on your PC sends the data each time it merges your accounts, so the site is as fresh as your last logout or `/reload`.

The site is a Cloudflare Worker at https://altledger.crankyape.space. It is private: the page asks for your own password, and only AltLedger Sync, holding the upload token, can send data to it.

## Setup (PowerShell)

1. Clone the repo and set it up:

```powershell
cd C:\github
git clone https://github.com/scrowe71/altledger-web.git
cd altledger-web
npm install
npx wrangler login
```

2. The KV namespace `DATA` is already made and its id is in `wrangler.toml`. If you ever start over, run `npx wrangler kv namespace create DATA` and put the new id there.

3. Deploy (this also sets up altledger.crankyape.space), then set the site password. Type it at the prompt, not in any file:

```powershell
npx wrangler deploy
npx wrangler secret put SITE_PASSWORD
```

4. Make an upload token and give it to the site. These lines make a random token, save it to Cloudflare, and show it so you can use it in step 5:

```powershell
$b = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
$token = [Convert]::ToBase64String($b) -replace '[+/=]', ''
$token | npx wrangler secret put UPLOAD_TOKEN
$token
```

5. Install AltLedger 0.1.9 with the website settings (in the folder you unzipped it to). Use the same PowerShell window, so `$token` is still set:

```powershell
cd C:\AltLedger\AltLedger-0.1.9\altledger
Get-ChildItem -Recurse | Unblock-File
powershell -ExecutionPolicy Bypass -File .\Install-AltLedger.ps1 -UploadUrl "https://altledger.crankyape.space" -UploadToken $token
```

The installer prints `Website upload: on`, and a few seconds later the sync log shows `Uploaded N characters to altledger.crankyape.space`.

6. Open https://altledger.crankyape.space and sign in with your site password.

## Working on the site locally

`dev/` has made-up sample characters, so the site can be worked on without the game:

```
npm install
copy dev\dev.vars.example .dev.vars
npx wrangler dev
```

In a second window, `powershell -ExecutionPolicy Bypass -File .\dev\upload-sample.ps1`, then open http://localhost:8787 and sign in with `dev`.

## Day to day

- Play as usual. Each logout or `/reload` updates the site within a few seconds.
- The page reloads its data every 5 minutes while it's open.
- Bank, mailbox and recipes show what they held when you last opened them on that character, with the time.

## Changing things

- New site password: `npx wrangler secret put SITE_PASSWORD`. This also signs out every browser.
- New upload token: repeat step 4, then run the installer again with `-UploadToken $token`.
- Turn the upload off on your PC: `.\Install-AltLedger.ps1 -NoUpload`.
- Item names link to Wowhead's WoW Forever database. Change `ITEM_LINK_BASE` in `wrangler.toml` to use another site.
- Watch live logs with `npx wrangler tail`.

## Versions

The version shows next to the AltLedger name on every page. It is `VERSION` in `src/index.js` (and `version` in `package.json`).

- 1.5.0: Talents tab (needs the AltLedger addon 0.3.0): each character's talents per tree, both talent groups once dual spec is bought, and the game's build code to copy.
- 1.4.0: each Legacy category shows how many points it's worth and how many you've earned; categories nest as the game nests them, with class challenges under one Class Challenges heading (a section per class) and profession challenges under Profession Challenges; professions no longer show twice on the Characters tab; clearer wording on reading the Legacy trees.
- 1.3.1: a challenge's part count includes the parts you ticked yourself.
- 1.3.0: Legacy sections fold up (click a heading), multi-part challenges fold their parts, Open all and Close all buttons. The page remembers what you left open.
- 1.2.0: each character's Legacy tree spending, and Legacy challenges read straight from the game (needs AltLedger 0.2.0).
- 1.1.0: Legacy tab with tick boxes, version number on the pages, fix for empty lists from the addon.
- 1.0.0: first release.

## How it works

- `POST /api/upload` with `Authorization: Bearer <UPLOAD_TOKEN>` takes the `AltLedger-AllCharacters.json` that the sync writes. An upload with no characters is refused, so the site keeps what it had.
- Workers KV (binding `DATA`) holds the latest upload (`snapshot`), each day's gold and level per character (`history`, 400 days) and your Legacy ticks (`legacy`). `POST /api/legacy` saves a tick and needs you signed in.
- Signing in sets a cookie for 30 days, signed with the site password. Ten wrong passwords from one address lock sign-in for 15 minutes.
- The page is plain HTML and JavaScript inside the Worker (`src/app.html`), with no other services.
