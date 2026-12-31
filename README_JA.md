<p align="center"><a href="https://fafa888.uk/"><img src="docs/images/lilashift-mark.webp" width="80" alt="LilaShift"></a></p>

<h1 align="center">LilaShift · 紫序</h1>

<p align="center"><strong>iPhone と iPad のためのオープンソースツール集</strong></p>

<p align="center">
  <a href="https://fafa888.uk/downloads/"><strong>IPA</strong></a> · <a href="https://fafa888.uk/help/">インストール</a> · <a href="https://fafa888.uk/compatibility/">対応機種</a> · <a href="https://github.com/fafa888uk/LilaShift-3.0/releases/latest">リリース</a>
</p>

<p align="center"><a href="README.md">简体中文</a> / <a href="README_EN.md">English</a> / 日本語</p>

写真から壁紙を作ったり、インストール前に IPA の署名を調べたりできます。Wi-Fi にはつながっているのにページが開かないときは、接続のどの段階で時間がかかっているかを確認できます。

<p align="center">
  <img src="docs/images/lilashift-home.webp" width="26%" alt="ホーム：端末とストレージ、接続状況">　<img src="docs/images/lilashift-network.webp" width="26%" alt="ネットワーク：接続状況">　<img src="docs/images/lilashift-backup.webp" width="26%" alt="マイページ：設定のバックアップと復元">
</p>
<p align="center"><sub>iPhone Air · 5.8.0 (58000047) / <a href="https://fafa888.uk/experience/">実機動画</a></sub></p>

## パッケージの選び方

紫序の IPA は利用者が署名してインストールできます。まず [リリースノート](https://github.com/fafa888uk/LilaShift-3.0/releases/latest) で、ビルド番号、配布中のパッケージ、実機での確認状況をご覧ください。Full と Free が同時に配布されるとは限りません。

- **Free**：個人の Apple Account で署名する場合はこちら。共有拡張機能を含み、内蔵 VPN トンネルは含みません。
- **Full**：内蔵 VPN トンネルを使う場合はこちら。アプリ本体とネットワーク拡張機能の両方に対応し、`packet-tunnel` の権限を持つ署名が必要です。

署名する前に、ダウンロードしたファイルの SHA-256 をリリースページの配布ファイルに表示された値と照合してください。[ダウンロード](https://fafa888.uk/downloads/) と [インストールガイド](https://fafa888.uk/help/) は中国語です。

**5.8 系の対応環境**：インストールには iOS / iPadOS 26.0 以降が必要です。システム設定の主要なプリセットは主に 27.0〜27.2.1 を対象としています。27.3 正式版では MobileGestalt の主要設定に新たな変更を書き込めません。機能によってはハードウェアやアカウント、通信事業者側の対応も必要です。

## 主な使い方

| 目的 | ガイド（中国語） |
| :-- | :-- |
| 壁紙を作成し、アプリの起動画面やホーム画面をカスタマイズする | [壁紙](https://fafa888.uk/features/53/) · [起動画面](https://fafa888.uk/features/51/) · [アイコン](https://fafa888.uk/features/107/) |
| アプリを実行せずに IPA の情報や拡張機能を確認する | [IPA 検査](https://fafa888.uk/features/85/) · [署名](https://fafa888.uk/features/122/) |
| DNS や IPv6 の状態、接続の各段階にかかる時間を調べる | [ネットワーク環境](https://fafa888.uk/features/75/) · [接続確認](https://fafa888.uk/features/78/) |
| 端末情報を確認し、変更した設定を選んで復元する | [端末診断](https://fafa888.uk/features/73/) · [バックアップ](https://fafa888.uk/features/86/) · [復元](https://fafa888.uk/features/87/) |

システム設定を変更する前に、iCloud またはコンピュータで端末全体をバックアップしてください。紫序のバックアップは一部の設定だけが対象です。

[機能一覧](https://fafa888.uk/guide/) · [お問い合わせ](COMMUNITY.md) · [お知らせ](https://t.me/LilaShiftUpdates)

## 開発者向け

`LilaShift-3.0` はリポジトリ名です。`main` の [Xcode プロジェクト](LilaShift.xcodeproj/project.pbxproj) と配布中の IPA はバージョンが異なる場合があります。問題を報告するときはビルド番号を、自分でビルドした場合はコミット ID を添えてください。

[紫序 Xcode ワークスペース](LilaShift.xcworkspace/) · [UI スタイル](LilaShift/LilaShiftUnifiedStyles.swift) · [アプリ](LilaShift/) · [Network Hub](NetworkHubCore/) · [ビルド](.github/workflows/build.yml) · [テスト](.github/workflows/run-swift-tests.yml) · [変更履歴](CHANGELOG.md) · [コントリビューション](CONTRIBUTING.md) · [セキュリティ](SECURITY.md)

<details>
<summary>出典、変更点、謝辞</summary>

ベースプロジェクト： [huamidev / GestaltX](https://github.com/huami1314/GestaltX) v1.0.7 (`dfd4a7e`) + PR #126 (`c60519c`)。拡張版のメンテナーは `@steam8871` です。

初期版では Erosion-CN を参考に地域別プリセット、変更前のチェック、バックアップを追加しました。その後、端末情報、互換性の確認、変更履歴、診断、壁紙作成、ネットワーク機能を拡充しました。4.1.0 では上流の App Audio Library（v1.1.1）とロック画面テキスト機能（v1.0.6）を取り込みました。変更後のソースを本リポジトリに収録しています。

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

[Third-party notices](THIRD_PARTY_NOTICES.md) · [Network Hub source](docs/CORRESPONDING-SOURCE.md) · [W4 notices](W4NOTICES.md)

</details>

## 免責事項

これは非公式の変更ビルドであり、Apple や上流の作成者とは関係なく、支持されているものでもありません。セキュリティ研究および教育目的に限ります。自分が所有している、または管理する権限を持つデバイスでのみ使用してください。

変更を加える前にデータをバックアップしてください。MobileGestalt を変更すると、システムが不安定になったり、デバイスの復元が必要になったりする場合があります。機能フラグは機能を保証するものではありません。適用した変更とその結果生じるリスクについては、ご自身の責任となります。

## ライセンス

[GNU GPL v3](LICENSE) · Copyright © 2026 huamidev. China Unlock の機能強化は `@steam8871` がメンテナンスしています。
