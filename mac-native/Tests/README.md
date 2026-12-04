# 测试说明

在 `mac-native/` 中运行默认全量测试：

```bash
swift test --no-parallel
```

`TsumigeyaTests` 按职责分为 8 个子目录：`App`、`CoreData`、`Engines`、`Library`、`Metadata`、`Saves`、`Settings`、`Assist`；`Fixtures/` 存放真实页面样本，通过 `Bundle.module` 读取。

> 默认套件含离屏 `NSWindow` 渲染测试，运行期间可能短暂出现窗口，属正常现象。

## 条件测试（依赖外部环境）

以下测试默认跳过，需显式传入环境变量启用：

| 环境变量 | 验证内容 |
|---|---|
| `TSUMIGEYA_LIVE_ARTWORK=1` | 真实 DLsite 图片下载与缓存 |
| `TSUMIGEYA_LIVE_SCRAPING=1` | 真实 DLsite 批量抓取 |
| `TSUMIGEYA_TRANSLATION_TEST_ENDPOINT` | 真实 AI 翻译接口收发 |
| `TSUMIGEYA_WINE_TEST_ARCHIVE` | 真实 Wine 归档安装与运行 |

## 辅助脚本独立测试

注入脚本的单元测试不由 `swift test` 触发，改动 `Resources/Assist/` 后需单独执行：

```bash
node --test Tests/TsumigeyaTests/Assist/runtime.test.cjs
node --test Tests/TsumigeyaTests/Assist/panel.test.cjs
python3 Tests/TsumigeyaTests/Assist/renpy_runtime_test.py
ruby Tests/TsumigeyaTests/Assist/rgss_runtime_test.rb
```
