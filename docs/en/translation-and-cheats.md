# Translation and Cheats

**English** · [简体中文](../翻译与作弊.md) · [日本語](../ja/translation-and-cheats.md)

Click **Translation** or **Trainer** on a game's detail page to open its dedicated tool window. **Launching, translation, and cheats are independent capabilities** — check **Engines** to see what each engine supports.

## Supported Engines

| Engine | Translation | Trainer & Scope |
|---|---|---|
| RPG Maker MV / MZ | Database & event extraction, live replacement, catch-up translation | In-game overlay (top-right button / `⇧F8`): gold, items/weapons/armor, party & equipment slots, variables/switches, value search & lock, speed/noclip/encounters, map & battle controls |
| RPG Maker XP / VX / VX Ace (`mkxp-z`) | Extract after first launch, live replacement, catch-up translation | **Game Trainer** window: gold, items/equipment, actor stats, variables/switches, value search & lock |
| Ren’Py | Script dialogue/choice extraction, live replacement, dynamic capture | **Game Trainer** window: public numeric, boolean, and short-string variables (including 1-level nested dicts/lists), value search & lock |
| TyranoScript / TyranoBuilder | `.ks` dialogue extraction, text & choice replacement, dynamic capture | In-game overlay (top-right button / `⇧F8`): `f`/`sf` variables, search & lock, scene/label jump |
| NScripter / RPG Maker 2000 / 2003 | Offline script extraction & apply (RPG Maker 2000/2003 DB is read-only) | No live overlay |
| Other engines | Not supported | Not supported |

> Tyrano support targets folders launchable directly by NW.js (Electron/ASAR bundles are not unpacked automatically). Text baked into images, custom bitmap fonts, or certain plugins may not be covered.

## Game Translation

The **Game Translation** window follows a 3-step workflow:

1. **Prepare Game Text**: Extract text from the game (for RGSS, enable and launch once first), or drag in a `source → translation` `.json` dictionary (compatible with MTool exports).
2. **Translate & Proofread**: Configure an OpenAI-compatible chat endpoint, model, and API key (stored in macOS Keychain) in **Settings → General → Translation Service** or directly in the window. Supports connection test, batch translation, pause/resume, retry failed items, and search/manual editing. Re-extracting never overwrites manual revisions.
3. **Apply to Game**: Quit the game and click **Enable & Apply**. Turn on **Follow-Up Translation** while keeping the launcher open to translate newly encountered lines on the fly. Font scaling (default `0.92`) and full restore live under **More Options**.

> Dictionaries are stored per game identity in `<dataDir>/translations/` without modifying original game databases. For RGSS, enabling translation caches macOS's `Arial Unicode` font for better CJK rendering.

## Game Trainer

**Back up your saves first.** Changes to stats, items, or flags become permanent once saved in-game; disabling the trainer does not revert saved progress.

- **MV/MZ & Tyrano**: Enable the trainer in its window, launch the game, then press `⇧F8` or click the top-right overlay button.
- **RGSS & Ren’Py**: Enable the trainer, launch the game from Tsumigeya, load a save, and use the **Game Trainer** window to scan, edit, or lock values live.
- **Locks**: Checking a lock continuously maintains the value; loading a save or starting a new game clears previous locks automatically.

## Offline Tools (NScripter / RPG Maker 2000 / 2003)

Because these C++ interpreters have no script injection layer, Tsumigeya provides offline file tools (blocked while the game is running; creates a `.tsumigeya-bak` backup before writing without overwriting existing backups):

- **NScripter**: Reads `0.txt` / `00.txt` / `nscript.dat` and replaces only quoted dialogue lines while keeping structure intact; falls back to UTF-8 with a `--enc` reminder if the original encoding cannot represent translated characters.
- **RPG Maker 2000 / 2003**: Read-only extraction of names and descriptions from `RPG_RT.ldb`.

## Safe Install & Restore

Translation and trainer toggles work independently; turning both off restores the original entry automatically:
- **MV/MZ & Tyrano**: Helper scripts and entry backups live in `.tsumigeya-assist/` beside the entry HTML and are verified byte-for-byte on restore.
- **RGSS**: Writes only to `.tsumigeya-assist/` and appends preload via the launcher without touching script archives.
- **Ren’Py**: Adds `game/zz_tsumigeya_assist.rpy` and `.tsumigeya-assist/`, cleaned up completely on removal.

Install and restore are blocked while the game is running and abort if unexpected tampering or unsafe symlinks are detected. Removing assistance keeps your saved translation dictionaries intact.
