import io

path = "main.swift"
with io.open(path, "r", encoding="utf-8") as f:
    s = f.read()

# 1) 修复入口：记录修复前的问题集合
old1 = (
    '    @objc func repair() {\n'
    '        guard !busy else { return }\n'
    '        let svc = primaryService()\n'
    '        let script = buildRepairScript(lastResults, service: svc)\n'
)
new1 = (
    '    @objc func repair() {\n'
    '        guard !busy else { return }\n'
    '        let svc = primaryService()\n'
    '        let preIssues = Set(self.lastResults.compactMap { $0.issue })\n'
    '        let script = buildRepairScript(lastResults, service: svc)\n'
)
assert old1 in s, "old1 not found"
s = s.replace(old1, new1, 1)

# 2) 诊断完成：命中 DNS/代理类故障时追加症状级提示
old2 = (
    '                if let note = internetNote {\n'
    '                    self.appendLine("\u2139\ufe0f \\(note)\uff08\u5c5e\u6b63\u5e38\u72b6\u6001\uff0c\u65e0\u9700\u4fee\u590d\uff09", .systemYellow)\n'
    '                }\n'
    '                self.appendLine("=== \u8bca\u65ad\u5b8c\u6210\uff1a\u53d1\u73b0 \\(errors) \u4e2a\u9519\u8bef\u3001\\(warns) \u4e2a\u8b66\u544a ===", .secondaryLabelColor)\n'
)
new2 = (
    '                if let note = internetNote {\n'
    '                    self.appendLine("\u2139\ufe0f \\(note)\uff08\u5c5e\u6b63\u5e38\u72b6\u6001\uff0c\u65e0\u9700\u4fee\u590d\uff09", .systemYellow)\n'
    '                }\n'
    '                // \u75c7\u72b6\u7ea7\u63d0\u793a\uff1a\u5fae\u4fe1\u80fd\u4e0a\u4f46\u7f51\u9875\u6253\u4e0d\u5f00\uff0c\u5178\u578b DNS/\u4ee3\u7406\u6545\u969c\n'
    '                let symptomHints = results.compactMap { r -> String? in\n'
    '                    switch r.issue {\n'
    '                    case "dns_fail":\n'
    '                        return "\u26a0\ufe0f \u75c7\u72b6\u63d0\u793a\uff1a\u53ef\u4e0a\u5fae\u4fe1\u4f46\u7f51\u9875\u6253\u4e0d\u5f00 \u2014\u2014 \u5178\u578b DNS \u89e3\u6790\u6545\u969c\uff08\u6d4f\u89c8\u5668\u8d70\u7cfb\u7edf DNS\uff0c\u5fae\u4fe1\u7528\u81ea\u5df1\u7684\u7f51\u7edc\u6808\u6240\u4ee5\u8fd8\u80fd\u4e0a\uff09\u3002"\n'
    '                    case "proxy_dead", "proxy_no_out":\n'
    '                        return "\u26a0\ufe0f \u75c7\u72b6\u63d0\u793a\uff1a\u53ef\u4e0a\u5fae\u4fe1\u4f46\u7f51\u9875\u6253\u4e0d\u5f00 \u2014\u2014 \u5178\u578b\u7cfb\u7edf\u4ee3\u7406\u5931\u6548\uff08\u6d4f\u89c8\u5668\u8d70\u7cfb\u7edf\u4ee3\u7406\u6240\u4ee5\u6302\uff0c\u5fae\u4fe1\u7528\u81ea\u5df1\u7684\u7f51\u7edc\u6808\u6240\u4ee5\u8fd8\u80fd\u4e0a\uff09\u3002"\n'
    '                    default:\n'
    '                        return nil\n'
    '                    }\n'
    '                }\n'
    '                for h in symptomHints { self.appendLine(h, .systemOrange) }\n'
    '                self.appendLine("=== \u8bca\u65ad\u5b8c\u6210\uff1a\u53d1\u73b0 \\(errors) \u4e2a\u9519\u8bef\u3001\\(warns) \u4e2a\u8b66\u544a ===", .secondaryLabelColor)\n'
)
assert old2 in s, "old2 not found"
s = s.replace(old2, new2, 1)

# 3) 修复完成：若修的正是这类故障且复检通过，给出确认
old3 = (
    '                self.appendLine(errors == 0 ? "\ud83c\udf89 \u590d\u68c0\u901a\u8fc7\uff0c\u7f51\u7edc\u6545\u969c\u5df2\u4fee\u590d\u3002" : "\u4ecd\u6709 \\(errors) \u4e2a\u9519\u8bef\u672a\u89e3\u51b3\uff0c\u53ef\u91cd\u8bd5\u6216\u624b\u52a8\u5904\u7406\u3002",\n'
    '                                errors == 0 ? .systemGreen : .systemYellow)\n'
    '                self.busy = false\n'
)
new3 = (
    '                self.appendLine(errors == 0 ? "\ud83c\udf89 \u590d\u68c0\u901a\u8fc7\uff0c\u7f51\u7edc\u6545\u969c\u5df2\u4fee\u590d\u3002" : "\u4ecd\u6709 \\(errors) \u4e2a\u9519\u8bef\u672a\u89e3\u51b3\uff0c\u53ef\u91cd\u8bd5\u6216\u624b\u52a8\u5904\u7406\u3002",\n'
    '                                errors == 0 ? .systemGreen : .systemYellow)\n'
    '                // \u82e5\u672c\u6b21\u4fee\u590d\u4e86\u201c\u5fae\u4fe1\u80fd\u4e0a\u7f51\u9875\u6253\u4e0d\u5f00\u201d\u7c7b\u6545\u969c\uff0c\u7ed9\u51fa\u786e\u8ba4\n'
    '                let fixedSymptom = preIssues.contains("dns_fail") || preIssues.contains("proxy_dead") || preIssues.contains("proxy_no_out")\n'
    '                if fixedSymptom && errors == 0 {\n'
    '                    self.appendLine("\u2705 \u5df2\u4e3a\u4f60\u4fee\u590d\u300c\u53ef\u4e0a\u5fae\u4fe1\u4f46\u7f51\u9875\u6253\u4e0d\u5f00\u300d\u7c7b\u6545\u969c\uff08DNS/\u4ee3\u7406\uff09\uff0c\u73b0\u5728\u6d4f\u89c8\u5668\u5e94\u80fd\u6b63\u5e38\u4e0a\u7f51\u3002", .systemGreen)\n'
    '                }\n'
    '                self.busy = false\n'
)
assert old3 in s, "old3 not found"
s = s.replace(old3, new3, 1)

with io.open(path, "w", encoding="utf-8") as f:
    f.write(s)
print("patched OK")
