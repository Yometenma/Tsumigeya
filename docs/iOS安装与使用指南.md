[English](en/ios-install.md) · **简体中文** · [日本語](ja/ios-install.md)

# iOS / iPadOS 安装与导入游戏指南

这份指南写给**完全没接触过自签安装**的用户。按步骤操作，大约 5–10 分钟就能把 Tsumigeya 装到 iPhone 或 iPad 上。

---

## 安装前先了解 3 件事

1. **完全免费**：不需要购买苹果 99 美元的开发者账号，用普通的免费 Apple ID 就可以安装。
2. **系统要求**：需要 **iOS / iPadOS 26 及以上**，以及一台电脑（Windows 或 Mac 都可以，首次配置需要插一次数据线）。
3. **苹果对免费安装的两条限制**：
   - **每 7 天需要续签一次**：到期后点开 App 会闪退，**游戏和存档都不会丢**，千万别卸载，重新续签一下就能继续用。
   - **同一台设备最多同时装 3 个免费自签 App**。

> [!TIP]
> 如果你介意在第三方安装工具里输入常用 Apple ID，可以单独注册一个**免费小号**专门用来安装，不会影响手机原本的 iCloud 和 App Store 账号。

---

## 第一步：把 Tsumigeya 装进手机 / iPad（按需选一种）

### 方法 A：用 SideStore 安装（推荐，长期最省心）

首次按官网教程用电脑装好后，**以后只要手机连着 Wi-Fi，在手机上点一下就能自己续签和更新版本，不再需要电脑**。

