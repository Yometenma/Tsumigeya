#!/usr/bin/env python3
"""静态列出设置项的 UI、逻辑和启动引用，供人工复核。

只做文本扫描，不能证明运行时消费或设置生效；不作为验收门禁。

三列口径：
  UI     设置页等 SwiftUI 视图里对该键的引用
  逻辑   AppStore 扩展与 Core 里对该键的读取、写入与副作用分支
  启动   冷启动路径（`load` → `applySettings` / `applyAppearance` /
         `applySettingSideEffect`）里对该键的引用

键清单来自 `SettingsGroups.Key` 的 case 分支；同一条 case 可用逗号声明多个键
（`case a, b, c`），逐项拆开扫全。扫描前先剔除注释，注释里的 `.键名` 不算消费。
"""
import os
import re
import sys

here = os.path.dirname(os.path.abspath(__file__))
root = here
while root and not os.path.isdir(os.path.join(root, "Sources/TsumigeyaCore")):
    parent = os.path.dirname(root)
    if parent == root:
        print("找不到 mac-native 根目录", file=sys.stderr)
        sys.exit(1)
    root = parent

APP = os.path.join(root, "Sources", "TsumigeyaApp")
CORE = os.path.join(root, "Sources", "TsumigeyaCore")


def strip_comments(text):
    """把 `//` 与 `/* */` 注释替换成等长空格，保留换行以便行号对齐。

    字符串字面量里的 `//` 不当作注释。三引号字符串按普通字符串处理，够用。
    """
    out = []
    i, n = 0, len(text)
    in_line = in_block = in_str = False
    escape = False
    while i < n:
        ch = text[i]
        pair = text[i:i + 2]
        if in_line:
            if ch == "\n":
                in_line = False
                out.append(ch)
            else:
                out.append(" ")
            i += 1
            continue
        if in_block:
            if pair == "*/":
                in_block = False
                out.append("  ")
                i += 2
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
            continue
        if in_str:
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == '"':
                in_str = False
            out.append(ch)
            i += 1
            continue
        if pair == "//":
            in_line = True
            out.append("  ")
            i += 2
            continue
        if pair == "/*":
            in_block = True
            out.append("  ")
            i += 2
            continue
        if ch == '"':
            in_str = True
        out.append(ch)
        i += 1
    return "".join(out)


def read_all(base):
    out = {}
    for dirpath, _, names in os.walk(base):
        for n in names:
            if n.endswith(".swift"):
                p = os.path.join(dirpath, n)
                try:
                    out[p] = strip_comments(open(p, encoding="utf-8").read())
                except Exception:
                    out[p] = ""
    return out


def brace_block(text, open_index):
    """从 `{` 的下标开始取配对内容。"""
    depth = 0
    for i in range(open_index, len(text)):
        c = text[i]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[open_index + 1:i]
    return ""


def func_body(text, name):
    """取 `func name(` 的函数体；签名任意（有参数、有默认值、async 都可）。"""
    m = re.search(r"\bfunc\s+" + re.escape(name) + r"\s*\(", text)
    if not m:
        return ""
    brace = text.find("{", m.end())
    if brace < 0:
        return ""
    return brace_block(text, brace)


def setting_keys(groups_src):
    """解析 `SettingsGroups.Key` 的全部 case，支持逗号分隔的多键声明。"""
    m = re.search(r"public enum Key\s*:", groups_src)
    if not m:
        raise SystemExit("SettingsGroups.swift 里找不到 `public enum Key`")
    brace = groups_src.find("{", m.end())
    body = brace_block(groups_src, brace)
    keys, seen = [], set()
    for cm in re.finditer(r"\bcase\s+([^\n]*)", body):
        for token in cm.group(1).split(","):
            name = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)", token)
            if not name:
                continue
            key = name.group(1)
            if key not in seen:
                seen.add(key)
                keys.append(key)
    return keys


app_files = read_all(APP)
core_files = read_all(CORE)

groups_path = os.path.join(CORE, "SettingsGroups.swift")
groups_src = read_all(CORE).get(groups_path, "")
if not groups_src:
    groups_src = strip_comments(open(groups_path, encoding="utf-8").read())

keys = setting_keys(groups_src)
print("设置项 {} 个\n".format(len(keys)))


