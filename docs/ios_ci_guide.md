# Windows 下通过 GitHub Actions (`macos-latest`) 自动打包并安装 iOS 测试指南

本项目已配置好免费的 GitHub Actions 工作流：`.github/workflows/ios-build.yml`，支持 **两种模式**：

---

## 模式一：零成本免费版（推荐，无需 \$99 Apple 开发者账号）

适合在 Win10 下随时打包装到自己的 iPhone 测试。

### 1. 推送代码到 GitHub 并触发构建
1. 在 GitHub 新建一个仓库（**公开仓库免费无限额度**，私有仓库每月也有免费分钟数）。
2. 将当前项目推送到 `main` 分支：
   ```powershell
   git init
   git add .
   git commit -m "feat: split screen player with grid designer and ios ci"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```
3. 打开 GitHub 仓库的 **Actions** 页面，工作流 `Build iOS IPA (Unsigned / TestFlight)` 会自动开始运行（也可点 **Run workflow** 手动触发，选择 `unsigned-ipa`）。
4. 等待约 6~10 分钟构建完成，在底部 **Artifacts** 下载 `SplitScreenPlayer-iOS-unsigned-ipa.zip`，解压得到 `SplitScreenPlayer-unsigned.ipa`。

### 2. 在 Win10 上安装到 iPhone（使用 Sideloadly）
1. 下载并安装 Windows 版 **Sideloadly**（https://sideloadly.io/）以及 Apple 官方 iTunes（非微软商店版）。
2. 用数据线将 iPhone 连接到 Win10，手机上点「信任此电脑」。
3. 打开 Sideloadly：
   - 把 `SplitScreenPlayer-unsigned.ipa` 拖进 IPA 框；
   - 输入你的普通免费 **Apple ID**；
   - 点击 **Start**，约 30 秒即可完成自动签名并安装到 iPhone。
4. 首次打开前，在 iPhone 上前往：**设置 → 通用 → VPN 与设备管理**，信任你的 Apple ID 证书即可打开使用（免费账号有效期 7 天，到期重新点一次 Start 续签即可；开启 Sideloadly Wi-Fi 刷新可自动续签）。

---

## 模式二：自动签名并推送 TestFlight（需 Apple Developer 账号）

如果你拥有 Apple Developer 账号（\$99/年），可以在 GitHub 仓库的 **Settings → Secrets and variables → Actions** 中添加以下 6 个 Secret：

| Secret 名称 | 说明 |
| :--- | :--- |
| `IOS_P12_BASE64` | Apple Distribution 证书导出的 `.p12` 文件的 Base64 编码 |
| `IOS_P12_PASSWORD` | 导出 `.p12` 时设置的密码 |
| `IOS_PROVISION_PROFILE_BASE64` | App Store Distribution `.mobileprovision` 描述文件的 Base64 编码 |
| `APP_STORE_CONNECT_API_KEY_BASE64` | App Store Connect 生成的 `AuthKey_XXXX.p8` 文件的 Base64 编码 |
| `APP_STORE_CONNECT_KEY_ID` | 上述 API Key 的 Key ID（例如 `AB12CD34EF`） |
| `APP_STORE_CONNECT_ISSUER_ID` | App Store Connect 页面的 Issuer ID（UUID） |

配置完成后，在 GitHub **Actions → Build iOS IPA → Run workflow** 中选择 `testflight`，即可自动完成签名、导出 `.ipa` 并上传至 **TestFlight**，直接在 iPhone 的 TestFlight App 中安装更新。
