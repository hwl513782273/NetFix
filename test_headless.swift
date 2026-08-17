// test_headless.swift —— 无界面测试驱动，验证诊断引擎
import Foundation

let results = runAllChecks()
var errs = 0, warns = 0
for r in results {
    let mark = r.status == .ok ? "OK  " : (r.status == .warning ? "WARN" : "ERR ")
    if r.status == .error { errs += 1 } else if r.status == .warning { warns += 1 }
    print("\(mark) \(r.name)：\(r.detail)")
}
print("------------------------------")
print("主网络接口：\(primaryInterface())  服务名：\(primaryService())")
print("问题统计：错误 \(errs)，警告 \(warns)")

if errs + warns > 0 {
    print("------------------------------")
    print("生成的修复脚本预览：")
    print(buildRepairScript(results, service: primaryService()))
}
