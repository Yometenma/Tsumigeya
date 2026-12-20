<p align="center">
  <img src=".github/assets/readme-banner.png" width="100%" alt="Tsumigeya: collect and run your DLsite games on Mac">
</p>

<p align="center">
  <a href="README.md"><img src="https://img.shields.io/badge/English-d4899b?style=flat-square&labelColor=3b2f3f" alt="English"></a>
  <a href="README.zh-CN.md"><img src="https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-9a8f9c?style=flat-square&labelColor=3b2f3f" alt="简体中文"></a>
  <a href="README.ja.md"><img src="https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-9a8f9c?style=flat-square&labelColor=3b2f3f" alt="日本語"></a>
</p>

<p align="center">
  <a href="https://github.com/Yometenma/Tsumigeya/releases/latest"><img src="https://img.shields.io/github/v/release/Yometenma/Tsumigeya?style=flat-square&label=latest&labelColor=3b2f3f&color=d4899b" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-b7aed6?style=flat-square&logo=apple&logoColor=white&labelColor=3b2f3f" alt="macOS 26+">
  <img src="https://img.shields.io/badge/iOS_%2F_iPadOS-26%2B-b7aed6?style=flat-square&logo=apple&logoColor=white&labelColor=3b2f3f" alt="iOS / iPadOS 26+">
  <img src="https://img.shields.io/badge/Apple_Silicon-only-9ccfc2?style=flat-square&labelColor=3b2f3f" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/SwiftUI-native-f0d49b?style=flat-square&logo=swift&logoColor=white&labelColor=3b2f3f" alt="SwiftUI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-d4899b?style=flat-square&labelColor=3b2f3f" alt="GPL-3.0"></a>
  <a href="https://github.com/Yometenma/Tsumigeya/stargazers"><img src="https://img.shields.io/github/stars/Yometenma/Tsumigeya?style=flat-square&label=Stars&labelColor=3b2f3f&color=f0d49b" alt="Stars"></a>
  <br>
  <a href="https://discord.gg/kqut5fAnyk"><img src="https://img.shields.io/badge/Discord-join_the_community-5865F2?style=flat-square&logo=discord&logoColor=white&labelColor=3b2f3f" alt="Discord"></a>
  <a href="#community"><img src="https://img.shields.io/badge/QQ_Group-1134670666-12B7F5?style=flat-square&logo=qq&logoColor=white&labelColor=3b2f3f" alt="QQ group 1134670666"></a>
  <a href="https://yometenma.github.io/Tsumigeya/"><img src="https://img.shields.io/badge/website-yometenma.github.io-d4899b?style=flat-square&labelColor=3b2f3f" alt="Website"></a>
</p>

<p align="center">
  <b><a href="https://yometenma.github.io/Tsumigeya/">Website</a></b> ✦
  <b><a href="https://github.com/Yometenma/Tsumigeya/releases/latest">Download latest</a></b> ✦
  <a href="#compatibility">Game compatibility</a> ✦
  <a href="docs/en/faq.md">FAQ</a> ✦
  <a href="更新日志.md">Changelog</a> ✦
  <a href="CONTRIBUTING.md">Contributing</a>
</p>

<p align="center"><img src=".github/assets/readme/divider.png" width="360" alt=""></p>

<img src=".github/assets/readme/mascot-play.gif" align="right" width="175" alt="Tsumigeya pixel mascot holding a game controller">

**Tsumigeya** is a **native macOS & iOS / iPadOS launcher** for DLsite doujin games.

Add a game you have already downloaded and extracted to your library, and it identifies the engine, installs the matching runtime, then launches and manages everything from one place. Work info, categories, and save backups live there too, so you stop hunting through folders.

> [!NOTE]
> **It is not a general-purpose Windows emulator, and it neither sells nor downloads games.** Whether a game runs depends on its engine, scripts, plugins, and runtime compatibility; successful detection does not mean every work will run.

<br clear="right">

<p align="center">
  <img src="website/assets/img/ui-library.webp" width="920" alt="Tsumigeya library: cover gallery shelf and sidebar with automatic categories">
</p>
<p align="center"><sub>Real interface. Demo screen features public trial builds (including 『雲海のフロンティア』 trial version © New RPG Project)</sub></p>

