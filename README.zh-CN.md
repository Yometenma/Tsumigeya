<p align="center">
  <img src=".github/assets/readme-banner.png" width="100%" alt="Tsumigeya：在 Mac 上整理、运行你的 DLsite 游戏">
</p>

<p align="center">
  <a href="README.md"><img src="https://img.shields.io/badge/English-9a8f9c?style=flat-square&labelColor=3b2f3f" alt="English"></a>
  <a href="README.zh-CN.md"><img src="https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-d4899b?style=flat-square&labelColor=3b2f3f" alt="简体中文"></a>
  <a href="README.ja.md"><img src="https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-9a8f9c?style=flat-square&labelColor=3b2f3f" alt="日本語"></a>
</p>

<p align="center">
  <a href="https://github.com/Yometenma/Tsumigeya/releases/latest"><img src="https://img.shields.io/github/v/release/Yometenma/Tsumigeya?style=flat-square&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&labelColor=3b2f3f&color=d4899b" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-b7aed6?style=flat-square&logo=apple&logoColor=white&labelColor=3b2f3f" alt="macOS 26+">
  <img src="https://img.shields.io/badge/iOS_%2F_iPadOS-26%2B-b7aed6?style=flat-square&logo=apple&logoColor=white&labelColor=3b2f3f" alt="iOS / iPadOS 26+">
  <img src="https://img.shields.io/badge/Apple_Silicon-only-9ccfc2?style=flat-square&labelColor=3b2f3f" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/SwiftUI-native-f0d49b?style=flat-square&logo=swift&logoColor=white&labelColor=3b2f3f" alt="SwiftUI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-d4899b?style=flat-square&labelColor=3b2f3f" alt="GPL-3.0"></a>
  <a href="https://github.com/Yometenma/Tsumigeya/stargazers"><img src="https://img.shields.io/github/stars/Yometenma/Tsumigeya?style=flat-square&label=Stars&labelColor=3b2f3f&color=f0d49b" alt="Stars"></a>
  <br>
  <a href="https://discord.gg/kqut5fAnyk"><img src="https://img.shields.io/badge/Discord-%E5%8A%A0%E5%85%A5%E7%A4%BE%E5%8C%BA-5865F2?style=flat-square&logo=discord&logoColor=white&labelColor=3b2f3f" alt="Discord"></a>
  <a href="#community"><img src="https://img.shields.io/badge/QQ%E7%BE%A4-1134670666-12B7F5?style=flat-square&logo=qq&logoColor=white&labelColor=3b2f3f" alt="QQ 群 1134670666"></a>
  <a href="https://yometenma.github.io/Tsumigeya/"><img src="https://img.shields.io/badge/%E5%AE%98%E7%BD%91-yometenma.github.io-d4899b?style=flat-square&labelColor=3b2f3f" alt="官网"></a>
</p>

<p align="center">
  <b><a href="https://yometenma.github.io/Tsumigeya/">官网</a></b> ✦
  <b><a href="https://github.com/Yometenma/Tsumigeya/releases/latest">下载最新版</a></b> ✦
  <a href="#compatibility">游戏兼容性</a> ✦
  <a href="docs/常见问题.md">常见问题</a> ✦
  <a href="更新日志.md">更新日志</a> ✦
  <a href="CONTRIBUTING.md">参与贡献</a>
</p>

<p align="center"><img src=".github/assets/readme/divider.png" width="360" alt=""></p>

<img src=".github/assets/readme/mascot-play.gif" align="right" width="175" alt="Tsumigeya 像素看板娘手拿游戏手柄">

**Tsumigeya** 是一款面向 DLsite 同人游戏的**原生 macOS 与 iOS / iPadOS 启动器**。

把已经下载、解压的游戏加入游戏库，它会帮你识别引擎、安装对应运行时，再从同一个地方启动和管理。作品信息、分类和存档备份也放在一起，不必在文件夹之间来回寻找。

> [!NOTE]
> **它不是通用的 Windows 模拟器，也不提供游戏购买或下载。** 能否运行取决于游戏引擎、脚本、插件和运行时的兼容性；识别成功不代表每部作品都能正常运行。

<br clear="right">

<p align="center">
  <img src="website/assets/img/ui-library.webp" width="920" alt="Tsumigeya 游戏库：封面画廊书架与按作品类型自动分类的侧边栏">
</p>
<p align="center"><sub>真实界面。演示画面包含公开体验版作品（『雲海のフロンティア』体験版 © New RPG Project 等）</sub></p>

<a id="features"></a>

