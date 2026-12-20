<p align="center">
  <img src=".github/assets/readme-banner.png" width="100%" alt="Tsumigeya：Mac で DLsite のゲームを整理して遊ぶ">
</p>

<p align="center">
  <a href="README.md"><img src="https://img.shields.io/badge/English-9a8f9c?style=flat-square&labelColor=3b2f3f" alt="English"></a>
  <a href="README.zh-CN.md"><img src="https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-9a8f9c?style=flat-square&labelColor=3b2f3f" alt="简体中文"></a>
  <a href="README.ja.md"><img src="https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-d4899b?style=flat-square&labelColor=3b2f3f" alt="日本語"></a>
</p>

<p align="center">
  <a href="https://github.com/Yometenma/Tsumigeya/releases/latest"><img src="https://img.shields.io/github/v/release/Yometenma/Tsumigeya?style=flat-square&label=%E6%9C%80%E6%96%B0%E7%89%88&labelColor=3b2f3f&color=d4899b" alt="最新版"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-b7aed6?style=flat-square&logo=apple&logoColor=white&labelColor=3b2f3f" alt="macOS 26+">
  <img src="https://img.shields.io/badge/iOS_%2F_iPadOS-26%2B-b7aed6?style=flat-square&logo=apple&logoColor=white&labelColor=3b2f3f" alt="iOS / iPadOS 26+">
  <img src="https://img.shields.io/badge/Apple_Silicon-only-9ccfc2?style=flat-square&labelColor=3b2f3f" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/SwiftUI-native-f0d49b?style=flat-square&logo=swift&logoColor=white&labelColor=3b2f3f" alt="SwiftUI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-d4899b?style=flat-square&labelColor=3b2f3f" alt="GPL-3.0"></a>
  <a href="https://github.com/Yometenma/Tsumigeya/stargazers"><img src="https://img.shields.io/github/stars/Yometenma/Tsumigeya?style=flat-square&label=Stars&labelColor=3b2f3f&color=f0d49b" alt="Stars"></a>
  <br>
  <a href="https://discord.gg/kqut5fAnyk"><img src="https://img.shields.io/badge/Discord-%E3%82%B3%E3%83%9F%E3%83%A5%E3%83%8B%E3%83%86%E3%82%A3%E3%81%AB%E5%8F%82%E5%8A%A0-5865F2?style=flat-square&logo=discord&logoColor=white&labelColor=3b2f3f" alt="Discord"></a>
  <a href="#community"><img src="https://img.shields.io/badge/QQ%E3%82%B0%E3%83%AB%E3%83%BC%E3%83%97-1134670666-12B7F5?style=flat-square&logo=qq&logoColor=white&labelColor=3b2f3f" alt="QQ グループ 1134670666"></a>
  <a href="https://yometenma.github.io/Tsumigeya/"><img src="https://img.shields.io/badge/%E5%85%AC%E5%BC%8F%E3%82%B5%E3%82%A4%E3%83%88-yometenma.github.io-d4899b?style=flat-square&labelColor=3b2f3f" alt="公式サイト"></a>
</p>

<p align="center">
  <b><a href="https://yometenma.github.io/Tsumigeya/">公式サイト</a></b> ✦
  <b><a href="https://github.com/Yometenma/Tsumigeya/releases/latest">最新版をダウンロード</a></b> ✦
  <a href="#compatibility">ゲームの互換性</a> ✦
  <a href="docs/ja/faq.md">よくある質問</a> ✦
  <a href="更新日志.md">更新履歴</a> ✦
  <a href="CONTRIBUTING.md">開発に参加</a>
</p>

<p align="center"><img src=".github/assets/readme/divider.png" width="360" alt=""></p>

<img src=".github/assets/readme/mascot-play.gif" align="right" width="175" alt="コントローラーを持つ Tsumigeya のドット絵マスコット">

**Tsumigeya** は、DLsite の同人ゲームのための **macOS・iOS / iPadOS ネイティブランチャー**です。

すでにダウンロードして解凍したゲームをライブラリに追加すると、エンジンを判別して対応するランタイムを導入し、同じ場所から起動・管理できるようになります。作品情報、分類、セーブデータのバックアップもここにまとまるので、フォルダを行き来する必要はありません。

