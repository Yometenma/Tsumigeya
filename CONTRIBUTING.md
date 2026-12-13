# 参与贡献

欢迎通过 Issue 或 Pull Request 参与改进 Tsumigeya。提交问题前可先查看 [常见问题](docs/常见问题.md)，反馈时请附上应用版本、macOS 版本、引擎类型与复现步骤，勿上传商业游戏本体或私人存档。

## 搭建开发环境

原生应用基于 **Swift 6.2+ / SwiftUI**，最低支持 **macOS 26 / iOS 26**。

```bash
cd mac-native
swift build
swift test --no-parallel
```

调试时建议使用独立数据目录，避免改写日常游戏库：

```bash
mkdir -p ../.dev-scratch/data
export TSUMIGEYA_DATA_DIR="$PWD/../.dev-scratch/data"
swift run tsumigeya-cli data-dir
swift run Tsumigeya
```

## 目录结构

| 路径 | 职责 |
|---|---|
| `mac-native/Sources/TsumigeyaCore/` | 核心逻辑、文件读写、引擎调度、网络与辅助模块 |
| `mac-native/Sources/TsumigeyaCLI/` | 真实流程命令行工具（子命令列表见 `main.swift`） |
| `mac-native/Sources/TsumigeyaApp/` | macOS SwiftUI 界面与状态层（`AppStore`） |
| `ios-app/` | iOS / iPadOS SwiftUI 应用、本地服务与原生运行库桥接 |
| `mac-native/Tests/` | 单元测试、界面回归与辅助脚本测试 |
| `mac-native/scripts/` | DMG 打包脚本与静态审计脚本 |
| `assets/` / `scripts/` | 应用图标素材与辅助生成脚本 |
| `docs/` / `website/` | 三语用户文档与静态官网 |

## 架构约定

- **单向调用**：`View → AppStore (@MainActor @Observable) → TsumigeyaCore`。不要在 SwiftUI `body` 中执行同步磁盘或网络 IO；GUI 与 CLI 分属不同 target。
- **状态管理**：统一使用 Observation（`@Observable`），`AppStore` 按领域拆分在 `AppStore+{Launch,Settings,LibraryActions,Metadata,Engines,Assistance}.swift`，具体状态由功能对象独立持有。
- **数据安全**：数据根目录为 `~/Library/Application Support/Tsumigeya/`。所有 JSON 读写须保留未知字段与非数字键；单文件原子写入，损坏原件不覆盖，备份失败即中止；删除或重载时须撤销旧异步请求，避免晚到结果回写错误记录。
- **游戏进程与存档**：游戏进程必须脱离启动器（stdio 指向空设备）；游戏运行中禁止修改存档或应用/移除辅助；存档导入先校验 SHA-256 与路径，全量备份（不覆盖已有 `.tsumigeya-bak`）后再写入。
- **辅助模块**：位于 `Sources/TsumigeyaCore/AssistanceModules/`，按引擎实现 `AssistanceEngineModule`，未支持的能力显式声明为 `nil`。

## 界面本地化与多语言文档

### 界面文案

中文原文直接写在代码中并作为本地化 key，英/日译文分别位于：

- `mac-native/Sources/TsumigeyaApp/Resources/{en,ja}.lproj/Localizable.strings`
- `mac-native/Sources/TsumigeyaCore/Resources/Localization/{en,ja}.lproj/Localizable.strings`
- `ios-app/Resources/{en,ja}.lproj/Localizable.strings`

规则：
- SwiftUI 的 `Text("…")` 自动查表；代码动态拼接的字符串须走 `L()`（App）或 `L10n.string` / `L10n.format`（Core），带插值的句子写成 `%lld` / `%@` 格式串。
- 新增或删改文案时，同一次提交同步更新 `en.lproj` 与 `ja.lproj`（`zh-Hans.lproj` 保持空表即可）。
- 不要把分类名、设置键、引擎标识等持久化数据当作界面文案翻译。

### 多语言文档

用户向文档以简体中文为源，改动时同步对应译文：

| 内容 | 简体中文 | English | 日本語 |
|---|---|---|---|
| 项目说明 | `README.zh-CN.md` | `README.md` | `README.ja.md` |
| 常见问题 | `docs/常见问题.md` | `docs/en/faq.md` | `docs/ja/faq.md` |
| 作品信息获取 | `docs/作品信息获取.md` | `docs/en/game-info.md` | `docs/ja/game-info.md` |
| 翻译与作弊 | `docs/翻译与作弊.md` | `docs/en/translation-and-cheats.md` | `docs/ja/translation-and-cheats.md` |
| iOS 安装指南 | `docs/iOS安装与使用指南.md` | `docs/en/ios-install.md` | `docs/ja/ios-install.md` |

开发文档（`CONTRIBUTING.md`、`docs/UI验收方法.md`、`docs/打包与分发.md`、`更新日志.md`）仅维护中文。

## 提交检查

- 一次 PR 聚焦一个明确目标；替换旧功能或界面时同一次清理旧代码、孤儿设置键和无引用译文。
- 在 Mac 上运行 `swift build` 与 `swift test --no-parallel`，改动设置键后可顺手跑 `python3 mac-native/scripts/audit-settings.py`。
- 临时截图、日志和调试数据放入已忽略的 `.dev-scratch/`，不要提交；不要将 API 密钥或本机私人路径写入代码、测试或文档。
- 界面验收与发版打包详见 [UI 验收方法](docs/UI验收方法.md) 与 [打包与分发](docs/打包与分发.md)。
