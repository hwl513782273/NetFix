// NetCore.swift
// 网络诊断与修复引擎（不依赖 AppKit，可独立编译/测试）
import Foundation
import CoreWLAN

enum Status: String { case ok, warning, error }

struct CheckResult {
    let name: String
    let status: Status
    let detail: String
    let issue: String?   // 有问题时对应的修复代码，nil 表示正常
    let extra: [String]  // 分析详情/建议，会在 UI 里以小号灰色字追加显示
}

/// 执行 shell 命令并捕获输出（合并 stdout/stderr）
/// 带硬超时：任何命令挂死都会在超时后杀掉，避免整个诊断线程永久阻塞（防止界面卡在"诊断中…"）
func shell(_ command: String, timeout secs: TimeInterval = 25) -> (output: String, code: Int) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = ["-c", command]
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe

    let group = DispatchGroup()
    group.enter()
    var timedOut = false
    let timer = DispatchSource.makeTimerSource()
    timer.setEventHandler {
        if process.isRunning {
            timedOut = true
            process.terminate()
        }
    }
    timer.schedule(deadline: .now() + secs)
    timer.resume()

    do {
        try process.run()
    } catch {
        timer.cancel()
        group.leave()
        return ("", 1)
    }
    process.terminationHandler = { _ in group.leave() }
    _ = group.wait(timeout: .now() + secs + 5)
    timer.cancel()

    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
    let out = String(data: outData, encoding: .utf8) ?? ""
    let err = String(data: errData, encoding: .utf8) ?? ""
    let code = timedOut ? 124 : Int(process.terminationStatus)
    return (out + err, code)
}

/// 判断接口是否为隧道/虚拟接口
func isTunnel(_ iface: String) -> Bool {
    let tunnels = ["utun", "ipsec", "ppp", "bridge", "lo", "awdl", "llw", "ap"]
    return tunnels.contains(where: { iface.hasPrefix($0) })
}

/// 系统默认路由所在的接口（真实流量出口，可能是 VPN 隧道）
func defaultRouteInterface() -> String {
    let (out, _) = shell("route -n get default 2>/dev/null | awk '/interface:/{print $2}'", timeout: 5)
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 找到第一个有 IP 的物理网卡（用于 DHCP/代理/DNS 等修复操作）
func physicalInterfaceWithIP() -> String? {
    let (hw, _) = shell("networksetup -listallhardwareports", timeout: 5)
    var currentDevice: String?
    for line in hw.components(separatedBy: "\n") {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("Device:") {
            currentDevice = t.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
        }
        if let dev = currentDevice, !isTunnel(dev) {
            let (ipOut, ipCode) = shell("ipconfig getifaddr \(dev)", timeout: 5)
            let ip = ipOut.trimmingCharacters(in: .whitespacesAndNewlines)
            if ipCode == 0 && !ip.isEmpty { return dev }
        }
    }
    return nil
}

/// 主网络接口：优先返回默认路由接口（真实出口）；若为空则返回有 IP 的物理网卡
func primaryInterface() -> String {
    let def = defaultRouteInterface()
    if !def.isEmpty { return def }
    return physicalInterfaceWithIP() ?? "en0"
}

/// 默认路由对应的 networksetup 服务名（如 "Wi-Fi"）
func primaryService() -> String {
    // 系统代理 / DNS 设置是挂在物理硬件端口（Wi-Fi/Ethernet）上的，不是隧道
    let iface = physicalInterfaceWithIP() ?? defaultRouteInterface()
    let (out, _) = shell("networksetup -listallhardwareports", timeout: 5)
    let lines = out.components(separatedBy: "\n")
    var lastPort: String?
    for line in lines {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("Hardware Port:") {
            lastPort = t.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
        } else if t.hasPrefix("Device: \(iface)") {
            if let p = lastPort { return p }
        }
    }
    return "Wi-Fi"
}

// MARK: - 代理 / WiFi 辅助

/// 当前生效的代理（HTTP / HTTPS / SOCKS），无则返回 nil
struct ActiveProxy {
    let type: String      // "HTTP" / "HTTPS" / "SOCKS"
    let server: String
    let port: String
    let curlArg: String   // 供 curl --proxy 使用，如 "http://127.0.0.1:3067"
}

func activeProxy(service: String) -> ActiveProxy? {
    let specs: [(flag: String, kind: String, curlPrefix: String)] = [
        ("-getwebproxy", "HTTP", "http"),
        ("-getsecurewebproxy", "HTTPS", "http"),
        ("-getsocksfirewallproxy", "SOCKS", "socks5")
    ]
    for (flag, kind, curlPrefix) in specs {
        let (out, _) = shell("networksetup \(flag) \"\(service)\"")
        var en = false, server = "", port = ""
        for l in out.components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("Enabled:") { en = t.contains("Yes") }
            else if t.hasPrefix("Server:") { server = t.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) ?? "" }
            else if t.hasPrefix("Port:") { port = t.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) ?? "" }
        }
        if en && !server.isEmpty {
            return ActiveProxy(type: kind, server: server, port: port,
                               curlArg: "\(curlPrefix)://\(server):\(port)")
        }
    }
    return nil
}

/// 当前连接的 WiFi 名称（SSID），拿不到则返回 nil
/// 找到所有 Wi-Fi 硬件端口对应的 BSD 设备名（如 ["en0"]）
func wifiDeviceNames() -> [String] {
    let (out, _) = shell("networksetup -listallhardwareports", timeout: 5)
    let lines = out.components(separatedBy: "\n")
    var lastPort: String?
    var devices: [String] = []
    for line in lines {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("Hardware Port:") {
            lastPort = t.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
        } else if t.hasPrefix("Device:"), let p = lastPort,
                  p.localizedCaseInsensitiveContains("wi-fi")
                  || p.localizedCaseInsensitiveContains("airport")
                  || p.localizedCaseInsensitiveContains("wlan")
                  || p.localizedCaseInsensitiveContains("wireless")
                  || p.localizedCaseInsensitiveContains("无线") {
            let dev = t.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).last ?? ""
            if !dev.isEmpty { devices.append(dev) }
        }
    }
    return devices
}

/// 返回第一个 Wi-Fi 设备名（兼容旧调用）
func wifiDeviceName() -> String? {
    return wifiDeviceNames().first
}

/// 检测 Wi-Fi 电源是否开启（nil 表示无法判断）
func wifiPowerState() -> Bool? {
    guard let dev = wifiDeviceNames().first else { return nil }
    let (out, code) = shell("networksetup -getairportpower \(dev) 2>/dev/null", timeout: 5)
    if code != 0 { return nil }
    let lower = out.lowercased()
    if lower.contains("on") { return true }
    if lower.contains("off") { return false }
    return nil
}

