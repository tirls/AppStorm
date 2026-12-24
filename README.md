<p align="center">
  <img src="./AppStorm/App/Assets.xcassets/AppIcon.appiconset/appstorm_512.png" width="128" height="128" alt="App Storm">
</p>

<h1 align="center">App Storm</h1>

<p align="center">
  iOS 端多账号、多地区 App Store 客户端，用于跨区搜索、领取免费应用及下载原版 IPA 与历史版本。
</p>

<p align="center">
  <a href="https://github.com/tirls/AppStorm/releases/latest"><img src="https://img.shields.io/github/v/release/tirls/AppStorm?label=release" alt="release"></a>
  <img src="https://img.shields.io/badge/iOS-17.0%2B-blue" alt="iOS 17.0+">
  <a href="./LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT"></a>
</p>

<p align="center">
  简体中文 · <a href="./Resources/i18n/en/README.md">English</a>
</p>

---

[Asspp](https://github.com/Lakr233/Asspp) 停止维护后，Apple 陆续收紧了 App Store 的登录与设备校验机制，旧版实现已无法正常使用。[ipatool](https://github.com/majd/ipatool) 仍在跟进新协议，App Storm 将其核心接入 Asspp 的 iOS 客户端界面，作为独立项目继续维护。

Bundle ID 为 `io.github.tirls.AppStorm`，与原版 Asspp 互不影响。使用中遇到问题请直接在本仓库提交 Issue，勿向上游 Asspp 或 ipatool 反馈。

## 功能

- 跨区检索美区、日区、国区及其他地区的 App Store，无需切换系统当前登录的 Apple ID
- 同时管理多个不同地区的账号，检索与下载时按商店地区自动匹配
- 为尚未拥有许可的免费应用获取授权，支持在应用内确认新版商店条款
- 下载 Apple 官方签名的原版 IPA，支持查询并拉取指定历史版本
- 通过本机 HTTPS 服务在设备端直接安装已下载的 IPA
- 内置简中 / 英文界面，图标适配浅色、深色、着色及 Liquid Glass

## 安装

推荐添加 SideStore 源安装（AltStore 同样支持），后续发版会自动提示更新：

```text
https://github.com/tirls/AppStorm/releases/latest/download/sidestore.json
```

也可以前往 [Releases](https://github.com/tirls/AppStorm/releases) 或直接下载未签名的 [AppStorm.ipa](https://github.com/tirls/AppStorm/releases/latest/download/AppStorm.ipa)，使用 SideStore、AltStore、TrollStore 等工具自行签名安装。

## 初次配置

### Apple 组件

首次登录时，App Storm 会按需从 Apple 官方 macOS 恢复镜像中拉取设备校验所需组件。网络传输约数百 MB（界面会实时显示已下载流量与速度），本地缓存约 78 MB。

建议先连接 Wi-Fi，在 **设置 → Apple 组件 → 立即下载** 提前完成缓存；若后续被 iOS 清理存储回收，下次使用时会自动重新拉取。

### 本地证书

机内安装依赖运行在本机的 HTTPS 服务，域名为 `localhost.tirls.cn`（公网 DNS 解析至 `127.0.0.1`）。iOS 仅允许安装受信任证书签发的 HTTPS 清单，首次使用需信任一次本地 CA：

1. 在 App Storm 中进入 **设置 → 安装证书**，随后前往系统 **设置** 安装描述文件。
2. 打开系统 **设置 → 通用 → 关于本机 → 证书信任设置**，开启对应 `App Storm Local CA <日期>` 的信任开关（具体名称以 App 内设置页为准）。

证书在本地实时生成，私钥仅存于本机钥匙串，作用范围仅限 `localhost.tirls.cn`。实现细节见 [LOCAL_CERTIFICATES.md](./Resources/Document/LOCAL_CERTIFICATES.md)。

### 从 Asspp 迁移（可选）

新旧版本 Bundle ID 不同，可共存安装。如需沿用原有设备标识，先在旧版 Asspp 设置中复制**设备 GUID**（并按需导出已下载的 IPA），再到 App Storm 的 **设置 → 编辑设备 GUID** 填入，重新登录账号并信任新证书即可。

## 工作原理

- 登录、获取许可、解析下载链接与历史版本由嵌入应用的 [ipatool](https://github.com/majd/ipatool) Go 静态库（`IPAToolBridge/`）处理，底层借助 [Unicorn](https://github.com/unicorn-engine/unicorn) 模拟运行 AppleMediaServices 完成设备校验，桥接细节见 [IPATOOL_BRIDGE.md](./Resources/Document/IPATOOL_BRIDGE.md)。
- 商店搜索与应用详情直接请求公开的 iTunes Search / Lookup 接口，无需登录。
- 下载管理、断点续传以及写入 `sinf` 与元数据沿用 Asspp 和 [ApplePackage](https://github.com/Lakr233/ApplePackage) 的实现。
- 机内安装通过自签 CA 驱动的本地 HTTPS 服务配合 `itms-services://` 清单完成。

## 构建与发布

### 本地编译

需要安装有 Xcode、Go 和 CMake 的 macOS 环境：

```bash
cp Configuration/Developer.xcconfig.template Configuration/Developer.xcconfig   # 填入 Team ID
./Resources/Scripts/build.ipatool.sh                                            # 编译 ipatool 静态库
open AppStorm.xcworkspace
```

### CI 与版本规则

- 普通推送不触发构建；向 `main` 发起的 PR 会自动执行编译检查。
- 发版需在 GitHub Actions 中针对 `main` 分支手动运行 **Build App**（脚本位于 `Resources/Scripts/compile.release.mobile.ci.sh`），产物为 `AppStorm.ipa` 与 `sidestore.json`。
- 基础版本号在 `Configuration/Version.xcconfig` 中定义，`main` 分支每新增一次提交 patch 号自动递增；在 **设置 → 关于** 中可查看版本号、构建号及当前集成的 ipatool 提交。
- 每周定时工作流会检查 `majd/ipatool` 上游更新，有新提交时自动创建附带编译检查的 PR。
- macOS target 仍可正常编译，但因 ipatool 引擎目前仅面向 iOS，暂不发布 macOS 产物。

## 注意事项

- 建议使用备用 Apple ID。若账号被 Apple 停用，理论上存在影响激活锁的风险；目前尚无确凿案例，但无法作出保证。
- 妥善保管设备 GUID，请将其视同账号凭证，勿向外泄露。
- 协议层依赖 `ipatool` 跟进；若 Apple 调整 App Store 接口，需等待上游适配后同步更新。

本项目仅供学习、研究及个人应用备份使用，与 Apple Inc. 无任何关联。"App Store"、"iOS"、"Apple ID" 均为 Apple Inc. 的注册商标，使用风险由用户自行承担。

## 鸣谢与许可

感谢 [Lakr Aream](https://github.com/Lakr233) 的 [Asspp](https://github.com/Lakr233/Asspp) 与 [ApplePackage](https://github.com/Lakr233/ApplePackage)、Majd Alfhaily 维护的 [ipatool](https://github.com/majd/ipatool)，以及 [Unicorn](https://github.com/unicorn-engine/unicorn)（使用 [Naville/unicorn](https://github.com/Naville/unicorn) 的 TCI 解释器分支）。

源码采用 [MIT License](./LICENSE) 开源，根目录 `LICENSE` 保留了 Asspp 与 ipatool 的版权声明。预编译发布的 IPA 静态包含 ipatool（MIT）与 Unicorn（GPL-2.0），第三方许可及对应源码构建信息详见 [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)。