1. 按 **[SideStore 官网](https://sidestore.io/)** 教程，在手机上装好 **SideStore** 与配套的本地回环 VPN（如 App Store 里的 **StosVPN** / **LocalDevVPN**）。
2. 打开 **SideStore**，切到 **Sources（软件源）**，点右上角 **「+」**，粘贴 Tsumigeya 官方软件源地址：
   ```text
   https://raw.githubusercontent.com/Yometenma/Tsumigeya/main/website/sidestore-source.json
   ```
3. 在源里找到 **Tsumigeya**，点 **FREE / 获取** 即可自动下载并安装；以后发布新版本时直接在 SideStore 里一键更新即可。
4. **日常续签**：每 7 天内连上 Wi-Fi、打开本地回环 VPN，在 SideStore 里点一次 **Refresh All** 即可再续 7 天（也可以用 iOS 自带的「快捷指令」设置每天充电连 Wi-Fi 时自动续签）。

> 也可以不加软件源：去 **[GitHub 最新版本页面](https://github.com/Yometenma/Tsumigeya/releases/latest)** 下载 `Tsumigeya-<版本号>-unsigned.ipa`（不要下 `.dmg`），存到「文件」App 后在 SideStore 左上角点 **「+」** 选中安装。

### 方法 B：用 Sideloadly 安装（首次步骤最少，Windows / Mac 通用）

适合只想先快速体验、不想配置 SideStore 的用户：

1. 打开 **[GitHub 最新版本页面](https://github.com/Yometenma/Tsumigeya/releases/latest)**，下载 **`Tsumigeya-<版本号>-unsigned.ipa`**（不要下 `.dmg`，那是 Mac 用的）。
2. 在电脑上下载并安装 **[Sideloadly](https://sideloadly.io/)**。
   - 如果你是 **Windows 电脑**，还需要安装苹果官网版的 **iTunes** 和 **iCloud**（不要装微软商店版，Sideloadly 下载页下方有直链）。
3. 用数据线把 iPhone / iPad 连上电脑，手机弹出提示时点 **「信任此电脑」** 并输入锁屏密码。
4. 打开 Sideloadly：
   - 在 **iDevice** 一栏确认能看到你的设备；
   - 把刚下载的 `Tsumigeya-xxx-unsigned.ipa` 拖进左侧 **IPA** 图标里；
   - 在 **Apple Account** 填入你的免费 Apple ID 邮箱，点击 **Start**。
5. 按提示输入 Apple ID 密码和手机收到的 6 位验证码，等待进度条显示 **Done** 即安装成功。

### 方法 C：用 Mac 上的 Xcode 直接安装（已有 Mac 和 Xcode）

1. 克隆或下载本仓库源码，用 Xcode 打开 `ios-app/TsumigeyaIOS.xcodeproj`。
2. 在左侧点项目名 → **Signing & Capabilities** → **Team** 里登录你的免费 Apple ID。
3. 顶部设备选你的 iPhone / iPad，点 **▶（Run）** 即可直接装到真机。

### 没有电脑时的备选方式

- **iOS 27 及以上**：可尝试开源工具 **[SideInstaller](https://github.com/FrizzleM/SideInstaller)**（官网 `https://sideinstaller.net`）在手机上安装 SideStore，再按上面「方法 A」添加 Tsumigeya 软件源安装。
  > [!WARNING]
  > 仅从官方 GitHub 或 `sideinstaller.net` 获取，切勿访问仿冒的 `.com` 钓鱼站点，且建议使用免费 Apple ID 小号。
- **全版本通用（含 iOS 26）**：若已自备个人签名证书（`.p12` + `.mobileprovision`），可在开源手机签名器 **[Feather](https://github.com/khcrysalis/Feather)** 中直接添加上面的软件源地址，或导入 `Tsumigeya-<版本号>-unsigned.ipa` 安装。

---

## 第二步：首次打开前，必须在手机上完成这 2 步设置

安装完成后，桌面会出现 Tsumigeya 图标，此时直接点开通常会提示「未受信任的开发者」或「需要开发者模式」。按下面两步打开即可：

1. **信任证书**
   - 打开手机 **「设置」→「通用」→「VPN 与设备管理」**
   - 在「开发者 App」下找到你的 Apple ID 邮箱，点进去选择 **「信任」** 并确认。
2. **开启开发者模式**
   - 打开手机 **「设置」→「隐私与安全性」**，一直滑到最底部
   - 点开 **「开发者模式」**，打开开关并按提示重启手机；重启后再点一次确认并输入锁屏密码。

完成后，点桌面上的 Tsumigeya 图标就能正常打开了。

---

## 第三步：把游戏放进手机 / iPad 里玩

### 哪些游戏可以在 iOS 上直接运行？

- **开箱直接玩**：**RPG Maker MV / MZ**、**RPG Maker XP / VX / VX Ace（内置 mkxp-z）**、**NScripter（内置 ONScripter）**、**TyranoScript**（标准解包后的 HTML5 目录）以及其他标准网页游戏。
- **点一下就能玩**：**RPG Maker 2000 / 2003**——先在 Tsumigeya 底部切到 **「运行库」** 页面，点一下下载 **EasyRPG** 运行时即可。
- **暂不能在 iOS 直接运行**：Windows `.exe`（Wine）、吉里吉里、Ren'Py 桌面原包（受苹果系统限制，但仍可放进游戏库整理资料和备份存档）。

### 导入游戏的两种方式

- **方式 1：通过「文件」App 放入（推荐，大体积游戏最稳）**
  1. 先在电脑或手机上把游戏解压成完整文件夹（保留所有文件，不要只留 `.exe`）。
  2. 把游戏文件夹放进手机自带 **「文件」App →「我的 iPhone / iPad」→「Tsumigeya」→「Games」** 里（可以用数据线通过 Mac 访达 / Windows iTunes 文件共享直接拖进去，速度最快）。
  3. 打开 Tsumigeya，在游戏库点右上角 **扫描**，就会自动识别并入库。
- **方式 2：在 App 内直接选择导入**
  - 在 Tsumigeya 游戏库点 **「+」**，直接选择手机里的游戏 `.zip` 压缩包或游戏文件夹，App 会自动解压并识别引擎。

---

## 常见问题

### 1. 过了 7 天打不开、一点就闪退怎么办？我的游戏和存档会丢吗？

**不会丢！千万不要卸载 Tsumigeya。**  
7 天到期只是免费证书过期了：
- 用 **SideStore**：连上 Wi-Fi、打开本地回环 VPN，点 **Refresh All** 即可。如果超过 7 天忘了续签导致 SideStore 自己也打不开，用电脑覆盖重装一次 SideStore 后再刷新即可。
- 用 **Sideloadly**：插上线，用同一个 Apple ID 把 `.ipa` 再覆盖装一次即可。

重新签名后所有游戏、分类和存档都会原封不动保留（Tsumigeya 启动时会自动修复沙盒路径）。

### 2. SideStore 续签时报错怎么办？

- 确认手机已连上 **Wi-Fi**（仅用手机流量无法续签）且本地回环 VPN 已开启；
- 若提示 Anisette 服务器错误，在 SideStore 设置里切换一个备用 Anisette 服务器后重试；
- 若在 iOS 大版本升级后提示配对失败，用电脑重新生成一次配对文件导入即可。

### 3. iOS 版和 Mac / Windows 电脑版的存档能互通吗？

**可以。**
- RPG Maker MV / MZ 在 iOS 游玩时，存档会自动写入该游戏目录的 `save/` 文件夹，与电脑版格式完全一致。
- 你也可以在游戏详情页的 **「存档」** 中一键导出 `.zip` 存档包，传到电脑版里直接恢复（反之亦然）。

### 4. 提示「App 数量达到上限（Maximum number of apps）」？

免费 Apple ID 每台设备最多同时保留 **3 个**自签 App（SideStore 自己也占 1 个名额）。卸载不用的自签 App 后即可继续安装；如果你平时装的自签 App 较多，也可以了解配合 **LiveContainer** 使用。
