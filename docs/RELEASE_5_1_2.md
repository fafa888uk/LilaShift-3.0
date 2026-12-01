# LilaShift 5.1.2 candidate verification

- Marketing version: `5.1.2`; build: `51000003`.
- Candidate source follows the Muse 5.1.2 work. A workflow run only counts when its `head_sha` matches the commit under review.
- The five DashboardV3 images must be reviewed from the recording artifact before being committed. Then rerun ordinary tests, with recording disabled.
- The final `main` revision must pass Swift Tests, Build IPA, Check Licenses and SwiftLint. Do not reuse results from different revisions.
- No public 5.1.2 IPA or Release is implied by this document. Do not replace the published download entry with an unverified link.
- Real-device installation, Bonjour discovery and DVT pairing, map movement, and light, dark and system appearances are unverified. Performance on hardware has not been measured.

## 真机待验证

在 iOS 27.0.1 真机上用有效开发者签名安装后，检查启动、Bonjour 发现、配对与重新连接、地图蓝点、三种主题、滚动、导航，以及网络异常后的恢复。模拟器通过不等同于真机通过。
