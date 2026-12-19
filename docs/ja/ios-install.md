[English](../en/ios-install.md) · [简体中文](../iOS安装与使用指南.md) · **日本語**

# iOS / iPadOS インストール＆ゲーム取り込みガイド

このガイドは**サイドロードが初めての方**向けの手順書です。順番に進めれば 5〜10 分ほどで iPhone / iPad に Tsumigeya を導入できます。

---

## はじめる前に知っておくべき 3 つのこと

1. **完全無料**：年間 99 ドルの有料 Apple Developer 登録は不要です。普段の無料 Apple ID でインストールできます。
2. **動作要件**：**iOS / iPadOS 26 以降**の iPhone / iPad と、初回セットアップ用のパソコン（Windows / Mac どちらでも可）。
3. **無料署名に対する Apple の制限（2 つ）**：
   - **7 日ごとの更新（再署名）が必要**：期限が切れると起動直後に落ちますが、**ゲームやセーブデータは消えません**。絶対にアンインストールせず、再署名するだけで続きから遊べます。
   - **1 台につき無料署名アプリは同時に 3 つまで**。

> [!TIP]
> 普段使いの Apple ID をツールに入力したくない場合は、署名専用の**無料サブ Apple ID** を作って使っても問題ありません（端末の iCloud や App Store には影響しません）。

---

## ステップ 1：iPhone / iPad へインストール（方法を選択）

### 方法 A：SideStore を使う（おすすめ・長期利用に最適）

初回だけパソコンで導入すれば、**以降は Wi-Fi 接続時に端末単体で再署名やバージョン更新ができ、パソコンは不要になります**。