> [!NOTE]
> **汎用の Windows エミュレーターではなく、ゲームの購入やダウンロードも行いません。** 起動できるかどうかはエンジン、スクリプト、プラグイン、ランタイムの互換性に依存します。判別に成功しても、すべての作品が動くという意味ではありません。

<br clear="right">

<p align="center">
  <img src="website/assets/img/ui-library.webp" width="920" alt="Tsumigeya のゲームライブラリ：カバーギャラリー本棚と作品種別で自動分類されたサイドバー">
</p>
<p align="center"><sub>実際の画面。デモ画面には公開体験版作品（『雲海のフロンティア』体験版 © New RPG Project 等）が含まれます</sub></p>

<a id="features"></a>

## ✦ 主な機能と特徴

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-batch.webp" alt="一括追加：ゲームのコレクションフォルダをスキャンしてエンジンを判別"><br>
      <b>📚 積みゲーを自分だけの本棚に</b><br>
      <sub>カバーギャラリー／リスト表示、自動・手動分類、プレイ時間記録、同一作品の多言語版切替、<code>⌘⇧H</code> プライバシーぼかしに対応。単体フォルダもコレクション丸ごともドラッグ＆ドロップで一括追加できます。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-engines.webp" alt="エンジン管理：各ゲームエンジンのランタイムを一括導入・管理"><br>
      <b>⚙️ ランタイム管理と起動前チェックを一括で</b><br>
      <sub>ファイル構成からエンジンを判別し、NW.js（複数バージョン）、<code>mkxp-z</code>、EasyRPG、Ren'Py、ONSyuri、krkrsdl2、Wine などをまとめて管理。起動前のファイル整合性・Shift-JIS 文字化け診断を備え、ランチャー終了後もゲームは動き続けます。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-preview.webp" alt="作品詳細：カバー、紹介、タグ、起動ボタン"><br>
      <b>🔍 マルチプラットフォーム作品情報</b><br>
      <sub><b>DLsite・Steam・VNDB・itch.io</b> の作品情報を API キー不要で取得（タイトル・RJ/VJ コード・URL 対応）。バックグラウンド一括補完、AI 補助／手動入力、ローカルカバー画像の差し替えもでき、手編集は更新後も保持されます。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-translate.webp" alt="独立したゲーム翻訳ウィンドウ：4 エンジン切替と 3 ステップ案内"><br>
      <b>🈳 専用ゲーム翻訳＆トレーナー</b><br>
      <sub><b>Apple オフライン翻訳（無料・設定不要）</b>、<b>Google 翻訳</b>、<b>DeepL / DeepLX</b>、<b>AI LLM</b> を自在に切替。用語集、MTool / ParaTranz / CSV インポート、自動折り返し、ホットリロード、<code>⇧F9</code> バイリンガル切替に対応し、MV/MZ・RGSS・Ren'Py・Tyrano・吉里吉里・HTML5・EasyRPG・NScripter・Wine メモリ検索向けトレーナーも搭載（<a href="docs/ja/translation-and-cheats.md">使い方</a>参照）。</sub>
    </td>
  </tr>
</table>

- **同人 RPG / AVG 向けの快適機能**：RPG ツクール XP / VX / VX Ace（`mkxp-z`）向けのマウス操作・クリック移動に加え、長押し倍速、演出スキップ、ミニマップ位置特定、回想全開放／取り消しに対応。
- **安心のローカルセーブ管理**：分かりやすいセーブ名表示、ワンクリック ZIP 書き出し、ドラッグ＆ドロップ復元に対応。取り込み前は整合性チェックと `.tsumigeya-bak` 自動バックアップを行い、ゲーム実行中は誤操作を防ぎます。
- **ネイティブ＆完全ローカル**：Apple Silicon 向け SwiftUI ネイティブ実装。画像キャッシュで軽快に動作し、簡体字中国語・English・日本語 UI を標準搭載しています。

<a id="install"></a>

## ✦ ダウンロードとインストール

### macOS

> [!IMPORTANT]
> **macOS 26** 以降と **Apple Silicon** が必要です。Intel 向けのパッケージは提供していません。

