# LilaShift 5.1.2 · 发布与验证记录

已公开正式发布（Latest）：[Release](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2) · [IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [完整指南](GUIDE_5_1_2_ZH-CN.md)。

构建 51000003，发布源码 f4a9638f4cb728c62f2be3c017ffd8f3c0435af4，四项 CI 成功，1,183 项测试通过、0 失败、0 跳过。SHA-256: `d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f`。

2026-12-01 用户确认真机安装、eSIM 激活、Apple Intelligence 实际可用、所测试配置恢复及 DVT 真机配对均通过。此前反馈滑动卡顿；地图实际移动、重连、跨机型支持及真实性能数据待验证。上述真机结果为用户报告，GitHub 已将本版本标为 Latest 正式版，不改变原始构建记录与附件。

## 历史候选阶段记录（仅供追溯，以下为发布前状态）

### LilaShift 5.1.2 candidate verification

- Marketing version: `5.1.2`; build: `51000003`.
- Candidate source follows the Muse 5.1.2 work. A workflow run only counts when its `head_sha` matches the commit under review.
- The five DashboardV3 images must be reviewed from the recording artifact before being committed. Then rerun ordinary tests, with recording disabled.
- The final `main` revision must pass Swift Tests, Build IPA, Check Licenses and SwiftLint. Do not reuse results from different revisions.
- No public 5.1.2 IPA or Release is implied by this document. Do not replace the published download entry with an unverified link.
- Real-device installation, Bonjour discovery and DVT pairing, map movement, and light, dark and system appearances are unverified. Performance on hardware has not been measured.

### 历史真机待验证清单

在 iOS 27.0.1 真机上用有效开发者签名安装后，检查启动、Bonjour 发现、配对与重新连接、地图蓝点、三种主题、滚动、导航，以及网络异常后的恢复。模拟器通过不等同于真机通过。


[91 项完整手册](FEATURES_ZH-CN.md) · [安装教程](INSTALL_ZH-CN.md)
