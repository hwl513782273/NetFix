// main.swift —— NetFix 原生 macOS 界面（Apple 风格，启动即显网络状态）
import Cocoa
import CoreLocation

// MARK: - 视觉组件

/// 圆角卡片容器：白色/控制背景 + 大圆角 + 柔和阴影
final class CardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.cornerRadius = 16
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.06
        layer?.shadowOffset = CGSize(width: 0, height: 4)
        layer?.shadowRadius = 12
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// 胶囊按钮：主操作高亮、禁用变灰
final class PillButton: NSButton {
    var activeColor: NSColor = .systemBlue
    override var isEnabled: Bool {
        didSet { updateAppearance() }
    }
    init(title: String, target: AnyObject?, action: Selector?, color: NSColor = .systemBlue) {
        self.activeColor = color
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }
    func setup() {
        bezelStyle = .shadowlessSquare
        isBordered = false
        wantsLayer = true
        layer?.masksToBounds = true
        font = NSFont.systemFont(ofSize: 13, weight: .medium)
        updateAppearance()
    }
    func updateAppearance() {
        if isEnabled {
            layer?.backgroundColor = activeColor.cgColor
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: NSColor.white,
                .font: NSFont.systemFont(ofSize: 13, weight: .medium)
            ])
        } else {
            layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.25).cgColor
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: NSColor.tertiaryLabelColor,
                .font: NSFont.systemFont(ofSize: 13, weight: .medium)
            ])
        }
    }
    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
}

/// 状态卡片里的一项键值对
final class StatusItemView: NSView {
    let valueLabel = NSTextField(labelWithString: "")
    init(title: String, value: String) {
        super.init(frame: .zero)
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.frame = NSRect(x: 0, y: 18, width: 170, height: 14)
        addSubview(titleLabel)

        valueLabel.stringValue = value
        valueLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        valueLabel.textColor = .labelColor
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.frame = NSRect(x: 0, y: 0, width: 170, height: 16)
        addSubview(valueLabel)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setValue(_ v: String) {
        valueLabel.stringValue = v
    }
}

// MARK: - 主控制器

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var textView: NSTextView!
    var statusLabel: NSTextField!
    var diagnoseBtn: PillButton!
    var repairBtn: PillButton!
    var hostsCheckButton: NSButton!
    var lastResults: [CheckResult] = []
    var busy = false
    var statusTimer: Timer?
    var locationMgr: CLLocationManager?

    // 网络状态卡片子视图
    var statusCard: CardView!
    var ssidLabel: NSTextField!
    var interfaceLabel: NSTextField!
    var wifiIcon: NSImageView?
    var statusItems: [StatusItemView] = []
    var lastStatus: NetworkStatus?
    var lastBytes: (inBytes: UInt64, outBytes: UInt64)?

    /// 真正可一键修复的问题（提示类 warning 不计）
    let fixableIssues: Set<String> = ["proxy_dead", "proxy_no_out", "dhcp_fail",
                                       "dns_fail", "no_ip", "no_gateway", "gateway_unreachable", "hosts_suspicious"]
    func fixableCount(_ results: [CheckResult]) -> Int {
        results.filter { $0.issue.map { fixableIssues.contains($0) } ?? false }.count
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        requestLocationPermission()
        setupWindow()
        refreshNetworkStatus()
        startStatusTimer()
    }

