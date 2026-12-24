<p align="center">
  <img src="./AppStorm/App/Assets.xcassets/AppIcon.appiconset/appstorm_512.png" width="128" height="128" alt="App Storm">
</p>

<h1 align="center">App Storm</h1>

<p align="center">
  在 iPhone 上直接搜不同地区的 App Store、领免费应用、下载 Apple 签名的原版 IPA 和历史版本。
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

[Asspp](https://github.com/Lakr233/Asspp) 停更之后，Apple 又改了几轮登录和设备校验，老版本基本用不了了。好在 [ipatool](https://github.com/majd/ipatool) 一直在跟进新协议，所以把它的内核接进了 Asspp 的界面，单独开了个项目继续维护。

Bundle ID 是 `io.github.tirls.AppStorm`，跟原版 Asspp 互不影响。遇到问题直接在这个仓库提 Issue，别去打扰 Asspp 或 ipatool 那边。

## 能做什么

- 搜美区、日区、国区或任意地区的商店，不用切手机系统的 Apple ID
- 同时挂多个不同地区的账号，搜哪个区就自动用对应的号
- 给账号还没领过的免费应用获取许可，遇到新版商店条款也能在 App 里确认
- 直接下载 Apple 官方签名的 IPA，或者翻历史版本下指定旧版
- 下载完通过本地 HTTPS 服务在机内直接装
- 自带中英界面，图标适配了浅色、深色、着色和 Liquid Glass

## 安装

推荐直接加 SideStore 源（AltStore 也能用），后续有新版本会自动提示更新：

```text
https://github.com/tirls/AppStorm/releases/latest/download/sidestore.json
```

不想加源的话，也可以去 [Releases](https://github.com/tirls/AppStorm/releases) 或直接下最新的 [AppStorm.ipa](https://github.com/tirls/AppStorm/releases/latest/download/AppStorm.ipa)（未签名），用 SideStore、AltStore、TrollStore 或其他工具自己签。

## 第一次用

### 下 Apple 组件

首次登录时，App 会从 Apple 的 macOS 恢复镜像里拉取设备校验需要的组件，流量大概几百 MB，缓存下来约 78 MB。如果不想登录时干等，建议先连 Wi-Fi 去 **设置 → Apple 组件 → 立即下载**。万一以后被系统清缓存了，用的时候会自动重下。

### 信任本地证书

机内安装 IPA 靠的是本机起的 HTTPS 服务，域名 `localhost.tirls.cn`（DNS 解析到 `127.0.0.1`）。iOS 只认受信任证书的 HTTPS 安装清单，所以要先信任一次：

1. 在 App Storm 里点 **设置 → 安装证书**，再去系统 **设置** 把描述文件装上
2. 到 **设置 → 通用 → 关于本机 → 证书信任设置**，把 `App Storm Local CA <日期>` 打开（具体名字看设置页提示）

证书就在手机上现生成，私钥不出钥匙串，也只对 `localhost.tirls.cn` 生效。原理细节在 [LOCAL_CERTIFICATES.md](./Resources/Document/LOCAL_CERTIFICATES.md)。

### 从 Asspp 迁过来（可选）

新旧两个 App 可以同时装着。想保留原来的设备标识的话，在旧版 Asspp 设置里把**设备 GUID** 复制出来，需要的 IPA 先导出来；然后到 App Storm 的 **设置 → 编辑设备 GUID** 贴进去，重新登号、信一下新证书就行。

## 简单说下原理

- 登录、领许可、拿下载链接和历史版本都交给编进 App 的 [ipatool](https://github.com/majd/ipatool)（`IPAToolBridge/`），底层用 [Unicorn](https://github.com/unicorn-engine/unicorn) 跑 AppleMediaServices 来过设备校验。桥接细节见 [IPATOOL_BRIDGE.md](./Resources/Document/IPATOOL_BRIDGE.md)。
- 搜应用和看详情走的是公开的 iTunes Search / Lookup 接口，不登录也能用。
- 下载、断点续传、写 `sinf` 和元数据沿用了 Asspp 和 [ApplePackage](https://github.com/Lakr233/ApplePackage) 的逻辑。
- 本机安装走自签 CA 的本地 HTTPS + `itms-services://` 清单。

## 自己编译

需要装好 Xcode、Go 和 CMake 的 macOS：

```bash
cp Configuration/Developer.xcconfig.template Configuration/Developer.xcconfig   # 填你的 Team ID
./Resources/Scripts/build.ipatool.sh                                            # 编 ipatool 静态库
open AppStorm.xcworkspace
```

发版走 GitHub Actions：普通 push 不会触发构建，向 `main` 提 PR 会自动编一遍，真正发版是在 `main` 上手动跑 **Build App**（脚本在 `Resources/Scripts/compile.release.mobile.ci.sh`），产物是 `AppStorm.ipa` 和 `sidestore.json`。版本号基准在 `Configuration/Version.xcconfig`，`main` 每多一个提交 patch 号就会往后跳，**设置 → 关于** 里能看到版本、构建号和当前跟着的 ipatool commit。每周还有个定时任务盯着 `majd/ipatool` 上游更新，有新版会自动提 PR。macOS target 暂时还能编，但 ipatool 引擎目前只面向 iOS，所以不发 macOS 包。

## 用前提醒

- **最好用备用 Apple ID。** 账号真被 Apple 封了理论上可能影响激活锁，目前没见过实锤案例，但没法替 Apple 担保。
- **别把设备 GUID 给别人。** 当密码一样收着就行。
- **协议变了得等上游。** 哪天 Apple 改了商店协议，App Storm 也得等 `ipatool` 跟进后才能更新。

本项目和 Apple Inc. 没有任何关系，仅用于学习、研究和备份自己买过/领过的应用。"App Store"、"iOS"、"Apple ID" 都是 Apple Inc. 的商标，使用风险自负。

## 鸣谢 & 许可

感谢 [Lakr Aream](https://github.com/Lakr233) 的 [Asspp](https://github.com/Lakr233/Asspp) 和 [ApplePackage](https://github.com/Lakr233/ApplePackage)，Majd Alfhaily 的 [ipatool](https://github.com/majd/ipatool)，以及 [Unicorn](https://github.com/unicorn-engine/unicorn)（用的是 [Naville/unicorn](https://github.com/Naville/unicorn) 的 TCI 解释器分支）。

源码用 [MIT License](./LICENSE) 开源，保留了 Asspp 和 ipatool 的版权声明。预编译的 IPA 里静态编进了 ipatool（MIT）和 Unicorn（GPL-2.0），第三方许可和源码构建信息见 [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)。