## ✦ 功能与特色

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-batch.webp" alt="批量入库：扫描游戏合集目录并识别引擎"><br>
      <b>📚 把囤的游戏收成自己的书架</b><br>
      <sub>支持封面画廊与列表视图、自动与自定义分类、游玩时长统计、同作多语言版本切换与 <code>⌘⇧H</code> 防窥模糊。把单个游戏或合集目录拖进窗口，即可自动识别引擎并批量入库。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-engines.webp" alt="引擎管理：集中安装和维护各游戏引擎运行时"><br>
      <b>⚙️ 省心的多引擎与运行时管理</b><br>
      <sub>按目录结构自动识别引擎，在「引擎」页集中管理 NW.js（多版本）、<code>mkxp-z</code>、EasyRPG、Ren'Py、ONSyuri、krkrsdl2、Wine 等运行时。启动前自动检查文件健康与 Shift-JIS 乱码，关闭启动器后游戏也能继续运行。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-preview.webp" alt="作品详情：封面、简介、标签与游玩入口"><br>
      <b>🔍 多平台作品信息与本地封面</b><br>
      <sub>原生零配置抓取 <b>DLsite、Steam、VNDB 与 itch.io</b> 资料（支持名称、RJ/VJ 号或链接），也支持后台批量补全、AI 辅助／手动录入与拖拽更换本地封面。先预览再关联，手改字段和本地封面刷新不丢失。</sub>
    </td>
    <td width="50%" valign="top">
      <img src="website/assets/img/ui-translate.webp" alt="独立游戏翻译窗口：四引擎切换与三步引导"><br>
      <b>🈳 独立游戏翻译与修改器</b><br>
      <sub>自由切换 <b>Apple 离线机翻（免费零配置）</b>、<b>Google 机翻</b>、<b>DeepL / DeepLX</b> 与 <b>AI 大模型</b>，支持术语表、MTool / ParaTranz / CSV 译文导入、自动换行、热更新与 <code>⇧F9</code> 双语切换。内置独立「修改器」覆盖 MV/MZ、RGSS、Ren'Py、Tyrano、吉里吉里、HTML5、EasyRPG、NScripter 与 Wine 内存搜索（见<a href="docs/翻译与作弊.md">使用说明</a>）。</sub>
    </td>
  </tr>
</table>

- **贴合同人 RPG / AVG 的顺手细节**：为 RPG Maker XP / VX / VX Ace（`mkxp-z`）补齐可选鼠标操作与地图点击移动；RPG Maker 修改器自带按住加速、跳过动画、小地图事件定位与回想全开／撤销。
- **安全可控的本地存档备份**：自动显示可读存档名，支持一键导出 ZIP 与拖拽 `.zip` 恢复；导入前校验完整性并自动备份 `.tsumigeya-bak`，游戏运行中自动锁定防误操作。
- **原生轻量、全本地运行**：SwiftUI 原生构建，封面与预览图本地缓存不卡顿，无云端上传，内置简体中文、English 与 日本語三语界面。

<a id="install"></a>

## ✦ 下载与安装

### macOS

> [!IMPORTANT]
> 需要 **macOS 26** 或更新版本，以及 **Apple Silicon** 芯片。当前不提供 Intel 安装包。

