# ARProbe — 通过 GitHub Actions 构建 iOS AR 应用（无需 Mac）

目标：把 iPad 上的 AR 探针，用云端 macOS 编译成 IPA，再通过 Sideloadly 装进 iPad。

---

## 前置准备（一次性）

| 需要 | 说明 |
|---|---|
| GitHub 账号 | 你已有 |
| Git for Windows | https://git-scm.com/download/win |
| iTunes（或「Apple 设备」App） | 提供 Windows 上的 Apple USB 驱动 |
| Sideloadly | https://sideloadly.io |
| 一台 Windows PC | 你已有 |
| iPad + 数据线 | iPad Pro 11" 二代 |

> **仓库必须是 Public**。公开仓库的 macOS runner 分钟数免费且不限量；私有仓库每月只有 2000 分钟，macOS 还按 10 倍计费。

---

## 第一步：建仓库并推送

1. GitHub 网页 → New repository → 名字填 `ar-probe` → 选 **Public** → 不要勾任何初始化文件 → Create

2. 在你自己的电脑上，进入 `F:\AI\AR\ios-probe` 目录，执行：

```powershell
git init
git add .
git commit -m "AR probe: iOS build via GitHub Actions"
git branch -M main
git remote add origin https://github.com/你的用户名/ar-probe.git
git push -u origin main
```

> 推送时会要求登录。用 GitHub 的 **Personal Access Token** 当密码，不要用账号密码。
> 生成位置：GitHub → Settings → Developer settings → Personal access tokens → Tokens (classic) → Generate new token，勾 `repo` 权限即可。

---

## 第二步：等云端编译

推送完成后：

1. 打开 `https://github.com/你的用户名/ar-probe/actions`
2. 会看到 `Build iOS IPA` 正在跑（第一次约 5~8 分钟）
3. 跑完后点进这次运行，页面底部 **Artifacts** 区域下载 `ARProbe-ipa`

下载下来是一个 zip，解压得到 `ARProbe.ipa`。

**如果构建失败**：点进失败的步骤，把日志末尾贴给我。

---

## 第三步：装进 iPad

1. Windows 上装好 iTunes（或「Apple 设备」），保证 iPad 用数据线连上时能被识别
2. 打开 Sideloadly
3. 把 `ARProbe.ipa` 拖进 Sideloadly 的 IPA 区域
4. iPad 出现在设备列表里（没出现就换个 USB 口 / 换根线）
5. **Apple ID 填你自己的**（免费账号即可）
6. 点 Start，输入 Apple ID 密码

装完后 iPad 上会出现 `ARProbe` 图标。

**第一次打开会提示"不受信任的开发者"：**
设置 → 通用 → VPN与设备管理 → 找到你的 Apple ID → 点「信任」

> ⚠️ 免费 Apple ID 签名的 App **7 天后失效**，到期要重新用 Sideloadly 装一次。
> 想省事就买个 $99/年的开发者账号，签名有效期变成 1 年。

---

## 第四步：看结果

打开 App，应该看到：

- 整屏的**真实相机画面**（这一次是真正的 App，不是编辑器里的视图）
- 顶部状态条：`设备能力：LiDAR ✅ 深度 ✅ 人物遮挡 ✅` + `tracking: ✅ normal`
- 正前方一个**青色小方块**
- 前方地面一个**粉色大方块**
- 底部四个按钮

### 判定表

| 现象 | 含义 | 下一步 |
|---|---|---|
| 看到真实房间 + 青色方块 | **全线打通** | 开工玩法1（留声机 + 唱片） |
| 点「网格」出现彩色网格面 | LiDAR 工作正常 | 同上，且可做真实遮挡 |
| 粉色方块走到桌子后面被挡住 | 遮挡生效 | 画面上限拉满 |
| 「保存地图」显示 ✅ 且 KB > 0 | 世界地图可用 | 房间可永久钉住 |
| 「重定位」后回到 normal | 持久化成立 | 空间绑定彻底解决 |
| **黑屏，没有相机画面** | Info.plist 权限或系统限制 | 把日志/截图给我 |

---

## 项目结构

```
.
├── .github/
│   └── workflows/
│       └── build-ios.yml      # 云端构建流水线
├── Sources/
│   └── ProbeApp.swift         # 全部业务代码
├── project.yml                # XcodeGen 工程定义（Windows 上手写，无需 .xcodeproj）
└── README.md
```

**`Supporting/Info.plist` 是构建时自动生成的**，不需要手动创建。相机权限声明写在 `project.yml` 的 `info.properties` 里。

---

## 常见问题

**Q: 构建报 `xcodegen: command not found`**
工作流里已经装了。如果失败，看 `Install XcodeGen` 那一步的日志。

**Q: Sideloadly 提示 `Unable to connect to device`**
装 iTunes 或「Apple 设备」App；换 USB 口；在 iPad 上点「信任此电脑」。

**Q: 安装时提示 `Anisette` 或登录失败**
Sideloadly 需要连接 Apple 服务器验证 Apple ID。网络受限时容易失败，换个网络试试。

**Q: 想改 Bundle ID**
改 `project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER`，重新推送即可。
