<p align="center">
  <img src="./AppStorm/App/Assets.xcassets/AppIcon.appiconset/appstorm_512.png" width="128" height="128" alt="App Storm 图标">
</p>

<h1 align="center">App Storm</h1>

<p align="center">
  <b>多账号、多地区的 iOS 应用与 IPA 客户端。</b><br>
  跨区搜索、获取免费应用、下载 Apple 官方签名的 IPA 及历史版本。
</p>

<p align="center">
  <a href="https://github.com/tirls/AppStorm/releases/latest"><img src="https://img.shields.io/github/v/release/tirls/AppStorm?label=release" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/iOS-17.0%2B-blue" alt="iOS 17.0+">
  <a href="./LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT 许可证"></a>
</p>

<p align="center">
  简体中文 · <a href="./Resources/i18n/en/README.md">English</a>
</p>

---

## 项目背景

原版 [Asspp](https://github.com/Lakr233/Asspp) 已经停止维护，而 Apple 持续收紧 App Store 登录与设备校验机制，导致旧版协议方案不再可用。另一方面，命令行工具 [ipatool](https://github.com/majd/ipatool) 仍在持续跟进并适配最新的 Store 认证协议。

因此我将 **Asspp 的 iOS 客户端交互体验** 与 **ipatool 的核心协议引擎** 深度整合，作为一个全新的独立开源项目 **App Storm** 重新开启并长期维护。

> 本项目为独立项目（Bundle ID：`io.github.tirls.AppStorm`）。如有使用问题或 Bug，请直接在本仓库提交 Issue，勿向上游 Asspp 或 ipatool 仓库反馈。

## 功能特性

- **任意地区搜索**：支持美区、日区、国区及其他任意地区的 App Store 商店搜索，无需切换设备当前登录的 Apple ID。
- **多账号管理**：可同时添加多个不同地区的 Apple ID，App Storm 会自动匹配对应商店地区的账号。
- **获取免费应用**：为账号尚未拥有的免费应用获取许可证，需要时自动处理更新后的 App Store 条款。
- **官方签名 IPA**：直接下载 Apple 官方签名的原版 IPA，便于归档备份或侧载安装。
- **历史版本下载**：查询应用的历史版本列表，按需下载指定旧版 IPA。
- **本机直接安装**：通过内置本地 HTTPS 安装服务，在 App Storm 内一键拉起安装已下载的 IPA。
- **中英双语 & 双色图标**：完整支持简体中文 / 英文界面，适配 iOS 浅色、深色、着色及 Liquid Glass 图标。

## 安装方式

### SideStore 源（推荐）

在 SideStore 中打开 **源（Sources）→ +**，添加以下订阅地址：

```
https://github.com/tirls/AppStorm/releases/latest/download/sidestore.json
```

添加后直接安装 **App Storm**。后续有新版本发布时，SideStore 会自动提示更新。AltStore 同样支持该源。

### 直接下载 IPA

前往 [Releases](https://github.com/tirls/AppStorm/releases) 或直接下载最新版 [AppStorm.ipa](https://github.com/tirls/AppStorm/releases/latest/download/AppStorm.ipa)（未签名），使用 SideStore、AltStore、TrollStore 或其他签名工具签名安装。

## 开始使用

### 1. 下载 Apple 认证组件

首次登录账号时，App Storm 会从 Apple 官方 macOS 恢复镜像中按需读取通过 App Store 设备校验所需的组件（传输量约几百 MB，界面会实时显示已下载流量与速度）。推荐在添加账号前连接 Wi-Fi，进入 **设置 → Apple 组件 → 立即下载** 提前完成缓存（缓存体积约 78 MB；若 iOS 清理存储将其回收，下次使用时会自动重新拉取）。

### 2. 信任本地安装证书

App Storm 通过设备本地的 HTTPS 服务（域名 `localhost.tirls.cn`，公网 DNS 解析至 `127.0.0.1`）拉起 IPA 安装。由于 iOS 仅允许受信任证书的 HTTPS 安装清单，首次使用前需信任一次本机生成的证书：

1. 在 App Storm 中打开 **设置 → 安装证书**，随后到 iOS **设置** 中安装下载的描述文件。
2. 前往 iOS **设置 → 通用 → 关于本机 → 证书信任设置**，开启 **App Storm Local CA &lt;日期&gt;** 的完全信任（准确名称可在 App Storm 设置页查看）。

证书在你的设备上实时生成，私钥仅保存在本机钥匙串且严格限定仅对 `localhost.tirls.cn` 生效。技术细节见 [LOCAL_CERTIFICATES.md](./Resources/Document/LOCAL_CERTIFICATES.md)。

### 3. 从 Asspp 迁入（可选）

App Storm 使用全新的独立 Bundle ID（`io.github.tirls.AppStorm`），可与旧版 Asspp 共存安装，数据互不覆盖。如果你希望继续沿用原来的设备标识：

1. 在旧版 Asspp 设置中复制 **设备 GUID**，并导出需要保留的本地 IPA。
2. 打开 App Storm，进入 **设置 → 编辑设备 GUID** 粘贴旧 GUID，再重新添加账号并信任新证书即可。

## 工作原理

| 模块 | 实现方式 |
|---|---|
| 登录认证、获取许可证、解析下载地址与历史版本 | [ipatool](https://github.com/majd/ipatool) 编译为 Go 静态库（`IPAToolBridge/`）嵌入应用，并在 [Unicorn](https://github.com/unicorn-engine/unicorn) 模拟器中运行 AppleMediaServices 逻辑以生成 App Store 设备校验数据。 |
| 商店搜索与应用详情 | Apple 公开的 iTunes Search / Lookup 接口，无需登录账号。 |
| 下载管理、断点续传、写入 `sinf` 许可证与元数据 | App Storm 客户端层（基于 Asspp 与 [ApplePackage](https://github.com/Lakr233/ApplePackage)）。 |
| 设备端直接安装 | 本机自签 CA 的本地 HTTPS 服务配合 `itms-services://` 安装清单。 |

更多桥接实现细节见 [IPATOOL_BRIDGE.md](./Resources/Document/IPATOOL_BRIDGE.md)。

## 构建与发布

- 推送代码不会触发构建。发布时在 GitHub Actions 中手动运行 **Build App**（选择 `main` 分支），编译后发布附带 `AppStorm.ipa` 与 `sidestore.json` 的 Release；向 `main` 发起的 Pull Request 会自动编译检查。
- 基础版本号位于 `Configuration/Version.xcconfig`，`main` 分支每新增一个提交 patch 号自动递增，因此两次发布之间有多个提交时，版本号会跳过中间的数字。在 **设置 → 关于** 中可查看版本号、构建号及当前集成的 ipatool 提交版本。
- 每周定时工作流会自动检测 `majd/ipatool` 上游更新并创建附带编译验证结果的 Pull Request。

## 自行编译

需要安装有 Xcode、Go 与 CMake 的 macOS 环境：

```bash
cp Configuration/Developer.xcconfig.template Configuration/Developer.xcconfig   # 填入你的 Team ID
./Resources/Scripts/build.ipatool.sh                                             # 编译 ipatool 静态库
open AppStorm.xcworkspace
```

CI 使用 `Resources/Scripts/compile.release.mobile.ci.sh` 构建发布版 IPA。macOS 目标仍保留可编译状态，但因 ipatool 引擎目前仅面向 iOS，暂不发布 macOS 产物。

## 注意事项与免责声明

- **请使用备用 Apple ID。** 若账号被 Apple 停用，理论上可能存在无法解除激活锁的风险（目前尚无确认案例，但无法作出保证）。
- **妥善保管设备 GUID。** 请像对待账号密码一样保护你的 Device GUID，切勿泄露。
- **App Store 协议变动。** App Storm 依赖 `ipatool` 跟进 Apple 服务端协议变化；若 Apple 调整协议，需等待 `ipatool` 修复后同步跟进。

> 本项目仅供学习、研究与个人应用备份使用。**App Storm 为独立开源项目，与 Apple Inc. 无任何关联，亦未获得其认可或赞助。**“App Store”、“iOS”、“Apple ID” 均为 Apple Inc. 的注册商标。使用本项目产生的任何风险由用户自行承担。

## 鸣谢

- [Lakr Aream](https://github.com/Lakr233) 创建的 [Asspp](https://github.com/Lakr233/Asspp) 与 [ApplePackage](https://github.com/Lakr233/ApplePackage)
- Majd Alfhaily 维护的 [ipatool](https://github.com/majd/ipatool)
- [Unicorn](https://github.com/unicorn-engine/unicorn)，使用 [Naville/unicorn](https://github.com/Naville/unicorn) 的 TCI 解释器分支

## 开源许可

App Storm 源码基于 [MIT License](./LICENSE) 开源，并在根目录 `LICENSE` 中保留了原 Asspp 与 ipatool 的版权声明。

预编译发布的 IPA 静态集成了第三方组件，包括 **ipatool**（MIT）与 **Unicorn**（GPL-2.0），完整声明与对应源码构建信息请查阅 [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)。
