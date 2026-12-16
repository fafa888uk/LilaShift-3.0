# 57000009 剩余问题

1. workflow AURORA_BUILD 57000006 滞后，网页 UI 改 57000009 或读 AuroraCandidate，改后复跑 PrepareReleaseTests。
2. Swift 编译/XCTest/模拟器/双包打包未验证，需 CI。
3. 真机验收全项待执行（见 DEVICE_ACCEPTANCE）。
4. Aurora 日文仅 11/467，其余回退英文，系统性缺口单独立项。
5. 规则集来源 URL 存 UserDefaults，保护级别低于 vault，待定夺是否迁移。
6. 仓库内 stable 清单快照 5.5.2 sequence 3 与线上 5.6.0 sequence 4 不一致，合并时保留线上最新，未动线上 OTA。
7. 性能大项：追加选点主线程重算、SideloadReader 串行、整表持久化、收藏主线程 I/O、文件浏览器大目录同步枚举，待量测立项。
8. 旧版无来源映射壁纸未完成记录只能核验/撤销，界面已明示。
