[English](en/ios-install.md) · **简体中文** · [日本語](ja/ios-install.md)

# iOS / iPadOS 安装与导入游戏指南

这份指南写给**完全没接触过自签安装**的用户。按步骤操作，大约 5–10 分钟就能把 Tsumigeya 装到 iPhone 或 iPad 上。

---

## 安装前先了解 3 件事

1. **完全免费**：不需要购买苹果 99 美元的开发者账号，用普通的免费 Apple ID 就可以安装。
2. **系统要求**：需要 **iOS / iPadOS 26 及以上**，以及一台电脑（Windows 或 Mac 都可以，首次安装需要插一次数据线）。
3. **苹果对免费安装的两条限制**：
   - **每 7 天需要续签一次**：到期后点开 App 会闪退，**游戏和存档都不会丢**，千万别卸载，重新续签一下就能继续用。
   - **同一台设备最多同时装 3 个免费自签 App**。

> [!TIP]
> 如果你介意在第三方安装工具里输入常用 Apple ID，可以单独注册一个**免费小号**专门用来安装，不会影响手机原本的 iCloud 和 App Store 账号。

---

## 第一步：下载安装包

打开 **[GitHub 最新版本页面](https://github.com/Yometenma/Tsumigeya/releases/latest)**，在底部的「Assets（附件）」里下载：

- **`Tsumigeya-<版本号>-unsigned.ipa`**（这就是 iPhone / iPad 安装包）

> 不要下成 `.dmg`，那是给 Mac 电脑用的。

---

## 第二步：把安装包装进手机 / iPad（三选一）

### 方法 A：用 Sideloadly 安装（最简单，Windows / Mac 通用）

适合第一次尝试、不想折腾配置的用户：

1. 在电脑上下载并安装 **[Sideloadly](https://sideloadly.io/)**。
   - 如果你是 **Windows 电脑**，还需要安装苹果官网版的 **iTunes** 和 **iCloud**（注意：不要装微软商店版，Sideloadly 官网下载页下方有直链）。
2. 用数据线把 iPhone / iPad 连上电脑，手机弹出提示时点 **「信任此电脑」** 并输入锁屏密码。
3. 打开 Sideloadly：
   - 在 **iDevice** 一栏确认能看到你的设备；
   - 把刚下载的 `Tsumigeya-xxx-unsigned.ipa` 拖进左侧 **IPA** 图标里；
   - 在 **Apple Account** 填入你的免费 Apple ID 邮箱，点击 **Start**。
4. 按提示输入 Apple ID 密码和手机收到的 6 位验证码，等待进度条显示 **Done** 即安装成功。

### 方法 B：用 SideStore / AltStore 安装（适合长期玩，续签更省心）

如果你不想每周插一次数据线，可以用专门的续签工具：

- **[SideStore](https://sidestore.io/)**：首次按官网教程用电脑装好后，以后只要手机连着 Wi-Fi，在手机上点一下就能自己续签，不再需要电脑。
- **[AltStore](https://altstore.io/)**：电脑和手机连同一个 Wi-Fi 时，只要电脑开着就能自动在后台续签。

装好 SideStore 或 AltStore 后，把 `Tsumigeya-xxx-unsigned.ipa` 存到手机的「文件」App，在 SideStore / AltStore 里点左上角 **「+」** 选中它即可安装。

### 方法 C：用 Mac 上的 Xcode 直接安装（已有 Mac 和 Xcode）

1. 克隆或下载本仓库源码，用 Xcode 打开 `ios-app/TsumigeyaIOS.xcodeproj`。
2. 在左侧点项目名 → **Signing & Capabilities** → **Team** 里登录你的免费 Apple ID。
3. 顶部设备选你的 iPhone / iPad，点 **▶（Run）** 即可直接装到真机。

---

## 第三步：首次打开前，必须在手机上完成这 2 步设置

安装完成后，桌面会出现 Tsumigeya 图标，此时直接点开通常会提示「未受信任的开发者」或「需要开发者模式」。按下面两步打开即可：

1. **信任证书**
   - 打开手机 **「设置」→「通用」→「VPN 与设备管理」**
   - 在「开发者 App」下找到你的 Apple ID 邮箱，点进去选择 **「信任」** 并确认。
2. **开启开发者模式**
   - 打开手机 **「设置」→「隐私与安全性」**，一直滑到最底部
   - 点开 **「开发者模式」**，打开开关并按提示重启手机；重启后再点一次确认并输入锁屏密码。

完成后，点桌面上的 Tsumigeya 图标就能正常打开了。

---

## 第四步：把游戏放进手机 / iPad 里玩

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

**不会丢！千万不要卸载 App。**  
7 天到期只是免费证书过期了：
- 用 **Sideloadly**：插上线，用同一个 Apple ID 把 `.ipa` 再覆盖装一次即可。
- 用 **SideStore / AltStore**：在里面点一下 **Refresh（续签）** 即可。

重新签名后所有游戏、分类和存档都会原封不动保留（Tsumigeya 启动时会自动修复沙盒路径）。

### 2. iOS 版和 Mac / Windows 电脑版的存档能互通吗？

**可以。**
- RPG Maker MV / MZ 在 iOS 游玩时，存档会自动写入该游戏目录的 `save/` 文件夹，与电脑版格式完全一致。
- 你也可以在游戏详情页的 **「存档」** 中一键导出 `.zip` 存档包，传到电脑版里直接恢复（反之亦然）。

### 3. 提示「App 数量达到上限（Maximum number of apps）」？

免费 Apple ID 每台设备最多同时保留 **3 个**自签 App（如果你用了 SideStore / AltStore，它自己也占 1 个名额）。卸载不用的自签 App 后即可继续安装。
