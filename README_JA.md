<p align="center"><img src="GestaltX/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="LilaShift" width="96"></p>

# LilaShift · 紫序

[English](README.md) · [简体中文](README_ZH-CN.md) · [日本語](README_JA.md)

**iPhone / iPad 向けのオープンソース総合ツール：デバイス診断、カスタマイズ、ネットワーク検査、IPA 静的解析、設定バックアップ。**

| チャネル | バージョン | ダウンロード |
| --- | --- | --- |
| 最新正式リリース | **5.1.2** · `51000003` | [IPA](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa) · [リリースノート](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2) |

**7 グループ · 45 ページ · 91 カタログ項目。** 対象リリースの CI 4 件成功、テスト 1,183 件成功、失敗・スキップ 0 件。2026-12-01、ユーザーが実機インストール、eSIM 有効化、Apple Intelligence の動作、テスト対象設定の復元、DVT ペアリングの成功を確認しました。スクロールの引っかかりの報告があり、位置の実移動・再接続・幅広い機種の互換性は未検証です。

[機能・利用ガイド（中国語）](docs/GUIDE_5_1_2_ZH-CN.md) · [Telegram 更新通知](https://t.me/LilaShiftUpdates)

[互換性](docs/COMPATIBILITY_ZH-CN.md) · [ユーザーガイド](docs/USER_GUIDE_ZH-CN.md) · [バックアップと復元](docs/BACKUP_RESTORE_ZH-CN.md) · [問題を報告](https://github.com/fafa888uk/LilaShift-3.0/issues/new/choose) · [GPLv3](LICENSE)

GestaltX をベースにしています。リポジトリ名 `LilaShift-3.0` はアプリのバージョンではありません。

[![Version](https://img.shields.io/badge/version-5.1.2-purple)](https://github.com/fafa888uk/LilaShift-3.0/releases) [![Build](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/build.yml) [![Swift Tests](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/run-swift-tests.yml) [![Licenses](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/check-licenses.yml) [![SwiftLint](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml/badge.svg?branch=main)](https://github.com/fafa888uk/LilaShift-3.0/actions/workflows/swiftlint.yml)

---

## 機能カテゴリ

| グループ | 項目数 | 主な機能 |
| --- | ---: | --- |
| スマート拡張 | 14 | Apple Intelligence、eSIM、端末能力 |
| 位置情報と端末 | 3 | DVT 開発テスト、ペアリング案内、端末識別 |
| システム管理 | 22 | 能力設定、プリセット、変更履歴 |
| カスタマイズ | 27 | 壁紙作成、切り抜き、外観、テーマプレビュー |
| 診断・監視 | 19 | ネットワーク、QUIC/TLS、ログ、アプリのリソース |
| データとセキュリティ | 6 | IPA 静的解析、バックアップ、ファイルと plist |
| 情報とヘルプ | 別途 7 入口 | 互換性、ライセンス、更新通知。アプリ内のチュートリアルと FAQ は未実装 |

## はじめに

1. [IPA を取得](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa)し、[SHA-256](https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.1.2/LilaShift_5.1.2.ipa.sha256) を確認してください。
2. 最低 iOS/iPadOS 26.0、arm64。ad-hoc 署名であり App Store 配布ではありません。適切な署名または対応コンテナが必要です。端末の MobileGestalt アクセスは iOS 27.x の具体的なビルドに依存します。
3. 起動後は端末情報と互換性を確認し、設定変更前にバックアップしてください。未対応の設定は変更しないでください。
4. [91 項目の詳細マニュアル（中国語）](docs/FEATURES_ZH-CN.md) · [インストール](docs/INSTALL_ZH-CN.md) · [FAQ](docs/FAQ_ZH-CN.md)。

## 5.1.2 正式リリース

Build 51000003 · 10,365,119 bytes · [リリース](https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.1.2)。Reloc/MFi は廃止。DVT ペアリングはユーザー実機報告で成功。地図上の実移動と再接続は未確認、スクロールの引っかかりは既知の問題です。Wallet とパスコードテーマはプレビュー・書き出しのみ。壁紙は主に静止画像、リソースグラフは本アプリのみを対象にします。

SHA-256: `d73a0e53b60db79c3a50d1b347df9df86dbaaded4b6d45bd39b367ccaf285c1f`

[検証記録](docs/RELEASE_5_1_2.md) · [変更履歴](CHANGELOG.md) · [Telegram](https://t.me/LilaShiftUpdates)

## 検証済みの内容と未検証の内容

| 項目 | 検証状況 |
|---|---|
| ソースが CI でビルドできること（`Build LilaShift IPA`） | ✅ **成功** — [Build #600](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165658) |
| Swift ユニットテスト（`Run Swift Tests`） | ✅ **成功** — [Tests #616](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165683) · 1,183 / 0 / 0 |
| ライセンス / 帰属チェック（`Check Licenses`） | ✅ **成功** — [Licenses #397](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165654) |
| コード規約（`SwiftLint`） | ✅ **成功** — [SwiftLint #335](https://github.com/fafa888uk/LilaShift-3.0/actions/runs/46650165408) · 警告 4 件 |
| 実機利用 | ✅ **成功（ユーザー実機確認）** — テスト対象の機器・設定に限ります。 |
| DVT ペアリング | ユーザー報告では成功。位置移動・再接続は未検証。 |
| スクロール | 引っかかりの報告あり。改善予定。 |
| アンロック後の eSIM 有効化 | ✅ **成功（ユーザー実機確認）** — テスト対象の機器・設定に限ります。 |
| Apple Intelligence が実際に表示 / 動作すること | ✅ **成功（ユーザー実機確認）** — テスト対象の機器・設定に限ります。 |
| 復元でデバイスが完全に以前の状態に戻ること | ✅ **成功（ユーザー実機確認）** — テスト対象の機器・設定に限ります。 |

MobileGestalt のフラグを変更することと、その機能が実際に動作することは**同じではありません**。フラグが「オン」と表示されていても、ハードウェア、OS バージョン、Apple のサービスが「不可」と言う場合があります。この README は、すべてのデバイスですべてをアンロックできると主張するものではありません。


## 自分でビルドする

- **Build LilaShift IPA**（`.github/workflows/build.yml`）は設定されたブランチ、PR、タグ、Release、手動トリガーに応じて選択したソースをビルドします。標準 `xcode-27` ランナーを使用し、IPA、SHA-256 ファイル、ビルド manifest を `LilaShift-<version>-<run_id>-<run_attempt>` にアップロードします。通常のビルドはリポジトリの読み取り専用権限で動作し、リリース添付ファイルを作成・上書きしません。
- **Run Swift Tests**（`.github/workflows/run-swift-tests.yml`）は `xcode-27` の iOS シミュレータで XCTest を実行します。スナップショット成果物の保存期間は 7 日です。
- **SwiftLint**（`.github/workflows/swiftlint.yml`）は `xcode-27` を使用し、固定バージョン 0.65.1 のチェックサムを検証します。既存の検査ルールは維持します。
- **Check Licenses**（`.github/workflows/check-licenses.yml`）は標準 `ubuntu-latest` ランナーで `scripts/check-licenses.py` を実行します。
- **Prepare Draft Release**（`.github/workflows/prepare-release.yml`、手動のみ）は選択したブランチをビルドし、実際にチェックアウトしたコミットを対象に**ドラフト** Release を作成します。既存のバージョンタグやリリースは上書きせず、自動公開もしません。

構成には[公開リポジトリで無料の GitHub 標準ランナー](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job)を使用し、有料ランナーへのフォールバックは設定していません。ビルド manifest はソースとツールチェーンを確認するもので、実機での動作検証を証明するものではありません。

## 対応言語

GestaltX は iOS の言語設定に従い、英語をデフォルトおよびフォールバックとして使用します。ペルシア語では右から左へのレイアウトにも対応しています。

| 言語 | ロケール |
|---|---|
| English | `en` |
| 简体中文 — 簡体字中国語 | `zh-Hans` |
| 繁體中文（台灣）— 繁体字中国語 (台湾) | `zh-Hant-TW` |
| 繁體中文（香港）— 繁体字中国語 (香港) | `zh-Hant-HK` |
| Tiếng Việt — ベトナム語 | `vi` |
| Русский — ロシア語 | `ru` |
| فارسی — ペルシア語 | `fa` |
| 한국어 — 韓国語 | `ko` |
| Español — スペイン語 | `es` |
| 日本語 | `ja` |

## オープンソースとライセンス

このプロジェクトは **GNU General Public License v3.0** の下で配布されています — [LICENSE](LICENSE)（上流 v1.0.7 とバイト単位で同一）を参照してください。

- 上流プロジェクト：[huamidev/GestaltX](https://github.com/huami1314/GestaltX)（`v1.0.7`、コミット `dfd4a7e`、PR #126、コミット `c60519c` を含む）
- 強化版メンテナー：`@steam8871`
- このビルドでの変更点：China Unlock プリセット（10 項目。ネイティブ Apple Intelligence モデルでは 3 項目）とその安全チェック、ライトラベンダーの Liquid Glass デザイン、一行の目的説明、作成者バッジと進捗カード、アプリ内のソースリポジトリリンク、オープンソースコンプライアンスセクション、Erosion-CN に着想を得た強化（書き込みパス、動的レイアウト解決、差分プレビュー、デュアルボールトバックアップ、地域モード、AI チェックアップ）、LilaShift へのリブランド、猫のアプリアイコン。
- LilaShift 3.0 での追加：軽量ダッシュボード、58 項目の機能カタログ、統一された互換性モデル、履歴 / 復元ビュー、診断キャッシュ、オープンソースコントリビューターセンター（About ページ）と `docs/OPEN_SOURCE_REFERENCES.md` のプロジェクト別ソース記録。さらに：Face ID 復旧（検証済みの同一デバイスバックアップから 4 つのハードウェア識別フィールドのみを復元。上流 GestaltX #128/#146 を iPhone 16/17/Air に拡張）、MobileGestalt キャッシュのクリアと再構築（Erosion-CN の仕組みを再実装。バックアップを先に取得）、ワンタップフローでのワンクリック AI ベースライン修正（Personal Translator スロット #266 = 1、Audio Intelligence スロット #178 = 0、存在しない AI キーの補完）。
- LilaShift 4.1.0 での追加：App Audio Library フェーズ 1（上流 GestaltX v1.1.1 から 1:1 で移植）、ロック画面テキストのカタログ統合とバージョンセンチネルゲート（上流 v1.0.6 から 1:1 で移植）、この日本語 README。
- 対応する完全なソースはこのリポジトリにあります（フルソースで、パッチの手順はありません）。

## クレジット

- **huamidev** — GestaltX
- [forcequitOS / Taj C — worse_query](https://github.com/forcequitOS/worse_query)
- [neonmodder123](https://github.com/neonmodder123)
- [skadz108](https://github.com/skadz108)
- [rooootdev — NeoSpring](https://github.com/rooootdev/neospring)（ライセンスの明記なし。リスプリングの使用は中止され、2026-11-14 に削除されました — `docs/OPEN_SOURCE_REFERENCES.md` を参照）
- [Nouvborne — Ketamine](https://github.com/Nouvborne/Ketamine)
- [huamidev — LCSign](https://sign.lc)
- [Kianuni — Erosion-CN](https://github.com/Kianuni/Erosion-CN)
- [lunginspector / jailbreak.party — Erosion](https://github.com/jailbreakdotparty/Erosion)
- [sasobhabha — Gester](https://github.com/sasobhabha/Gester)
- [Thomas Zoechling — ZIPFoundation](https://github.com/weichsel/ZIPFoundation)
- [GitHub Inc. — Primer Octicons](https://github.com/primer/octicons)
- [PoomSmart — MGKeys](https://github.com/PoomSmart/MGKeys)
- [leminlimez — Nugget](https://github.com/leminlimez/Nugget)（AGPL-3.0、参照のみ — コードの移植はありません）
- [rooootdev — mond](https://github.com/rooootdev/mond)（AGPL-3.0、参照のみ — コードの移植はありません）
- [frs0n — GestaltEdit](https://github.com/frs0n/GestaltEdit)
- [Point-Free — SnapshotTesting](https://github.com/pointfreeco/swift-snapshot-testing)（テストツール。アプリには同梱されません）
- [Realm — SwiftLint](https://github.com/realm/SwiftLint)（ビルドツール。アプリには同梱されません）

プロジェクト別の完全な記録（ライセンス、証拠、関係、ファイル、IPA への同梱）：[docs/OPEN_SOURCE_REFERENCES.md](docs/OPEN_SOURCE_REFERENCES.md)。機能別の出所マップ：[docs/FEATURE_ORIGIN_MATRIX.md](docs/FEATURE_ORIGIN_MATRIX.md)。

## 免責事項

これは非公式の変更ビルドであり、Apple や上流の作成者とは関係なく、支持されているものでもありません。セキュリティ研究および教育目的に限ります。自分が所有している、または管理する権限を持つデバイスでのみ使用してください。

変更を加える前にデータをバックアップしてください。MobileGestalt を変更すると、システムが不安定になったり、デバイスの復元が必要になったりする場合があります。機能フラグは機能を保証するものではありません。適用した変更とその結果生じるリスクについては、ご自身の責任となります。

## ライセンス

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev. China Unlock の機能強化は `@steam8871` がメンテナンスしています。
