# NetFix / 网络急救

> 一款 macOS 原生的网络诊断与一键修复工具，离线可用，专注本地网络配置故障排查（类似火绒「断网修复」）。/ A native macOS network diagnostics & one-click repair tool. Works offline, focused on local network configuration troubleshooting (inspired by Huorong's "断网修复").

> **作者 Author：banqiu**
>
> **⚠️ 使用声明 Usage Notice：本软件仅供个人免费使用，所有诊断与修复均在你的 Mac 本地完成，不上传任何数据。修复操作需管理员授权，请仅从你信任的来源获取。**

<img width="112" height="108" alt="image" src="https://github.com/user-attachments/assets/9e037478-969b-498c-99b8-f6ba90a39b52" />

 [下载最新版 / Download](https://github.com/hwl513782273/NetFix/releases/latest) · [问题反馈 / Issues](https://github.com/hwl513782273/NetFix/issues)

---

## 中文

### 主要功能
- 启动即显网络状态卡片：Wi‑Fi 名称（SSID）、连接类型图标、接口、IP / 子网 / MAC / DNS / 网关一目了然。
- 一键诊断常见联网故障：网卡状态、本机 IP、DHCP 服务、WiFi 代理、代理环境变量、网关连通、DNS 解析、外网连通（国内 / 境外两层）、网络丢包。
- 外网连通分**国内**（apple.com / qq.com）与**境外**（google.com）两层判定：国内通但境外不通 → 一眼看出是**代理 / VPN 通道失效**。
- 「微信能上、网页打不开？」自动点名是 **DNS 解析故障** 还是 **系统代理失效**，并直接给出一键修复。
- 一键修复走系统原生命令（networksetup / ipconfig / dscacheutil）：关闭失效代理回退直连、刷新 DNS、重置 DHCP 续租、Wi‑Fi 电源循环等。
- 所有修复点击「立即修复」时弹系统密码框，需管理员授权；所执行命令在诊断日志中透明可见。
- 原生 Swift / AppKit 单文件 App，拖入「应用程序」即用，**首启自动注册开机自启（LaunchAgent），无依赖脚本**。

### 快速开始
1. 在 Releases 下载对应系统的 DMG（见下方「macOS 版本选择」）。
2. 打开 DMG，把 `NetFix.app` 拖入「应用程序」。
3. 首次打开：右键 → 打开（或终端执行 `xattr -dr com.apple.quarantine /Applications/NetFix.app`）。
4. 点击「开始诊断」，等待结果；若有问题，点击「立即修复」并输入管理员密码。

从源码构建（需 macOS 11+ 与 Swift 工具链）：
```bash
swiftc -O -target arm64-apple-macosx11.0 -framework Cocoa NetCore.swift main.swift -o NetFix.app/Contents/MacOS/NetFix
codesign --force --deep --sign - NetFix.app
```

打包 DMG（需 dmgbuild）：
```bash
python3 -m dmgbuild -s dmgbuild_settings.py -D basedir="$(pwd)" "NetFix" "NetFix_v1.2.4.dmg"
```

### macOS 版本选择
- **Apple Silicon（M1 及更新）— 推荐**：下载 `11.0-NetFix-1.2.4-universal.dmg`（同时包含 arm64 + x86_64，macOS 11.0+ 通用）。
- **仅 Apple Silicon、要最小体积**：下载 `NetFix_v1.2.4.dmg`（纯 arm64，macOS 15.0+）。
- **Intel Mac（含 10.15 老机器）**：下载 `10.15-NetFix-1.2.4-x86_64.dmg`（纯 x86_64，macOS 10.15+）。

> 三档 DMG 均为 ad-hoc 签名、**未公证（notarized）**，首次打开请右键「打开」放行 Gatekeeper。

### 已知限制 / Known limitations
- 在 macOS 15 且为 ad-hoc 签名时，系统对第三方 App 读取 Wi‑Fi 名称（SSID）有隐私限制，**状态卡片可能显示「Wi‑Fi 已连接，但无法读取名称」**。这是系统权限限制，并非故障；授予「定位」权限、或使用经 Developer ID 签名 + 公证的版本后可正常显示（详见 Issues）。
- 诊断与修复仅覆盖**本地网络配置类**故障（代理 / 网关 / DNS / DHCP）；外部链路中断（运营商、远端服务器）属环境状态，不在可修复范围内。

---

## English

### Highlights
- Live network status card on launch: Wi‑Fi name (SSID), connection-type icon, interface, IP / subnet / MAC / DNS / gateway at a glance.
- One-click diagnosis of common faults: network hardware, local IP, DHCP, WiFi proxy, proxy env vars, gateway, DNS, internet reachability (domestic / overseas tiers), packet loss.
- Internet reachability is split into **domestic** (apple.com / qq.com) and **overseas** (google.com) tiers: domestic works but overseas fails → it's obviously a **broken proxy / VPN tunnel**.
- "WeChat works but web pages don't?" — automatically pinpoints whether it's a **DNS resolution fault** or a **system proxy failure**, then offers one-click repair.
- One-click repair uses native system commands (networksetup / ipconfig / dscacheutil): disable dead proxy → fall back to direct, flush DNS, renew DHCP, Wi‑Fi power cycle, and more.
- All repairs show the system password prompt and require admin authorization; executed commands are transparent in the diagnostic log.
- Native Swift / AppKit single-file app — drag into Applications and it just works; **auto-registers a LaunchAgent on first launch, no helper scripts**.

### Quick start
1. Download the DMG for your system from Releases (see "Choose a macOS build" below).
2. Open the DMG and drag `NetFix.app` into Applications.
3. First launch: right-click → Open (or run `xattr -dr com.apple.quarantine /Applications/NetFix.app` in Terminal).
4. Click "开始诊断 / Diagnose", wait for results; if issues are found, click "立即修复 / Repair" and enter your admin password.

Build from source (requires macOS 11+ and the Swift toolchain):
```bash
swiftc -O -target arm64-apple-macosx11.0 -framework Cocoa NetCore.swift main.swift -o NetFix.app/Contents/MacOS/NetFix
codesign --force --deep --sign - NetFix.app
```

Build the DMG (requires dmgbuild):
```bash
python3 -m dmgbuild -s dmgbuild_settings.py -D basedir="$(pwd)" "NetFix" "NetFix_v1.2.4.dmg"
```

### Choose a macOS build
- **Apple Silicon (M1 or newer) — recommended**: use `11.0-NetFix-1.2.4-universal.dmg` (contains both arm64 + x86_64, universal, macOS 11.0+).
- **Apple Silicon only, smallest size**: use `NetFix_v1.2.4.dmg` (arm64 only, macOS 15.0+).
- **Intel Mac (including old 10.15 machines)**: use `10.15-NetFix-1.2.4-x86_64.dmg` (x86_64 only, macOS 10.15+).

> All three DMGs are ad-hoc signed and **not notarized**; right-click "Open" on first launch to bypass Gatekeeper.

### Known limitations
- On macOS 15 with an ad-hoc signature, the system restricts third-party apps from reading the Wi‑Fi name (SSID); the status card may show "Wi‑Fi connected, but name unreadable". This is a system privacy limitation, not a fault — granting Location permission or using a Developer ID signed + notarized build resolves it (see Issues).
- Diagnosis and repair cover **local network configuration** faults only (proxy / gateway / DNS / DHCP); an upstream outage (ISP, remote server) is an environmental state and out of repair scope.

---

## 支持的检测项 / Supported checks

| 类别 Category | 检测项 Check | 说明 Description |
|---|---|---|
| 硬件 Hardware | 网卡状态 | 检查网卡是否启用 / 已连接（Wi‑Fi 是否开启） |
| 地址 Address | 本机 IP | 检测是否成功获取到 IP 地址 |
| 地址 Address | DHCP 服务 | 是否通过 DHCP 获取地址，或当前为静态 IP |
| 代理 Proxy | WiFi 代理 | 当前 WiFi 的系统代理是否可用、能否真正把流量带出外网 |
| 代理 Proxy | 代理环境变量 | 检查 `HTTP_PROXY` / `HTTPS_PROXY` 等环境变量 |
| 连通 Connectivity | 网关连通 | 默认网关是否可达 |
| 连通 Connectivity | DNS 解析 | 真实域名解析是否成功（超时即判失败） |
| 连通 Connectivity | 外网连通（国内） | `apple.com` / `qq.com` 是否可达 |
| 连通 Connectivity | 外网连通（境外） | `google.com` 是否可达（经代理 / 隧道） |
| 质量 Quality | 网络丢包 | ping 公网地址的丢包率 |

---

## 隐私与安全 / Privacy and security
- 纯本地运行，不上传任何网络数据；所有诊断与修复均在你的 Mac 上完成。
- 修复操作需管理员密码（`osascript with administrator privileges`），所执行的命令在日志中透明可见。
- 应用未公证（notarized），请仅从你信任的来源获取，并在首次打开时右键放行。

---

## 许可证 / License
**MIT License** — Copyright © 2026 banqiu. Released under the MIT License.

- 允许：自由使用、修改、再分发（须保留版权与许可声明）。
- 禁止：在保留声明的前提下无额外限制；详见仓库 `LICENSE` 文件。
- 完整文本见 [LICENSE](LICENSE)

---

## 支持 / Support
NetFix 是一款免费开源工具，基于 MIT 许可发布，离线、无广告。如果它帮到了你，欢迎在 Issues 反馈问题或提交 PR。