1. 前往 **[最新版本](https://github.com/Yometenma/Tsumigeya/releases/latest)**，在附件中下载 `Tsumigeya-<版本号>.dmg`。
2. 打开 DMG，将 `Tsumigeya.app` 拖入「应用程序」。更新旧版前，请先退出应用。
3. 打开 Tsumigeya，按下方步骤添加游戏。

### iOS / iPadOS

> [!IMPORTANT]
> 需要 **iOS / iPadOS 26** 或更新版本。无需付费开发者账号，用普通免费 Apple ID 即可安装。
>
> 👉 **没装过 `.ipa`？直接看零基础图文步骤：[iOS / iPadOS 安装与导入游戏指南](docs/iOS安装与使用指南.md)**（含 Sideloadly / SideStore / AltStore 安装、信任证书、开启开发者模式与 7 天续签说明）。

1. 前往 **[最新版本](https://github.com/Yometenma/Tsumigeya/releases/latest)** 下载 `Tsumigeya-<版本号>-unsigned.ipa`，使用 **Sideloadly / SideStore / AltStore** 安装到手机或 iPad（也可在 Mac 上用 Xcode 打开 `ios-app/TsumigeyaIOS.xcodeproj` 直装真机）。
2. 在应用内选择游戏文件夹或 `.zip` 压缩包导入，也可直接通过 iOS「文件」App 或 Finder 将游戏目录拷贝到 **我的 iPhone/iPad → Tsumigeya → Games**（`Documents/Games/`）后点击扫描入库。
3. RPG Maker MV/MZ 存档会自动桥接落盘至游戏 `save/` 目录（可与 macOS / Windows 互通），免费续签或重装导致沙盒路径变化时会自动修复。

版本更新、安装要求与已知限制见 [发布记录](https://github.com/Yometenma/Tsumigeya/releases)。发布附件中的 `SHA256SUMS.txt` 可用于检查下载是否完整。

<details>
<summary><b>🔒 首次打开被 macOS 拦截？</b></summary>
<br>

当前安装包仅做 **ad-hoc 签名，未经过 Apple 公证**，也没有 Developer ID 分发签名。macOS 可能阻止首次打开。

仅在确认安装包来自本仓库且信任来源后，可在终端对已安装应用执行：

```bash
xattr -dr com.apple.quarantine /Applications/Tsumigeya.app
```

然后重新打开应用。这个操作只移除该应用的下载隔离标记，**不要关闭系统整体安全保护**。更详细的说明见 [常见问题](docs/常见问题.md#first-launch)。

</details>

<a id="first-game"></a>

## ✦ 添加你的第一部游戏

1. **先解压游戏**。保留完整目录，不要只把 `.exe` 文件单独移出来。
2. **添加到游戏库**。直接把游戏文件夹拖进窗口，或点击「添加游戏」（`⌘O`）选择目录内任意文件（如 `.exe` 或 `.app`），确认识别出的引擎和目录即可。
3. **准备运行时**。如果提示依赖缺失，前往侧边栏「引擎管理」安装对应模块，再回游戏库启动。
4. **补充作品信息**。在详情页点击「查找作品…」，支持 DLsite（作品名 / RJ·VJ 编号 / 链接）、免 API 直连的 Steam / VNDB / itch.io，以及 AI 整理与手动填写，也支持拖拽或选择本地封面；核对预览后确认关联。关联新作品时默认自动同步未手改的游戏库标题（可取消勾选）。

游戏详情按「作品概览」「存档」「启动配置」分栏（`⌘1`–`⌘3`），「游戏翻译」与「游戏修改器」在独立工具窗口中操作，引擎运行时在侧边栏「引擎管理」中安装和维护。启动前会自动运行自检；遇到问题时，可在「启动配置 → 启动自检…」或详情「更多 → 检查启动条件…」逐项查看目录健康、Shift-JIS 乱码、运行时与启动计划。

<details>
<summary><b>🗂 自动分类与手动整理</b></summary>
<br>

保存作品信息后，按已识别的游戏类型自动归入「角色扮演」「冒险游戏」「模拟游戏」「动作游戏」或「益智游戏」；题材标签保留在作品信息中，不混入主分类。未知类型不会猜测，仍可手动整理。

在「编辑游戏 → 分类」中可勾选或移除归属，点击「保存」时一并落盘，之后刷新或更换作品仍保留人工调整；「恢复自动分类」经确认后立即生效，清除人工调整并按当前作品类型重新归类。类型分类可改名或删除，刷新资料不会强行重建已删除的分类。

</details>

<details>
<summary><b>🌐 多平台资料、语言偏好与 AI 整理</b></summary>
<br>

在「设置 → 作品信息」可指定优先／回退语言（简中、繁中、日文、英文、韩文）；DLsite 按语言独立缓存，切换后可手动刷新已有资料。除 DLsite 外，查找窗口原生免 API 支持 **Steam、VNDB、itch.io**（任意页签粘贴链接或编号都会自动识别来源），也支持将本地图片直接拖到封面上替换。

不在这些平台上的作品，可切换到「AI／手动」：粘贴公开商品页交由 AI 整理，或搭配 Tavily／SearXNG／自定义搜索（或模型原生联网）查找候选，也可以完全手动填写。所有外部资料先预览、选字段再确认，保留出处引文，不伪造 RJ 编号，密钥与游戏翻译独立保存在系统钥匙串中，批量补全不自动调用付费 AI。详见 [作品信息获取](docs/作品信息获取.md)。

</details>

<details>
<summary><b>📦 批量补全作品信息</b></summary>
<br>

在侧边栏选择「批量补全作品信息…」可处理当前筛选范围：默认补全未关联游戏，也可刷新已有资料并保留手动修改与本地封面。有唯一编号（如 RJ 或 `steam_appid.txt`）的作品自动获取；名称搜索和多个候选会进入「待确认」，不自动选首条。

开始后收起弹窗任务会在后台继续执行（侧栏实时显示进度），运行过程中也可随时连续核对待确认项，支持暂停继续与集中重试失败项。入库时也支持顺手自动获取或直达批量补全。

</details>

<details>
<summary><b>🚚 批量入库与重新定位目录</b></summary>
<br>

在侧边栏选择「批量入库…」或直接把包含多个游戏的合集目录拖进窗口，扫描后核对引擎、修改重名标题并逐项勾选即可一次入库（不会自动全选、下载运行时或联网关联作品；Windows 程序需确认主启动文件）。扫描默认上限为 3 层深度、2000 个目录、200 个候选，不跟随符号链接，命中游戏后不再深入资源目录；达到上限或遇到不可读目录会明确提示。

游戏文件夹移动后，先退出游戏，在详情的「更多」菜单或「启动配置」底部选择「重新定位游戏目录…」，选定新目录并确认是同一游戏即可。引擎须与原记录相符，此操作保留编号、作品信息、分类、游玩记录和参数，**不会搬移游戏文件或存档**。

</details>

<a id="compatibility"></a>

## ✦ 游戏兼容性

下表说明当前可用的启动路径。真实实测只代表测试过的样本，不是对同一引擎全部作品的保证。

🟢 有真实游戏启动记录　🟡 部分验收／实验性　⚪ 已接入，尚未实测　🔵 需按作品实测

| 游戏引擎 | 使用的运行时 | 当前验证范围 |
|---|---|---|
| RPG Maker MV / MZ | NW.js | 🟢 有真实游戏启动记录 |
| RPG Maker XP / VX / VX Ace | mkxp-z | 🟢 有真实游戏启动记录 |
| RPG Maker 2000 / 2003 | EasyRPG | 🟢 有真实游戏启动记录 |
| Ren'Py | Ren'Py SDK | 🟢 有真实游戏启动记录 |
| TyranoScript | NW.js | 🟡 官方 V5 样本及免费作品原剧本已验收翻译／变量编辑；Electron 下载包需另行适配，不能直接运行 |
| 吉里吉里 / KAG | krkrsdl2 | 🟡 实验性，不保证商业游戏兼容性 |
| NScripter | ONSyuri | 🟢 有真实游戏启动记录 |
| Siglus | siglus_rs | ⚪ 已接入，尚未实测游戏启动 |
| Godot | Godot 编辑器 | ⚪ 已接入，尚未实测游戏启动 |
| Windows 程序（PE `.exe`） | Wine | 🔵 已实测 32／64 位扫雷窗口及控制台程序；具体作品仍需实测 |

Windows 程序通过 Wine 在独立环境中运行。它不是安全沙盒，也不保证所有程序兼容；驱动、反作弊、DRM、特殊图形接口和缺失依赖可能失败。每个游戏的 Windows 环境与运行时分开保存，卸载 Wine 不会删除这些环境。Unity、RPG Developer Bakin、WOLF RPG Editor 的旧记录会按 Wine 读取，不再作为单独的“仅识别”引擎展示。

#### iOS / iPadOS 兼容性

由于 iOS 系统禁止启动外部运行时子进程与未签名 JIT 二进制，iOS / iPadOS 端仅在应用进程内运行受支持的引擎：

| 游戏引擎 | iOS 运行方式 | 说明 |
|---|---|---|
| RPG Maker MV / MZ | 内置本地服务 + `WKWebView` | 开箱即用；含 `save/` 存档桥接、触屏与手柄控制、翻译与修改器 |
| TyranoScript / HTML5 | 内置本地服务 + `WKWebView` | 支持标准 HTML5 目录及 Electron `app.asar` 原包直读 |
| RPG Maker 2000 / 2003、Ren'Py、Godot、Flash（`.swf`） | 按需 WebAssembly 运行时 | 在「运行库」页一键下载 EasyRPG / Ren'Py / Godot / Ruffle 运行时即可游玩，支持存档落盘桥接 |
| RPG Maker XP/VX/VA、NScripter | 内置原生 `XCFramework` | 已内置 `mkxp-z` 与 `ONScripter` 原生运行时，未签名 IPA 开箱即用 |
| Windows（`.exe` / Wine）、Siglus | 暂不支持在 iOS 运行 | 仍可在游戏库中整理作品信息、分类与存档备份 |

<img src=".github/assets/readme/mascot-feedback.gif" align="right" width="235" alt="Tsumigeya 像素看板娘趴着推眼镜看笔记本">

另外请留意：

- TyranoScript 和吉里吉里不会自动猜测存档位置；在详情的「存档」页可手动指定目录。指定目录不会移动文件；已确定的目录可直接在访达中显示或复制完整路径，失效目录仍显示为“位置未知”，清除后恢复自动探测。
- 存档只提供本地手动导入、导出，**没有云同步**；有效的空目录会显示为“还没有存档”，并与未知位置区分。
- 游戏运行中不能更改存档目录，也不能导入导出。
- **界面支持简体中文、英文与日文**（设置 → 语言），默认跟随系统语言。

> [!TIP]
> 遇到特定作品的兼容性问题，欢迎 [提交兼容性反馈](https://github.com/Yometenma/Tsumigeya/issues/new?template=compatibility.yml)，或在 [Discord 的「兼容性反馈」论坛](https://discord.gg/kqut5fAnyk) 发帖，附上引擎、游戏版本和复现步骤即可；请勿上传商业游戏本体或私人存档。

<br clear="right">

<a id="data"></a>

## ✦ 数据放在哪里

<details>
<summary><b>💾 应用数据、缓存与存档位置</b></summary>
<br>

游戏库、分类、设置、作品信息缓存及运行时保存在：

```text
# macOS
~/Library/Application Support/Tsumigeya/

# iOS / iPadOS（应用沙盒）
Application Support/Tsumigeya/   # 游戏库、设置、作品信息与运行时
Documents/Games/                 # 已导入游戏（可在「文件」App 直接访问）
```

封面和预览图的可重建缓存单独保存在 `~/Library/Caches/Tsumigeya/Artwork/`；系统清理缓存后，未在内存中的图片需要重新下载。图片和文字资料不会写入游戏目录。

**真实游戏存档不一定在这个目录中。** 存档位置取决于游戏和引擎，请在详情的「存档」页查看。迁移前先退出启动器和相关游戏，分别备份应用数据、游戏目录及存档；只复制应用数据目录不能替代存档备份。

</details>

更多安装、备份、网络和启动问题见 **[常见问题](docs/常见问题.md)**。

<a id="community"></a>

## ✦ 社区

- 💬 **Discord**：[discord.gg/kqut5fAnyk](https://discord.gg/kqut5fAnyk)，兼容性反馈论坛、游戏安利、测试员招募
- 🐧 **QQ 群**：**1134670666**，使用交流与兼容性反馈（[扫码加入](website/assets/img/qq-group-qr.png)）
- 🐞 **Issues**：[报告问题或提出建议](https://github.com/Yometenma/Tsumigeya/issues/new/choose)
- 🌐 **官网**：[yometenma.github.io/Tsumigeya](https://yometenma.github.io/Tsumigeya/)

<a id="development"></a>

## ✦ 参与开发

欢迎提交问题、文档改进、兼容性记录和代码。较大功能或架构调整，建议先开 Issue 讨论。

使用 Swift 6.2+ 及匹配的 macOS / iOS SDK，在仓库根目录执行：

```bash
# macOS
cd mac-native
swift build
swift test --no-parallel

# iOS / iPadOS
cd ios-app
xcodebuild -project TsumigeyaIOS.xcodeproj -scheme TsumigeyaIOS -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO build
```

运行应用前，建议按 [贡献指南](CONTRIBUTING.md#搭建开发环境) 设置独立开发数据目录，避免调试改写日常游戏库。

- [贡献指南](CONTRIBUTING.md)：环境配置、目录结构、CLI、数据安全和提交检查。
- [UI 验收方法](docs/UI验收方法.md)：快照、真实窗口和交互验证的区别。
- [打包与分发](docs/打包与分发.md)：DMG 打包、签名及发布前检查。

<a id="license"></a>

## ✦ 许可与致谢

Tsumigeya 以 [GPL-3.0](LICENSE) 发布。游戏本体、素材和第三方运行时不因使用本项目而改变其原有许可。

感谢 NW.js、mkxp-z、EasyRPG、Ren'Py 及其他运行时项目提供的基础，也感谢贡献兼容性反馈、测试和改进的使用者。

Tsumigeya 是独立开源项目，与 DLsite 无隶属关系。

<p align="center"><img src=".github/assets/readme/divider.png" width="360" alt=""></p>

<p align="center">
  <img src=".github/assets/readme/mascot-star.gif" width="195" alt="Tsumigeya 像素看板娘眨眼托起发光金星"><br>
  <sub>如果 Tsumigeya 帮你把游戏好好收起来了，点个 ⭐ 就是最好的鼓励～</sub>
</p>