    func setupWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 768, height: 595),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "NetFix 网络诊断与修复"
        window.minSize = NSSize(width: 768, height: 595)
        window.maxSize = NSSize(width: 768, height: 595)
        window.center()

        let content = window.contentView!
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        // 标题区
        let title = NSTextField(labelWithString: "NetFix")
        title.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        title.textColor = .labelColor
        title.frame = NSRect(x: 24, y: 565, width: 100, height: 26)
        content.addSubview(title)

        let titleSuffix = NSTextField(labelWithString: "网络诊断与修复")
        titleSuffix.font = NSFont.systemFont(ofSize: 22, weight: .regular)
        titleSuffix.textColor = .labelColor
        titleSuffix.frame = NSRect(x: 98, y: 565, width: 300, height: 26)
        content.addSubview(titleSuffix)

        let subtitle = NSTextField(labelWithString: "自动检测常见联网故障，一键修复")
        subtitle.font = NSFont.systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.frame = NSRect(x: 24, y: 544, width: 500, height: 16)
        content.addSubview(subtitle)

        // 网络状态卡片
        buildStatusCard(in: content)

        // 控制区
        let controls = NSView(frame: NSRect(x: 24, y: 292, width: 720, height: 36))
        content.addSubview(controls)

        diagnoseBtn = PillButton(title: "开始诊断", target: self, action: #selector(diagnose), color: .systemBlue)
        diagnoseBtn.frame = NSRect(x: 0, y: 0, width: 110, height: 36)
        controls.addSubview(diagnoseBtn)

        repairBtn = PillButton(title: "立即修复", target: self, action: #selector(repair), color: .systemBlue)
        repairBtn.frame = NSRect(x: 124, y: 0, width: 110, height: 36)
        repairBtn.isEnabled = false
        controls.addSubview(repairBtn)

        hostsCheckButton = NSButton(checkboxWithTitle: "检查 hosts 文件", target: nil, action: nil)
        hostsCheckButton.state = .off
        hostsCheckButton.font = NSFont.systemFont(ofSize: 12)
        hostsCheckButton.frame = NSRect(x: 254, y: 7, width: 140, height: 22)
        controls.addSubview(hostsCheckButton)

        statusLabel = NSTextField(labelWithString: "准备就绪")
        statusLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .right
        statusLabel.frame = NSRect(x: 410, y: 8, width: 310, height: 20)
        controls.addSubview(statusLabel)

        // 日志卡片
        let logCard = CardView(frame: NSRect(x: 24, y: 52, width: 720, height: 232))
        content.addSubview(logCard)

        let scroll = NSScrollView(frame: NSRect(x: 12, y: 12, width: 696, height: 208))
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.autoresizingMask = []
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 10
        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 696, height: 208))
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.autoresizingMask = [.width, .height]
        scroll.documentView = textView
        logCard.addSubview(scroll)

        // 版权
        let copyrightLabel = NSTextField(labelWithString: "Copyright © 2026 banqiu. Released under the MIT License.")
        copyrightLabel.font = NSFont.systemFont(ofSize: 10)
        copyrightLabel.textColor = .tertiaryLabelColor
        copyrightLabel.alignment = .center
        copyrightLabel.frame = NSRect(x: 0, y: 6, width: 768, height: 18)
        content.addSubview(copyrightLabel)

        window.makeKeyAndOrderFront(nil)
        window.delegate = self
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - 网络状态卡片

    /// 生成状态卡片图标：macOS 11.0+ 用 SF Symbols（12.0+ 支持分层着色）；10.15 降级为系统命名图片
    private func statusIconImage(symbol: String, tint: NSColor) -> NSImage? {
        if #available(macOS 11.0, *) {
            var cfg = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
            if #available(macOS 12.0, *) {
                cfg = cfg.applying(.init(hierarchicalColor: tint))
            }
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
        } else {
            let name: NSImage.Name
            switch symbol {
            case "wifi.exclamationmark": name = NSImage.cautionName
            case "cable.connector":      name = NSImage.computerName
            default:                     name = NSImage.networkName // "wifi" / "network"
            }
            let img = NSImage(named: name)
            img?.isTemplate = true
            return img
        }
    }

    func buildStatusCard(in content: NSView) {
        statusCard = CardView(frame: NSRect(x: 24, y: 336, width: 720, height: 196))
        content.addSubview(statusCard)

        // 左侧：Wi-Fi 大图标 + SSID
        let iconContainer = NSView(frame: NSRect(x: 24, y: 84, width: 56, height: 88))
        statusCard.addSubview(iconContainer)

        if let img = statusIconImage(symbol: "wifi", tint: .systemBlue) {
            let icon = NSImageView(image: img)
            icon.frame = NSRect(x: 0, y: 40, width: 48, height: 48)
            iconContainer.addSubview(icon)
            wifiIcon = icon
        }

        let caption = NSTextField(labelWithString: "当前网络")
        caption.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        caption.textColor = .secondaryLabelColor
        caption.frame = NSRect(x: 88, y: 138, width: 260, height: 16)
        statusCard.addSubview(caption)

        ssidLabel = NSTextField(labelWithString: "读取中…")
        ssidLabel.font = NSFont.systemFont(ofSize: 26, weight: .bold)
        ssidLabel.textColor = .labelColor
        ssidLabel.frame = NSRect(x: 88, y: 100, width: 260, height: 34)
        statusCard.addSubview(ssidLabel)

        interfaceLabel = NSTextField(labelWithString: "")
        interfaceLabel.font = NSFont.systemFont(ofSize: 12)
        interfaceLabel.textColor = .secondaryLabelColor
        interfaceLabel.frame = NSRect(x: 88, y: 80, width: 260, height: 16)
        statusCard.addSubview(interfaceLabel)

        // 右侧：信息网格 2×3
        let gridX: CGFloat = 360
        let gridYBase: CGFloat = 24
        let titles = ["IP 地址", "子网掩码", "MAC 地址", "接口", "DNS", "网关"]
        for (i, t) in titles.enumerated() {
            let col = i % 2
            let row = i / 2
            let item = StatusItemView(title: t, value: "--")
            item.frame = NSRect(x: gridX + CGFloat(col) * 170, y: gridYBase + CGFloat(row) * 40, width: 170, height: 34)
            statusCard.addSubview(item)
            statusItems.append(item)
        }
    }

    /// 请求定位权限（macOS 把 Wi-Fi SSID 视为位置信息，需授权才能读取）
    private func requestLocationPermission() {
        locationMgr = CLLocationManager()
        locationMgr?.delegate = self
        locationMgr?.requestWhenInUseAuthorization()
    }

    func startStatusTimer() {
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshNetworkStatus()
        }
    }

    func refreshNetworkStatus() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let st = currentNetworkStatus()
            DispatchQueue.main.async {
                self?.updateStatusCard(with: st)
            }
        }
    }

    func updateStatusCard(with st: NetworkStatus) {
        let connected = st.hasIP

        // 根据连接类型与状态选择图标：Wi-Fi 正常 / Wi-Fi 无网络 / 有线连接 各有独立图标
        let symbol: String
        let tint: NSColor
        if st.connectionKind == "wifi" {
            symbol = connected ? "wifi" : "wifi.exclamationmark"
            tint = connected ? .systemBlue : .systemRed
        } else if st.connectionKind == "wired" {
            symbol = "cable.connector"
            tint = connected ? .systemBlue : .systemRed
        } else {
            symbol = "network"
            tint = connected ? .systemBlue : .secondaryLabelColor
        }
        if let icon = wifiIcon {
            icon.image = statusIconImage(symbol: symbol, tint: tint)
        }

        // 主标签：Wi-Fi 显示 SSID；有线显示「有线连接」；其它显示端口名
        if st.connectionKind == "wifi" {
            if let ssid = st.ssid, !ssid.isEmpty {
                ssidLabel.stringValue = ssid
            } else if st.wifiPowerOn == false {
                ssidLabel.stringValue = "Wi-Fi 已关闭"
            } else if connected {
                ssidLabel.stringValue = "Wi-Fi" + " 已连接"
            } else {
                ssidLabel.stringValue = "未连接 Wi-Fi"
            }
        } else if st.connectionKind == "wired" {
            ssidLabel.stringValue = connected ? "有线连接" : "有线未连接"
            interfaceLabel.stringValue = "\(st.interface)  ·  \(st.interfaceType)"
            interfaceLabel.textColor = .secondaryLabelColor
            interfaceLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        } else {
            ssidLabel.stringValue = st.ssid ?? st.portName
            interfaceLabel.stringValue = "\(st.interface)  ·  \(st.interfaceType)"
            interfaceLabel.textColor = .secondaryLabelColor
            interfaceLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        }

        // 副标签：显示接口信息；拿不到 SSID 时给出简洁提示（调试细节保留在诊断日志）
        if st.connectionKind == "wifi" {
            if st.ssid == nil || st.ssid!.isEmpty {
                interfaceLabel.stringValue = "无法读取 Wi-Fi 名称（受 macOS 隐私/签名限制）"
                interfaceLabel.textColor = .secondaryLabelColor
                interfaceLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            } else {
                interfaceLabel.stringValue = "\(st.interface)  ·  \(st.txRateMbps ?? "Wi-Fi")"
                interfaceLabel.textColor = .secondaryLabelColor
                interfaceLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            }
        }

        // 网格值
        let values: [String] = [
            st.ipv4 ?? "--",
            st.subnetMask ?? "--",
            st.mac ?? "--",
            st.interface,
            st.dnsServers.isEmpty ? "--" : st.dnsServers.joined(separator: ", "),
            st.gateway ?? "--"
        ]
        for (i, v) in values.enumerated() where i < statusItems.count {
            statusItems[i].setValue(v)
        }

        // 保存当前状态供后续刷新对比
        lastStatus = st
    }

    func formatSpeed(_ kBps: Double?) -> String {
        guard let k = kBps else { return "--" }
        if k < 0.1 { return "0 KB/s" }
        if k < 1024 { return String(format: "%.1f KB/s", k) }
        return String(format: "%.2f MB/s", k / 1024)
    }

    // MARK: - 窗口生命周期

    func windowWillClose(_ notification: Notification) {
        statusTimer?.invalidate()
        statusTimer = nil
        NSApp.terminate(nil)
    }

    // MARK: - 日志输出

    func appendLine(_ text: String, _ color: NSColor) {
        let attr = NSAttributedString(string: text + "\n",
            attributes: [.foregroundColor: color,
                         .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)])
        textView.textStorage?.append(attr)
        textView.scrollToEndOfDocument(nil)
    }

    func appendExtraLine(_ text: String) {
        let attr = NSAttributedString(string: "   " + text + "\n",
            attributes: [.foregroundColor: NSColor.tertiaryLabelColor,
                         .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)])
        textView.textStorage?.append(attr)
        textView.scrollToEndOfDocument(nil)
    }

    func setStatus(_ text: String) { statusLabel.stringValue = text }

    // MARK: - 诊断

    @objc func diagnose() {
        guard !busy else { return }
        busy = true
        diagnoseBtn.isEnabled = false
        repairBtn.isEnabled = false
        lastResults = []
        textView.string = ""
        setStatus("诊断中…")
        appendLine("=== 开始网络诊断 ===", .secondaryLabelColor)

        DispatchQueue.global(qos: .userInitiated).async {
            let svc = primaryService()
            let ssid = currentSSID()
            let ssidDebug = lastSSIDDebug
            DispatchQueue.main.async {
                self.appendLine("🔍 SSID 检测明细：\(ssidDebug)", .tertiaryLabelColor)
            }
            let ssidFull = ssidFullDiagnostics()
            DispatchQueue.main.async {
                self.appendLine("🔍 完整 SSID 诊断：\n\(ssidFull)", .tertiaryLabelColor)
            }
            let includeHosts = self.hostsCheckButton.state == .on
            let checks: [(String, () -> CheckResult)] = self.buildChecks(svc: svc, ssid: ssid, includeHosts: includeHosts)
            var results: [CheckResult] = []
            for (_, fn) in checks {
                let r = fn()
                results.append(r)
                DispatchQueue.main.async {
                    let color: NSColor = r.status == .ok ? .systemGreen
                        : (r.status == .warning ? .systemYellow : .systemRed)
                    let mark = r.status == .ok ? "✓" : (r.status == .warning ? "!" : "✗")
                    self.appendLine("\(mark) \(r.name)：\(r.detail)", color)
                    for extra in r.extra {
                        self.appendExtraLine(extra)
                    }
                }
            }
            var errors = 0, warns = 0
            var internetNote: String? = nil
            for r in results {
                if r.name == "外网连通" {
                    if r.status == .warning || r.status == .error { internetNote = r.detail }
                    continue
                }
                if r.status == .error { errors += 1 }
                if r.status == .warning { warns += 1 }
            }
            DispatchQueue.main.async {
                self.lastResults = results
                if let note = internetNote {
                    self.appendLine("ℹ️ \(note)（属正常状态，无需修复）", .systemYellow)
                }
                let symptomHints = results.compactMap { r -> String? in
                    switch r.issue {
                    case "dns_fail":
                        return "⚠️ 症状提示：可上微信但网页打不开 —— 典型 DNS 解析故障。"
                    case "proxy_dead", "proxy_no_out":
                        return "⚠️ 症状提示：可上微信但网页打不开 —— 典型系统代理失效。"
                    default:
                        return nil
                    }
                }
                for h in symptomHints { self.appendLine(h, .systemOrange) }
                self.appendLine("=== 诊断完成：发现 \(errors) 个错误、\(warns) 个警告 ===", .secondaryLabelColor)
                if errors + warns == 0 {
                    self.appendLine("🎉 网络配置正常，无需修复。", .systemGreen)
                }
                self.busy = false
                self.diagnoseBtn.isEnabled = true
                let fc = self.fixableCount(results)
                if fc > 0 {
                    self.repairBtn.isEnabled = true
                    self.setStatus("发现 \(fc) 个可修复问题")
                } else {
                    self.repairBtn.isEnabled = false
                    self.setStatus(errors + warns > 0 ? "检测到提示项，无需修复" : "网络正常，无需修复")
                }
            }
        }
    }

    func buildChecks(svc: String, ssid: String?, includeHosts: Bool) -> [(String, () -> CheckResult)] {
        var checks: [(String, () -> CheckResult)] = [
            ("网卡状态", networkHardwareCheck),
            ("本机 IP", interfaceCheck),
            ("DHCP 服务", dhcpCheck),
            ("WiFi 代理", { proxyCheck(service: svc, ssid: ssid) }),
            ("代理环境变量", proxyEnvCheck),
            ("网关连通", gatewayCheck),
            ("DNS 解析", dnsCheck),
            ("外网连通", { internetCheck(service: svc, ssid: ssid) }),
            ("网络丢包", packetLossCheck)
        ]
        if includeHosts {
            checks.insert(("hosts 文件", hostsCheck), at: 8)
        }
        return checks
    }

    // MARK: - 修复

    @objc func repair() {
        guard !busy else { return }
        let svc = primaryService()
        let preIssues = Set(self.lastResults.compactMap { $0.issue })
        let script = buildRepairScript(lastResults, service: svc)
        if script.isEmpty {
            appendLine("未发现需要修复的问题，无需执行修复。", .secondaryLabelColor)
            return
        }
        busy = true
        repairBtn.isEnabled = false
        diagnoseBtn.isEnabled = false
        setStatus("修复中…（如需修复系统设置，会弹出密码框）")
        appendLine("--- 开始一键修复（可能需要输入管理员密码）---", .secondaryLabelColor)

        DispatchQueue.global(qos: .userInitiated).async {
            let (out, code) = runPrivileged(script: script)
            DispatchQueue.main.async {
                if !out.isEmpty { self.appendLine(out, .secondaryLabelColor) }
                if code == 0 {
                    self.appendLine("✅ 修复脚本已执行，正在复检…", .systemBlue)
                } else {
                    self.appendLine("⚠️ 修复脚本返回错误码 \(code)（可能你取消了密码框，或某条命令失败）", .systemRed)
                }
            }

            Thread.sleep(forTimeInterval: 2)
            let includeHosts = self.hostsCheckButton.state == .on
            let ssid = currentSSID()
            let checks = self.buildChecks(svc: svc, ssid: ssid, includeHosts: includeHosts)
            var results: [CheckResult] = []
            DispatchQueue.main.async {
                self.appendLine("=== 复检结果 ===", .secondaryLabelColor)
                if !includeHosts {
                    self.appendExtraLine("（hosts 检查未勾选，已跳过）")
                }
            }
            for (_, fn) in checks {
                let r = fn()
                results.append(r)
                DispatchQueue.main.async {
                    let color: NSColor = r.status == .ok ? .systemGreen
                        : (r.status == .warning ? .systemYellow : .systemRed)
                    let mark = r.status == .ok ? "✓" : (r.status == .warning ? "!" : "✗")
                    self.appendLine("\(mark) \(r.name)：\(r.detail)", color)
                    for extra in r.extra {
                        self.appendExtraLine(extra)
                    }
                }
            }
            var errors = 0
            for r in results { if r.status == .error { errors += 1 } }
            DispatchQueue.main.async {
                self.lastResults = results
                self.appendLine(errors == 0 ? "🎉 复检通过，网络故障已修复。" : "仍有 \(errors) 个错误未解决，可重试或手动处理。",
                                errors == 0 ? .systemGreen : .systemYellow)
                let fixedSymptom = preIssues.contains("dns_fail") || preIssues.contains("proxy_dead") || preIssues.contains("proxy_no_out")
                if fixedSymptom && errors == 0 {
                    self.appendLine("✅ 已为你修复「可上微信但网页打不开」类故障（DNS/代理），现在浏览器应能正常上网。", .systemGreen)
                }
                self.busy = false
                self.diagnoseBtn.isEnabled = true
                let stillFixable = self.fixableCount(results)
                self.repairBtn.isEnabled = stillFixable > 0
                self.setStatus(errors == 0 ? "修复完成" : (stillFixable > 0 ? "仍有可修复问题，可再次点击修复" : "部分问题未解决"))
            }
        }
    }
}

// MARK: - 菜单

func buildMainMenu() -> NSMenu {
    let mainMenu = NSMenu()
    let appMenuItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "关于 NetFix", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "退出 NetFix", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appMenuItem.submenu = appMenu
    mainMenu.addItem(appMenuItem)

    let editMenuItem = NSMenuItem()
    let editMenu = NSMenu(title: "编辑")
    editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editMenuItem.submenu = editMenu
    mainMenu.addItem(editMenuItem)
    return mainMenu
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.mainMenu = buildMainMenu()
let delegate = AppDelegate()
app.delegate = delegate
app.run()


// MARK: - 定位授权回调
extension AppDelegate: CLLocationManagerDelegate {
    // macOS 11.0+ 使用新回调
    @available(macOS 11.0, *)
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in
            self?.refreshNetworkStatus()
        }
    }

    // macOS 10.15 兼容：旧版授权回调（CLAuthorizationStatus）
    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        if #available(macOS 11.0, *) { return } // 11.0+ 由上面的新方法处理，避免重复刷新
        DispatchQueue.main.async { [weak self] in
            self?.refreshNetworkStatus()
        }
    }
}
