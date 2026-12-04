# Getting Game Info

**English** · [简体中文](../作品信息获取.md) · [日本語](../ja/game-info.md)

Tsumigeya natively fetches metadata with no API keys required from **DLsite, Steam, VNDB, and itch.io**, and also supports public web page + AI extraction, online search, manual entry, and custom local cover images. Metadata operations never modify your game files or saves.

## Language Preferences

Configure **Preferred Language** and **Fallback Language** in **Settings → Game Info** (Simplified Chinese, Traditional Chinese, Japanese, English, or Korean):

- Applies consistently to single lookups, refreshes, and batch fetching. Changing preferences does not rewrite existing metadata until you refresh manually.
- Store page language may differ from the game's playable languages; untranslated fields remain in their original text.

## Direct Sources (DLsite / Steam / VNDB / itch.io)

Open **Find Info…** on any game's detail page to browse matches on the left while previewing full details on the right:

- **DLsite**: Search by title, **RJ / VJ code**, or product URL, with optional section filtering (Adult / All Ages / Commercial). When a unique code is detected from the game folder, a one-click fetch button appears right on the detail page. Name searches never auto-select the first result.
- **Steam**: Connects directly to Steam Store search and app details by title, store URL, or `steam:AppID`. Folders containing `steam_appid.txt` are detected automatically during import and batch fetch.
- **VNDB**: Connects directly to the public VNDB catalog by Chinese, Japanese, or English title, `v` ID, or URL.
- **itch.io**: Search by title or paste an `https://creator.itch.io/game` link directly.
- **Automatic URL detection**: Pasting any DLsite, Steam, VNDB, or itch.io URL or ID automatically selects the right platform without switching tabs.

## Batch Fetching & Import Integration

- **Background execution**: Closing the batch modal lets the queue keep running in the background (progress appears in the sidebar), and you can review ready matches while the remaining items continue fetching.
- **Seamless import**: Single-game import can automatically fetch info when a unique ID is detected, and batch import includes an **Import & Fetch Info** button for newly added games.
- **Automatic title sync**: Linking a new work updates the library title for games whose names have not been manually edited (with a toggle on the preview bar); manually renamed games are always preserved.

## Local Custom Covers

- Drag any local image file onto a game's cover on the detail page, right-click the cover, or click **Choose Local Image…** in **Edit Game → Game Info** (PNG, JPG, WebP, GIF, or HEIC).
- Local covers are stored inside your data folder, protected from metadata refreshes, and cleaned up automatically when the game is removed.

## Other Games (AI / Manual)

Switch to **AI / Manual** in the lookup window for three additional options:

1. **Organize a Public Web Page with AI**: Configure an OpenAI-compatible endpoint and API key in **Settings → Game Info**, paste a public **HTTPS** product URL, review the extracted fields and quotes, and save. Your consent preference is remembered and can be toggled off anytime in Settings.
2. **Search Online by Title**: In **Settings → Game Info → Search Source**, choose Model Native Web Search (`responses` + `web_search`) or pair Tavily / SearXNG / a custom search API with any standard chat model.
3. **Manual Entry**: Fill in title, developer, description, tags, and an HTTPS or local cover image with no API or network calls required.

## Security, Local Models & Manual Edit Protection

- **Keychain isolation**: Model and search API keys are stored per endpoint in macOS Keychain, separate from game translation keys.
- **LAN & local models**: Endpoints allow HTTPS or localhost by default; LAN `http://` addresses require explicit authorization. Timeout, text length, JSON output, and thinking-mode options live under **Local Model & Compatibility**.
- **Manual edit protection**: Refreshing the same source preserves your manually edited fields, custom local cover, and category assignments. Batch fetching never calls paid AI APIs automatically.