<a id="features"></a>

## ✦ Features

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-batch.webp" alt="Bulk add: scanning a game collection folder and detecting engines"><br>
      <b>📚 A real shelf for your collection</b><br>
      <sub>Browse in cover gallery or list view with automatic and custom categories, play-time tracking, sibling language-variant switching, and <code>⌘⇧H</code> privacy blur. Drag in a single game or an entire collection folder to detect engines and bulk-add in one go.</sub>
    </td>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-engines.webp" alt="Engines: install and manage game runtimes in one place"><br>
      <b>⚙️ Zero-fuss runtimes &amp; launch checks</b><br>
      <sub>Detects the engine from folder layout and manages NW.js (multi-version), <code>mkxp-z</code>, EasyRPG, Ren'Py, ONSyuri, krkrsdl2, Wine, and more in one place. Runs pre-launch file health &amp; Shift-JIS mojibake checks automatically, and keeps games running even after you quit the launcher.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-preview.webp" alt="Work detail: cover, description, tags, and play controls"><br>
      <b>🔍 Multi-platform work info</b><br>
      <sub>Native zero-API lookup for <b>DLsite, Steam, VNDB, and itch.io</b> by title, RJ/VJ code, or URL, plus background bulk-fill, AI-assisted / manual entry, and drag-and-drop local covers. Everything previews before saving, and manual edits or local covers survive refreshes.</sub>
    </td>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-translate.webp" alt="Dedicated Game Translation window: 4 engines and 3-step workflow"><br>
      <b>🈳 Built-in translation &amp; trainer</b><br>
      <sub>Switch freely between <b>Apple Offline Translation (free, zero-setup)</b>, <b>Google Translate</b>, <b>DeepL / DeepLX</b>, and <b>AI LLMs</b>, with glossaries, MTool / ParaTranz / CSV import, RPG Maker word wrap, hot-reload, and <code>⇧F9</code> bilingual toggle. Includes a dedicated <b>Trainer</b> for MV/MZ, RGSS, Ren'Py, Tyrano, KiriKiri, HTML5, EasyRPG, NScripter, and Wine memory scanning (see <a href="docs/en/translation-and-cheats.md">the guide</a>).</sub>
    </td>
  </tr>
</table>

- **Tailored for doujin RPGs &amp; VNs**: optional mouse &amp; click-to-move for RPG Maker XP / VX / VX Ace (`mkxp-z`), plus RPG Maker quality-of-life tools (hold-turbo, skip animation, minimap event locator, and recollection unlock/undo).
- **Safe local save backups**: human-readable save names, one-click ZIP export, and drag-and-drop `.zip` restore with integrity checks and automatic `.tsumigeya-bak` backups (locked while the game is running).
- **Fast, native, and yours alone**: written in SwiftUI for Apple Silicon, with local artwork caching, zero telemetry, and Simplified Chinese / English / Japanese UI.

<a id="install"></a>

## ✦ Download and install

### macOS

> [!IMPORTANT]
> Requires **macOS 26** or later and an **Apple Silicon** chip. No Intel build is available.

