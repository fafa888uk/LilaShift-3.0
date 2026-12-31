# LilaShift OTA · 自动化发布教程

本文说明从源码到正式 Release 再到 OTA 接口更新的完整发布流程，与仓库的构建工作流、OTA 清单结构和当前草案状态一致。

## Aurora 5.5.0

Aurora 的正式构建、XCTest 和截图使用 Codemagic 的个人免费 M2 工作流 lilashift-ios。签名候选同时包含分享扩展与 Packet Tunnel。核对签名报告和原 5.4 安装包的 Team ID、应用标识、应用组和 Keychain 组后，再在真机覆盖安装验收。

1. 核对公开 Release 与最新 Aurora 清单后，使用未发布的 Build 编号。构建前由 scripts/check-aurora-ota-identity.py 检查仓库中的 Aurora 历史和通道记录。
2. 将唯一的已验签 IPA 上传为 Aurora Beta 附件。重新下载，核对 SHA-256、文件大小和签名，再签署 ota/aurora/channels/beta.json。Schema 2 的签名覆盖 com.fafa.lilashift.aurora、通道、Build 和安装包摘要。
3. 在 ota/aurora/history/releases.json 追加这份产物的记录。正式发布若沿用同一 Build，使用 Aurora 身份检查脚本的 --ipa 参数核对待发布文件与已发布记录的 SHA-256 和大小。正式候选采用相同的 IPA 字节。
4. Aurora Beta 验收通过后再发布 Aurora Stable。旧应用从 ota/channels/stable.json 获取更新，原稳定版用户继续使用其现有通道。

在 Codemagic 的 macOS 环境重新获取候选 IPA 后，可复用签名检查脚本核对下载文件和本机签名后的 5.4 基线。以下参数分别取自已保存的构建清单、预期 Team ID 和签名基线。签名身份比较通过后，再在真机进行覆盖安装。

~~~bash
python3 scripts/verify-network-hub-signing.py "$DOWNLOADED_IPA" \
  --aurora --product-isolation --version 5.5.0 --build "$CONFIRMED_BUILD" \
  --team "$EXPECTED_TEAM" --sha256 "$RECORDED_IPA_SHA256" \
  --upgrade-from "$SIGNED_AURORA_54_IPA" --report signing-report.json
~~~

以下章节记录旧分发通道的发布流程。

## 1. 发布流水线总览

```text
源码提交 → 自动测试 → 编译 → IPA 打包 → 安全检查 → SHA256 生成
→ 发布清单签名（Ed25519）→ GitHub Release → OTA 接口更新（Pages）→ 客户端检测更新
```

任何一步失败都禁止继续发布：测试失败、构建失败、签名验证失败时，正式通道清单不得切换。

现有可复用工作流：`build.yml`（构建 IPA）、`run-swift-tests.yml`（Swift 测试）、`swiftlint.yml`（代码规范）、`check-licenses.yml`（许可证与仓库一致性测试，含本地化目录生成校验）。OTA 发布工作流 `ota-release.yml` 与管理工具 `ota-admin.yml`、Pages 部署 `ota-pages.yml` 的草案已备好，但受 GitHub App 权限限制，`.github/workflows/` 下的新文件必须由账号所有者用自己的 GitHub 登录在网页端推送（或为应用补授 Workflows 权限）后才能生效。在推送完成前，不要把草案当作已上线的自动化流程。

## 2. 发布前检查清单

- [ ] 版本号已递增且未被占用：以最新正式版为基础。当前最新正式版为 5.1.2；5.1.3 的性能修复代码已并入本线（见 CHANGELOG）；5.2.0 编号保留给 Network Hub 测试线，不要占用。
- [ ] `Configuration/App-Info.plist` 与工程中的版本号、Build 号一致（仓库一致性测试会校验版本在工程、CHANGELOG 与 README 间的一致性；发布升版时需同步修改这几处）。
- [ ] CHANGELOG.md 与 CHANGELOG_ZH-CN.md 已写入本版条目（中英文更新日志）。
- [ ] 全部自动化测试通过，包括新增的 OTA 测试与既有功能回归；本地化一致性测试要求新增界面文案键齐全（见第 6 节）。
- [ ] 已知问题如实写进 Release 文案，未真机验证的功能不得写成已验证。

## 3. 构建与打包