def hits(key, text_map):
    out = []
    pat = re.compile(r"\." + re.escape(key) + r"\b")
    for path, text in text_map.items():
        name = os.path.basename(path)
        if name == "SettingsGroups.swift":
            continue
        for line_no, line in enumerate(text.split("\n"), 1):
            s = line.strip()
            if pat.search(line):
                out.append((name, line_no, s))
    return out


def is_view(name):
    return name == "SettingsPage.swift" or name.endswith("View.swift")


# 视图里真正读写的行：`settingBool(.k)` / `settingString(.k)` / `setSetting(.k, …)` /
# `SettingsDefaults.*(.k…)`。其余只出现在键清单数组或 switch 分支里的，算“界面呈现”。
CONSUME = re.compile(
    r"(?:settingBool|settingString|setSetting|boolean|string)\s*\(")


def startup_text():
    """冷启动真正应用设置的那几条路径。"""
    settings_paths = [p for p in app_files if os.path.basename(p) == "AppStore+Settings.swift"]
    load_src = ""
    for p, t in app_files.items():
        if os.path.basename(p) == "AppStore.swift":
            load_src = t
    parts = [func_body(load_src, "load")]
    for p in settings_paths:
        for fn in ("applySettings", "applyInterfaceLanguage", "applyAppearance",
                   "applySettingSideEffect", "loadSettings"):
            parts.append(func_body(app_files[p], fn))
    return "\n".join(parts)


STARTUP = startup_text()
if not STARTUP.strip():
    print("警告：没能定位冷启动路径（load / applySettings），启动链一列不可信\n",
          file=sys.stderr)

print("=" * 104)
print("{:<28} {:<4} {:<6} {:<8} {}".format("设置项", "UI", "逻辑", "启动链", "判定"))
print("=" * 104)

report = []
for key in keys:
    ui, logic, startup = [], [], []

    key_pat = re.compile(r"\." + re.escape(key) + r"\b")

    def consumed(line):
        """该行是否真的在读写这个键（而不只是把它列进键清单）。"""
        return bool(CONSUME.search(line) and key_pat.search(line))

    for name, ln, line in hits(key, app_files):
        if is_view(name):
            (logic if consumed(line) else ui).append((name, ln, line))
        else:
            logic.append((name, ln, line))

    for name, ln, line in hits(key, core_files):
        logic.append((name, ln, line))

    for line_no, line in enumerate(STARTUP.split("\n"), 1):
        if key_pat.search(line):
            startup.append(("load", line_no, line.strip()))

    if len(logic) == 0:
        verdict = "X 无逻辑消费（改了不生效）"
    elif len(logic) <= 1:
        verdict = "? 仅 1 处消费"
    else:
        verdict = "OK"

    print("{:<28} {:<4} {:<6} {:<8} {}".format(
        key, len(ui), len(logic), len(startup), verdict))
    report.append((key, ui, logic, startup, verdict))

print("\n" + "=" * 104)
print("无逻辑消费的项")
print("=" * 104)
bad = [r for r in report if r[4].startswith("X")]
if not bad:
    print("（没有）")
for key, ui, logic, startup, verdict in bad:
    print("\n### " + key)
    for name, ln, line in ui[:2]:
        print("   UI  {}:{}  {}".format(name, ln, line[:95]))
    if not ui:
        print("   （界面里也没有）")

no_ui = [r for r in report if not r[1]]
print("\n" + "=" * 104)
print("界面里没有引用的项（可能只在设置页之外消费，或已成孤儿键）")
print("=" * 104)
if not no_ui:
    print("（没有）")
for key, ui, logic, startup, verdict in no_ui:
    where = ", ".join(sorted({n for n, _, _ in logic})) or "无"
    print("  {:<28} 逻辑消费在：{}".format(key, where))

print("\n" + "=" * 104)
print("AppStore+Settings.swift 里的消费点")
print("=" * 104)
for key, ui, logic, startup, verdict in report:
    local = [(n, ln, s) for n, ln, s in logic if n == "AppStore+Settings.swift"]
    if not local:
        continue
    print("\n### " + key)
    for n, ln, s in local:
        print("   {}:{}  {}".format(n, ln, s[:95]))

print("\n共 {} 个无消费 / 总 {} 个".format(len(bad), len(keys)))