1. **[SideStore 公式サイト](https://sidestore.io/)** の手順に沿って、端末に **SideStore** とローカル VPN アプリ（App Store の **StosVPN** / **LocalDevVPN** など）を導入します。
2. **SideStore** を開き、**Sources（ソース）** タブの右上 **「+」** から Tsumigeya 公式ソース URL を追加します。
   ```text
   https://raw.githubusercontent.com/Yometenma/Tsumigeya/main/website/sidestore-source.json
   ```
3. ソース一覧から **Tsumigeya** を選んで **FREE / 入手** をタップすると自動でダウンロード＆インストールされます。今後のアップデートもワンタップで行えます。
4. **7 日ごとの更新**：Wi-Fi に接続してローカル VPN をオンにし、SideStore 内で **Refresh All** をタップします（iOS の「ショートカット」オートメーションで充電＋Wi-Fi 接続時に自動更新することも可能です）。

> ソースを追加せず、**[最新版リリースページ](https://github.com/Yometenma/Tsumigeya/releases/latest)** から `Tsumigeya-<バージョン>-unsigned.ipa`（`.dmg` は macOS 用）をダウンロードし、SideStore の **「+」** から手動で選ぶこともできます。

### 方法 B：Sideloadly を使う（初回がいちばん簡単・Windows / Mac 対応）

SideStore の初期設定を省いてすぐ試したい方におすすめです。

1. **[最新版リリースページ](https://github.com/Yometenma/Tsumigeya/releases/latest)** から **`Tsumigeya-<バージョン>-unsigned.ipa`** をダウンロードします（`.dmg` は macOS 用です）。
2. パソコンに **[Sideloadly](https://sideloadly.io/)** をインストールします。
   - **Windows の場合**：Microsoft Store 版ではない公式サイト版の **iTunes** と **iCloud** も必要です（Sideloadly 公式サイトにリンクがあります）。
3. USB ケーブルで iPhone / iPad を接続し、端末側で **「このコンピュータを信頼」** をタップします。
4. Sideloadly を起動し、次を行います。
   - **iDevice** に自分の端末が表示されていることを確認；
   - ダウンロードした `Tsumigeya-xxx-unsigned.ipa` を **IPA** 枠へドラッグ；
   - **Apple Account** に無料 Apple ID を入力して **Start** をクリック。
5. パスワードと 2 ファクタ認証コードを入力し、**Done** と表示されれば完了です。

### 方法 C：Mac の Xcode から直接ビルド

1. Xcode で `ios-app/TsumigeyaIOS.xcodeproj` を開きます。
2. プロジェクト設定の **Signing & Capabilities → Team** に無料 Apple ID を設定します。
3. 接続した iPhone / iPad を選んで **▶（Run）** を押します。

### パソコンがない場合の代替手段

- **iOS 27 以降**：オープンソースの **[SideInstaller](https://github.com/FrizzleM/SideInstaller)**（公式サイト `https://sideinstaller.net`）で端末単体から SideStore を導入し、上の方法 A のソース URL を追加できます。
  > [!WARNING]
  > 必ず公式 GitHub または `sideinstaller.net` のみを利用してください。偽の `.com` サイトにはアクセスせず、無料サブ Apple ID の利用をおすすめします。
- **全バージョン対応（iOS 26 含む）**：個人署名証明書（`.p12` + `.mobileprovision`）をお持ちの場合は、オープンソースの端末内署名アプリ **[Feather](https://github.com/khcrysalis/Feather)** に上のソース URL を追加するか、`Tsumigeya-<バージョン>-unsigned.ipa` を読み込んでインストールできます。

---

## ステップ 2：初回起動前に端末で行う 2 つの許可設定

インストール直後にアイコンをタップすると「信頼されていないデベロッパ」や「デベロッパモードが必要」と表示されます。初回のみ以下を設定してください。

1. **証明書を信頼する**
   - **「設定」→「一般」→「VPN とデバイス管理」** を開く
   - 「デベロッパアプリ」内の自分の Apple ID をタップし、**「信頼」** を選択。
2. **デベロッパモードをオンにする**
   - **「設定」→「プライバシーとセキュリティ」** を一番下までスクロール
   - **「デベロッパモード」** をオンにし、案内に従って端末を再起動・確認。

これでホーム画面の Tsumigeya を開けるようになります。

---

## ステップ 3：ゲームを端末に入れて遊ぶ

### iOS でそのまま遊べるエンジン

- **そのまま起動可能**：**RPG Maker MV / MZ**、**RPG Maker XP / VX / VX Ace（内蔵 mkxp-z）**、**NScripter（内蔵 ONScripter）**、**TyranoScript**（解凍済みの HTML5 フォルダ）、標準 HTML5 ゲーム。
- **ワンタップ導入で起動可能**：**RPG Maker 2000 / 2003**（アプリ内の「ランタイム」タブから **EasyRPG** をダウンロード）。
- **iOS では起動非対応**：Windows `.exe`（Wine）・吉里吉里・デスクトップ版 Ren'Py（ライブラリ管理やセーブデータのバックアップは利用できます）。

### ゲームの取り込み方法

- **方法 1：「ファイル」アプリ経由（大容量ゲームにおすすめ）**
  1. ゲームをフォルダごと解凍します。
  2. 端末の **「ファイル」→「この iPhone/iPad 内」→「Tsumigeya」→「Games」** にフォルダをコピーします（USB 経由で Mac の Finder や Windows の iTunes ファイル共有から入れると高速です）。
  3. Tsumigeya を開き、ライブラリ画面の **スキャン** をタップします。
- **方法 2：アプリ内から直接取り込む**
  - ライブラリの **「+」** から `.zip` ファイルまたはゲームフォルダを直接選択します。

---

## よくある質問

### 1. 7 日経って起動できなくなりました。ゲームやセーブデータは消えますか？

**消えません！Tsumigeya は絶対に削除しないでください。**  
無料証明書の期限が切れただけです。
- **SideStore**：Wi-Fi 接続＋ローカル VPN オンの状態で **Refresh All** をタップしてください。7 日以上放置して SideStore 自体が開けなくなった場合も、パソコンから SideStore だけ上書き再インストールして更新すれば復旧します。
- **Sideloadly**：同じ Apple ID のまま `.ipa` を上書きインストールしてください。

### 2. SideStore の更新でエラーが出る場合は？

- **Wi-Fi に接続**していること（モバイル通信のみでは不可）とローカル VPN がオンになっていることを確認してください。
- Anisette サーバーエラーが出る場合は、SideStore の設定から別の Anisette サーバーに切り替えて再試行してください。
- iOS のメジャーアップデート後にペアリングエラーが出る場合は、パソコンでペアリングファイルを再生成して読み込み直してください。

### 3. Mac / Windows 版とセーブデータを共有できますか？

**できます。** RPG Maker MV / MZ のセーブは各ゲームの `save/` フォルダへ直接書き出されるため互換性があり、詳細画面の「セーブ」から ZIP の書き出し・取り込みも行えます。

### 4. 「インストールできるアプリの上限に達しました」と出る場合は？

無料 Apple ID では 1 台につき同時に **3 つ**までです（SideStore 自体も 1 つに数えられます）。使っていないサイドロードアプリを削除してからお試しください。多数のアプリを入れたい場合は **LiveContainer** との併用も検討できます。
