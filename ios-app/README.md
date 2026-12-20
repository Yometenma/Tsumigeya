# Tsumigeya iOS / iPadOS

与 `mac-native/` 共用 `TsumigeyaCore`（游戏库、分类、DLsite / Steam / VNDB / itch.io 元数据、本地封面、三语文案、SHA-256 存档校验与翻译词典）。

## 支持的引擎

- **内置即用（本地 `127.0.0.1` 服务 + `WKWebView`）**
  - **RPG Maker MV / MZ**：支持 `save/` 目录存档互通（兼容 macOS / Windows 存档包）、实时翻译捕获、修改器面板、触屏虚拟按键。
  - **TyranoScript**：支持标准网页版与 Electron `app.asar` 原包零解包直读，支持实时翻译、修改器面板、触屏虚拟按键。
  - **Web / HTML5**：包含 `index.html` 的 Ren'Py Web / Godot Web 作品可直接运行。
- **按需下载（WebAssembly）**
  - **EasyRPG（RPG Maker 2000/2003）**：在 App「运行库」页一键下载官方 EasyRPG Player WASM 运行时即可启动。
  - **Ren'Py**：按需下载官方 Ren'Py Web 运行时，直接运行桌面原包 `game/` 目录。
  - **Godot 3 / Godot 4**：按需从官方模板提取单线程 WebAssembly 运行时，支持直接加载桌面原包 `.pck` 或内嵌 `.exe`。
- **原生 C++ 运行库（内置 XCFramework）**
  - **mkxp-z（RPG Maker XP/VX/VX Ace）**、**ONScripter（NScripter）**：发版打包时内置 `MkxpzIOS.xcframework`、`ONScripterIOS.xcframework` 与 `SDL2RuntimeDeps.xcframework`，安装 IPA 后即自动就绪。
- **仅游戏库管理与存档备份**
  - Wine / KiriKiri / Siglus：支持入库、刮削元数据、分类与存档备份，界面会明确标注暂不支持在 iOS 直接运行。

## 导入游戏

1. 在 App 内点击右上角 `+` 导入游戏文件夹或 `.zip` 压缩包（自动安全解压到沙盒 `Documents/Games/`）。
2. 大型游戏也可通过系统「文件」App 或 Mac Finder 直接拷贝到 `我的 iPhone/iPad → Tsumigeya → Games`，然后在 App 内点击「扫描 Games 目录」一键入库。

## 在 Mac 上构建与安装

### 1. 使用免费 Apple ID 通过 Xcode 真机安装
1. 用 Xcode 26 打开 `ios-app/TsumigeyaIOS.xcodeproj`。
2. 在 Signing & Capabilities 中选择自己的 Apple ID Team，将 Bundle Identifier 改为唯一值（无需付费开发者专属权限）。
3. 连接 iPhone / iPad 后直接 Run。

### 2. 打包未签名 `.ipa`
```bash
cd ios-app
TSUMIGEYA_VERSION=1.1.0 ./scripts/package-ios-unsigned.sh
```
产物位于 `ios-app/dist/Tsumigeya-1.1.0-unsigned.ipa`。
