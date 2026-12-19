**English** · [简体中文](../iOS安装与使用指南.md) · [日本語](../ja/ios-install.md)

# iOS / iPadOS Installation & Game Import Guide

This guide is written for **first-time sideloading users**. Follow the steps below and you can get Tsumigeya running on your iPhone or iPad in about 5–10 minutes.

---

## 3 Things to Know Before You Start

1. **Completely free**: You do **not** need a \$99 Apple Developer membership — any free Apple ID works.
2. **Requirements**: An iPhone or iPad running **iOS / iPadOS 26 or later**, plus a computer (Windows or Mac) for the first-time setup.
3. **Two Apple limits for free signing**:
   - **7-day refresh**: Free-signed apps expire after 7 days and will close immediately on launch. **Your games and saves are NOT lost** — never uninstall the app; simply re-sign / refresh it to keep playing.
   - **3-app limit**: Apple allows at most **3 free-signed apps** per device at the same time.

> [!TIP]
> If you prefer not to enter your primary Apple ID into third-party sideloading tools, you can create a separate **free burner Apple ID** just for signing apps — it will not affect your device's main iCloud or App Store account.

---

## Step 1: Install Tsumigeya onto Your iPhone / iPad (Pick One)

### Option A: SideStore (Recommended for Long-Term Use)

After a one-time setup with a computer, **you can refresh and update Tsumigeya directly on your iPhone / iPad over Wi-Fi without ever needing a computer again**.

