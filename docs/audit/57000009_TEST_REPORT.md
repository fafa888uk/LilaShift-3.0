# 57000009 测试报告

- Python：118 项，117 过；唯一失败 PrepareReleaseTests.test_read_real_project_version，根因 workflow AURORA_BUILD 57000006 滞后，需网页 UI 改 57000009 或读 AuroraCandidate，未降断言。
- Node：20/20 过。
- verify-product-target、check-licenses、check-aurora-ota-identity --project：通过。
- Swift/XCTest/模拟器/Debug/Release/Free/Full 实际打包：本机无 Swift 工具链，未执行，不标 PASS。新增 Swift 回归测试已随代码提交，需 CI 验证。
- 真机：未验收。