1. Open the **[latest release](https://github.com/Yometenma/Tsumigeya/releases/latest)** and download `Tsumigeya-<version>.dmg` from the assets.
2. Open the DMG and drag `Tsumigeya.app` into Applications. Quit the old version before updating.
3. Open Tsumigeya and follow the steps below to add a game.

### iOS / iPadOS

> [!IMPORTANT]
> Requires **iOS / iPadOS 26** or later. No paid Apple Developer account is required — any free Apple ID works.
>
> 👉 **New to `.ipa` sideloading? Follow the step-by-step beginner guide: [iOS / iPadOS Installation & Game Import Guide](docs/en/ios-install.md)** (covers Sideloadly / SideStore / AltStore, trusting certificates, Developer Mode, and 7-day refresh).

1. Download `Tsumigeya-<version>-unsigned.ipa` from the **[latest release](https://github.com/Yometenma/Tsumigeya/releases/latest)** and install it via **Sideloadly / SideStore / AltStore** (or open `ios-app/TsumigeyaIOS.xcodeproj` in Xcode on a Mac and run directly on your device).
2. Import game folders or `.zip` archives inside the app, or drop extracted folders into **Files → On My iPhone/iPad → Tsumigeya → Games** (`Documents/Games/`) and tap Scan.
3. RPG Maker MV/MZ saves sync directly to each game's `save/` folder (compatible with macOS/Windows), and sandbox paths auto-repair after 7-day re-signing or reinstalls.

For release notes, installation requirements, and known limitations, see the [releases](https://github.com/Yometenma/Tsumigeya/releases). `SHA256SUMS.txt` in the release assets verifies that your download is intact.

<details>
<summary><b>🔒 Blocked by macOS on first launch?</b></summary>
<br>

The current package is only **ad-hoc signed: it is not notarized by Apple** and carries no Developer ID distribution signature. macOS may block the first launch.

Only after you confirm the package comes from this repository and you trust the source, you can run this against the installed app in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Tsumigeya.app
```

Then open the app again. This only removes the download quarantine flag for that app; **do not turn off system-wide security**. See the [FAQ](docs/en/faq.md#first-launch) for details.

</details>

<a id="first-game"></a>

## ✦ Add your first game

1. **Extract the game first.** Keep the whole folder; do not move a single `.exe` out of it.
2. **Add it to the library.** Drag the game folder onto the window, or click **Add Game** (`⌘O`), pick any file inside the folder (such as `.exe` or `.app`), and confirm the detected engine and path.
3. **Prepare the runtime.** If dependencies are missing, open **Engines** in the sidebar to install the matching runtime, then return to the library and launch.
4. **Fill in work info.** On the detail page click **Find Work…** — supports DLsite (title, RJ/VJ code, or URL), zero-API Steam / VNDB / itch.io lookup, AI/manual entry, and drag-and-drop local covers. Preview and confirm before linking; linking a new work syncs an unedited library title by default (optional).

A game's details are split into **Overview**, **Saves**, and **Launch Config** (`⌘1`–`⌘3`), while **Game Translation** and **Trainer** open in dedicated tool windows and runtimes live under **Engines** in the sidebar. Launch checks run automatically before launch; you can also open **Launch Config → Launch Check…** or **More → Check Launch Conditions…** to inspect file health, Shift-JIS mojibake, runtimes, and the launch plan.

<details>
<summary><b>🗂 Automatic and manual categories</b></summary>
<br>

After you save work info, the game is filed under Role-Playing, Adventure, Simulation, Action, or Puzzle by its confirmed type; genre tags stay in the work info and are not mixed into top-level categories. Unknown types are never guessed, and you can always organize manually.

In **Edit Game → Categories** you can toggle assignments and click **Save** to apply them together; later refreshes or work changes keep your manual adjustments. **Restore Auto Categories** applies immediately after confirmation, clearing manual adjustments and re-filing by the current work type. Type categories can be renamed or deleted without being recreated on refresh.

</details>

<details>
<summary><b>🌐 Multi-platform metadata, languages & AI lookup</b></summary>
<br>

**Settings → Game Info** sets preferred and fallback languages (Simplified/Traditional Chinese, Japanese, English, Korean); DLsite caches per language, so you can manually refresh existing works after switching. Beyond DLsite, the find window natively supports **Steam, VNDB, and itch.io** without API keys (pasting a URL or ID in any tab auto-detects the source), and you can drop any local image onto the cover to replace it.

For works outside those platforms, switch to **AI / Manual**: pass a public store page to AI, pair Tavily / SearXNG / custom search (or native web search) to find candidates, or fill everything in manually. Every external record is previewed with source quotes before saving; RJ codes are never fabricated, API keys stay in Keychain separate from translation keys, and bulk fill never calls paid AI automatically. See [Getting game info](docs/en/game-info.md).

</details>

<details>
<summary><b>📦 Bulk fill game info</b></summary>
<br>

Choose **Bulk Fill Game Info…** in the sidebar to process the current filter scope: by default it fills unlinked games, or refreshes existing ones while keeping manual edits and local covers. Unique IDs (such as RJ codes or `steam_appid.txt`) fetch automatically; title searches and multi-match items enter the pending review queue and never auto-pick the first result.

Closing the sheet keeps the queue running in the background (with live sidebar progress), and you can review pending items continuously while it runs, pause/resume, or retry failures in one click.

</details>

<details>
<summary><b>🚚 Bulk add and relocating games</b></summary>
<br>

Choose **Bulk Add…** in the sidebar or drag a collection folder onto the window to scan, review detected engines, fix duplicate titles, and tick items to add in one batch (never auto-selects everything, downloads runtimes, or fetches metadata without confirmation; Windows executables prompt you to confirm the launch `.exe`). Scanning caps at 3 levels deep, 2000 folders, and 200 candidates without following symlinks, stopping once a game is detected and reporting any limits or unreadable folders.

After moving a game folder, quit the game first, then choose **Relocate Game Folder…** from the detail's **More** menu or the bottom of **Launch Config**. The engine must match the existing record; this preserves the ID, work info, categories, play stats, and arguments, and **does not move game files or saves**.

</details>

<a id="compatibility"></a>

## ✦ Game compatibility

The table below shows the launch paths available today. Real tests only cover the samples that were tested; they are not a guarantee for every work on the same engine.

🟢 Real game launch recorded　🟡 Partially verified / experimental　⚪ Wired up, not yet launch-tested　🔵 Needs per-work testing

| Engine | Runtime used | Current verification scope |
|---|---|---|
| RPG Maker MV / MZ | NW.js | 🟢 Real game launch recorded |
| RPG Maker XP / VX / VX Ace | mkxp-z | 🟢 Real game launch recorded |
| RPG Maker 2000 / 2003 | EasyRPG | 🟢 Real game launch recorded |
| Ren'Py | Ren'Py SDK | 🟢 Real game launch recorded |
| TyranoScript | NW.js | 🟡 Official V5 sample and original scripts of free works verified for translation and variable editing; Electron builds need separate adaptation and do not run as-is |
| KiriKiri / KAG | krkrsdl2 | 🟡 Experimental, commercial game compatibility not guaranteed |
| NScripter | ONSyuri | 🟢 Real game launch recorded |
| Siglus | siglus_rs | ⚪ Wired up, game launch not yet tested |
| Godot | Godot editor | ⚪ Wired up, game launch not yet tested |
| Windows programs (PE `.exe`) | Wine | 🔵 32-bit and 64-bit Minesweeper windows and console programs tested; individual works still need testing |

Windows programs run in a separate environment through Wine. It is not a security sandbox and does not make every program compatible; drivers, anti-cheat, DRM, unusual graphics APIs, and missing dependencies can all fail. Each game's Windows environment and runtime are stored separately, and uninstalling Wine does not delete those environments. Old records for Unity, RPG Developer Bakin, and WOLF RPG Editor are read through Wine and no longer appear as separate "detection only" engines.

#### iOS / iPadOS compatibility

Because iOS forbids spawning external runtime processes and unsigned JIT binaries, the iOS/iPadOS app runs supported engines in-process:

| Engine | iOS runtime | Notes |
|---|---|---|
| RPG Maker MV / MZ | Built-in local server + `WKWebView` | Out of the box; includes `save/` bridge, touch & gamepad controls, translation & trainer |
| TyranoScript / HTML5 | Built-in local server + `WKWebView` | Supports both unpacked HTML5 builds and Electron `app.asar` packages directly |
| RPG Maker 2000 / 2003, Ren'Py, Godot, Flash (`.swf`) | On-demand WebAssembly runtimes | Downloadable in-app from the Runtimes tab (EasyRPG, Ren'Py, Godot 3/4, Ruffle) with save bridging |
| RPG Maker XP/VX/VA, NScripter | Built-in native `XCFramework` | `mkxp-z` and `ONScripter` native runtimes are bundled out of the box in the unsigned IPA |
| Windows (`.exe` / Wine), Siglus | Not runnable on iOS | Still supported for library organization, metadata lookup, and save backups |

<img src=".github/assets/readme/mascot-feedback.gif" align="right" width="235" alt="Tsumigeya pixel mascot adjusting her glasses with a notebook">

Also note:

- TyranoScript and KiriKiri never guess save locations; set the folder by hand on the Saves tab. Setting a folder does not move files; a confirmed folder can be revealed in Finder or copied as a full path; a folder that no longer exists still shows as "location unknown", and clearing it restores auto detection.
- Saves are local manual import and export only, with **no cloud sync**; a valid but empty folder shows as "no saves yet" and stays distinct from an unknown location.
- The save folder cannot be changed, imported, or exported while the game is running.
- **The interface is available in Simplified Chinese, English and Japanese** (Settings → Language), and follows the system language by default.

> [!TIP]
> Hitting a compatibility problem with a specific work? [File a compatibility report](https://github.com/Yometenma/Tsumigeya/issues/new?template=compatibility.yml) or post in the [Discord "compatibility reports" forum](https://discord.gg/kqut5fAnyk) with the engine, game version, and reproduction steps. Please do not upload commercial game data or private saves.

<br clear="right">

<a id="data"></a>

## ✦ Where your data lives

<details>
<summary><b>💾 App data, caches, and save locations</b></summary>
<br>

The library, categories, settings, cached work info, and runtimes live in:

```text
# macOS
~/Library/Application Support/Tsumigeya/

# iOS / iPadOS (App Sandbox)
Application Support/Tsumigeya/   # Library, settings, metadata, runtimes
Documents/Games/                 # Imported games (visible in the Files app)
```

Rebuildable cover and preview image caches live separately in `~/Library/Caches/Tsumigeya/Artwork/`; after the system clears its caches, images that are no longer in memory are downloaded again. Images and text info are never written into game folders.

**Real game saves are not necessarily in that folder.** Save locations depend on the game and the engine; check the Saves tab in the game's details. Before migrating, quit the launcher and the related games, and back up app data, game folders, and saves separately; copying the app data folder is no substitute for backing up saves.

</details>

For more on installation, backups, networking, and launching, see the **[FAQ](docs/en/faq.md)**.

<a id="community"></a>

## ✦ Community

- 💬 **Discord**: [discord.gg/kqut5fAnyk](https://discord.gg/kqut5fAnyk) — compatibility reports forum, game recommendations, tester recruiting
- 🐧 **QQ group**: **1134670666** — usage chat and compatibility reports ([scan to join](website/assets/img/qq-group-qr.png))
- 🐞 **Issues**: [report a problem or suggest a feature](https://github.com/Yometenma/Tsumigeya/issues/new/choose)
- 🌐 **Website**: [yometenma.github.io/Tsumigeya](https://yometenma.github.io/Tsumigeya/)

<a id="development"></a>

## ✦ Contributing

Issues, documentation improvements, compatibility reports, and code are all welcome. For larger features or architectural changes, please open an Issue first.

The app uses Swift 6.2+ with the matching macOS / iOS SDKs. From the repository root:

```bash
# macOS
cd mac-native
swift build
swift test --no-parallel

# iOS / iPadOS
cd ios-app
xcodebuild -project TsumigeyaIOS.xcodeproj -scheme TsumigeyaIOS -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO build
```

Before running the app, set up a separate development data folder as described in the [contributing guide](CONTRIBUTING.md#搭建开发环境), so debugging does not rewrite your everyday game library.

- [Contributing guide](CONTRIBUTING.md): environment setup, layout, CLI, data safety, and pre-commit checks.
- [UI verification](docs/UI验收方法.md): how snapshots, real windows, and interaction checks differ.
- [Packaging and distribution](docs/打包与分发.md): DMG packaging, signing, and pre-release checks.

<sub>These development documents are currently written in Chinese only. The user-facing docs are also available in English and Japanese: [FAQ](docs/en/faq.md) · [Getting game info](docs/en/game-info.md) · [Translation and cheats](docs/en/translation-and-cheats.md).</sub>

<a id="license"></a>

## ✦ License and credits

Tsumigeya is released under [GPL-3.0](LICENSE). Games, their assets, and third-party runtimes keep their own licenses; using this project does not change them.

Thanks to NW.js, mkxp-z, EasyRPG, Ren'Py, and the other runtime projects for the foundation, and to everyone who reported compatibility issues, tested, and improved things.

Tsumigeya is an independent open-source project and is not affiliated with DLsite.

<p align="center"><img src=".github/assets/readme/divider.png" width="360" alt=""></p>

<p align="center">
  <img src=".github/assets/readme/mascot-star.gif" width="195" alt="Tsumigeya pixel mascot winking and holding a glowing star"><br>
  <sub>If Tsumigeya helps you keep your games in order, a ⭐ is the best encouragement~</sub>
</p>