1. **[最新版](https://github.com/Yometenma/Tsumigeya/releases/latest)** を開き、添付ファイルから `Tsumigeya-<バージョン>.dmg` をダウンロードします。
2. DMG を開き、`Tsumigeya.app` を「アプリケーション」へドラッグします。旧バージョンを更新する場合は、先にアプリを終了してください。
3. Tsumigeya を開き、以下の手順でゲームを追加します。

### iOS / iPadOS

> [!IMPORTANT]
> **iOS / iPadOS 26** 以降が必要です。有料の Apple Developer 登録は不要で、通常の無料 Apple ID でインストールできます。
>
> 👉 **`.ipa` の導入が初めての方はこちら：[iOS / iPadOS インストール＆ゲーム取り込みガイド](docs/ja/ios-install.md)**（Sideloadly / SideStore / AltStore の手順、証明書の信頼、デベロッパモード、7 日ごとの更新をわかりやすく解説しています）。

1. **[最新版](https://github.com/Yometenma/Tsumigeya/releases/latest)** から `Tsumigeya-<バージョン>-unsigned.ipa` をダウンロードし、**Sideloadly / SideStore / AltStore** で端末にインストールします（Mac の Xcode で `ios-app/TsumigeyaIOS.xcodeproj` を開いて実機ビルドすることも可能です）。
2. アプリ内でゲームフォルダまたは `.zip` を取り込むか、iOS の「ファイル」アプリ／Finder から **この iPhone/iPad 内 → Tsumigeya → Games**（`Documents/Games/`）にフォルダを配置してスキャンします。
3. RPG Maker MV / MZ のセーブデータは各ゲームの `save/` フォルダへ直接橋渡しされるため macOS / Windows と互換性があり、7 日ごとの再署名や再インストールに伴うサンドボックスパスの変化も自動で修復されます。

バージョンごとの更新内容、インストール要件、既知の制限は[リリース](https://github.com/Yometenma/Tsumigeya/releases)にあります。リリースの添付ファイル `SHA256SUMS.txt` で、ダウンロードが壊れていないか確認できます。

<details>
<summary><b>🔒 初回起動を macOS に止められた場合</b></summary>
<br>

現在のパッケージは **ad-hoc 署名のみで、Apple の公証を受けておらず**、Developer ID による配布署名もありません。そのため macOS が初回起動を止めることがあります。

パッケージがこのリポジトリのものだと確認でき、提供元を信頼できる場合に限り、インストール済みのアプリに対してターミナルで次を実行できます。

```bash
xattr -dr com.apple.quarantine /Applications/Tsumigeya.app
```

その後、アプリをもう一度開いてください。この操作はそのアプリのダウンロード隔離フラグを外すだけで、**システム全体のセキュリティ保護を無効にするものではありません**。詳しくは[よくある質問](docs/ja/faq.md#first-launch)をご覧ください。

</details>

<a id="first-game"></a>

## ✦ 最初のゲームを追加する

1. **まずゲームを解凍します。** フォルダはそのまま残し、`.exe` だけを別の場所へ移さないでください。
2. **ライブラリに追加します。** ゲームフォルダをウィンドウへドラッグするか、「ゲームを追加」（`⌘O`）からフォルダ内の任意のファイル（`.exe` や `.app` など）を選び、判別されたエンジンとフォルダを確認します。
3. **ランタイムを用意します。** 依存関係が足りない場合は、サイドバーの「エンジン管理」で対応するモジュールを導入してから起動します。
4. **作品情報を補完します。** 詳細ページで「作品情報を検索…」をクリックし、DLsite（作品名・RJ/VJ 番号・リンク）、API キー不要の Steam / VNDB / itch.io 直結、AI 整理／手動入力、ローカルカバーのドラッグ設定から選べます。プレビューを確認して確定してください。新しい作品を関連付けると、未編集のライブラリ名は既定で自動同期されます（チェックを外して無効化可能）。

ゲームの詳細は「作品概要」「セーブ」「起動設定」（`⌘1`–`⌘3`）の 3 タブに分かれ、「ゲーム翻訳」と「トレーナー」は独立したツールウィンドウ、ランタイムはサイドバーの「エンジン管理」で扱います。起動前には自動チェックが走り、問題がある場合は「起動設定 → 起動チェック…」や「その他 → 起動条件を確認…」からファイル整合性・Shift-JIS 文字化け・ランタイム・起動プランを確認できます。

<details>
<summary><b>🗂 自動分類と手動整理</b></summary>
<br>

作品情報を保存すると、判別された種別に応じてロールプレイング、アドベンチャー、シミュレーション、アクション、パズルへ自動分類されます。ジャンルタグは作品情報に残り、上位分類には混ざりません。種別不明の作品は推測せず、手動で整理できます。

「ゲームを編集 → 分類」でチェックを切り替えて「保存」を押すとまとめて保存され、その後の情報更新でも手動調整が保持されます。「自動分類に戻す」は確認後に即座に適用され、手動調整を消して現在の種別で分類し直します。種別分類は名前変更や削除ができ、削除後に更新で自動復活することはありません。

</details>

<details>
<summary><b>🌐 マルチプラットフォーム情報・言語設定・AI 整理</b></summary>
<br>

「設定 → 作品情報」で優先言語とフォールバック言語（簡体字・繁体字・日本語・英語・韓国語）を指定できます。DLsite は言語ごとにキャッシュされるため、切替後は既存作品を手動更新してください。DLsite 以外にも **Steam・VNDB・itch.io** に API キー不要で直結し（どのタブに URL や番号を貼っても提供元を自動判別）、カバーへローカル画像をドラッグして差し替えられます。

それ以外の作品は「AI／手動」タブから公開ストアページを AI に渡す、Tavily／SearXNG／カスタム検索（またはネイティブ検索）で候補を探す、あるいは全項目を手入力できます。外部情報はすべて出典引用付きでプレビュー確認でき、RJ 番号を捏造せず、API キーは翻訳用とは別にキーチェーンへ保存されます。一括補完が有料 AI を自動で呼ぶことはありません。詳しくは[作品情報の取得](docs/ja/game-info.md)をご覧ください。

</details>

<details>
<summary><b>📦 作品情報の一括補完</b></summary>
<br>

サイドバーの「作品情報を一括補完…」は現在の絞り込み範囲を処理します。既定では未関連付け作品を補完し、既存作品を更新しつつ手動修正とローカルカバーを保持することもできます。一意の番号（RJ 番号や `steam_appid.txt` など）は自動取得し、名前検索や複数候補は確認待ちに入り、先頭候補を勝手に選ぶことはありません。

開始後にパネルを閉じてもバックグラウンドで継続（サイドバーに進捗表示）され、処理中に確認待ち項目を連続チェックしたり、一時停止・再開・失敗項目のまとめて再試行ができます。

</details>

<details>
<summary><b>🚚 一括追加とフォルダ再指定</b></summary>
<br>

サイドバーの「一括追加…」を選ぶか、複数のゲームが入ったフォルダをウィンドウへドラッグすると、スキャン後にエンジン確認・重複タイトル修正・個別チェックを経てまとめて追加できます（自動全選択・ランタイム自動導入・無断関連付けは行いません。Windows プログラムは起動 `.exe` を確認します）。スキャンは最大 3 階層・2000 フォルダ・200 候補までで、シンボリックリンクはたどらず、上限到達や読み取り不可フォルダは通知されます。

ゲームを移動した後はゲームを終了してから、詳細の「その他」メニューまたは「起動設定」下部の「ゲームフォルダを再指定…」を選びます。エンジンは元記録と一致している必要があり、ID・作品情報・分類・プレイ記録・引数は保持されます。**ゲームファイルやセーブデータは移動しません。**

</details>

<a id="compatibility"></a>

## ✦ ゲームの互換性

以下の表は、現在利用できる起動経路を示したものです。実機での検証は試験したサンプルに対する結果であり、同じエンジンのすべての作品を保証するものではありません。

🟢 実ゲームでの起動実績あり　🟡 一部検証済み／実験的　⚪ 接続済み、起動は未検証　🔵 作品ごとの検証が必要

| ゲームエンジン | 使用するランタイム | 現在の検証範囲 |
|---|---|---|
| RPG Maker MV / MZ | NW.js | 🟢 実ゲームでの起動実績あり |
| RPG Maker XP / VX / VX Ace | mkxp-z | 🟢 実ゲームでの起動実績あり |
| RPG Maker 2000 / 2003 | EasyRPG | 🟢 実ゲームでの起動実績あり |
| Ren'Py | Ren'Py SDK | 🟢 実ゲームでの起動実績あり |
| TyranoScript | NW.js | 🟡 公式 V5 サンプルと無料作品のオリジナル脚本で翻訳・変数編集を検証済み。Electron の配布物は別途対応が必要で、そのままでは起動できません |
| 吉里吉里 / KAG | krkrsdl2 | 🟡 実験的。商用ゲームの互換性は保証しません |
| NScripter | ONSyuri | 🟢 実ゲームでの起動実績あり |
| Siglus | siglus_rs | ⚪ 接続済み、ゲームの起動は未検証 |
| Godot | Godot エディター | ⚪ 接続済み、ゲームの起動は未検証 |
| Windows プログラム（PE `.exe`） | Wine | 🔵 32／64 ビットのマインスイーパーとコンソールプログラムで検証済み。個々の作品は別途検証が必要です |

Windows のプログラムは Wine によって独立した環境で実行されます。セキュリティサンドボックスではなく、すべてのプログラムの互換性も保証しません。ドライバー、アンチチート、DRM、特殊なグラフィックス API、不足した依存関係によって失敗することがあります。ゲームごとの Windows 環境とランタイムは別々に保存され、Wine をアンインストールしてもこれらの環境は削除されません。Unity、RPG Developer Bakin、WOLF RPG Editor の古い記録は Wine 経由で読み込まれ、「判別のみ」のエンジンとしては表示されなくなりました。

#### iOS / iPadOS の互換性

iOS では外部ランタイムの子プロセス起動や未署名 JIT バイナリの実行が制限されるため、対応エンジンのみをアプリ内プロセスで実行します。

| ゲームエンジン | iOS での実行方式 | 備考 |
|---|---|---|
| RPG Maker MV / MZ | 内蔵ローカルサーバー + `WKWebView` | そのまま起動可能。`save/` 橋渡し・タッチ／コントローラー操作・翻訳・トレーナーに対応 |
| TyranoScript / HTML5 | 内蔵ローカルサーバー + `WKWebView` | 解凍済み HTML5 構成および Electron `app.asar` 直接読み込みに対応 |
| RPG Maker 2000 / 2003・Ren'Py・Godot・Flash（`.swf`） | オンデマンド WebAssembly | アプリ内の「ランタイム」画面から EasyRPG / Ren'Py / Godot / Ruffle を導入して起動可能（セーブ橋渡し対応） |
| RPG Maker XP/VX/VA・NScripter | 内蔵ネイティブ `XCFramework` | `mkxp-z`・`ONScripter` ネイティブランタイムを未署名 IPA に標準同梱、そのまま起動可能 |
| Windows（`.exe` / Wine）・Siglus | iOS では起動非対応 | ライブラリ管理・作品情報取得・セーブデータのバックアップは利用可能 |

<img src=".github/assets/readme/mascot-feedback.gif" align="right" width="235" alt="ノートを開いて眼鏡を直す Tsumigeya のドット絵マスコット">

あわせてご注意ください。

- TyranoScript と吉里吉里はセーブ位置を推測しません。セーブデータのタブでフォルダを手動で指定できます。指定してもファイルは移動しません。確定済みのフォルダは Finder で表示したり、フルパスをコピーしたりできます。存在しなくなったフォルダは「場所不明」と表示され、解除すると自動検出に戻ります。
- セーブデータはローカルでの手動の書き出しと取り込みのみで、**クラウド同期はありません**。有効だが空のフォルダは「まだセーブデータがありません」と表示され、場所不明とは区別されます。
- ゲームの実行中は、セーブフォルダの変更も書き出し・取り込みもできません。
- **画面は簡体字中国語・英語・日本語に対応しています**（設定 → 言語）。既定ではシステム言語に従います。

> [!TIP]
> 特定の作品で互換性の問題に遭遇した場合は、[互換性の報告](https://github.com/Yometenma/Tsumigeya/issues/new?template=compatibility.yml)を送るか、[Discord の「互換性フィードバック」フォーラム](https://discord.gg/kqut5fAnyk)にエンジン、ゲームのバージョン、再現手順を添えて投稿してください。商用ゲームの本体や私的なセーブデータはアップロードしないでください。

<br clear="right">

<a id="data"></a>

## ✦ データの保存場所

<details>
<summary><b>💾 アプリのデータ、キャッシュ、セーブデータの場所</b></summary>
<br>

ゲームライブラリ、分類、設定、作品情報のキャッシュ、ランタイムは次の場所に保存されます。

```text
# macOS
~/Library/Application Support/Tsumigeya/

# iOS / iPadOS（アプリサンドボックス）
Application Support/Tsumigeya/   # ライブラリ・設定・作品情報・ランタイム
Documents/Games/                 # 取り込んだゲーム（「ファイル」アプリからアクセス可能）
```

再生成できるカバーとプレビュー画像のキャッシュは `~/Library/Caches/Tsumigeya/Artwork/` に別途保存されます。システムがキャッシュを削除した後は、メモリ上にない画像は再ダウンロードされます。画像とテキスト情報がゲームのフォルダに書き込まれることはありません。

**実際のゲームのセーブデータがこのフォルダにあるとは限りません。** セーブ位置はゲームとエンジンによって異なるため、詳細のセーブデータのタブで確認してください。移行の前にランチャーと該当のゲームを終了し、アプリのデータ、ゲームのフォルダ、セーブデータをそれぞれバックアップしてください。アプリのデータフォルダをコピーすることは、セーブデータのバックアップの代わりにはなりません。

</details>

インストール、バックアップ、ネットワーク、起動に関する詳しい内容は**[よくある質問](docs/ja/faq.md)**をご覧ください。

<a id="community"></a>

## ✦ コミュニティ

- 💬 **Discord**：[discord.gg/kqut5fAnyk](https://discord.gg/kqut5fAnyk) — 互換性フィードバックのフォーラム、ゲームの紹介、テスター募集
- 🐧 **QQ グループ**：**1134670666** — 使い方の相談と互換性の報告（[QR コードで参加](website/assets/img/qq-group-qr.png)）
- 🐞 **Issues**：[問題の報告や提案](https://github.com/Yometenma/Tsumigeya/issues/new/choose)
- 🌐 **公式サイト**：[yometenma.github.io/Tsumigeya](https://yometenma.github.io/Tsumigeya/)

<a id="development"></a>

## ✦ 開発に参加する

Issue、ドキュメントの改善、互換性の記録、コードのいずれも歓迎します。大きな機能追加やアーキテクチャの変更は、先に Issue で相談してください。

アプリは Swift 6.2 以降と対応する macOS / iOS SDK を使用します。リポジトリのルートで次を実行します。

```bash
# macOS
cd mac-native
swift build
swift test --no-parallel

# iOS / iPadOS
cd ios-app
xcodebuild -project TsumigeyaIOS.xcodeproj -scheme TsumigeyaIOS -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO build
```

アプリを実行する前に、[コントリビューションガイド](CONTRIBUTING.md#搭建开发环境)の手順で開発用のデータフォルダを分けておくことをおすすめします。デバッグが日常のゲームライブラリを書き換えないようにするためです。

- [コントリビューションガイド](CONTRIBUTING.md)：環境構築、ディレクトリ構成、CLI、データの安全性、コミット前の確認。
- [UI 検証の方法](docs/UI验收方法.md)：スナップショット、実ウィンドウ、操作の検証の違い。
- [パッケージングと配布](docs/打包与分发.md)：DMG の作成、署名、リリース前の確認。

<sub>これらの開発向けドキュメントは現在、中国語のみです。利用者向けのドキュメントは英語と日本語でも用意しています：[よくある質問](docs/ja/faq.md) · [作品情報の取得](docs/ja/game-info.md) · [翻訳とチート](docs/ja/translation-and-cheats.md)。</sub>

<a id="license"></a>

## ✦ ライセンスと謝辞

Tsumigeya は [GPL-3.0](LICENSE) で公開されています。ゲーム本体、素材、サードパーティのランタイムのライセンスは、本プロジェクトの利用によって変わるものではありません。

基盤を提供してくださっている NW.js、mkxp-z、EasyRPG、Ren'Py ほかのランタイムプロジェクトと、互換性の報告、検証、改善に協力してくださった皆さんに感謝します。

Tsumigeya は独立したオープンソースプロジェクトであり、DLsite とは関係ありません。

<p align="center"><img src=".github/assets/readme/divider.png" width="360" alt=""></p>

<p align="center">
  <img src=".github/assets/readme/mascot-star.gif" width="195" alt="ウインクして光る星を掲げる Tsumigeya のドット絵マスコット"><br>
  <sub>Tsumigeya のおかげでゲームをきちんと整理できたら、⭐ をひとつもらえると嬉しいです～</sub>
</p>
