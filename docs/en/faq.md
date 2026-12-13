# Frequently Asked Questions

**English** · [简体中文](../常见问题.md) · [日本語](../ja/faq.md)

[Back to project home](../../README.md) · [Download the latest release](https://github.com/Yometenma/Tsumigeya/releases/latest) · [Report an issue](https://github.com/Yometenma/Tsumigeya/issues/new/choose)

## Installation & Updates

### Which Macs are supported?

The native build requires **macOS 26 or later on Apple Silicon**. Intel, Windows, and Linux builds are not provided.

<a id="first-launch"></a>

### macOS says the developer cannot be verified or the app is damaged

Tsumigeya is currently **ad-hoc signed and not notarized**, so Gatekeeper may block downloads from the internet. After verifying the DMG comes from official GitHub Releases, run:

```bash
xattr -dr com.apple.quarantine /Applications/Tsumigeya.app
```

This only clears the quarantine flag for this app — **do not disable system-wide Gatekeeper protection**. You can verify the DMG checksum with `shasum -a 256 Tsumigeya-*.dmg` against the release's `SHA256SUMS.txt`.

### How do I update without losing my library?

Quit Tsumigeya, download the new DMG, and replace the app in `/Applications`. Your library, settings, and installed runtimes live separately in:

```text
~/Library/Application Support/Tsumigeya/
```

Backing up this folder and important saves before major updates is still recommended.

## Games & Runtimes

### Can I add a ZIP archive directly? Which file should I pick?

Extract the game completely to a stable folder first, then drag the folder onto the main window or select any file inside it (including `.app` bundles) via **Add Game**. Tsumigeya automatically detects the engine and root folder.

### Can I import many games at once?

Choose **Batch Import…** in the sidebar and pick a parent folder. Scanning supports up to 3 directory levels, 2,000 folders, and 200 candidates (ZIPs are skipped). Review detected engines and titles, then check the items you want to add; missing runtimes can be installed afterward under **Engines**.

### Do I need to re-add a game after moving its folder?

No. Quit the game, open **Launch Config** (or the detail menu) and choose **Relocate Game Folder…**. Picking the new folder preserves the game ID, metadata, categories, and play stats without moving files or saves.

### Can Wine run any Windows game?

Not all games are guaranteed to work. Tsumigeya creates an isolated Wine prefix per game, but drivers, anti-cheat, DRM, special graphics APIs, or missing fonts can still cause issues.

Install the built-in Wine (WineCX + DXMT) from **Engines**, add the extracted game folder (choosing the main `.exe` if multiple exist), and adjust locale, graphics backend, virtual desktop, or common Windows runtimes in **Launch Config**. If CrossOver is already installed on your Mac or you prefer a custom external Wine build, you can set a global default in **Settings → General → Launch & Engines** or override it per game under **Launch Config → Wine Backend** (each backend uses an isolated container). On Apple Silicon without Rosetta 2, macOS will ask for confirmation before installing it.

### A runtime is installed, why does the game still fail to launch?

Open **Launch Config → Launch Diagnostics** on the game detail page to inspect the folder, engine detection, runtime binary, and launch arguments. Common causes:
- The game archive was not fully extracted, or the folder moved (use **Relocate Game Folder…**).
- Older NW.js games incompatible with the newest runtime: install an older version under **Engines → Manage Versions…** and switch to it in **Launch Config**.
- `mkxp-z` fullscreen can stutter on macOS 26; windowed mode is recommended.

### Can I use Tsumigeya offline?

Yes. Managing your local library and launching games with already-installed runtimes works fully offline. Internet access is only needed for installing runtimes, fetching metadata/covers, or calling online AI translation APIs.

## Game Info & Categories

### What if a game isn't found or matches the wrong title?

Click **Find Info…** or **Change Match…** on the detail page and enter a title, RJ code, or DLsite URL. Tsumigeya searches both adult and all-ages sections and never auto-selects the first result — you always preview before confirming.

For non-DLsite games, switch directly to zero-API **Steam / VNDB / itch.io**, or use **Other Games · AI / Manual** to fetch from a public web page with AI, search online, or enter fields and pick a local cover manually. See [Getting Game Info](game-info.md).

### Are categories generated automatically? Will refreshing overwrite my edits?

Saved metadata automatically groups games by work type. Any manual category assignments or edited title/circle/description fields are **preserved when refreshing**. Use **Restore Auto Categories** if you want a game to follow its work type again.

### How does batch metadata lookup work?

Choose **Batch Fetch Info…** in the sidebar to process your current filtered view. Games with a unique RJ code are fetched and saved automatically; ambiguous matches stay in **Needs Review**, where **Review Pending Items** walks you through them one by one.

## Translation & Cheats

### Do all launchable engines support translation and cheats?

No. Launch support and assistance support are independent. Built-in assistance covers **RPG Maker MV/MZ, XP/VX/VX Ace, Ren’Py, Tyrano, KiriKiri, HTML5/Web, and the Wine memory trainer** (plus offline tools for NScripter and RPG Maker 2000/2003). Check **Engines** or [Translation and Cheats](translation-and-cheats.md) for details.

### Does auto-translation require my own AI API?

Not necessarily. Tsumigeya includes built-in **Apple on-device offline translation (free, zero setup)** and **free Google Translate** out of the box. For higher-quality localization, you can configure an OpenAI-compatible AI model or DeepL / DeepLX in **Settings → General → Translation Service** or inside the **Game Translation** window (API keys are stored only in macOS Keychain). You can also drag in MTool, ParaTranz JSON, or CSV/TSV translations directly.

### Does turning off the trainer undo changes already saved?

No. Changes to money, items, or story variables written into a game save remain in that save; disabling or removing the trainer only restores the game's original entry scripts. **Always back up your saves first.**

## Saves & Data

### Where are my saves? What is the difference between "Unknown location" and "Empty folder"?

Check the **Saves** tab on the game detail page:
- **Unknown location**: Tsumigeya cannot uniquely determine the save folder automatically (e.g., Tyrano, KiriKiri, or ambiguous Wine layouts). Click **Choose Save Folder…** to set it manually (preserved across metadata refreshes). Common Wine / Unity saves in the game folder or container `AppData` / `Documents` are detected automatically.
- **Empty folder**: The save folder is known, but no save files exist yet.

### How do I back up or transfer saves? Is there cloud sync?

Quit the game, then click **Back Up Saves** on the **Saves** tab to export a `.zip`. To restore, drag the `.zip` into the drop zone or click **Restore Saves…**; existing files are verified and backed up with a `.tsumigeya-bak` suffix first (existing backups are never overwritten).

There is **no cloud sync** — keep your exported `.zip` archives and application data folder backed up yourself.