1. 触发构建（`build.yml` 或发布工作流），使用免费的 GitHub 标准 Runner，不使用付费 Runner。
2. 构建产物为未签名的自签用 IPA（Bundle ID `com.huami.gestultx`，最低 iOS 26.0），用户侧通过合法签名工具安装（见 OTA-INSTALL.md）。
3. 对 IPA 计算 SHA256 并生成校验文件：

   ```bash
   sha256sum LilaShift_<版本>.ipa > LilaShift_<版本>.ipa.sha256
   ```

## 4. 清单签名与通道更新

1. 把版本号、Build、发布日期、下载地址（GitHub Release 附件地址）、真实 `fileSize` 与 `sha256`、双语更新日志、灰度百分比写入目标通道清单 `ota/channels/<channel>.json`。
2. 使用保存在 GitHub Secret 的 `OTA_SIGNING_PRIVATE_KEY` 对总清单与通道清单做 Ed25519 签名，签名写入清单的 `signature` 字段与 `ota/manifest.sig`。私钥绝不进仓库；客户端内置公钥（keyID `ota-2026-01`）验签，验签失败的清单会被客户端拒绝。
3. 递增所有被修改清单的 `sequence`（防旧清单重放），资源有变化时同步更新 `ota/resources/index.json` 的哈希与序号。
4. 把通道清单 `status` 从 `draft-unpublished` 改为已发布状态。草案状态的清单即使被客户端拉到也会被拒绝，这是预期行为。
5. 通道策略：Stable 面向所有用户；Beta 与 Nightly 更新更频繁、风险更高，只建议愿意承担风险的用户切换。三个通道独立构建、独立清单，不要互相覆盖。

## 5. 创建 Release 与更新 OTA 接口

1. 创建 GitHub Release（正式版去掉 Pre-release 标记前必须确认第 2 节清单全部完成），上传 IPA 与 `.sha256` 校验文件，Release 文案包含中英文更新日志、已知问题与待真机验证事项。
2. 合并 OTA 数据变更到 main，Pages 部署后逐个验证接口可访问：`ota/manifest.json`、三个通道清单、资源索引、公告、功能开关、历史与撤回列表，并实际下载一次 IPA 核对 SHA256。
3. 在 App 内用旧版本做一次真实检查更新演练（真机或模拟器），确认能识别新版本、验签通过、下载后哈希一致。

## 6. 本地化与一致性测试（容易踩坑）

仓库的 `check-licenses.yml` 会运行仓库一致性测试（`tests/*Tests.py`），其中本地化测试要求：

- Swift 代码里通过 `L("…")`、`text("…")` 等直接使用的每个文案键都必须存在于 `LilaShift/Localizable.xcstrings`；
- 目录由 `scripts/generate_localization.py` 生成：新键要先加进该脚本的 TRANSLATIONS 表（中文键用三段格式 `键<TAB>简体值<TAB>英文值`）和 `localization/*.json` 的 8 个语言文件，再运行生成脚本，不要手改 xcstrings；
- 每个键必须齐全全部 10 种语言（en、zh-Hans、zh-Hant-TW、zh-Hant-HK、es、fa、ja、ko、ru、vi）且状态为 translated。

本地验证命令：

```bash
python3 -X utf8 scripts/generate_localization.py
python3 -X utf8 -m unittest discover -s tests -p '*Tests.py'
python3 scripts/check-licenses.py
```

## 7. 灰度、暂停与撤回

- 灰度：通过 `ota-admin.yml` 的 `set-rollout` 调整目标版本的 `rolloutPercentage`（见 OTA-ADMIN.md 第 4.7 节），从小比例开始，观察无异常再放大到 100。
- 暂停：`pause-channel` 暂停某版本分发。
- 撤回：发现严重问题时立即 `revoke-version` 撤回，客户端会向已安装该版本的用户显示撤回警告；随后发布修复版本并在 Release 文案中说明。
- 历史正式版本与 Release 附件保留，不删除，以便回滚与审计。

## 8. 发布后记录

- 把本次发布写入 `ota/history/releases.json`（版本、Build、通道、日期、大小、SHA256、下载地址）。
- 在 CHANGELOG 中把「未发布」条目改为正式条目并标注日期。
- 未完成的真机验收项继续留在待办中，不得在后续文档中改写为已验证。