/// 当前连接的 WiFi 名称（SSID），拿不到则返回 nil
/// SSID 检测的原始输出（调试用，供界面/日志展示，便于真机排障）
var lastSSIDDebug: String = ""

/// 从 system_profiler SPNetworkDataType 中读取当前 Wi-Fi 网络的 SSID
/// 在 macOS 15 某些受限环境下，system_profiler 仍可能保留 SSID 信息
private func ssidViaSystemProfiler() -> String? {
    let (jsonOut, code) = shell("system_profiler SPNetworkDataType -json 2>/dev/null", timeout: 8)
    if code != 0 { return nil }
    // 简单字符串匹配：查找附近 "_name" 与 "ssid" 字段
    // 由于未引入 JSON 解析库，使用保守模式匹配
    let patterns = [
        #""SSID"\s*:\s*"([^"]+)""#,
        #""ssid"\s*:\s*"([^"]+)""#,
        #""_name"\s*:\s*"([^"]+)""#
    ]
    for pat in patterns {
        if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: jsonOut, options: [], range: NSRange(jsonOut.startIndex..., in: jsonOut)) {
            if let r = Range(match.range(at: 1), in: jsonOut) {
                let candidate = String(jsonOut[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty && candidate != "Wi-Fi" && candidate != "Ethernet" {
                    return candidate
                }
            }
        }
    }
    return nil
}

/// 从 IORegistry 读取 Wi-Fi 接口信息（部分系统可拿到 SSID）
private func ssidViaIOReg() -> String? {
    let (out, code) = shell("ioreg -l -n AirPortDriver 2>/dev/null | grep -iE 'SSID|IO80211SSID'", timeout: 5)
    if code != 0 || out.isEmpty { return nil }
    // 尝试从 "SSID" = "xxx" 或 "IO80211SSID" = <xxx> 中提取
    let patterns = [
        #"SSID"\s*=\s*"([^"]+)""#,
        #"IO80211SSID"\s*=\s*<([^>]+)>"#
    ]
    for pat in patterns {
        if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: out, options: [], range: NSRange(out.startIndex..., in: out)) {
            if let r = Range(match.range(at: 1), in: out) {
                let candidate = String(out[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty { return candidate }
            }
        }
    }
    return nil
}

/// 使用 CoreWLAN 原生 API 读取当前 SSID（不依赖接口名，最可靠）
private func ssidViaCoreWLAN() -> String? {
    let client = CWWiFiClient.shared()
    // 遍历所有 Wi-Fi 接口
    if let interfaces = client.interfaces() {
        for iface in interfaces {
            if let ssid = iface.ssid(), !ssid.isEmpty {
                return ssid
            }
        }
    }
    // 兜底：默认 Wi-Fi 接口
    return client.interface()?.ssid()
}

/// 当前连接的 WiFi 名称（SSID），拿不到则返回 nil
/// 策略：CoreWLAN 原生 API → airport → networksetup 逐级兜底
func currentSSID() -> String? {
    let wifiDevs = wifiDeviceNames()
    let dynamicIfaces = (0..<20).map { "en\($0)" }
    var raws: [String] = []

    let successMarkers = ["current wi-fi network:", "ssid:", "wi-fi network:", "当前 wi-fi 网络", "无线网络"]
    let failMarkers = ["error", "not associated", "not connected", "none", "not available",
                       "无法", "未连接", "未关联", "没有", "不存在", "is not a wi-fi"]

    func parseSSID(from output: String, iface: String) -> String? {
        let lines = output.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let t = lines.joined(separator: " / ")
        raws.append("net[\(iface)]:\(t.prefix(120))")
        for line in lines {
            let lower = line.lowercased()
            if failMarkers.contains(where: { lower.contains($0) }) { continue }
            guard successMarkers.contains(where: { lower.contains($0) }) else { continue }
            if let colon = line.range(of: ":", options: .backwards) {
                let ssid = String(line[colon.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !ssid.isEmpty && !failMarkers.contains(where: { ssid.lowercased().contains($0) }) {
                    return ssid
                }
            }
        }
        return nil
    }

    // 主路径 0：CoreWLAN 原生 API（最可靠，不依赖接口名）
    if let ssid = ssidViaCoreWLAN() {
        lastSSIDDebug = "CoreWLAN: \(ssid)"
        return ssid
    } else {
        raws.append("CoreWLAN: nil")
    }

    // 主路径 0.5：system_profiler（在 CoreWLAN 受限时仍可能读到 SSID）
    if let ssid = ssidViaSystemProfiler() {
        lastSSIDDebug = (raws + ["system_profiler: \(ssid)"]).joined(separator: " | ")
        return ssid
    } else {
        raws.append("system_profiler: nil")
    }

    // 主路径 0.6：ioreg（IORegistry 兜底）
    if let ssid = ssidViaIOReg() {
        lastSSIDDebug = (raws + ["ioreg: \(ssid)"]).joined(separator: " | ")
        return ssid
    } else {
        raws.append("ioreg: nil")
    }

    // 主路径 1：airport -I（已弃用但可作兜底）
    let airPath = "/System/Library/PrivateFrameworks/Apple80211.framework/Versions/Current/Resources/airport"
    if FileManager.default.fileExists(atPath: airPath) {
        let (out, _) = shell("\(airPath) -I 2>/dev/null", timeout: 5)
        let airTrim = out.trimmingCharacters(in: .whitespacesAndNewlines)
        raws.append("airport:[\(airTrim.prefix(100))]")
        for key in ["SSID:", "agrCtlSSID:"] {
            if let r = out.range(of: key, options: .caseInsensitive) {
                let rest = out[r.upperBound...]
                let line = rest.prefix(while: { !$0.isNewline })
                let ssid = line.trimmingCharacters(in: .whitespaces)
                if !ssid.isEmpty && ssid != "(null)" && !ssid.lowercased().contains("error") {
                    lastSSIDDebug = raws.joined(separator: " | ")
                    return ssid
                }
            }
        }
    }

    // 主路径 2：networksetup -getairportnetwork，优先遍历识别出的 Wi-Fi 设备
    var candidates = Array(Set(wifiDevs + [primaryInterface()] + dynamicIfaces)).sorted()
    candidates.sort { a, b in
        let aIsWifi = wifiDevs.contains(a)
        let bIsWifi = wifiDevs.contains(b)
        if aIsWifi && !bIsWifi { return true }
        if !aIsWifi && bIsWifi { return false }
        return a < b
    }
    for iface in candidates {
        let (out, _) = shell("networksetup -getairportnetwork \(iface) 2>/dev/null", timeout: 5)
        if let ssid = parseSSID(from: out, iface: iface) {
            lastSSIDDebug = raws.joined(separator: " | ")
            return ssid
        }
    }

    lastSSIDDebug = raws.joined(separator: " | ")
    return nil
}


// MARK: - 当前网络状态

struct NetworkStatus {
    let interface: String
    let portName: String
    let interfaceType: String
    let ssid: String?
    let mac: String?
    let ipv4: String?
    let ipv6s: [String]
    let dnsServers: [String]
    let subnetMask: String?
    let gateway: String?
    let connectionKind: String   // "wifi" / "wired" / "other"
    let hasIP: Bool
    let wifiPowerOn: Bool?       // Wi-Fi 电源状态，nil 表示无法判断
    let txRateMbps: String?
    let downKBps: Double?
    let upKBps: Double?
    let totalInMB: Double?
    let totalOutMB: Double?
}

/// 读取某接口累计收发字节（Ibytes / Obytes），取自 netstat -ib 的 Link 层首行
func interfaceBytes(iface: String) -> (inBytes: UInt64, outBytes: UInt64)? {
    let (out, code) = shell("netstat -ib -I \(iface) 2>/dev/null")
    guard code == 0 else { return nil }
    let lines = out.components(separatedBy: "\n")
    guard let header = lines.first else { return nil }
    let h = header.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
    guard let iIdx = h.firstIndex(of: "Ibytes"), let oIdx = h.firstIndex(of: "Obytes") else { return nil }
    for line in lines.dropFirst() {
        let c = line.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        guard c.count > max(iIdx, oIdx), c[0] == iface, c.contains(where: { $0.hasPrefix("<Link") }) else { continue }
        if let ib = UInt64(c[iIdx]), let ob = UInt64(c[oIdx]) { return (ib, ob) }
    }
    return nil
}

/// 计算约 1 秒内的接口下载/上传速率（KBps）以及累计流量（MB）
private func interfaceRates(iface: String, duration: TimeInterval = 1.0) -> (downKBps: Double, upKBps: Double, inMB: Double, outMB: Double)? {
    guard let s1 = interfaceBytes(iface: iface) else { return nil }
    Thread.sleep(forTimeInterval: duration)
    guard let s2 = interfaceBytes(iface: iface) else { return nil }
    let downBytes = s2.inBytes >= s1.inBytes ? s2.inBytes - s1.inBytes : s2.inBytes
    let upBytes   = s2.outBytes >= s1.outBytes ? s2.outBytes - s1.outBytes : s2.outBytes
    return (
        downKBps: Double(downBytes) / 1024.0 / duration,
        upKBps: Double(upBytes) / 1024.0 / duration,
        inMB: Double(s2.inBytes) / 1024.0 / 1024.0,
        outMB: Double(s2.outBytes) / 1024.0 / 1024.0
    )
}

/// 获取当前活跃接口的完整网络状态信息
func currentNetworkStatus(iface inputIface: String? = nil) -> NetworkStatus {
    let iface = inputIface ?? physicalInterfaceWithIP() ?? defaultRouteInterface()

    // 通过 networksetup 找 Hardware Port 与设备类型
    var portName = iface
    var ifaceType = "Unknown"
    let (hw, _) = shell("networksetup -listallhardwareports", timeout: 5)
    var lastPort: String?
    for line in hw.components(separatedBy: "\n") {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("Hardware Port:") {
            lastPort = t.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
        } else if t.hasPrefix("Device: \(iface)"), let p = lastPort {
            portName = p
            ifaceType = p.localizedCaseInsensitiveContains("wi-fi") || p.localizedCaseInsensitiveContains("airport")
                ? "IEEE802.11 (\(iface))" : "\(p) (\(iface))"
        }
    }
    if ifaceType == "Unknown" {
        ifaceType = "\(iface)"
    }

    // 连接类型：Wi-Fi / 有线 / 其它
    let isWifi = portName.localizedCaseInsensitiveContains("wi-fi") || portName.localizedCaseInsensitiveContains("airport")
    let isWired = !isWifi && (portName.localizedCaseInsensitiveContains("ethernet")
        || portName.localizedCaseInsensitiveContains("thunderbolt")
        || portName.localizedCaseInsensitiveContains("usb")
        || portName.localizedCaseInsensitiveContains("桥接"))
    let connectionKind = isWifi ? "wifi" : (isWired ? "wired" : "other")

    // MAC
    let (macOut, _) = shell("ifconfig \(iface) 2>/dev/null | awk '/ether/{print $2}'", timeout: 5)
    let mac = macOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : macOut.trimmingCharacters(in: .whitespacesAndNewlines)

    // IPv4
    let (ipv4Out, ipv4Code) = shell("ipconfig getifaddr \(iface)", timeout: 5)
    let ipv4 = (ipv4Code == 0 && !ipv4Out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        ? ipv4Out.trimmingCharacters(in: .whitespacesAndNewlines) : nil

    // IPv6（排除 loopback/tunnel 本地地址，最多取 2 个）
    let (ipv6Out, _) = shell("ifconfig \(iface) 2>/dev/null | awk '/inet6/{print $2}'", timeout: 5)
    let ipv6s = ipv6Out.components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && !$0.hasPrefix("fe80:") && !$0.hasPrefix("::1") && !$0.hasPrefix("ff") }
        .prefix(2)
        .map { String($0) }

    // DNS
    let service = primaryService()
    let (dnsOut, _) = shell("networksetup -getdnsservers \"\(service)\" 2>/dev/null", timeout: 5)
    var dnsServers = dnsOut.components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && !$0.lowercased().contains("error") && !$0.lowercased().contains("any") }
    
    // 备用：从 scutil --dns 提取实际 DNS（处理 DHCP 自动获取场景）
    if dnsServers.isEmpty {
        let (scutilOut, _) = shell("scutil --dns 2>/dev/null | grep '^  nameserver\\[.*\\]' | awk -F': ' '{print $2}'", timeout: 5)
        dnsServers = scutilOut.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
    
    if dnsServers.isEmpty { dnsServers = ["自动获取"] }

    // 子网掩码
    let (subOut, _) = shell("ipconfig getpacket \(iface) 2>/dev/null | awk '/subnet_mask/{print $3}'", timeout: 5)
    let subnetMask = subOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : subOut.trimmingCharacters(in: .whitespacesAndNewlines)

    // 默认网关
    let (gwOut, _) = shell("route -n get default 2>/dev/null | awk '/gateway:/{print $2}'", timeout: 5)
    let gateway = gwOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : gwOut.trimmingCharacters(in: .whitespacesAndNewlines)

    // Wi-Fi 协商速率
    var txRate: String?
    let airportPath = "/System/Library/PrivateFrameworks/Apple80211.framework/Versions/Current/Resources/airport"
    if FileManager.default.fileExists(atPath: airportPath) {
        let (airOut, _) = shell("\(airportPath) -I 2>/dev/null | awk '/lastTxRate/{print $2}'", timeout: 5)
        let rate = airOut.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rate.isEmpty { txRate = "\(rate) Mbps" }
    }

    // SSID（不计算实时速率，避免首次打开长时间“读取中”）
    let ssid = currentSSID()

    let wifiPowerOn = wifiPowerState()

    return NetworkStatus(
        interface: iface,
        portName: portName,
        interfaceType: ifaceType,
        ssid: ssid,
        mac: mac,
        ipv4: ipv4,
        ipv6s: ipv6s,
        dnsServers: dnsServers,
        subnetMask: subnetMask,
        gateway: gateway,
        connectionKind: connectionKind,
        hasIP: ipv4 != nil,
        wifiPowerOn: wifiPowerOn,
        txRateMbps: txRate,
        downKBps: nil,
        upKBps: nil,
        totalInMB: nil,
        totalOutMB: nil
    )
}

/// 经（或不经）代理测试能否访问给定端点。任一成功即视为连通。
func canReachInternet(proxyArg: String, endpoints: [String] = ["https://www.apple.com", "https://www.qq.com"]) -> (ok: Bool, lastCode: String) {
    var lastCode = "000"
    for ep in endpoints {
        let (cs, c) = shell("curl -sS -m 6 --connect-timeout 4 \(proxyArg) -o /dev/null -w '%{http_code}' \(ep) 2>/dev/null")
        lastCode = cs.trimmingCharacters(in: .whitespaces)
        if c == 0, let hc = Int(lastCode), (200..<400).contains(hc) { return (true, lastCode) }
    }
    return (false, lastCode)
}

/// 解析 ping 输出里的丢包百分比
func parseLoss(_ s: String) -> Double? {
    if let r = s.range(of: #"(-?\d+(?:\.\d+)?)% packet loss"#, options: .regularExpression) {
        let numStr = String(s[r]).replacingOccurrences(of: "% packet loss", with: "")
        return Double(numStr)
    }
    return nil
}

// MARK: - 各项检测

func interfaceCheck() -> CheckResult {
    let iface = primaryInterface()
    let (out, code) = shell("ipconfig getifaddr \(iface)")
    let ip = out.trimmingCharacters(in: .whitespacesAndNewlines)
    if code == 0 && !ip.isEmpty {
        if isTunnel(iface) {
            return CheckResult(name: "本机 IP", status: .ok,
                               detail: "通过 \(iface)（VPN/隧道）联网，IP：\(ip)", issue: nil, extra: [])
        }
        return CheckResult(name: "本机 IP", status: .ok, detail: "\(iface) 已获取 IP：\(ip)", issue: nil, extra: [])
    }
    // 若默认路由在隧道但隧道本身无可见 IP，回显物理网卡 IP（常见于某些 VPN 客户端）
    if isTunnel(iface), let phy = physicalInterfaceWithIP() {
        let (phyOut, phyCode) = shell("ipconfig getifaddr \(phy)")
        let phyIP = phyOut.trimmingCharacters(in: .whitespacesAndNewlines)
        if phyCode == 0 && !phyIP.isEmpty {
            return CheckResult(name: "本机 IP", status: .ok,
                               detail: "通过 \(iface)（VPN/隧道）联网，物理网卡 \(phy) IP：\(phyIP)", issue: nil, extra: [])
        }
    }
    return CheckResult(name: "本机 IP", status: .error,
                       detail: "\(iface) 未获取到 IP，可能是 DHCP 失败或网卡未连接", issue: "no_ip", extra: [])
}

func proxyCheck(service: String, ssid: String?) -> CheckResult {
    let whereStr = ssid.map { "（当前 WiFi：\($0)）" } ?? ""
    guard let p = activeProxy(service: service) else {
        return CheckResult(name: "WiFi 代理", status: .ok, detail: "当前 WiFi 未开启代理，直连模式", issue: nil, extra: [])
    }
    // 1) 代理本身是否可达（端口是否监听）
    let (_, ncCode) = shell("nc -z -w 3 \(p.server) \(p.port) 2>/dev/null")
    if ncCode != 0 {
        return CheckResult(name: "WiFi 代理", status: .error,
            detail: "当前 WiFi 已开启 \(p.type) 代理（\(p.server):\(p.port)）但该端口未监听\(whereStr)，会拦截所有联网",
            issue: "proxy_dead",
            extra: ["这极可能就是你“外网连不上”的原因：系统把流量导向了这个不存在的代理。",
                    "修复：在「系统设置 → Wi-Fi → 详细信息 → 代理」中关闭该代理，或用本工具一键修复。"])
    }
    // 2) 代理端口在监听，但能否真正代理出网？（国内+境外都试，兼容只转发境外的智能代理）
    let (reachable, _) = canReachInternet(proxyArg: "--proxy \(p.curlArg)",
        endpoints: ["https://www.apple.com", "https://www.qq.com", "https://www.google.com"])
    if reachable {
        return CheckResult(name: "WiFi 代理", status: .ok,
            detail: "当前 WiFi 已开启 \(p.type) 代理（\(p.server):\(p.port)）且可正常出网\(whereStr)", issue: nil, extra: [])
    }
    return CheckResult(name: "WiFi 代理", status: .error,
        detail: "当前 WiFi 的 \(p.type) 代理（\(p.server):\(p.port)）可达但无法代理访问外网\(whereStr)，会拦截联网",
        issue: "proxy_no_out",
        extra: ["代理程序虽然在运行，但没有真正转发流量到外网。",
                "修复：关闭该代理改用直连，或重启/重配代理软件。"])
}

func gatewayCheck() -> CheckResult {
    let (routeOut, _) = shell("route -n get default 2>/dev/null | awk '/gateway:/{print $2}'")
    let gw = routeOut.trimmingCharacters(in: .whitespacesAndNewlines)
    let iface = primaryInterface()
    // 若默认路由位于 VPN/隧道，传统网关概念不适用，直接提示即可，不报错误
    if isTunnel(iface) {
        if gw.isEmpty {
            return CheckResult(name: "默认网关", status: .ok,
                               detail: "当前通过 \(iface)（VPN/隧道）联网，无需传统网关", issue: nil, extra: [])
        }
        return CheckResult(name: "默认网关", status: .ok,
                           detail: "默认网关位于 \(iface)（\(gw)），当前通过 VPN/隧道联网", issue: nil, extra: [])
    }
    if gw.isEmpty {
        return CheckResult(name: "默认网关", status: .error, detail: "未找到默认网关，可能没连上路由器", issue: "no_gateway", extra: [])
    }
    let (_, code) = shell("ping -c 1 -t 2 \(gw) >/dev/null 2>&1")
    if code == 0 {
        return CheckResult(name: "默认网关", status: .ok, detail: "网关 \(gw) 可达", issue: nil, extra: [])
    }
    return CheckResult(name: "默认网关", status: .error,
                       detail: "网关 \(gw) 不可达，路由器或网线可能有问题", issue: "gateway_unreachable", extra: [])
}

func dnsCheck() -> CheckResult {
    // host -W 2 直接做 DNS 查询，避免 dscacheutil 可能因本地缓存服务卡死
    let (_, code) = shell("host -W 2 copilot.tencent.com >/dev/null 2>&1")
    if code == 0 {
        return CheckResult(name: "DNS 解析", status: .ok, detail: "域名解析正常", issue: nil, extra: [])
    }
    let (_, code2) = shell("host -W 2 www.qq.com >/dev/null 2>&1")
    if code2 == 0 {
        return CheckResult(name: "DNS 解析", status: .ok, detail: "域名解析正常", issue: nil, extra: [])
    }
    return CheckResult(name: "DNS 解析", status: .error, detail: "域名解析失败，DNS 服务器可能异常或被污染", issue: "dns_fail", extra: [])
}

func internetCheck(service: String, ssid: String?) -> CheckResult {
    let p = activeProxy(service: service)
    let proxyArg = p.map { "--proxy \($0.curlArg)" } ?? ""
    let whereStr = ssid.map { "（当前 WiFi：\($0)）" } ?? ""

    // 国内基础连通（直连通常可达）
    let domestic = canReachInternet(proxyArg: proxyArg,
        endpoints: ["https://www.apple.com", "https://www.qq.com"])
    // 境外连通（必须经代理/隧道才能到达，用 google.com 验证）
    let overseas = canReachInternet(proxyArg: proxyArg,
        endpoints: ["https://www.google.com"])

    if domestic.ok && overseas.ok {
        let via = p.map { "（经 \($0.type) 代理 \($0.server):\($0.port)）" } ?? "（直连/隧道）"
        return CheckResult(name: "外网连通", status: .ok,
            detail: "国内与境外均可访问\(via)", issue: nil, extra: [])
    }
    if domestic.ok && !overseas.ok {
        // 国内通、境外不通 = 代理/VPN 没把境外流量带出去（典型"代理挂了但国内还能上"）
        let cause: String
        if let pp = p {
            cause = "当前 WiFi 的 \(pp.type) 代理（\(pp.server):\(pp.port)）未能转发境外流量"
        } else {
            cause = "代理/VPN（隧道）未工作或被阻断"
        }
        return CheckResult(name: "外网连通", status: .warning,
            detail: "国内网站可访问，但境外网站（google.com）不通\(whereStr)：\(cause)",
            issue: nil,
            extra: ["google.com 需经代理/VPN 才能访问；它不通说明你的“翻墙”通道已失效。",
                    "请检查代理/VPN 软件是否运行、节点是否可用，或手动重连后重试。"])
    }
    // 国内也不通：判断是否由当前 WiFi 的（macOS）代理导致
    if let pp = p {
        return CheckResult(name: "外网连通", status: .warning,
            detail: "通过当前 WiFi 的 \(pp.type) 代理（\(pp.server):\(pp.port)）无法访问外网\(whereStr)，代理不可用或配置错误",
            issue: nil,
            extra: ["见上方「WiFi 代理」项：该代理正是网络不通的根因，建议关闭或修复。"])
    }
    // 无（macOS）代理仍不通：进一步区分是完全断网还是仅 HTTP 被挡
    let (_, code2) = shell("ping -c 1 -t 3 223.5.5.5 >/dev/null 2>&1")
    if code2 == 0 {
        return CheckResult(name: "外网连通", status: .warning,
            detail: "HTTP 探测失败但仍能 ping 通公网，多为 DNS 或目标服务问题", issue: nil, extra: [])
    }
    return CheckResult(name: "外网连通", status: .warning,
        detail: "无法访问外网（注：这未必是需要修复的故障，可能是未使用代理 / 环境限制 / 运营商问题）",
        issue: nil,
        extra: ["这是状态信息而非系统故障；若你本就不使用代理 / VPN，外网不通属正常现象。",
                "只要上方「WiFi 代理 / 网关 / DNS」均正常，就无需执行修复。"])
}

// MARK: - hosts 来源分析器

struct HostsEntry {
    let ip: String
    let host: String
    let comment: String?
}

struct HostsAnalysis {
    let total: Int              // 总解析条目数（不含注释/空行）
    let suspicious: Int         // 可疑条目数
    let blockLocal: Int         // 127.0.0.1 或 0.0.0.0 屏蔽
    let redirect: Int           // 重定向到其它 IP
    let redirectIPs: [String]   // 出现过的非本地重定向 IP
    let sources: [(name: String, score: Int)] // 推断来源按置信度排序
    let confidence: String      // 高/中/低
    let details: [String]       // 给用户看的分析行
}

/// 读取 /etc/hosts 并解析成条目
func parseHosts() -> (entries: [HostsEntry], rawLines: [String]) {
    let (out, _) = shell("cat /etc/hosts")
    var entries: [HostsEntry] = []
    var rawLines: [String] = []
    for line in out.components(separatedBy: "\n") {
        rawLines.append(line)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { continue }
        // 分离注释
        var main = trimmed
        var comment: String?
        if let idx = trimmed.firstIndex(of: "#") {
            comment = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            main = String(trimmed[..<idx]).trimmingCharacters(in: .whitespaces)
        }
        guard !main.isEmpty else { continue }
        let parts = main.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        guard parts.count >= 2 else { continue }
        entries.append(HostsEntry(ip: parts[0], host: parts[1], comment: comment))
    }
    return (entries, rawLines)
}

func analyzeHosts() -> HostsAnalysis {
    let (entries, rawLines) = parseHosts()
    let safeHosts: Set<String> = ["localhost", "broadcasthost", "ip6-localhost", "ip6-loopback",
                                   "ip6-localnet", "ip6-mcastprefix", "ip6-allnodes", "ip6-allrouters"]
    let safePrefixes = ["::1", "fe80", "ff02", "ip6-"]

    let suspicious = entries.filter { e in
        if safeHosts.contains(e.host.lowercased()) { return false }
        if safePrefixes.contains(where: { e.host.lowercased().hasPrefix($0) }) { return false }
        return true
    }

    let blockLocal = suspicious.filter { $0.ip == "127.0.0.1" || $0.ip == "0.0.0.0" }.count
    let redirects = suspicious.filter { !($0.ip == "127.0.0.1" || $0.ip == "0.0.0.0") }
    let redirectIPCounts = redirects.reduce(into: [String: Int]()) { $0[$1.ip, default: 0] += 1 }
    let redirectIPs = redirectIPCounts.sorted { $0.value > $1.value }.map { $0.key }

    // 收集注释全文用于签名匹配
    let allCommentsLower = rawLines.compactMap { line -> String? in
        guard let idx = line.firstIndex(of: "#") else { return nil }
        return String(line[line.index(after: idx)...]).lowercased()
    }.joined(separator: " ")

    var scores: [String: Int] = [:]
    func add(_ source: String, _ score: Int) { scores[source, default: 0] += score }

    // 1) 注释签名（高置信度）
    let signatures: [(String, String, Int)] = [
        ("AdGuard 广告拦截工具", "adguard", 100),
        ("AdGuard 广告拦截工具", "ad guard", 100),
        ("uBlock Origin / 广告拦截列表", "ublock", 80),
        ("AdBlock Plus / EasyList", "easylist", 80),
        ("AdBlock Plus / EasyList", "adblock", 80),
        ("StevenBlack 聚合 hosts", "stevenblack", 100),
        ("someonewhocares 拦截列表", "someonewhocares", 100),
        ("hosts-file.net 拦截列表", "hosts-file", 80),
        ("Hblock 广告拦截", "hblock", 90),
        ("迅雷（可能含广告/劫持规则）", "迅雷", 100),
        ("迅雷（可能含广告/劫持规则）", "xunlei", 100),
        ("360 安全卫士/浏览器", "360", 90),
        ("360 安全卫士/浏览器", "qihu", 90),
        ("腾讯电脑管家相关", "tencent", 50),
        ("火绒安全（可能含自定义规则）", "火绒", 100),
        ("Clash / 代理工具自定义 hosts", "clash", 80),
        ("Clash / 代理工具自定义 hosts", "# proxy", 60),
        ("SwitchHosts 管理工具", "switchhosts", 100),
        ("Adobe 破解/激活工具", "adobe", 70),
        ("Office / Windows 破解激活工具", "kms", 90),
        ("Office / Windows 破解激活工具", "microsoft activation", 80),
        ("IDM 下载器", "internet download manager", 80),
        ("IDM 下载器", "idm ", 60),
    ]
    for (source, keyword, score) in signatures {
        if allCommentsLower.contains(keyword) { add(source, score) }
    }

    // 2) IP 模式
    let redirectIPSet = Set(redirectIPs)
    if !redirectIPSet.isEmpty {
        // 198.18.0.0/15 是 RFC 2544 测试地址段，常被代理/DNS 劫持滥用
        let hijackPrefixes = ["198.18.", "198.19."]
        if redirectIPSet.contains(where: { ip in hijackPrefixes.contains(where: { ip.hasPrefix($0) }) }) {
            add("代理/DNS 劫持（使用 198.18.x.x 测试网段）", 70)
        }
        // 10.x/172.16-31.x/192.168.x 本地重定向
        let privatePatterns = ["10.", "172.16.", "172.17.", "172.18.", "172.19.", "172.20.",
                               "172.21.", "172.22.", "172.23.", "172.24.", "172.25.", "172.26.",
                               "172.27.", "172.28.", "172.29.", "172.30.", "172.31.", "192.168."]
        if redirectIPSet.contains(where: { ip in privatePatterns.contains(where: { ip.hasPrefix($0) }) }) {
            add("本地代理/内网服务劫持", 40)
        }
        // 公共 DNS 被重定向
        let publicDNS = ["8.8.8.8", "8.8.4.4", "114.114.114.114", "223.5.5.5", "223.6.6.6", "1.1.1.1"]
        if redirectIPSet.contains(where: { publicDNS.contains($0) }) {
            add("DNS 服务器被 hosts 重定向", 60)
        }
    }

    // 3) 域名特征（按占比计分，比简单累加更准确）
    let suspiciousHosts = suspicious.map { $0.host.lowercased() }
    let domainGroups: [(source: String, keywords: [String], weight: Int)] = [
        ("广告拦截工具（如 AdGuard / uBlock / StevenBlack）",
         ["googleads", "doubleclick", "googlesyndication", "google-analytics", "facebook.com",
          "fbcdn", "analytics", "adsystem", "advertising", "adservice", "adsrv"], 100),
        ("Adobe 破解/激活工具（含 Adobe 反遥测）",
         ["adobe.io", "adobestats.io", "adobe.com", "activate.adobe", "licence", "license", "adobelogin"], 100),
        ("Office / Windows 破解激活工具",
         ["microsoft.com", "windowsupdate", "office.com", "kms", "windows.com", "msedge"], 70),
        ("通用遥测/统计屏蔽工具（非 Adobe 类）",
         ["telemetry", "metrics", "events.", "tracking", "data-collect"], 60),
        ("迅雷/下载工具",
         ["xunlei", "thunder", "sandai"], 60),
        ("百度/国内软件",
         ["baidu", "bdstatic", "bdimg", "bcebos"], 40),
    ]
    let total = max(suspicious.count, 1)
    for (source, keywords, baseScore) in domainGroups {
        let hits = suspiciousHosts.filter { h in keywords.contains { h.contains($0) } }.count
        let ratio = Double(hits) / Double(total)
        if ratio >= 0.30 {
            add(source, baseScore)
        } else if ratio >= 0.10 {
            add(source, baseScore / 2)
        } else if ratio >= 0.03 {
            add(source, baseScore / 4)
        }
    }

    // 4) 数量级与模式
    if suspicious.count > 1000 {
        // 大列表默认给广告拦截候选，但若域名特征没命中，置信度为中/低
        add("大型广告拦截 hosts 列表（如 StevenBlack / 国内聚合列表）", 35)
    } else if suspicious.count > 200 {
        add("中大型拦截列表（常见于 AdGuard/uBlock 导入列表）", 25)
    }
    if blockLocal == suspicious.count && suspicious.count > 50 {
        add("纯本地屏蔽型列表（广告拦截或破解屏蔽）", 15)
    }
    if redirects.count > 0 {
        add("存在非本地 IP 重定向，疑似劫持/代理配置", 25)
    }

    // 5) 排序并生成结论
    let sortedSources = scores.sorted { $0.value > $1.value }.map { (name: $0.key, score: $0.value) }
    let totalScore = sortedSources.first?.score ?? 0
    let confidence: String = totalScore >= 80 ? "高" : (totalScore >= 40 ? "中" : "低")

    var details: [String] = []
    details.append("共解析 \(entries.count) 条 hosts 记录，其中可疑 \(suspicious.count) 条")
    if blockLocal > 0 { details.append("本地屏蔽（127.0.0.1 / 0.0.0.0）：\(blockLocal) 条") }
    if !redirectIPs.isEmpty {
        let topIPs = Array(redirectIPs.prefix(3)).joined(separator: "、")
        details.append("非本地重定向 IP：\(topIPs) 等")
    }
    if let top = sortedSources.first {
        details.append("最可能来源【\(top.name)】，置信度 \(confidence)")
        let runners = Array(sortedSources.prefix(3).dropFirst()).map { $0.name }.joined(separator: "、")
        if !runners.isEmpty { details.append("其它可能：\(runners)") }
    } else {
        details.append("未识别到明确来源签名，建议手动检查 /etc/hosts")
    }

    return HostsAnalysis(total: entries.count, suspicious: suspicious.count,
                           blockLocal: blockLocal, redirect: redirects.count,
                           redirectIPs: redirectIPs, sources: sortedSources,
                           confidence: confidence, details: details)
}

func networkHardwareCheck() -> CheckResult {
    let iface = physicalInterfaceWithIP() ?? primaryInterface()
    guard !iface.isEmpty else {
        return CheckResult(name: "网卡状态", status: .error,
            detail: "未识别到活动网卡，可能 Wi-Fi 已关闭或网线未插",
            issue: "hardware_disabled",
            extra: ["请在系统设置或菜单栏中打开 Wi-Fi，或检查网线连接。"])
    }
    let (out, _) = shell("ifconfig \(iface) 2>/dev/null | grep -E 'status:'")
    let status = out.components(separatedBy: .whitespacesAndNewlines).last ?? ""
    if status == "inactive" {
        return CheckResult(name: "网卡状态", status: .error,
            detail: "网卡 \(iface) 当前未连接（inactive）",
            issue: "not_connected",
            extra: ["若是 Wi-Fi，请确认已连接到热点；若是有线，请检查网线是否插好。"])
    }
    let (powerOut, powerCode) = shell("networksetup -getairportpower \(iface) 2>/dev/null")
    if powerCode == 0, powerOut.contains("Off") {
        return CheckResult(name: "网卡状态", status: .error,
            detail: "Wi-Fi 网卡 \(iface) 当前已关闭",
            issue: "hardware_disabled",
            extra: ["请在系统设置 → Wi-Fi 中打开无线局域网，或点击菜单栏 Wi-Fi 图标开启。"])
    }
    return CheckResult(name: "网卡状态", status: .ok,
        detail: "网卡 \(iface) 已启用并已连接",
        issue: nil, extra: [])
}

func dhcpCheck() -> CheckResult {
    let iface = physicalInterfaceWithIP() ?? primaryInterface()
    guard !iface.isEmpty else {
        return CheckResult(name: "DHCP 服务", status: .warning,
            detail: "无法识别当前物理网卡，无法检测 DHCP",
            issue: nil, extra: [])
    }
    let (pkt, code) = shell("ipconfig getpacket \(iface) 2>/dev/null")
    if code == 0, pkt.contains("yiaddr:") {
        var ip = ""
        for line in pkt.components(separatedBy: "\n") {
            if line.hasPrefix("yiaddr:") {
                ip = line.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
            }
        }
        let ipStr = ip.isEmpty ? "" : "（\(ip)）"
        return CheckResult(name: "DHCP 服务", status: .ok,
            detail: "已通过 DHCP 获取到 IP 地址\(ipStr)",
            issue: nil, extra: [])
    }
    let (ipOut, _) = shell("ipconfig getifaddr \(iface) 2>/dev/null")
    let ip = ipOut.trimmingCharacters(in: .whitespaces)
    if !ip.isEmpty {
        return CheckResult(name: "DHCP 服务", status: .ok,
            detail: "当前使用静态 IP \(ip)，未通过 DHCP 获取",
            issue: nil, extra: [])
    }
    return CheckResult(name: "DHCP 服务", status: .error,
        detail: "网卡 \(iface) 未通过 DHCP 获取到 IP 地址",
        issue: "dhcp_fail",
        extra: ["可能是路由器未开启 DHCP、网线未插好，或 Wi-Fi 未正确关联。"])
}

func proxyEnvCheck() -> CheckResult {
    let env = ProcessInfo.processInfo.environment
    let keys = ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "ALL_PROXY", "all_proxy", "NO_PROXY", "no_proxy"]
    var found: [(String, String)] = []
    for k in keys {
        if let v = env[k], !v.isEmpty { found.append((k, v)) }
    }
    if found.isEmpty {
        return CheckResult(name: "代理环境变量", status: .ok,
            detail: "未设置 HTTP_PROXY / HTTPS_PROXY 等代理环境变量",
            issue: nil, extra: [])
    }
    let list = found.map { "\($0.0)=\($0.1)" }.joined(separator: "、")
    return CheckResult(name: "代理环境变量", status: .warning,
        detail: "检测到环境变量中设置了代理：\(list)",
        issue: nil,
        extra: ["这些变量通常只影响终端/命令行工具，不会直接影响 GUI App。",
                "若命令行工具（curl、git 等）联网异常，可检查 ~/.zshrc、~/.bash_profile、/etc/profile。"])
}

func hostsCheck() -> CheckResult {
    let analysis = analyzeHosts()
    if analysis.suspicious == 0 {
        return CheckResult(name: "hosts 文件", status: .ok, detail: "无异常劫持条目", issue: nil, extra: [])
    }
    let topSource = analysis.sources.first?.name ?? "未知软件"
    let detail = "发现 \(analysis.suspicious) 条可疑重定向，疑似【\(topSource)】"
    return CheckResult(name: "hosts 文件", status: .warning, detail: detail,
                       issue: "hosts_suspicious", extra: analysis.details)
}

func packetLossCheck() -> CheckResult {
    // -c 3 -W 1：最多 3 个包、每包最多等 1 秒，最长 3 秒左右必返回，避免"卡住"感
    let (out, code) = shell("ping -c 3 -W 1 -q 223.5.5.5 2>/dev/null | tail -2")
    if code != 0 {
        return CheckResult(name: "网络丢包", status: .warning, detail: "无法对公网做丢包测试（可能无外网）", issue: nil, extra: [])
    }
    if let loss = parseLoss(out) {
        if loss >= 100 {
            return CheckResult(name: "网络丢包", status: .error, detail: "丢包率 100%，链路完全不通", issue: "packet_loss", extra: [])
        }
        if loss > 0 {
            return CheckResult(name: "网络丢包", status: .warning,
                               detail: "存在丢包 \(String(format: "%.1f", loss))%，网络可能不稳定", issue: nil, extra: [])
        }
        return CheckResult(name: "网络丢包", status: .ok, detail: "无丢包，链路稳定", issue: nil, extra: [])
    }
    return CheckResult(name: "网络丢包", status: .ok, detail: "无丢包", issue: nil, extra: [])
}

// MARK: - 汇总

func runAllChecks() -> [CheckResult] {
    let svc = primaryService()
    let ssid = currentSSID()
    return [
        networkHardwareCheck(),
        interfaceCheck(),
        dhcpCheck(),
        proxyCheck(service: svc, ssid: ssid),
        proxyEnvCheck(),
        gatewayCheck(),
        dnsCheck(),
        internetCheck(service: svc, ssid: ssid),
        hostsCheck(),
        packetLossCheck()
    ]
}

// MARK: - 修复脚本生成

func buildRepairScript(_ results: [CheckResult], service: String) -> String {
    var lines: [String] = []
    var actions = 0   // 真正会改变系统配置的命令数（提示类 echo 不计）
    let has = { (code: String) -> Bool in results.contains { $0.issue == code } }
    // 修复动作（DHCP/Wi-Fi 电源循环）要针对有 IP 的物理网卡，而不是隧道
    let iface = physicalInterfaceWithIP() ?? primaryInterface()

    if has("proxy_dead") || has("proxy_no_out") {
        lines.append("echo '[修复] 关闭当前 WiFi 的失效/异常代理，回退直连'")
        lines.append("networksetup -setwebproxystate \"\(service)\" off"); actions += 1
        lines.append("networksetup -setsecurewebproxystate \"\(service)\" off"); actions += 1
        lines.append("networksetup -setsocksfirewallproxystate \"\(service)\" off"); actions += 1
    }
    if has("hardware_disabled") || has("not_connected") {
        lines.append("echo '[提示] 网卡被关闭或未连接，请手动打开 Wi-Fi 或插上网线后重试'")
    }
    if has("dhcp_fail") {
        lines.append("echo '[修复] 尝试重新获取 DHCP 地址'")
        lines.append("ipconfig set \"\(iface)\" DHCP 2>/dev/null"); actions += 1
    }
    if has("dns_fail") {
        lines.append("echo '[修复] 刷新 DNS 缓存'")
        lines.append("dscacheutil -flushcache"); actions += 1
        lines.append("killall -HUP mDNSResponder 2>/dev/null"); actions += 1
        lines.append("echo '[修复] 重置 DNS 为自动获取'")
        lines.append("networksetup -setdnsservers \"\(service)\" Empty"); actions += 1
    }
    if has("no_ip") || has("no_gateway") || has("gateway_unreachable") || has("dns_fail") {
        lines.append("echo '[修复] 重新获取 DHCP 地址'")
        lines.append("ipconfig set \"\(iface)\" DHCP 2>/dev/null"); actions += 1
        if service == "Wi-Fi" {
            lines.append("echo '[修复] 重置 Wi-Fi（关闭后重新开启）'")
            lines.append("networksetup -setairportpower \"\(iface)\" off 2>/dev/null"); actions += 1
            lines.append("sleep 2")
            lines.append("networksetup -setairportpower \"\(iface)\" on 2>/dev/null"); actions += 1
            lines.append("sleep 3")
            lines.append("ipconfig set \"\(iface)\" DHCP 2>/dev/null"); actions += 1
        }
    }
    if has("hosts_suspicious") {
        lines.append("echo '[修复] 备份并注释可疑 hosts 条目'")
        lines.append("cp /etc/hosts /etc/hosts.bak.$(date +%s)"); actions += 1
        // 注意：仅对 127.0.0.1/0.0.0.0 屏蔽行做注释，其余行原样保留（避免重复写入）
        lines.append("awk '($1==\"127.0.0.1\"||$1==\"0.0.0.0\"){h=$2; if(h!=\"localhost\"&&h!=\"broadcasthost\"&&index(h,\"ip6\")==0){print \"# netfix-removed \" $0} else {print}}' /etc/hosts > /etc/hosts.tmp"); actions += 1
        lines.append("mv /etc/hosts.tmp /etc/hosts"); actions += 1
    }
    // 没有任何真实修复动作（例如仅“网卡未连接”提示类）时返回空，避免弹出无意义的密码框
    guard actions > 0 else { return "" }
    var full = ["#!/bin/bash", "# NetFix 自动修复脚本（由 NetFix App 生成，需管理员权限）"]
    full.append(contentsOf: lines)
    return full.joined(separator: "\n")
}

/// 以管理员权限执行修复脚本（通过 osascript 弹出系统密码框）
func runPrivileged(script: String) -> (output: String, code: Int) {
    let tmp = "/tmp/netfix_repair_\(Int(Date().timeIntervalSince1970)).sh"
    do {
        try script.write(to: URL(fileURLWithPath: tmp), atomically: true, encoding: .utf8)
    } catch {
        return ("写入临时修复脚本失败：\(error)", 1)
    }
    let apple = "do shell script \"bash \\\"\(tmp)\\\"\" with administrator privileges"
    let (out, code) = shell("osascript -e '\(apple)'")
    return (out, code)
}


/// 返回完整的 SSID / 硬件端口诊断信息，供日志打印
func ssidFullDiagnostics() -> String {
    let wifiDevs = wifiDeviceNames()
    let dynamicIfaces = (0..<20).map { "en\($0)" }
    var candidates = Array(Set(wifiDevs + [primaryInterface()] + dynamicIfaces)).sorted()
    candidates.sort { a, b in
        let aIsWifi = wifiDevs.contains(a)
        let bIsWifi = wifiDevs.contains(b)
        if aIsWifi && !bIsWifi { return true }
        if !aIsWifi && bIsWifi { return false }
        return a < b
    }
    var lines: [String] = []
    lines.append("=== 硬件端口信息 ===")
    let (hw, _) = shell("networksetup -listallhardwareports", timeout: 5)
    lines.append(hw.trimmingCharacters(in: .whitespacesAndNewlines))
    lines.append("=== 识别到的 Wi-Fi 设备: \(wifiDevs.joined(separator: ", ")) ===")
    lines.append("=== 候选接口 SSID 探测结果 ===")
    for iface in candidates {
        let (out, _) = shell("networksetup -getairportnetwork \(iface) 2>/dev/null", timeout: 5)
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " | ")
        lines.append("[\(iface)] \(trimmed)")
    }
    return lines.joined(separator: "\n")
}