1. Follow the **[SideStore official guide](https://sidestore.io/)** to install **SideStore** and its local loopback VPN app (such as **StosVPN** / **LocalDevVPN** from the App Store).
2. Open **SideStore** → go to **Sources** → tap **+** in the top-right corner and add the official Tsumigeya source URL:
   ```text
   https://raw.githubusercontent.com/Yometenma/Tsumigeya/main/website/sidestore-source.json
   ```
3. Find **Tsumigeya** in the source and tap **FREE / Get** to download and install. Future updates can be installed with one tap inside SideStore.
4. **Weekly refresh**: Connect to Wi-Fi, turn on the local loopback VPN, and tap **Refresh All** inside SideStore (you can also set up an iOS Shortcuts automation to refresh automatically while charging on Wi-Fi).

> You can also skip the source and manually download `Tsumigeya-<version>-unsigned.ipa` from **[Latest Release](https://github.com/Yometenma/Tsumigeya/releases/latest)** (do not download `.dmg`), save it to Files, and tap **+** in SideStore to install.

### Option B: Sideloadly (Fastest First-Time Setup, Windows & Mac)

Best if you just want to try Tsumigeya quickly without setting up SideStore:

1. Download **`Tsumigeya-<version>-unsigned.ipa`** from the **[Latest Release](https://github.com/Yometenma/Tsumigeya/releases/latest)** page (do not download `.dmg` — that one is for macOS).
2. Download and install **[Sideloadly](https://sideloadly.io/)** on your computer.
   - On **Windows**, also install the non-Microsoft-Store versions of **iTunes** and **iCloud** (links are listed on the Sideloadly download page).
3. Connect your iPhone / iPad via USB cable and tap **Trust This Computer** on your device.
4. Open Sideloadly:
   - Make sure your device appears under **iDevice**;
   - Drag `Tsumigeya-xxx-unsigned.ipa` onto the **IPA** box;
   - Enter your free Apple ID under **Apple Account** and click **Start**.
5. Enter your password and 2FA code when prompted. Wait until it says **Done**.

### Option C: Xcode on Mac

1. Open `ios-app/TsumigeyaIOS.xcodeproj` in Xcode.
2. Select the project → **Signing & Capabilities** → sign in with your free Apple ID under **Team**.
3. Pick your connected iPhone / iPad as the run destination and click **▶ (Run)**.

### No-PC Alternatives

- **iOS 27 and later**: You can try the open-source **[SideInstaller](https://github.com/FrizzleM/SideInstaller)** (`https://sideinstaller.net`) to install SideStore directly on-device, then add the Tsumigeya source URL from Option A.
  > [!WARNING]
  > Only use the official GitHub repository or `sideinstaller.net`. Avoid lookalike `.com` phishing sites, and prefer a free burner Apple ID.
- **All iOS versions (including iOS 26)**: If you have your own signing certificate (`.p12` + `.mobileprovision`), you can add the Tsumigeya source URL or import `Tsumigeya-<version>-unsigned.ipa` directly in the open-source on-device signer **[Feather](https://github.com/khcrysalis/Feather)**.

---

## Step 2: Two Required Settings Before First Launch

After installing, tapping the Tsumigeya icon will usually show an "Untrusted Developer" or "Developer Mode Required" alert. Complete these two steps once:

1. **Trust the certificate**
   - Open **Settings → General → VPN & Device Management**
   - Tap your Apple ID under *Developer App* and tap **Trust**.
2. **Enable Developer Mode**
   - Open **Settings → Privacy & Security**, scroll to the bottom
   - Tap **Developer Mode**, toggle it on, and restart your device when prompted. Confirm after reboot.

Now tap Tsumigeya on your Home Screen to launch!

---

## Step 3: Add Games to Your Device

### Which games can run on iOS?

- **Ready out of the box**: **RPG Maker MV / MZ**, **RPG Maker XP / VX / VX Ace (built-in mkxp-z)**, **NScripter (built-in ONScripter)**, **TyranoScript** (unpacked HTML5 folders), and standard HTML5 web games.
- **One-tap runtime download**: **RPG Maker 2000 / 2003** — open the **Runtimes** tab inside Tsumigeya and tap download for **EasyRPG (WebAssembly)**.
- **Not runnable on iOS**: Windows `.exe` (Wine), KiriKiri, and desktop Ren'Py builds cannot run due to iOS platform limits, though you can still organize their metadata and save backups in your library.

### Two ways to import games

- **Method 1: Via the Files app (Recommended for large games)**
  1. Extract the game archive into a complete folder (keep all files together).
  2. Copy the game folder into **Files → On My iPhone/iPad → Tsumigeya → Games** (you can drag folders directly over USB using Finder on Mac or Apple Devices / iTunes File Sharing on Windows).
  3. Open Tsumigeya and tap **Scan** in the library.
- **Method 2: Import inside the app**
  - Tap **+** in Tsumigeya and pick a game `.zip` archive or folder directly from the Files picker.

---

## FAQ

### 1. The app crashes on launch after 7 days — did I lose my games or saves?

**No! Never uninstall Tsumigeya.**  
The free certificate simply expired:
- **SideStore**: Connect to Wi-Fi, enable the local loopback VPN, and tap **Refresh All**. If more than 7 days passed and SideStore itself won't open, reinstall SideStore over itself once from a computer and refresh.
- **Sideloadly**: Plug in and install the `.ipa` over the existing app using the same Apple ID.

All games, metadata, and saves stay intact (Tsumigeya automatically repairs sandbox paths on launch).

### 2. SideStore fails to refresh?

- Make sure you are on **Wi-Fi** (cellular data cannot refresh) and the local loopback VPN is turned on.
- If you see an Anisette server error, switch to a different Anisette server in SideStore Settings and try again.
- After a major iOS update, you may occasionally need to regenerate and import the pairing file using a computer.

### 3. Can I share saves between iOS and Mac / Windows?

**Yes.** RPG Maker MV / MZ saves are written directly to each game's `save/` folder, and you can export/import `.zip` save archives from the **Saves** tab to move progress between iOS, macOS, and Windows.

### 4. Seeing "Maximum number of apps reached"?

Free Apple IDs allow up to **3** sideloaded apps per device at once (SideStore itself counts as 1). Remove an unused sideloaded app and try again, or look into pairing SideStore with **LiveContainer** if you run many sideloaded apps.
