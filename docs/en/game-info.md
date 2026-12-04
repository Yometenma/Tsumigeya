# Getting Game Info

**English** · [简体中文](../作品信息获取.md) · [日本語](../ja/game-info.md)

Tsumigeya can fetch metadata from DLsite, or populate info for non-DLsite games using a public web page + AI, online search, or manual entry. Metadata operations never modify your game files or saves.

## Language Preferences

Configure **Preferred Language** and **Fallback Language** in **Settings → Game Info** (Simplified Chinese, Traditional Chinese, Japanese, English, or Korean):

- Applies to single lookups, refreshes, and batch DLsite fetches. Changing preferences does not rewrite existing metadata until you refresh manually.
- Store page language is not always the same as the game's supported languages; untranslated fields on DLsite remain in their original text.

## DLsite Lookup

Click **Find Info…** on a game's detail page and enter a title, RJ code, or DLsite URL. Tsumigeya never auto-selects the first search result — you preview details before confirming.

## Non-DLsite Games (AI / Manual)

Open **Find Info…** and switch to **Other Games · AI / Manual**:

### 1. Organize a Public Web Page with AI

1. In **Settings → Game Info**, enter an OpenAI-compatible endpoint (`chat/completions` or `responses` full URL), model name, and API key, then click **Test Connection**.
2. Paste a public **HTTPS** product page URL and click **Fetch & Organize**.
3. Tsumigeya reads visible page text and asks the model to extract fields with source quotes; cover art comes only from the page's own share metadata.
4. Review, check, or edit fields in the preview, then click **Confirm & Save Selected**.

> Only public static HTML is fetched (no JS execution or browser cookies). Pages behind logins, anti-bot gates, or client-side rendering may fail — try another public page or enter fields manually.

### 2. Search Online by Title

Configure **Settings → Game Info → Search Source**:
- **Model Native Web Search**: Requires the `responses` API with `web_search` enabled on your provider.
- **Tavily / SearXNG / Custom API**: Runs search directly from the app and shows candidate links, so **standard chat models do not need tool calling or built-in browsing**. Pick a candidate page to fetch, organize, and preview.
- **Disabled**: Use direct URL extraction or manual entry only.

### 3. Manual Entry

Click **Enter Manually…** to fill in title, developer, description, tags, and a public HTTPS cover URL with no API or network calls required.

## Credentials, Local Models & Refresh Behavior

- **Keychain isolation**: Model and search API keys are stored per endpoint in macOS Keychain, separate from game translation keys, and never written to library files or logs.
- **LAN & local models**: Endpoints allow HTTPS or local `localhost` / `127.0.0.1` by default. Entering a LAN `http://` address reveals an **Authorize LAN HTTP Endpoint** toggle (revoked automatically if the URL changes); web page and cover fetches remain HTTPS-only. Timeout, text length limit, JSON output, and thinking-mode options are under **Local Model & Compatibility**.
- **Manual edit protection**: Refreshing the same source preserves your manually edited fields and custom categories. Batch DLsite fetch never calls paid AI APIs automatically.
