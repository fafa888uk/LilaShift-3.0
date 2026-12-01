# 紫序 5.1.2 故障排查

[首页](../README_ZH-CN.md) · [下载](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [完整功能手册](FEATURES_ZH-CN.md) · [安装](INSTALL_ZH-CN.md) · [兼容性](COMPATIBILITY_ZH-CN.md) · [常见问题](FAQ_ZH-CN.md) · [更新频道](https://t.me/LilaShiftUpdates)

| 现象 | 排查顺序 |
| --- | --- |
| 安装失败或闪退 | 核对 SHA-256、iOS 版本、签名、描述文件及存储，查看系统提示 |
| 设备读取失败 | 检查实际系统构建与兼容性，重新读取；禁止在读取失败时写入 |
| eSIM 菜单或激活异常 | 核对硬件、运营商及系统资格；不要变更硬件身份；必要时联系运营商 |
| Apple 智能不可用 | 查看硬件、系统、模型下载、网络及服务资格；保留设备原始能力基线 |
| 配对失败 | 查看开发者授权、本地网络权限及页面错误；检查自有配对文件；勿泄露密钥 |
| 已配对但地图未动 | 区分配对成功与定位生效；只在授权测试环境核对实际位置及恢复 |
| 网络探针失败 | 比较不同合法测试目标、网络权限及握手错误；探针失败不等于无网络 |
| 分享导入失败 | 核对主应用与分享扩展授权的共同 App Group 及文件权限 |
| 备份恢复异常 | 检查备份完整性、设备归属、布局及原始记录；停止反复写入 |
| 滚动卡顿 | 记录具体页面、主题、复现步骤及设备系统，导出脱敏日志；尚未实测修复 |

发生异常先保护自己的数据；必要时使用 Apple 官方支持。反馈见 [Issues](https://github.com/fafa888uk/LilaShift-3.0/issues)，不要上传证书、配对文件、序列号、UDID、IMEI 或私人日志。

[查看原 3.0 历史文档](https://github.com/fafa888uk/LilaShift-3.0/blob/f4a9638f4cb728c62f2be3c017ffd8f3c0435af4/docs/TROUBLESHOOTING_ZH-CN.md)（仅供历史参考，不代表现行版本）。
