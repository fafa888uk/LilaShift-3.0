from pathlib import Path
import json
ROOT = Path(__file__).resolve().parents[1]
TRANSLATIONS = '''
PosterBoard Wallpapers	系统壁纸库
Import .tendies wallpaper packs and short video wallpapers into the system Lock Screen wallpaper store. Collections wallpapers go to the single active provider only, and everything installed can be removed again.	把 .tendies 壁纸包与短视频壁纸导入系统锁屏壁纸库。收藏类壁纸只写当前活跃的单一提供方，装入的壁纸可全部移除恢复。
CarPlay Wallpaper	CarPlay 壁纸
Replace cached CarPlay Light and Dark wallpapers with your own photos. Originals are backed up first and can be restored in one tap. Needs the token access channel; connect to your car first to generate the cache.	用自己的照片替换已缓存的 CarPlay 深色与浅色壁纸。原图先备份，可一键恢复。需要 令牌通道；先连车机生成缓存。
SpringBoard Tweaks	SpringBoard 调整
SpringBoard and system preference switches with original-value backup and restore. Needs the token access channel; reboot to apply.	SpringBoard 与系统偏好开关，写前备份原值可还原。需要 令牌通道；重启生效。
Home Screen Layout Backup	桌面布局备份
Back up and restore Home Screen icon layouts in named slots, with export and import. Needs the token access channel.	多槽位备份与恢复桌面图标布局，可导出导入。需要 令牌通道。
Duo Full-Screen Adaptation	Duo 全屏适配
duo.compatibility.detail	逐项核对配置，分别记录内外屏实测结果。仅查看，不更改应用或系统。	Check app configurations and record outer and inner display observations separately. Apps and system settings are not changed.
Check the display, biometric hardware, power mode and free storage.	检查显示、生物识别硬件、电源模式与可用空间。
Filter activity from this session and export the visible entries.	筛选本次会话活动并导出可见条目。
IPA Review	IPA 检查
Review metadata for a file you choose. The app does not install or run it.	查看所选文件的元数据，不会安装或运行它。
Report Reader	报告阅读器
Summarize a selected JSON or IPS report on this device. The original stays private.	在本机汇总所选 JSON 或 IPS 报告，原文不外传。
Diagnostic Summary	诊断摘要
Read a plain-language explanation of recognized messages in a pasted log.	用通俗语言解释粘贴日志中可识别的信息。
Network Endpoint Checks	网络端点检查
View the results of your connection checks for network egress, QUIC and TLS.	查看网络出口、QUIC 与 TLS 连接检查结果。
Browse files and review selected folders. Storage figures are for reference only.	浏览文件并查看所选文件夹，空间数据仅供参考。
Adjust screen brightness and confirm the result. Leaving the app restores the original level.	调整屏幕亮度并确认效果，离开应用后恢复原亮度。
Apple Intelligence Report	Apple 智能报告
Count requests in a selected report without retaining its contents.	统计所选报告中的请求数，不保留其内容。
Resource Monitor	资源监视器
See memory use, pressure events and measured traffic for this app.	查看本应用的内存占用、压力事件与实测流量。
Resource Charts	资源图表
Track this app’s memory, traffic and runtime in charts.	以图表跟踪本应用的内存、流量与运行时间。
Public IP Check	公网 IP 检查
See the public IP address observed by RIPEstat.	查看 RIPEstat 观测到的公网 IP 地址。
Wallpaper Studio	壁纸工坊
Combine a background and transparent foreground, preview the layers and export a static PNG.	组合背景与透明前景，预览图层并导出静态 PNG。
Edit an imported copy, review differences and restore a prior version. The source is unchanged.	编辑导入副本、查看差异并恢复旧版本，源文件不变。
Search this session’s app activity, filter by level and export JSON.	搜索本次会话活动，按级别筛选并导出 JSON。
Appearance & Preferences	外观与偏好
Customize shortcuts, organize your tools or back up preferences. The app uses a light lavender theme.	自定义快捷入口、整理工具或备份偏好。应用使用浅紫主题。
Review device requirements and pairing status information.	查看设备要求与配对状态信息。
Notification Sound Guide	通知音指南
Review requirements and status messages for the sound library.	查看声音库的要求与状态信息。
Silence the call-recording start/stop tones with same-duration silence. Originals are backed up and restorable. Needs the token access channel.	以等长静音替换通话录音提示音，原文件已备份可还原。需要 令牌通道。
Siri LLM	Siri 大模型
Let Siri answer with your GPT relay model instead of Qianwen: model choice, one-tap proxy module import, certificate guidance and connection test.	让 Siri 用你的 GPT 中转模型回答：模型选择、一键导入代理模块、证书引导与连接测试。
Global High Refresh	全局高刷
System Updates & Pairing	系统更新与配对
Signing Health Check	签名体检
Health Center	健康中心
Steps, heart rate, HRV, sleep stages, workouts and a recovery trend from HealthKit, read on this device only. Needs a certificate with the HealthKit entitlement; Watch data is labelled by source.	步数、心率、HRV、睡眠分期、锻炼与恢复趋势，经 HealthKit 只在本机读取。需要带健康权限的证书；手表数据标注来源。
Auto Restore After Unlock	解锁后自动恢复
After a reboot, opening LilaShift runs your restore sequence once: open apps (including Shadowrocket connect), shortcuts, URLs and waits, in order. iOS does not allow silent auto-launch after unlock.	重启后打开紫序，自动执行一次恢复序列：按顺序打开应用（含小火箭连接）、快捷指令、网址与等待。iOS 不允许解锁后静默自启。
Check whether the signing identity matches this Bundle ID, whether the certificate is wildcard, and whether Siri and container entitlements are present, with plain failure reasons.	检查签名身份与 Bundle ID 是否一致、是否通配、Siri 与容器权限是否齐全，并给出直白失败原因。
Manage software update preferences and check the pairing channel.	管理系统更新偏好，检查配对文件和连接通道。
A tiny transparent Picture in Picture that lets scenes capped near 80 Hz return to the panel adaptive maximum, up to 120 Hz. Does not lock 120 fps and cannot help 60 fps-locked apps.	极小透明画中画，让被限制约 80Hz 的场景恢复屏幕自适应最高刷新率，最高 120Hz。不保证固定 120 帧，锁 60 帧应用无效。
Font Installer	字体安装
Preview TTF, OTF and TTC files. Install individual document fonts through Settings. The system interface font stays unchanged.	预览 TTF、OTF 和 TTC 文件。单个文档字体可通过「设置」安装，系统界面字体保持不变。
Douyin	抖音
Lock cache after enabling (not recommended)	启用后锁定缓存（不推荐）
Off by default: a locked cache can make WeChat ignore the switch. Enable, fully quit WeChat, then reopen it.	默认关：锁定缓存可能让微信忽略开关。启用后杀掉微信后台再重新打开。
No verified Douyin switch yet (upstream covers TikTok, not Douyin). Run the read-only probe first; nothing is written.	抖音开关尚未核实（上游只有 TikTok 版）。先跑只读探查，不写任何文件。
Probe Douyin (read-only)	探查抖音（只读）
Call Recording Tone	通话录音提示音
Silence Call Recording Tones	静音通话录音提示音
Save Current Launch Image	保存当前启动图
Allow LilaShift to add photos in Settings, then try again.	请在“设置”中允许紫序添加照片，然后重试。
The launch image was saved to Photos.	启动图已保存到相册。
App Launch Images	应用启动图
No Launch Images	暂无启动图
Only apps with readable launch images are listed. iOS may refresh these images.	仅显示能读取启动图的 App。iOS 可能会重新生成这些图片。
Choose Photo	选择照片
Shown briefly while the app opens. Close the selected app before applying.	仅在 App 启动时短暂显示。应用前请先关闭目标 App。
The original launch images will be backed up before applying.	应用前会备份原始启动图。
Only launch images changed by LilaShift will be restored.	仅还原由 紫序 修改的启动图。
Launch image saved. Close and reopen the app to see it.	启动图已保存，请关闭并重新打开该 App 查看。
Restored. Launch images refreshed by iOS were left unchanged.	已还原；iOS 重新生成的启动图保持不变。
No launch images found. Open the app once, close it, then read again.	未找到启动图。请先打开该 App 一次，关闭后重新读取。
The app was reinstalled. Its saved launch images cannot be restored.	该 App 已重新安装，无法还原之前保存的启动图。
This image could not be used. Choose another image.	无法使用这张图片，请选择其他图片。
Importing…	正在导入…
Share one file at a time.	一次仅分享一个文件。
Choose a MobileGestalt plist or a wallpaper pack.	请选择 MobileGestalt plist 或壁纸包。
Open LilaShift to confirm importing the wallpaper pack.	请打开紫序，确认导入壁纸包。
Import this wallpaper pack? It will be added to Wallpaper Settings.	导入这个壁纸包？导入后将添加到“壁纸设置”。
A shared file is waiting. Save or discard your current changes, then import it.	有分享的文件等待导入，请先保存或放弃当前更改。
Import a .tendies or .zip wallpaper pack. You can also share it to LilaShift.	导入 .tendies 或 .zip 壁纸包，或通过系统分享菜单发送给紫序。
Applied	已应用
Customization	个性化
Import Wallpaper	导入壁纸
Save to Photos	保存到相册
No Wallpapers	暂无壁纸
This only deletes the imported pack from LilaShift. Applied wallpapers will be kept.	仅从紫序中删除导入的壁纸包，已应用的壁纸会保留。
Open Wallpaper Gallery	打开壁纸图库
Delete the imported wallpaper pack?	删除导入的壁纸包？
Some files could not be restored. The backup has been kept.	部分文件未能恢复，备份已保留。
System Settings	系统设置
The app could not be opened. Open it manually.	未能打开应用，请手动打开。
The archive contains unsafe paths or links.	压缩包包含不安全的路径或链接。
The archive is invalid or exceeds the size limit.	压缩包无效或超过大小限制。
The device container could not be located. Read again.	未能定位设备容器，请重新读取。
The files changed. Read again before applying.	文件已变化，请重新读取后再应用。
The original files could not be backed up.	未能备份原始文件。
This adds new wallpapers without replacing your existing ones.	将添加新壁纸，保留现有壁纸。
This pack contains no compatible wallpapers.	此包中没有兼容的壁纸。
This wallpaper was changed outside LilaShift. It was not removed.	壁纸已被其他方式修改，未执行移除。
Wallpaper added. Open the wallpaper gallery to select it. If it does not appear, restart the device.	壁纸已添加，请打开图库选择。若未出现，请重新启动设备。
Wallpaper saved to Photos. Set it from Photos (Use as Wallpaper) or with the Shortcuts Set Wallpaper action.	壁纸已保存到相册。请在“照片”中打开它并选择“用作壁纸”，或使用快捷指令的“设定壁纸”操作。
Wallpaper Settings	壁纸设置
WAPI	WAPI
Disable WAPI	关闭 WAPI
Disabling may show Wi-Fi and change some network options. Restart to apply.	关闭后可显示为 Wi-Fi，部分联网选项可能随之变化。重启后生效。
Restore Original	恢复原值
Restore China Defaults	恢复国行默认
Could not open Douyin's experiment store. Fully quit Douyin and try again.	无法打开抖音的实验存储。请彻底退出抖音后重试。
Restore the original lock screen text here, from the value recorded before LilaShift changed it. The Backups page does not cover lock screen text.	锁屏文字的还原在这里完成，恢复为 紫序 修改前记录的原值。备份页不包含锁屏文字。
Supported	支持
Unsupported	不支持
Welcome	欢迎
Welcome to LilaShift	欢迎使用紫序
MobileGestalt Editor	MobileGestalt 编辑工具
Disclaimer	免责说明
I Understand, Continue	我已了解，继续
System access and available features vary by OS version, device and signing.	系统文件访问和功能可用性因系统版本、设备与签名而异。
Changing MobileGestalt may cause system instability, missing features or a boot loop. Recovering the device may require a restore.	修改 MobileGestalt 可能导致系统不稳定、功能异常或无法开机，严重时可能需要恢复设备。
Back up your device before making changes, and export a copy of the original plist.	修改前，请先备份设备并导出原始 plist 文件。
Capability flags cannot add missing hardware. Some changes require a device restart.	功能标记无法增加设备缺少的硬件，部分更改需要重新启动设备才能生效。
Use only devices you own or are authorized to manage. You are responsible for the changes you choose to apply.	仅在你拥有或获授权管理的设备上使用，并自行承担所选修改带来的风险。
This software is provided without warranty. Read the included license before use.	本软件不提供任何担保，使用前请阅读随附的开源许可证。
GitHub Repository	GitHub 仓库
Telegram Updates Channel	Telegram 更新频道
License	许可证
Read Again	重新读取
A device restart may be required.	可能需要重新启动设备才能生效。
Restart the device after changing the region.	更改地区后需要重新启动设备。
Some changes require a device restart.	部分更改需要重新启动设备。
Restart required. Apple Intelligence also depends on device and region.	需要重新启动设备。Apple 智能还取决于机型与地区。
Restart the device, then reopen Settings. Pencil hardware support is still required.	重新启动设备后再打开“设置”，仍需要 Apple Pencil 硬件支持。
Restart the device if the change does not appear.	若未生效，请重新启动设备。
Write verified. Some features require a device restart.	写入已验证。部分功能需要重新启动设备才能生效。
Model	机型
Status	状态
Connected	已连接
Local File	本地文件
Not Loaded	未读取
Reading…	正在读取…
Read MobileGestalt	读取 MobileGestalt
Import Plist	导入 plist
Actions	操作
Apply Changes	应用更改
Log	日志
Experimental settings. Back up before applying.	实验性设置，请在应用前备份。
No Backups	暂无备份
A backup is created before each write.	每次写入前会自动备份。
GitHub Projects	GitHub 项目
GNU GPL v3	GNU GPL v3
Date	日期
Enter an ISO 8601 date, such as 2026-11-09T12:00:00Z.	请输入 ISO 8601 日期，例如 2026-11-09T12:00:00Z。
Tools	工具
Backups	备份
About	关于
LilaShift	紫序
OK	好
Cancel	取消
Apply	应用
Done	完成
Close	关闭
More	更多
Ready	就绪
Enable	启用
Disable	停用
Disable (Restore Original)	停用（恢复原值）
Remove Added Fields	移除新增字段
Disabling restores the recorded original values. Use Remove Added Fields only for fields you know were originally absent.	停用会恢复已记录的原值。确认原本不存在的字段，才使用“移除新增字段”。
Original values could not be read. No system changes were made.	无法读取原值记录，未修改系统文件。
The original-value record belongs to a different device.	原值记录属于其他设备。
Original values could not be saved and verified. No system write was started.	无法保存并验证原值记录，未开始写入系统文件。
The selected added fields must be removed before applying.	请先移除选中的新增字段，再应用更改。
Device identity fields cannot be changed in the system plist. Open a local file to edit these fields.	不能更改系统 plist 中的设备身份字段。如需编辑这些字段，请打开本地文件。
Keep Current	保持当前值
Display	显示
Device	设备
iPad	iPad
Intelligence	Apple 智能与地区
Advanced	高级
String	字符串
Integer	整数
Real	浮点数
Boolean	布尔值
Data	数据
Array	数组
Dictionary	字典
Make your device your own.	让设备更合你意。
Capabilities	功能设置
Choose what to change.	选择你想调整的功能。
Connect or open a plist to start editing.	连接设备或打开 plist，开始编辑。
Quick Actions	快捷操作
Keep a copy. Refresh when ready.	先留一份备份，准备好后再刷新。
Back Up	备份
Export Plist	导出 plist
Session Log	操作日志
Open Plist…	打开 plist…
Connect to Device	连接设备
Pending Changes	待应用更改
%lld fields changed	已更改 %lld 个字段
Review	查看更改
On Device	本机模式
Local Document	本地文稿
Your Device	你的设备
Not Connected	未连接
%lld fields	%lld 个字段
Live snapshot	当前快照
Open the system cache, or work with a plist from Files.	读取系统缓存，或编辑“文件”中的 plist。
Connecting…	正在连接…
Connect	连接
Open File	打开文件
Refresh	刷新
System-cache access depends on OS and signing. Upstream lists SystemGroup access for iOS 27; iOS 26 can use local files.	系统缓存的访问取决于系统版本与签名。上游仅列明 iOS 27 可访问 SystemGroup；iOS 26 可编辑本地文件。
Dynamic Island Layout	灵动岛布局
A different layout can affect the status bar and keyboard. Keep a backup.	更改布局可能影响状态栏与键盘，请保留备份。
Device Identity	设备标识
Change Model Name	更改机型名称
Model Name	机型名称
Sales Region	销售地区
Region Code	地区代码
Usually, changing the region code is enough. There is no need to change Sales Region.	通常只需修改地区代码，无需更改销售地区。
* If you previously changed Sales Region, restore your device's original sales region and apply it first.	* 之前修改过销售地区的用户，请先改回设备原本的销售地区并应用。
Changing the sales-region suffix may cause verification tools to report a mismatch with factory information.	更改销售地区后缀可能导致验机工具提示与出厂信息不匹配。
Changing a region flag does not guarantee Apple Intelligence or region-restricted services.	更改地区标记并不保证可用 Apple 智能或受地区限制的服务。
Experimental	实验性
Presets	预设
Selections are staged until you review and apply them. Capability flags do not add missing hardware.	所选更改会先暂存，查看后再统一应用。功能标记无法增加设备缺少的硬件。
iPadOS CacheData conversion is not enabled for these OS builds.	这些系统版本尚未开放 iPadOS CacheData 转换。
Unverified byte-offset patches are excluded. Use supported presets or inspect individual fields.	未接入未经验证的偏移补丁。你可以使用已有预设或查看具体字段。
Review Changes	查看更改
No Document Open	尚未打开文稿
Connect or open a plist in Tools to browse its fields.	在“工具”中连接设备或打开 plist，即可查看字段。
%lld bytes	%lld 字节
Raw system fields. Review the key and type before saving.	这里是原始系统字段，保存前请核对键名与类型。
Search keys and values	搜索键名与值
Add Field	添加字段
Delete	删除
Delete this field?	删除这个字段？
The deletion is staged. The device file changes only after you apply.	删除操作会先暂存，应用后才会修改设备文件。
Key	键名
Field Key	字段键名
Value	值
Type	类型
Use an XML plist fragment, including the array or dict tags. Nested data and numeric types are preserved.	请输入包含 array 或 dict 标签的 XML plist 片段。嵌套的数据与数字类型会被保留。
Data values use Base64 encoding.	数据值使用 Base64 编码。
Edit Field	编辑字段
Stage	暂存
Write to this device	写入本机
Save local document	保存本地文稿
A backup is created before writing. The result is read back and compared.	写入前会创建备份，写入后会回读并比较内容。
This edits the opened file in LilaShift. Export it to save a copy; the system file is not changed.	仅编辑在紫序中打开的文件，不会修改系统文件。请导出文件以保留副本。
Apply to Device	应用到设备
Save Local Changes	保存本地更改
Discard Changes	放弃更改
Apply these changes?	应用这些更改？
Incorrect system values can affect device behavior. A verified backup will be kept. No restart is triggered automatically.	错误的系统值可能影响设备运行。应用会保留经过验证的备份，且不会自动触发重启。
The current local document will be backed up before saving your edits.	保存更改前会先备份当前本地文稿。
Before	更改前
After	更改后
Not present	不存在
Create Backup	创建备份
Backup Coverage	备份范围
Backups save the MobileGestalt document you are editing — the device cache on a device, or the file you opened. Restoring writes it back and verifies it by reading it again.	备份保存你正在编辑的 MobileGestalt 文件——设备上的设备缓存，或你打开的文件。还原时会写回并重新读取验证。
Not covered by these backups: lock screen text (restore it in System Settings); launch images and dialer keypad skins (each has its own Restore); DVT pairing (kept in the Keychain — forget it on the DVT page and pair again); imported wallpaper packs (local copies only).	这些备份不包含：锁屏文字（请在“系统设置”还原）；启动图与拨号键盘皮肤（各自有还原入口）；DVT 配对（保存在钥匙串中——请在 DVT 页忘记配对后重新配对）；已导入的壁纸包（仅为本地副本）。
Device backups stay linked to this installation. Imported files are kept separate.	本机备份与本次安装关联，导入文件的备份会单独保存。
Your Safety Net	多一份保障
Backups appear here before each write. You can also make one anytime.	每次写入前会自动备份，你也可以随时手动备份。
Device Backup	本机备份
Local File Backup	本地文件备份
Open	打开
Export	导出
Restore	恢复
Initial backup	首次备份
Original values snapshot	修改前原值快照
Revert	还原
Original values restored.	已还原原值。
Factory default values restored.	已还原为出厂默认值。
The device-class marker reads as iPad class, but this device is not an iPhone, so no factory value can be assumed. No changes were made.	设备类别标记显示为 iPad 类别，但本机不是 iPhone，无法套用出厂默认值。未做任何更改。
The device-class marker could not be located, so Stage Manager cannot be restored safely. No changes were made.	无法定位设备类别标记，因此无法安全还原台前调度。未做任何更改。
Restore this backup?	恢复这个备份？
The current document is backed up first. Device restores are verified after writing.	会先备份当前文稿。本机恢复会在写入后进行验证。
Delete this backup?	删除这个备份？
This removes the local backup permanently. It does not change the device file.	本地备份将被永久删除，设备文件不会被修改。
No activity yet.	暂无操作记录。
Clear	清空
Dynamic Island, Always-On and Liquid Glass	灵动岛、全天候显示与液态玻璃
Charging, buttons and device identity	充电、按键与设备标识
Stage Manager and app compatibility	台前调度与应用兼容性
Check device compatibility and set up intelligent features with ease	查看设备兼容性，轻松完成智能功能设置
Internal features and research settings	内部功能与研究设置
Dynamic Island	灵动岛
Enable the alternate Dynamic Island capability.	启用备用灵动岛功能标记。
Always-On Display	全天候显示
AOD Vibrancy	全天候显示色彩
Adjust Always-On rendering capabilities.	调整全天候显示的渲染功能标记。
Liquid Glass Low-Power Rendering	液态玻璃低性能渲染
Boot & Shutdown Chime	开关机提示音
Expose the startup and shutdown sound capability.	显示开关机提示音功能。
Charge Limit	充电上限
Tap to Wake	轻点唤醒
Camera Control	相机控制
Action Button	操作按钮
Show the Action Button settings page.	显示操作按钮设置页面。
Apple Pencil	Apple Pencil
Stage Manager	多任务小窗
iPad App Compatibility	iPad 应用兼容性
Allow iPad app compatibility types on iPhone.	允许 iPhone 使用 iPad 应用兼容类型。
Apple Intelligence Capability	Apple 智能
Apple Internal Features	Apple 内部功能
Internal Storage View	内部存储视图
Show internal storage categories. Experimental on iPad.	显示内部存储分类，在 iPad 上属于实验性功能。
Security Research Device	安全研究设备
United States	美国
Hong Kong	中国香港
Japan	日本
China (Mainland)	中国大陆
Taiwan	中国台湾
United Kingdom	英国
Connect to your device or open a plist.	连接设备或打开 plist。
Checking device access…	正在检查设备访问权限…
Device connected	设备已连接
Device access unavailable	无法访问设备
Local file opened	已打开本地文件
Changes verified on device	本机更改已验证
Local changes saved	本地更改已保存
Local changes saved. Export the plist to keep a copy.	本地更改已保存，请导出 plist 以保留副本。
Backup saved	备份已保存
Backup restored and verified.	备份已恢复并通过验证。
This backup already matches the device. No changes were made.	此备份已与设备一致，未作任何更改。
Backup opened as a local document.	已将备份打开为本地文稿。
Manual backup	手动备份
Before editing	编辑前备份
Before applying	应用前备份
Before restoring	恢复前备份
Enter a valid whole number.	请输入有效的整数。
Enter a finite decimal number.	请输入有限的十进制数。
Use true or false for a Boolean value.	布尔值请输入 true 或 false。
Enter valid Base64 data.	请输入有效的 Base64 数据。
Enter an XML plist array or dictionary fragment.	请输入有效的 XML plist 数组或字典片段。
Choose a MobileGestalt plist with a CacheExtra dictionary.	请选择包含 CacheExtra 字典的 MobileGestalt plist。
The edited document is not a valid property list.	编辑后的文稿不是有效的属性列表。
MobileGestalt access was denied. Check the OS version and App Group signing.	MobileGestalt 访问被拒绝，请检查系统版本与 App Group 签名。
The backup could not be verified. No system write was started.	备份验证失败，未开始写入系统文件。
This backup does not belong to this device. Open it as a local file instead.	此备份不属于当前设备，请将其作为本地文件打开。
MobileGestalt changed since it was loaded. Refresh before applying your edits.	MobileGestalt 已在加载后发生变化，请刷新后再应用更改。
The write did not match the readback.	写入内容与回读结果不一致。
The original file could not be restored.	无法恢复原始文件。
Write verification and recovery failed. Keep the backup and recover the device file before trying again.	写入验证与恢复均失败。请保留备份，恢复设备文件后再尝试。
The write failed. The previous file was restored and verified.	写入失败，之前的文件已恢复并通过验证。
Device access is unavailable in the Simulator. Open a plist to explore LilaShift.	模拟器无法访问设备文件。你可以打开 plist 文件体验紫序。
The signed app has no usable App Group. Enable its App Group capability and sign it again.	当前签名没有可用的 App Group，请启用对应能力后重新签名。
Choose a plist smaller than 16 MB.	请选择小于 16 MB 的 plist。
Enter a field key.	请输入字段键名。
Load a document first.	请先加载文稿。
That key already exists. Edit the existing field instead.	此键名已存在，请直接编辑已有字段。
Enter a model name before applying.	请先输入机型名称再应用。
A little more possibility.	多一点可能。
Supported OS	支持系统
Languages	语言
Compatibility	兼容性
worse_query sandbox escape	worse_query 沙盒逃逸原语
MobileGestalt key research	MobileGestalt 键名研究
MobileGestalt preset research	MobileGestalt 预设研究
MobileGestalt workflow reference	MobileGestalt 工作流参考
Open Source	开源许可
Third-Party Notices	第三方声明
LilaShift is independent software. It is not affiliated with Apple or the credited projects.	紫序是独立软件，与 Apple 及所列鸣谢项目没有隶属关系。
worse_query	worse_query
Available paths and MobileGestalt presets vary by device and OS build.	可访问的路径及 MobileGestalt 预设因设备与系统版本而异。
Read Upstream Compatibility	查看上游兼容性说明
MobileGestalt Access	MobileGestalt 访问
iOS 27: access is checked on the device.	iOS 27：通过本机实际探测访问权限。
iOS 26: SystemGroup access is not claimed by upstream. Local plist editing is available.	iOS 26：上游未声明支持 SystemGroup 访问，可编辑本地 plist。
A correctly provisioned App Group is required. Export and backup are available for any document you can open.	需要正确配置并签名 App Group。能够打开的文稿均可导出与备份。
License text could not be loaded.	无法加载许可文本。
This OS build may not support the technique. You can close this screen and try a manual restart later.	当前系统版本可能不支持此方法。你可以关闭此页面，稍后手动重新启动设备。
Your device may briefly return to the Lock Screen.	设备可能会短暂返回锁定屏幕。
The cache layout or values do not match this preset.	缓存布局或数值与此预设不符。
The original value belongs to a different cache layout. A matching backup is needed to restore it.	原值属于不同的缓存布局，需要匹配的备份才能恢复。
This preset changes unrelated cache bytes.	此预设更改了无关的缓存字节。
Unable to resolve this device's MobileGestalt cache layout.	无法解析此设备的 MobileGestalt 缓存布局。
Importing Plist…	正在导入 plist…
Share one MobileGestalt plist at a time.	请每次分享一个 MobileGestalt plist 文件。
Sign LilaShift and its share extension with the same App Group, then try again.	请确认紫序和分享扩展使用同一个已授权的应用组（App Group），然后重试。
The shared plist could not be read. Share it again.	无法读取分享的 plist，请重新分享。
A shared plist is waiting. Save or discard your current changes, then import it.	有分享的 plist 等待导入，请先保存或放弃当前更改。
Save or discard your current changes before opening another plist.	请先保存或放弃当前更改，再打开另一个 plist。
Import	导入
Open LilaShift to confirm importing the plist.	请打开紫序，确认导入 plist 文件。
This device's identity could not be verified. Read MobileGestalt on this device and try sharing again.	无法核验本机身份，请先读取本机 MobileGestalt 后重新分享。
This plist belongs to another device and cannot be imported.	此 plist 的设备标识与本机不符，无法导入。
This plist does not contain enough device identifiers to verify ownership.	此 plist 缺少足够的设备标识，无法确认属于本机。
Additional Options	附加选项
MG Control	MG 控制
Read MobileGestalt in Tools, or share this device's plist to LilaShift.	在工具中读取 MobileGestalt，或将本机 plist 分享到 紫序。
This plist has been verified for this device. Import it?	已核验此 plist 属于本机，是否导入？
This plist's device proof could not be verified on this device.	无法在本机验证此 plist 的设备凭证。
The device proof is temporarily unavailable. Unlock this device and try again.	设备凭证暂时不可用。请解锁此设备后重试。
This plist uses a different system cache layout and cannot be restored.	此 plist 的系统缓存布局与本机不符，无法恢复。
Restore Imported Plist	恢复导入的 plist
The current device file will be backed up before restoring. Restart the device afterward.	恢复前会备份当前设备文件，完成后请重启设备。
Share this device's plist to LilaShift to edit its keys and values or restore a verified backup. Export a copy from LilaShift first to keep a device-bound proof.	现在可将本机 plist 分享到 紫序，核验后导入、增删改键值并恢复。建议先从 紫序 导出一份带本机校验凭证的备份。
Canada	加拿大
Model Number	型号号码
A device restart may be required after changing the model number.	修改型号号码后可能需要重启设备。
Listed values apply to iPhone Air, iPhone 18 Pro and iPhone 18 Pro Max only. Choosing a model number that does not match your hardware can make verification tools report a mismatch.	以下号码仅适用于 iPhone Air、iPhone 18 Pro 和 iPhone 18 Pro Max。选择与硬件不符的号码，可能导致验机工具报告不匹配。
A3260 — Air · United States / Canada	A3260 — Air · 美国／加拿大
A3516 — Air · Japan	A3516 — Air · 日本
A3517 — Air · Other regions	A3517 — Air · 其他地区
A3518 — Air · China mainland	A3518 — Air · 中国大陆
A3472 — 18 Pro · United States	A3472 — 18 Pro · 美国
A3713 — 18 Pro · Canada / Japan	A3713 — 18 Pro · 加拿大／日本
A3714 — 18 Pro · Other regions	A3714 — 18 Pro · 其他地区
A3715 — 18 Pro · China mainland	A3715 — 18 Pro · 中国大陆
A3473 — 18 Pro Max · United States	A3473 — 18 Pro Max · 美国
A3716 — 18 Pro Max · Canada / Japan	A3716 — 18 Pro Max · 加拿大／日本
A3717 — 18 Pro Max · Other regions	A3717 — 18 Pro Max · 其他地区
A3718 — 18 Pro Max · China mainland	A3718 — 18 Pro Max · 中国大陆
The artwork field is not a dictionary. Edit it in MG Control before using these presets.	artwork 字段不是字典，请先在 MG 控制中编辑此字段，再使用这些预设。
High-Luminance Always-On Display	高亮度始终显示
Allow Always-On Display to reach a higher brightness level.	允许“始终显示”达到更高亮度。
Always-On Display Flipbook	始终显示翻页组件
Enable AOD flipbook widgets on the Lock Screen.	在锁屏上启用 AOD 翻页小组件。
AOD Flipbook Count	AOD 翻页数量
Disable Wallpaper Parallax	关闭壁纸视差
Stop the wallpaper from moving with device motion.	停止壁纸随设备移动产生位移。
HDR Photo Display	HDR 照片显示
Enable true HDR rendering for photos.	为照片启用真正的 HDR 渲染。
Pulse Width Modulation	脉宽调制 (PWM)
DisplayPort Output	DisplayPort 输出
Collision SOS	车祸检测 SOS
Audio Mix	音频混音
Enable the audio mix capability for supported media.	为支持的媒体启用音频混音能力。
Spatial FaceTime Audio	FaceTime 空间音频
Enable spatial audio playback for FaceTime.	为 FaceTime 启用空间音频播放。
Internal Settings Bundle	内部设置包
On-Device Siri	端侧 Siri
Audio Intelligence	音频智能
Advertise the iOS 27 audio intelligence capability.	启用音频智能功能。
Personal Translator	个人翻译
Advertise the personal translator capability.	用于支持的翻译场景，让系统识别设备具备个人翻译能力。
Photos Clean Up	照片消除
Advertise the photos inpainting (Clean Up) capability.	用于在“照片”里移除画面中的干扰物。
Handwriting Synthesis	手写合成
Advertise the handwriting synthesis model capability.	用于生成手写笔迹。
Always-Listening Hey Siri	常听 Hey Siri
Advertise always-listening Hey Siri support.	让支持的设备监听“嘿 Siri”唤醒语。
Internal Build	内部构建
Enable Internal Build?	启用内部构建？
This stages the system-wide InternalBuild flag. It can affect system services beyond the storage screen. You can review the change before applying it.	这会暂存系统全局的 InternalBuild 标记变更。它可能影响存储页面以外的系统服务。你可以在应用前检查这项变更。
Lock Screen Text	锁屏底部文字
Add your own text at the bottom of the Lock Screen.	在锁屏底部显示自定义文字。
System Default	系统默认
Empty	空
Current Value	当前值
Unavailable	无法访问
Not Available	不可用
Your lock screen text	输入锁屏文字
Original values are saved before writing. Revert removes keys that were originally absent.	写入前会保存原值，原本不存在的键会在还原时移除。
The affected settings files will be backed up before writing. You can restore each option afterward.	写入前会备份相关设置文件，之后可逐项还原。
The system settings file is not a valid dictionary.	系统设置文件不是有效的字典，已停止操作。
System settings changed. Read them again before applying.	系统设置已发生变化，请重新读取后再应用。
Use a single line of up to 256 characters.	请输入单行文字，最多 256 个字符。
The settings backup could not be verified. No changes were applied.	无法验证设置备份，未应用任何更改。
System settings could not be verified after writing.	写入后无法验证系统设置。
Some settings could not be restored automatically. Read them again and use Revert.	部分设置未能自动恢复，请重新读取并使用“还原”。
These system settings are not accessible on this device.	当前设备无法访问这些系统设置。
Lock screen text updated.	锁屏文字已更新。
China Unlock	国行一键解锁
One-Tap Restore	一键还原
One-Tap Unlock	一键解锁
China AI	Apple 智能（国行强开）
Enable the seven Apple Intelligence features on a China-model iPhone.	在国行 iPhone 上启用 7 项 Apple 智能功能。
Enable China AI	启用 Apple 智能
Restore AI	还原 AI
China eSIM Unlock	国行 eSIM 突破
Enable eSIM and set the region code to US (LL).	启用 eSIM，并将地区代码设为美国 (LL)。
Enable China eSIM Unlock	启用国行 eSIM 突破
Restore China eSIM Unlock	还原国行 eSIM 突破
Modified Values	已修改的值
Fields whose current value differs from the recorded original.	当前值与已记录原始值不同的字段。
Read the device first to see modified values.	请先读取本机数据，再查看已修改的值。
No recorded originals. Whether anything was modified cannot be determined.	没有已记录的原始值，无法判断是否修改过。
Only changes with a recorded original are listed.	仅列出有已记录原始值的改动。
No modifications found	未发现修改
Modified %d fields	已修改 %d 项
Not set	未设定
Regulatory Model	监管型号
Product Type	产品类型
eSIM (green-tea)	eSIM（green-tea）
eSIM (not-green-tea)	eSIM（not-green-tea）
Device Information	设备信息
Included AI Features	查看包含的 AI 功能
Review the changes, apply them, then restart the device.	先查看并应用更改，然后重启设备。
Read Device	读取本机
Read the device before choosing a preset.	读取本机后即可选择预设。
Configured	已配置
Not Configured	未配置
eSIM settings are unavailable. You can still configure region and AI under Intelligence.	无法读取 eSIM 配置。仍可在“Apple 智能与地区”中单独设置地区代码和 AI。
Import and apply wallpaper packs.	导入并应用壁纸包。
Change the image shown when an app opens.	更换 App 打开时短暂显示的图片。
Technical Details	技术详情
Other Fields	其他字段
Advanced & Diagnostics	高级与诊断
After applying, restart, then check the related entries in system Settings.	应用后请重启设备，再到系统“设置”查看相关入口。
Apple Intelligence & Region	Apple 智能与地区
Back to adjust	返回调整
Charge limit, tap to wake	充电上限、轻点唤醒
Charging & Buttons	充电与按键
Charging limits, buttons and alerts.	充电上限、按键与提醒。
Check which settings this will update.	检查这次操作会更新哪些设置。
Configure 7 items	将配置 7 项
Confirm Changes	确认更改
Device identity, internal features and diagnostics.	设备标识、内部功能与诊断。
Diagnostics	诊断
Digital SIM	数字 SIM
Digital SIM, Wi-Fi options	数字 SIM、Wi-Fi 选项
Display Effects	画面效果
Dynamic Island, Always-On Display	灵动岛、全天候显示
Feature Categories	功能分类
Internal Features	内部功能
Lock Screen Display	锁屏显示
Lock screen display, screen brightness and display effects.	锁屏显示、屏幕亮度与画面效果。
Model, sales region, run log	型号、销售地区、运行日志
More options	更多选项
Multitasking	多任务
Network & eSIM	网络与 eSIM
Not read yet	尚未读取
Pending	待应用
Personalization	个性化
Read MobileGestalt first.	请先读取 MobileGestalt。
Region	地区
Region code and Apple Intelligence features.	地区代码与 Apple 智能功能。
Region code, translation and Clean Up	地区代码、翻译与消除
Screen & Lock Screen	屏幕与锁屏
Set up eSIM, region code and Apple Intelligence in one tap.	一次配置 eSIM、地区代码和 Apple 智能。
Share Log	分享日志
Stage Manager, Apple Pencil	台前调度、Apple Pencil
View %lld pending changes	查看 %lld 项待应用更改
Wallpapers, Lock Screen text and app launch images.	壁纸、锁屏文字与应用启动图。
Wallpapers, Lock Screen text, launch images	壁纸、锁屏文字、启动图
Wi-Fi & Calls	Wi-Fi 与通话
Will configure	将配置
Check device support and explore more ways to use eSIM	查看设备支持情况，探索更多 eSIM 使用方式
iPad & Multitasking	iPad 与多任务
iPad features on iPhone.	在 iPhone 上使用 iPad 功能。
Restore pre-unlock state	还原解锁前状态
Latest backup	最新备份
A backup is created before writing.	写入前会创建备份。
Tools LilaShift	紫序工具
Data read from this device	已读取本机数据
Open Source & Acknowledgements	开源与鸣谢
Original Project	原项目
Original Author	原项目作者
Enhanced Version Maintainer	增强版维护者
Open Source License	开源许可证
Original Project URL	原项目地址
Enhanced Source URL	增强版源码地址
Reading device data…	读取本机数据...
Reading related settings…	正在读取相关配置...
Write	写入
Verify	校验
Apply Progress (Writing %lld/4)	应用进度（正在写入中 %lld/4）
Apply Progress (Done %lld/4)	应用进度（已完成 %lld/4）
Keep the Lock Screen visible while the display is off.	屏幕关闭后仍显示锁屏内容。
Set how many AOD flipbook entries are allowed.	设置允许的 AOD 翻页条目数量。
Advertise PWM display support.	声明支持 PWM 调光。
Advertise DisplayPort output support.	声明支持 DisplayPort 输出。
Use low-power Liquid Glass rendering.	使用低功耗液态玻璃渲染。
Show charging limit settings.	显示充电上限设置。
Expose tap-to-wake.	显示轻点唤醒选项。
Show Camera Control settings.	显示相机控制设置。
Show collision detection in Emergency SOS settings.	在“紧急 SOS”设置中显示车祸检测。
Expose Apple Pencil settings.	显示 Apple Pencil 设置。
Expose Stage Manager support.	显示台前调度功能。
Enable Apple Intelligence generative models.	启用 Apple 智能生成式模型。
Run Siri processing on the device.	在设备端处理 Siri 请求。
Expose internal menus.	显示内部菜单。
Mark the device as an internal build.	将设备标记为内部版本。
Change the Security Research Device capability flag.	更改安全研究设备功能标记。
Expose Apple's internal settings bundle.	显示 Apple 内部设置包。
Restart the device if the change does not appear. Display behavior depends on the panel and may increase power use and burn-in risk.	若未生效，请重新启动设备。显示效果取决于屏幕面板，可能增加耗电与烧屏风险。
A device restart may be required. Experimental; the accepted range varies by iOS build.	可能需要重新启动设备才能生效。实验性功能，可用范围因系统版本而异。
A device restart may be required. Actual dimming behavior depends on the panel.	可能需要重新启动设备才能生效。实际调光行为取决于屏幕面板。
A device restart may be required. Compatible hardware is still required.	可能需要重新启动设备才能生效。仍需要兼容硬件。
Restart the device if the change does not appear. Requires iOS 26 or later.	若未生效，请重新启动设备。需要 iOS 26 或更高版本。
A device restart may be required. Actual charging control depends on hardware.	可能需要重新启动设备才能生效。实际充电控制仍取决于硬件。
A device restart may be required. Only shown on devices where tap-to-wake is hidden.	可能需要重新启动设备才能生效。仅在隐藏轻点唤醒的设备上显示。
A device restart may be required. This does not add a physical button.	可能需要重新启动设备才能生效。此操作不会为设备增加实体按钮。
A device restart may be required. Hardware support is still required.	可能需要重新启动设备才能生效。仍需要硬件支持。
A device restart may be required. Layout behavior varies by device.	可能需要重新启动设备才能生效。布局效果因设备而异。
Restart required. Siri uses a device-specific capability type; changing it may affect the Apple Intelligence Siri interface. Keep the current value or restore the recorded original.	需要重新启动设备。Siri 使用机型相关的能力类型，修改此类型可能影响 Apple 智能 Siri 界面，请保持当前值或还原已记录的原始值。
Restart required. Apple Intelligence also depends on device and region. Results depend on the app and system support.	需要重新启动设备。Apple 智能还取决于机型与地区。效果取决于 App 和系统支持。
A device restart may be required. Some system services may behave differently.	可能需要重新启动设备才能生效。部分系统服务的行为可能发生变化。
A device restart may be required. This changes the system-wide InternalBuild flag, not just storage information. System services may behave differently. Revert restores the recorded original value.	可能需要重新启动设备才能生效。此操作修改系统全局的 InternalBuild 标记，并非仅调整存储信息。系统服务的行为可能发生变化。“还原”会恢复已记录的原始值。
A device restart may be required. This does not turn the device into an Apple SRD.	可能需要重新启动设备才能生效。此操作不会将设备变成 Apple 官方安全研究设备。
Choose the Dynamic Island layout size.	选择灵动岛布局尺寸。
Set the device region code for region-locked features.	设置设备地区代码，用于解锁地区限定功能。
Set the sales-region suffix of the device model.	设置机型型号的销售地区后缀。
Change the reported device model number.	更改设备上报的机型号。
Change the device model name shown by the system.	更改系统显示的设备机型名称。
Enable or disable the eSIM-related system options.	启用或停用与 eSIM 相关的系统选项。
Use the WAPI wireless security standard.	使用 WAPI 无线安全标准。
Add a digital SIM in Settings.	在“设置”中添加数字 SIM。
eSIM requires eSIM hardware.	需要设备具备 eSIM 硬件。
Enable seven Apple Intelligence features, including translation, Clean Up and always-listening Hey Siri.	启用 7 项 Apple 智能功能，包括翻译、照片消除和常听 Hey Siri。
CacheData[0x%X] · slot %d	CacheData[0x%X] · 槽位 %d
Other CacheData bytes changed	其他 CacheData 字节已更改
Unrelated cache bytes changed — apply will be refused.	存在无关缓存字节更改，将拒绝应用。
No US regulatory model known for this device — region code only.	未知此设备的美国监管型号，仅使用地区代码。
Apple Intelligence readiness	Apple 智能就绪检查
Ready %d/4	就绪 %d/4
Live status unknown	本机状态未知
Fix	修复
Regulatory model (factory model kept)	监管型号（保留出厂型号）
eSIM gate and conflicts	eSIM 门控与冲突
On-device AI eligibility	本机 AI 资格
Native Apple Intelligence hardware	原生 Apple 智能硬件
Personal Translator slot is off on a native-AI iPhone — Photos Clean Up and Camera Siri may fail.	个人翻译槽位在原生 Apple 智能 iPhone 上处于关闭状态，照片消除与相机 Siri 可能失效。
Audio Intelligence slot is on — Photos high-quality Clean Up may fail.	音频智能槽位处于开启状态，照片高质量消除可能失败。
Personal Translator CacheData slot #%d reads 0 on a native-AI iPhone — its native baseline is 1. Photos Clean Up and Camera Siri may fail.	原生 AI iPhone 上个人翻译 CacheData 槽位 #%d 读数为 0，原生基线为 1。照片消除与相机 Siri 可能失败。
Audio Intelligence CacheData slot #%d reads 1 — its native baseline is 0. Photos high-quality Clean Up may fail.	音频智能 CacheData 槽位 #%d 读数为 1，原生基线为 0。照片高质量消除可能失败。
Audio Intelligence CacheData slot reads 1 — its native baseline is 0. Photos high-quality Clean Up may fail.	音频智能 CacheData 槽位读数为 1，原生基线为 0。照片高质量消除可能失败。
Audio Intelligence CacheData slot #%d reads 1, but its native baseline is 0. Repair the slot to 0 before staging Audio Intelligence.	音频智能 CacheData 槽位 #%d 读数为 1，但其原生基线为 0。请先将槽位修复为 0，再暂存音频智能。
Audio Intelligence CacheData slot reads 1, but its native baseline is 0. Repair the slot to 0 before staging Audio Intelligence.	音频智能 CacheData 槽位读数为 1，但其原生基线为 0。请先将槽位修复为 0，再暂存音频智能。
Personal Translator CacheData slot #%d reads 0, but its native baseline on a native-AI iPhone is 1. Repair the slot to 1 before staging.	个人翻译 CacheData 槽位 #%d 读数为 0，但其在原生 AI iPhone 上的原生基线为 1。请先将槽位修复为 1，再暂存。
Personal Translator CacheData slot reads 0, but its native baseline on a native-AI iPhone is 1. Repair the slot to 1 before staging.	个人翻译 CacheData 槽位读数为 0，但其在原生 AI iPhone 上的原生基线为 1。请先将槽位修复为 1，再暂存。
Personal Translator CacheExtra key is explicitly 0 on a native-AI iPhone, but its native CacheData slot baseline is 1. Restore the CacheExtra key before staging.	原生 AI iPhone 上个人翻译 CacheExtra 键明确为 0，但其原生 CacheData 槽位基线为 1。请先恢复 CacheExtra 键，再暂存。
Audio Intelligence CacheData slot did not resolve, so its native baseline cannot be verified. Auto-staging is refused until the slot is verified on-device.	音频智能 CacheData 槽位未能解析，无法验证其原生基线。在真机上验证槽位之前，拒绝自动暂存。
Personal Translator CacheData slot did not resolve, so its native baseline cannot be verified. Auto-staging is refused until the slot is verified on-device.	个人翻译 CacheData 槽位未能解析，无法验证其原生基线。在真机上验证槽位之前，拒绝自动暂存。
CacheExtra audioIntelligence is staged as 1 while CacheData slot #%d reads its native 0. Whether the CacheExtra key alone is safe on native-AI hardware is unverified — confirm explicitly before staging.	CacheExtra audioIntelligence 已暂存为 1，而 CacheData 槽位 #%d 读数为原生 0。仅 CacheExtra 键在原生 AI 硬件上是否安全尚未验证——暂存前请明确确认。
CacheExtra audioIntelligence is staged as 1 while its CacheData slot reads its native 0. Whether the CacheExtra key alone is safe on native-AI hardware is unverified — confirm explicitly before staging.	CacheExtra audioIntelligence 已暂存为 1，而其 CacheData 槽位读数为原生 0。仅 CacheExtra 键在原生 AI 硬件上是否安全尚未验证——暂存前请明确确认。
The live probe reports Apple Intelligence off on this native-AI iPhone, which conflicts with staging AI capabilities. Confirm explicitly before staging.	实时检测报告此原生 AI iPhone 的 Apple 智能为关闭，与暂存 AI 能力冲突。暂存前请明确确认。
Audio Intelligence CacheData slot #%d reads 1, but the recorded iPhone/iPad baseline is 0. This hardware has no native-AI baseline — confirm explicitly before staging.	音频智能 CacheData 槽位 #%d 读数为 1，但记录的 iPhone/iPad 基线为 0。此硬件没有原生 AI 基线——暂存前请明确确认。
Audio Intelligence CacheData slot reads 1, but the recorded iPhone/iPad baseline is 0. This hardware has no native-AI baseline — confirm explicitly before staging.	音频智能 CacheData 槽位读数为 1，但记录的 iPhone/iPad 基线为 0。此硬件没有原生 AI 基线——暂存前请明确确认。
CacheData slots match their native baselines; staging is verified-safe.	CacheData 槽位与原生基线一致，暂存已验证安全。
No native-AI baseline applies to this hardware; the unlock enables AI capabilities.	此硬件不适用原生 AI 基线；一键解锁将启用 AI 能力。
Unverified combination explicitly confirmed by the user; staging proceeds.	用户已明确确认该未验证组合，继续暂存。
Verified factory backup	已验证的出厂备份
First-read device state	首次读取的设备状态
State before change	修改前的状态
Imported backup	导入的备份
Unknown source	来源未知
Personal Translator CacheExtra key is explicitly 0 on a native-AI iPhone — its native CacheData slot baseline is 1. Photos Clean Up and Camera Siri may fail.	个人翻译 CacheExtra 键在原生 AI iPhone 上明确为 0——其原生 CacheData 槽位基线为 1。照片消除与相机 Siri 可能失效。
Personal Translator is off on a native-AI iPhone — its CacheData slot reads 0. Photos Clean Up and Camera Siri may fail.	个人翻译在原生 AI iPhone 上处于关闭状态——其 CacheData 槽位读数为 0。照片消除与相机 Siri 可能失效。
Restart required. Apple Intelligence also depends on device and region. This stages the CacheExtra key; the CacheData slot is a separate value.	需要重启。Apple 智能还取决于设备与地区。此操作暂存 CacheExtra 键；CacheData 槽位是另一个独立值。
Restart required. Apple Intelligence also depends on device and region. The exact entry point depends on the device and OS version. This stages the CacheExtra key; the CacheData slot is a separate value.	需要重启。Apple 智能还取决于设备与地区。具体入口取决于设备与系统版本。此操作暂存 CacheExtra 键；CacheData 槽位是另一个独立值。
Live probe: on	实时探针：开启
Live probe: off — restart to apply	实时探针：关闭 — 重启后生效
%d steps, %d blockers	共 %d 步，%d 个阻止项
A precise restore cannot be guaranteed without a trusted backup. Use read-only diagnostics or import a backup instead.	没有可信备份，无法保证精确恢复。请改用只读诊断或导入备份。
A simulation passing does not mean the system will take effect. Real-device verification after a restart is still required.	模拟通过并不代表系统一定会生效。仍需在重启后于真机上验证。
A trusted backup exists for restore.	已有可信备份可用于恢复。
A trusted original is available for this change.	此更改有可信的原值可用。
Apple Intelligence	Apple 智能
All preset dependencies are satisfied.	所有预设依赖均已满足。
Backup Verification	备份验证
Backup and restore prerequisites	备份与恢复的前提条件
Backup file not found.	未找到备份文件。
Blocked	已阻止
Blocked by a pre-check.	被前置检查阻止。
Cache layout is resolved from the device's own library, never selected by model or OS.	缓存布局取自设备自身的系统库，从不按机型或系统版本推测。
CacheData slot #%d reads back at its native baseline — this verifies the slot value, not the feature itself.	CacheData 槽位 #%d 回读值为原生基线——这仅验证槽位值，不验证功能本身。
CacheData slots #%d/#%d read back as staged — this verifies the flags, not eSIM hardware.	CacheData 槽位 #%d/#%d 回读值与暂存一致——这仅验证标志位，不验证 eSIM 硬件。
CacheExtra key %@ reads back as staged — this verifies the staged flag, not the underlying hardware or service.	CacheExtra 键 %@ 回读值与暂存一致——这仅验证暂存的标志位，不验证底层硬件或服务。
Cannot restore automatically	无法自动恢复
Changed	已更改
China Unlock is not ready	一键解锁尚未就绪
China Unlock is ready to stage	一键解锁已就绪，可以暂存
Conflict	冲突
Current	当前
Detected	已检测到
Device identity is unavailable.	无法获取设备身份。
Effect States	生效状态
Eligible	符合条件
File write success is never presented as the feature definitely working.	文件写入成功绝不代表功能一定生效。
File write verified	文件写入已验证
File write verified: the written file read back as staged.	文件写入已验证：写入的文件回读值与暂存一致。
First-recorded value	首次记录值
Hardware-identity check	硬件身份检查
Hide Details	隐藏详情
Hide Pre-Checks	隐藏前置检查
High risk	高风险
History is unavailable: no installation ID has been recorded yet.	历史记录不可用：尚未记录安装 ID。
In effect	生效中
Lila Intelligence	紫序智能引擎
Low risk	低风险
Medium risk	中风险
Modification Timeline	修改时间线
Modification timeline and precise restore, from trusted records only.	修改时间线与精确恢复，仅依据可信记录。
Native	原生
Native support and conflicts	原生支持与冲突
Skipped	已跳过
Native support — skipped	原生支持，已跳过
Apple Intelligence is already enabled natively on this device — nothing to stage.	此设备已原生支持 Apple Intelligence，无需暂存。
Apple Intelligence is already enabled natively — one-tap stages eSIM and region code only.	Apple Intelligence 已原生支持，一键解锁只暂存 eSIM 和地区码。
No backups stored yet.	尚未存储任何备份。
No device document is available, so this feature cannot be judged.	没有可用的设备文档，无法判断此功能。
No document has been read.	尚未读取任何文档。
No eligibility result was provided for this feature, so it cannot be staged.	未提供此功能的资格评估结果，因此无法暂存。
No fresh re-read was supplied, so the snapshot could not be re-verified.	未提供新的重新读取数据，因此无法再次验证快照。
No hardware-identity field is touched.	未触及任何硬件身份字段。
No modifications recorded and no differences detected.	未记录任何修改，也未检测到差异。
No native support or conflict blocks this proposal.	没有原生支持或冲突会阻止此方案。
No recorded original exists, so a precise restore cannot be guaranteed.	不存在已记录的原值，因此无法保证精确恢复。
No restore path is connected for this CacheData slot yet.	此 CacheData 槽位尚未连接恢复路径。
No restore path is connected for this artwork key yet.	此 artwork 键尚未连接恢复路径。
No restore path is connected for this key yet.	此键尚未连接恢复路径。
No trusted backup exists yet. A pre-change restore point will be created before applying; a precise restore is only guaranteed for changes with a trusted original.	尚无可信备份。应用前会创建修改前还原点；仅对有可信原值的更改保证精确恢复。
No verified OS-build compatibility table exists for this model, so OS-build compatibility is unknown.	此机型没有已验证的系统版本兼容表，因此系统版本兼容性未知。
No verified per-model eSIM-hardware table exists, so eSIM hardware presence is unknown.	没有已验证的按机型 eSIM 硬件表，因此无法确认是否存在 eSIM 硬件。
Not a China-market device.	不是中国市场机型。
Not yet	尚未
Offline serialization	离线序列化
Original	原值
Original → target diff	原值 → 目标值差异
Original: first-recorded value	原值：首次记录值
Original: key was absent	原值：键原本不存在
Original: recorded original	原值：已记录的原值
Personalized recommendations for this device, generated locally from real readings.	针对本机的个性化建议，根据真实读取数据在本地生成。
Pre-Restore Diff	恢复前差异
Preset dependencies	预设依赖
Proposal	方案
Re-read consistent after restart	重启后重读一致
Re-read consistent after restart: the value survived a device restart.	重启后重读一致：该值在设备重启后仍保持。
Read the device first to see personalized recommendations.	请先读取设备，再查看个性化建议。
Read the device first to see the modification timeline.	请先读取设备，再查看修改时间线。
Read the device first to simulate a change.	请先读取设备，再模拟更改。
Recommendations are generated on this device from its own readings. Nothing is sent anywhere.	建议根据本机自身的读取数据在设备上生成，不会向任何地方发送数据。
Region code is unknown, so this device cannot be confirmed as a China-market device.	地区代码未知，因此无法确认此设备为中国市场机型。
Region code is unknown.	地区代码未知。
Region code reads back as %@ — this verifies the staged code, not region-restricted services.	地区代码回读值为 %@——这仅验证暂存的代码，不验证受地区限制的服务。
Requires a device restart to take effect.	需要重启设备才能生效。
Restart verified	已验证重启
Restore Backup	恢复备份
Restore Intelligence	智能恢复引擎
Restore Preview	恢复预览
Restore log: %d entries	恢复日志：%d 条
Restore path not yet connected for this item.	此项目尚未连接恢复路径。
Restore staged through the existing path. Apply and restart to verify.	已通过现有路径暂存恢复。请应用并重启以验证。
Restore staged. Apply it, then restart and re-read to verify.	恢复已暂存。请应用，然后重启并重新读取以验证。
Restore to	恢复为
Restored	已恢复
Restores the whole device file from this backup (%@).	将从此备份（%@）恢复整个设备文件。
Restoring only one of the eSIM pair leaves the flags inconsistent. Restore both together.	仅恢复 eSIM 两个标志中的一个会导致标志不一致。请一起恢复。
Restoring only the region code leaves the sales-region suffix inconsistent. Restore both together.	仅恢复地区代码会导致销售地区后缀不一致。请一起恢复。
Review required	需要复核
SafePatch Simulator	SafePatch 模拟器
Sales region	销售地区
See what a change would do before you enable it. Simulation only — nothing is written.	在启用更改前，先查看它会产生什么影响。仅为模拟——不会写入任何内容。
Show All	显示全部
Show Details	显示详情
Show Less	收起
Show Pre-Checks	显示前置检查
Signing state could not be read.	无法读取签名状态。
Simulation blocked	模拟已阻止
Simulation passed	模拟已通过
Some features are already natively supported or configured and need no change.	部分功能已获得原生支持或已配置，无需更改。
Staged	已暂存
Staged: the change is prepared for review, not yet written.	已暂存：更改已准备好供审核，尚未写入。
Staging flips the eSIM cache flags only. It does not prove eSIM hardware is present.	暂存仅翻转 eSIM 缓存标志，不能证明存在 eSIM 硬件。
System function actually verified	系统功能已实际验证
System function actually verified: the feature works on the device.	系统功能已实际验证：该功能在设备上可用。
The CacheData slot cannot be repaired to a known baseline on this device, so staging is refused until the recorded original value is available.	此设备上的 CacheData 槽位无法修复到已知的基线，因此在获得已记录的原值之前拒绝暂存。
The backup could not be verified. No system changes were made.	无法验证备份，未做任何系统更改。
The change history could not be read. No system changes were made.	无法读取更改历史，未做任何系统更改。
The change history could not be saved and verified. No system changes were made.	无法保存并验证更改历史，未做任何系统更改。
The device data changed since the snapshot. Read again before simulating.	自快照以来设备数据已更改。请重新读取后再模拟。
The device data matches the snapshot.	设备数据与快照一致。
The first-read value is the first-recorded value, never a factory original. Fields with no trusted original never offer a precise restore.	首次读取值即首次记录值，绝非出厂原值。没有可信原值的字段绝不提供精确恢复。
The region code restores with the China eSIM Unlock group, not per item.	地区代码随国行 eSIM 突破组合一起恢复，不支持单项恢复。
The restore could not be staged.	无法暂存恢复。
The restore could not be staged. No system changes were made.	无法暂存恢复，未做任何系统更改。
The restore log could not be read. No system changes were made.	无法读取恢复日志，未做任何系统更改。
The simulated document could not be serialized and verified.	无法序列化并验证模拟文档。
The simulated document serializes and reads back correctly.	模拟文档序列化并回读正确。
The stored artwork value is malformed, so it cannot be restored.	存储的 artwork 值格式错误，因此无法恢复。
The system cache layout could not be resolved, so CacheData checks are unavailable.	无法解析系统缓存布局，因此 CacheData 检查不可用。
This backup's origin is not trusted, so it cannot be restored automatically. It can be reviewed manually instead.	此备份来源不可信，因此无法自动恢复。可改为手动复核。
This change touches a CacheData slot that cannot be located on this device.	此更改涉及此设备上无法定位的 CacheData 槽位。
This device already has Dynamic Island natively.	此设备原生已有灵动岛。
This device natively supports Apple Intelligence.	此设备原生支持 Apple 智能。
This feature is not in the capability catalog, so it cannot be staged.	此功能不在能力目录中，因此无法暂存。
This history belongs to a different device.	此历史记录属于另一台设备。
This history uses a newer format this version cannot read.	此历史记录使用了当前版本无法读取的新格式。
This proposal changes a device-identity field. Staging it is refused.	此方案会更改设备身份字段，已拒绝暂存。
This proposal touches a hardware-identity field. Staging it is refused.	此方案触及硬件身份字段，已拒绝暂存。
This proposal would change nothing on this device.	此方案不会更改此设备上的任何内容。
This proposal would change nothing.	此方案不会产生任何更改。
This restores all %d keys of %@.	这将恢复 %d 个键（%@）。
This restores both eSIM flags together.	这将同时恢复两个 eSIM 标志。
This restores every field in the backup, not just one change.	这将恢复备份中的所有字段，而不仅是一项更改。
Trusted original snapshot	可信原值快照
Unchanged since snapshot	自快照以来未更改
Unknown	未知
Unknown OS	未知系统
Unknown build	未知版本
Unknown device	未知设备
Unknown feature — eligibility cannot be determined.	未知功能——无法确定资格。
Verified	已验证
Verified, but the cache layout differs from this device.	已验证，但缓存布局与此设备不同。
Verified.	已验证。
Verified. Cache layout matches this device.	已验证。缓存布局与此设备一致。
WAPI flag reads back as disabled — this verifies the staged flag, not network hardware.	WAPI 标志回读值为关闭——这仅验证暂存的标志位，不验证网络硬件。
Would change %d fields	将更改 %d 个字段
%@ conflicts with %@	%@ 与 %@ 冲突
%@ is changed to the same value by %@	%@ 被 %@ 改为相同的值
%@ is set to different values by %@	%@ 被 %@ 设为不同的值
%d accepted	已接受 %d 个
%d conflicts block staging.	%d 个冲突阻止暂存。
%d fields changed since the fingerprint was recorded.	自记录指纹以来，有 %d 个字段发生了变化。
%d fields were modified outside this app's records.	有 %d 个字段是在本 App 记录之外被修改的。
%d not re-read	%d 个未重新读取
%d of %d fields accepted after restart.	重启后 %d / %d 个字段已接受。
%d of %d fields accepted after restart; %d reverted.	重启后 %d / %d 个字段已接受；%d 个已还原。
%d of %d fields hold the staged value, but the device was not confirmed restarted.	%d / %d 个字段保留了暂存值，但未确认设备已重启。
%d prerequisites are missing.	缺少 %d 个前置条件。
%d recorded modifications have not been verified as restored.	有 %d 项已记录的修改尚未验证是否已还原。
%d reverted	已还原 %d 个
A trusted, verified backup exists for restore.	存在受信任且已验证的备份，可用于还原。
Accepted	已接受
Accepted changes marked restart-verified in history.	已接受的更改已在历史记录中标记为重启后已验证。
Across the selected set	所选组合整体
Analysis only — nothing is staged or written here.	仅供分析——此处不暂存、不写入任何内容。
App Group	App 群组
Audio Intelligence slot	音频智能插槽
Backup	备份
Backups have not been verified yet.	备份尚未验证。
Build	构建号
Cache bytes	缓存字节数
Cache integrity	缓存完整性
Cache layout	缓存布局
Cache layout resolved, CacheUUID present, originals recorded, document verified.	缓存布局已解析，CacheUUID 存在，原始值已记录，文档已验证。
Cache slots	缓存插槽数
Cache, compatibility, backup and modification risk, from real readings only.	缓存、兼容性、备份与修改风险，均来自真实读取。
Dependencies, conflicts and duplicates for a proposal, before you stage it.	在暂存之前，先查看该方案的依赖、冲突与重复修改。
Dependency	依赖
Dependency Analyzer	依赖分析器
Device Capability Fingerprint	设备能力指纹
Duplicate	重复
Fair	一般
Fingerprint saved.	指纹已保存。
Fingerprint unchanged since it was recorded.	指纹自记录以来未发生变化。
Has conflicts	存在冲突
Health could not be scored: no evidence was available.	无法评分健康状况：没有任何证据。
Health score %d of 100. %@	健康评分 %d / 100。%@
Healthy	健康
I restarted the device after applying	应用后我已重启设备
Live probe agrees with the staged value.	实时检测与暂存值一致。
Live probe disagrees with the staged value.	实时检测与暂存值不一致。
Mark accepted as restart-verified	将已接受项标记为重启后已验证
Missing prerequisites	缺少前置条件
Model number	型号
Model, OS build and support scope are recorded for this device.	该设备的型号、系统构建号与支持范围均已记录。
Modification risk	修改风险
Native Apple Intelligence	原生 Apple Intelligence
Needs attention	需要注意
No backups exist yet.	尚无备份。
No fingerprint has been recorded for this device yet.	尚未为该设备记录指纹。
No modifications have been recorded yet.	尚未记录任何修改。
No modifications recorded.	未记录任何修改。
No post-restart document has been read. Nothing is claimed accepted.	尚未读取重启后的文档。没有任何内容被声称为已接受。
No trusted backup exists yet.	尚无受信任的备份。
Not re-read	未重新读取
Off	关
On	开
Only fields that were re-read after a restart are claimed accepted. A value in the file does not prove the system uses it.	只有在重启后重新读取过的字段才会被声称为已接受。文件中的值并不能证明系统实际在使用它。
Personal Translator slot	个人翻译插槽
Post-Modification Acceptance	修改后验收
Product type	产品类型
Re-read the device after a restart and check what actually stuck.	重启后重新读取设备，检查实际生效了什么。
Read the device first to analyze a proposal.	请先读取设备，再分析方案。
Read the device first to capture its fingerprint.	请先读取设备，再记录其指纹。
Read the device first to score its health.	请先读取设备，再评估其健康状况。
Recorded %@ · Digest %@	已记录 %@ · 摘要 %@
Region code	地区码
Reverted	已还原
Reverted: %@	已还原：%@
Safe to stage	可以暂存
Safe to stage: %d features, %d warnings.	可以暂存：%d 个功能，%d 个警告。
Safe to stage: %d features, no findings.	可以暂存：%d 个功能，无发现。
Save current fingerprint	保存当前指纹
System Health Score	系统健康评分
Target %@ · Now %@	目标 %@ · 当前 %@
The change history could not be saved. No system changes were made.	无法保存更改历史。未做任何系统更改。
The device fingerprint could not be read. No system changes were made.	无法读取设备指纹。未做任何系统更改。
The device fingerprint could not be saved. No system changes were made.	无法保存设备指纹。未做任何系统更改。
The document could not be serialized and verified.	文档无法序列化与验证。
The fingerprint is stored only on this device, in the app's own history. It is never sent anywhere.	指纹仅保存在本设备上，位于 App 自身的历史记录中，绝不会发送到任何地方。
The recorded support scope may no longer apply. Re-verification is needed before staging.	已记录的支持范围可能不再适用。暂存前需要重新验证。
The stored fingerprint belongs to a different device. It was not used.	存储的指纹属于另一台设备，未被使用。
This device's real capabilities and build, recorded locally with a SHA-256 digest.	该设备的真实能力与构建信息，本地记录并附 SHA-256 摘要。
This score is a diagnostic summary only. It does not guarantee safety or that any feature will work.	此评分仅为诊断性汇总，不保证安全，也不保证任何功能一定可用。
Trusted backup	受信任的备份
Unreadable	无法读取
eSIM	eSIM
eSIM green-tea	eSIM 绿茶
eSIM not-green-tea	eSIM 非绿茶
iOS version	iOS 版本
The device could not be identified, so its fingerprint was not saved.	无法识别设备，因此未保存其指纹。
%d errors, %d warnings, %d notes	%d 个错误，%d 个警告，%d 条提示
%d fields could not be re-read.	有 %d 个字段无法重新读取。
A backup file is missing from disk.	磁盘上缺少一个备份文件。
A read attempt failed.	一次读取尝试失败了。
A restore attempt failed.	一次恢复尝试失败了。
A suggested fix is a suggestion, not a guarantee. It may not work on this device.	建议的修复方法只是建议，不是保证，在这台设备上可能无效。
A verified backup is from a different cache generation than the current document.	一个已验证的备份来自与当前文稿不同的缓存世代。
A write attempt did not verify.	一次写入尝试未能通过验证。
Apple Intelligence slot could not be resolved	无法定位 Apple 智能插槽
Backup could not be verified	备份无法通过验证
Backup file is missing	备份文件缺失
Backup is from a different cache generation	备份来自不同的缓存世代
Backup “%@” — cache layout does not match the current document.	备份“%@”——缓存布局与当前文稿不匹配。
Backup “%@” — file not found.	备份“%@”——找不到文件。
Backup “%@” — verification failed.	备份“%@”——验证失败。
Backups exist, but none has been verified in this session.	已有备份，但本次会话中尚未验证任何一个。
Backups have not been verified	备份尚未验证
Cache integrity needs attention	缓存完整性需要注意
Cause not yet determined.	原因尚未确定。
Check whether this model is in the supported list, and re-read the device.	请确认该机型是否在支持列表中，并重新读取设备。
Compatibility could not be determined for this device.	无法确定此设备的兼容性。
Compatibility is unknown	兼容性未知
Confirm the device was restarted after applying, then re-read and check the acceptance report. If the region keeps reverting, restore from a verified backup.	请确认应用后设备已重新启动，然后重新读取并查看验收报告。如果地区仍在还原，请从已验证的备份恢复。
Create a backup before changing anything.	在更改任何内容之前，请先创建备份。
Create a fresh backup before changing anything. This record cannot be used to restore.	在更改任何内容之前，请先创建一个新的备份。此记录无法用于恢复。
Create a fresh backup on this build. Treat a restore from this backup as review-required.	请在此构建上创建一个新的备份。从此备份恢复时需要复核。
Device changed — support scope needs re-verification	设备已更改——支持范围需要重新验证
Device identity or build changed since the last fingerprint.	自上次记录指纹以来，设备标识或构建已更改。
Device not read yet	尚未读取设备
Device state changed since the last fingerprint	自上次记录指纹以来设备状态已更改
Device values changed between the stored fingerprint and the current read.	在已存储的指纹与当前读取之间，设备值发生了变化。
Do not restore from this backup. Create a fresh backup, and keep the failed file for inspection.	请勿从此备份恢复。请创建一个新的备份，并保留失败的文件以供检查。
Do not retry the write blindly. Re-read the device to see its current state first.	请勿盲目重试写入。请先重新读取设备，查看其当前状态。
Error	错误
Evidence	证据
Hardware-identity change refused	已拒绝更改硬件标识
Live system disagrees with the file	实时系统与文件值不一致
Modification risk needs attention	修改风险需要注意
No action is needed unless the change was unexpected — then review the change history.	除非该更改出乎意料，否则无需采取行动——如有意外，请查看更改历史。
No backup has been created yet.	尚未创建任何备份。
No backups yet	暂无备份
No issues were found in the available data.	在现有数据中未发现问题。
No read has happened yet, so there is nothing to diagnose.	尚未进行任何读取，因此无可诊断。
Note	提示
On native Apple Intelligence hardware, skip this item: the native slot stays off. Otherwise use the repair path, then re-read after a restart.	在原生支持 Apple 智能的硬件上，请跳过此项：原生插槽保持关闭。否则请使用修复路径，然后在重新启动后重新读取。
Re-read after a restart and check the live probe again.	请在重新启动后重新读取，并再次检查实时检测。
Re-read the device and check the restore log. If the device is in an unwanted state, restore from a verified backup.	请重新读取设备并查看恢复日志。如果设备处于不希望的状态，请从已验证的备份恢复。
Re-read the device and check whether the fields can be read then.	请重新读取设备，查看届时是否可以读取这些字段。
Re-read the device and check whether the integrity checks pass then.	请重新读取设备，查看届时完整性检查是否通过。
Re-read the device. If it keeps failing, note the model and iOS minor version — the layout may not be resolvable on this build.	请重新读取设备。如果仍然失败，请记下机型和 iOS 小版本号——此构建上的布局可能无法解析。
Re-verify support on this build before staging anything.	在暂存任何内容之前，请在此构建上重新验证支持情况。
Read failed	读取失败
Read the device first to diagnose faults.	请先读取设备以诊断故障。
Read the device to see its current state.	请读取设备以查看其当前状态。
Region reverted after restart	重新启动后地区已还原
Remove hardware-identity fields from the proposal.	请从方案中移除硬件标识字段。
Restore failed	恢复失败
Review the change history and the Modified Values report. If a change was unwanted, restore from a trusted backup.	请查看更改历史和“已修改的值”报告。如果某项更改并非所需，请从受信任的备份恢复。
Run backup verification before relying on a backup.	在依赖备份之前，请先运行备份验证。
Smart Fault Diagnosis	智能故障诊断
Some device values changed since the fingerprint was captured.	自记录指纹以来，一些设备值已更改。
Some fields could not be re-read	部分字段无法重新读取
Suggested fix	建议的修复方法
The CacheData slot for this key cannot be located on this device's layout. On native Apple Intelligence hardware the slot is natively off, while the CacheExtra key can be staged on — the two are separate values.	在此设备的布局上无法定位此键对应的 CacheData 插槽。在原生支持 Apple 智能的硬件上，该插槽原生为关闭，而 CacheExtra 键可以暂存为开启——两者是相互独立的值。
The CacheData slot for this key could not be located.	无法定位此键对应的 CacheData 插槽。
The backup file is no longer on disk.	备份文件已不在磁盘上。
The backup was written from a different cache generation.	该备份写入自不同的缓存世代。
The cache integrity checks did not all pass.	缓存完整性检查并未全部通过。
The cache layout could not be resolved on this model and OS build, so eSIM staging was refused by the guard.	在此机型和系统构建上无法解析缓存布局，因此防护机制拒绝了 eSIM 暂存。
The eSIM cache layout could not be resolved on this device.	无法解析此设备上的 eSIM 缓存布局。
The file failed its byte-count, digest or plist check.	该文件未通过字节数、摘要或 plist 检查。
The file holds the staged value, but the live system returns a different answer. A value in the file does not prove the system uses it.	文件保存的是暂存值，但实时系统返回了不同的答案。文件中有某个值，并不能证明系统正在使用它。
The live probe did not answer for these keys: acceptance is based on the file value only.	实时检测未回答这些键：验收仅基于文件值。
The live system answer disagrees with the file value.	实时系统的答案与文件值不一致。
The modification-risk checks did not all pass.	修改风险检查并未全部通过。
The product type, OS build, cache layout or slot count changed since the fingerprint was captured, so the previously recorded support scope may no longer apply.	自记录指纹以来，产品类型、系统构建、缓存布局或插槽数量已更改，因此此前记录的支持范围可能不再适用。
The proposal touched a hardware-identity field. Staging it is refused by design: changing such a field can break Face ID or make the system discard the whole cache at boot.	该方案触及了硬件标识字段。按设计会拒绝暂存：更改此类字段可能破坏面容 ID，或导致系统在启动时丢弃整个缓存。
The region code is back to its original value in the re-read document.	在重新读取的文稿中，地区代码已恢复为原值。
The system rebuilt the cached region value on restart instead of keeping the staged value. This has been observed on iPhone 17 Pro Max (A3527): the region returned to CH after a restart.	系统在重新启动时重建了缓存的地区值，而没有保留暂存值。这一情况已在 iPhone 17 Pro Max（A3527）上观察到：重新启动后地区恢复为 CH。
Try reading again. If it keeps failing, check the App Group and signing state.	请重试读取。如果仍然失败，请检查 App Group 和签名状态。
Warning	警告
What went wrong, why, and what to try — from real readings only.	出了什么问题、为什么、以及可以尝试什么——仅基于真实读取。
Write did not verify	写入未能通过验证
Write, restore and guard events are not recorded yet.	写入、恢复和防护事件尚未记录。
eSIM layout could not be resolved	无法解析 eSIM 布局
%d members	%d 个成员
%d members are no longer in the catalog.	有 %d 个成员已不在预设库中。
%d verified models	%d 个已验证机型
A combination cannot contain the same preset twice.	一个组合不能两次包含同一个预设。
All	全部
Applies to	适用范围
Category	分类
Check Result	检查结果
China-market devices	中国大陆市场设备
Choose at least one preset.	请至少选择一个预设。
Choose members	选择成员
Combination name	组合名称
Conflicts	冲突
Custom Combinations	自定义组合
Dependencies	依赖
Eligibility	适用情况
Favorites first	收藏优先
Give the combination a name.	请给组合起个名字。
Group	组
High	高
Hypothesis	假设
Low	低
Medium	中
Members	成员
Minimum system	最低系统
New Combination	新建组合
No combinations yet.	暂无自定义组合。
No presets match this search.	没有符合搜索条件的预设。
Not verified	未验证
Observed	实测
Preset Catalog	智能预设库
Read the device first to see eligibility on this device.	请先读取设备，以查看本机上的适用情况。
Restore method	恢复方式
Risk	风险
Risk level	风险等级
Save Combination	保存组合
Search presets…	搜索预设…
Search, filter and save presets — from the catalog only.	搜索、筛选并收藏预设——仅基于预设库。
Simulation can proceed	模拟可继续
Source code	源码
The combinations could not be read. No system changes were made.	无法读取组合。未做任何系统更改。
The combinations could not be saved and verified. No system changes were made.	无法保存并验证组合。未做任何系统更改。
The favorites could not be read. No system changes were made.	无法读取收藏。未做任何系统更改。
The favorites could not be saved and verified. No system changes were made.	无法保存并验证收藏。未做任何系统更改。
These combinations belong to a different device.	这些组合属于另一台设备。
These combinations use a newer format this version cannot read.	这些组合使用了此版本无法读取的新格式。
These favorites belong to a different device.	这些收藏属于另一台设备。
These favorites use a newer format this version cannot read.	这些收藏使用了此版本无法读取的新格式。
This combination is a plan only. It is not connected to staging or applying.	此组合仅为计划，未连接暂存或套用。
Unknown preset: %@	未知预设：%@
Known cases	已知案例
iPad hardware	iPad 硬件
%d of 32 characters	%d / 32 个字符
%lld files	%lld 个文件
A custom preset cannot contain the same preset twice.	自定义预设不能两次包含同一预设。
A preset name is 1–32 characters.	预设名称为 1–32 个字符。
All Tools cards are hidden. Re-enable them in System Personalization.	工具页卡片已全部隐藏，请在系统个性化重新开启。
App Cache	应用缓存
App cache cleared.	应用缓存已清理。
Application Support	应用支持文件
Available	可用
Battery	电池
Battery health, cycle count and capacity are not available through public iOS APIs.	电池健康、循环次数与容量无法通过 iOS 公开 API 获取。
Battery level	电量
Battery state	电池状态
Battery, app cache, connection status and the operation log — read-only.	电池、应用缓存、连接状态与操作日志——仅读取。
Cache Read	缓存读取
Caches	缓存
Catalog Sort	目录排序
Charging	充电中
Clear App Cache	清理应用缓存
Connection Status	连接状态
Custom Presets	自定义预设
Custom presets are plans only. They are not connected to staging or applying.	自定义预设仅为计划，未连接暂存或套用。
Custom presets, catalog sort and Tools page cards — saved on this device only.	自定义预设、目录排序与工具页卡片——仅保存在本机。
Delete this custom preset?	删除此自定义预设？
Describe what this preset does.	请描述此预设的作用。
Description	描述
Diagnostics Expansion	诊断扩展
Edit	编辑
Explain the risk of this preset.	请说明此预设的风险。
Full	已充满
Give the custom preset a name.	请给自定义预设起个名字。
Last Read	上次读取
New Custom Preset	新建自定义预设
No custom presets yet.	暂无自定义预设。
No operation events recorded yet.	尚未记录任何操作事件。
OS Build	系统构建
Operation Log	操作日志
System Personalization	系统个性化
Personalization Settings	个性化设置
Preset Name	预设名称
Read %lld bytes from the device.	从设备读取了 %lld 字节。
Read succeeded	读取成功
Read the device first to check this preset.	请先读取设备以检查此预设。
Read: %lld bytes	已读取：%lld 字节
Refusing to clear a directory that is not the app's Caches directory.	拒绝清理非本应用 Caches 的目录。
Restore succeeded	还原成功
Risk Reason	风险原因
Save Changes	保存更改
Save Custom Preset	保存自定义预设
Sort by Category	按分类排序
Sort by Name	按名称排序
Sort by Risk	按风险排序
Temporary	临时文件
The app cache could not be cleared.	应用缓存无法清理。
The custom presets could not be read. No system changes were made.	自定义预设无法读取，未做任何系统更改。
The custom presets could not be saved and verified. No system changes were made.	自定义预设无法保存并验证，未做任何系统更改。
The settings could not be read. Defaults are used.	设置无法读取，已使用默认值。
The settings could not be saved and verified. No system changes were made.	设置无法保存并验证，未做任何系统更改。
These custom presets belong to a different device.	这些自定义预设属于另一台设备。
These custom presets use a newer format this version cannot read.	这些自定义预设使用了本版本无法读取的新格式。
These settings belong to a different device.	这些设置属于另一台设备。
These settings use a newer format this version cannot read.	这些设置使用了本版本无法读取的新格式。
This clears only this app's own Caches directory. It never touches system caches.	仅清理本应用自己的 Caches 目录，绝不触碰系统缓存。
Total	合计
Unplugged	未充电
Wallpaper and Launch Images	壁纸与启动图
Write, restore and guard events are not recorded yet: the only hook points are inside the write path, which this version must not touch.	写入、还原与守卫事件尚未记录：唯一的接入点在写入路径内部，本版本不得触碰。
iOS offers no public API for an app to change the system wallpaper or another app's launch image. Save an image to Photos and set it manually.	iOS 未提供公开 API 供 App 更改系统壁纸或他 App 的启动图。请把图片保存到相册后手动设置。
Custom Home Screen Name	自定义桌面名称
Choose Preview Icon	选择预览图标
App Icon & Name · Preview Only	应用图标与名称 · 仅预览
Preview only. This does not change the installed app, its Home Screen icon, SpringBoard, or LaunchServices.	仅预览，不会修改已安装的 App、其桌面图标、SpringBoard 或 LaunchServices。
Use 1–32 characters without control characters.	请使用 1–32 个字符，且不含控制字符。
Native write capability: Unknown — not verified	原生写入能力：未知 — 未验证
This image is empty.	这张图片是空的。
This image is too large. Choose an image under %d MB.	这张图片太大了，请选择小于 %d MB 的图片。
This image format is not supported. Use PNG, JPEG, or HEIC.	不支持这种图片格式，请使用 PNG、JPEG 或 HEIC。
This image is too large in pixels. Choose an image up to %d pixels on its longest side.	这张图片像素太大了，请选择最长边不超过 %d 像素的图片。
Image: %@ · %d × %d · %d KB	图片：%@ · %d × %d · %d KB
Crop	裁剪
Square	正方形
Custom	自定义
Crop inset	裁剪边距
Corner radius	圆角半径
Undo	撤销
Save Draft	保存草稿
Load Draft	读取草稿
Reset	重置
Draft saved.	草稿已保存。
Draft loaded.	草稿已读取。
No draft found.	未找到草稿。
Full Image	完整
Diagnostics Summary	诊断摘要
Health, simulation and recorded changes at a glance. Details are on the pages below.	健康评分、模拟结果与已记录的更改一目了然，详情见下方页面。
Health Score	健康评分
Simulation	模拟
Recorded Changes	已记录的更改
Passed	通过
Read the device first to see the diagnostics summary.	先读取设备，再查看诊断摘要。
All tools	全部工具
Device Overview	设备概览
%d changes	%d 项更改
Sort	排序
Device-specific results are available after reading the device.	读取设备后可查看设备专属结果。
Browse, search and organize every preset.	浏览、搜索并整理全部预设。
Common Features	常用功能
Most-used presets at a glance.	常用预设一览。
Apple Intelligence & eSIM	Apple 智能与 eSIM
Security Diagnosis	安全诊断
Backup & Restore	备份与恢复
Preset Management	预设管理
More Tools	更多工具
Smart Unlock	智能解锁
Modified Records	修改记录
Advanced Tools	高级工具
Feature Catalog	功能目录
Search features…	搜索功能…
All Categories	全部分类
Favorites	收藏
Recent	最近使用
Hide	隐藏
Restore Defaults	恢复默认
Manage	管理
Custom Order	自定义顺序
No features match this search.	没有符合此搜索的功能。
Show	显示
No favorites yet. The four preset groups are shown instead.	暂无收藏，改为显示四个预设组合。
Natively supported	原生支持
Modifiable	可修改
Enabled	已启用
Needs restart	需要重启
Unverified	未验证
Compatibility Status	兼容性状态
Detection evidence	检测依据
Already supported on this device — no change needed.	本设备已原生支持，无需修改。
Not offered on this device	未向此设备提供
Audio Intelligence is staged on native Apple Intelligence hardware, but the native slot reads off. Whether to skip it is still undecided — nothing was changed.	音频智能已在原生 Apple 智能设备上暂存，但原生插槽读数为关闭。是否跳过尚未决定——未做任何更改。
History & Restore	历史与恢复
Staged value	已暂存的值
Can restore	可恢复
Restore this change?	恢复此项更改？
Confirm Restore	确认恢复
Device identity	设备身份
File integrity	文件完整性
Backup source	备份来源
System compatibility	系统兼容性
No verified backup file for this change.	此项更改没有已验证的备份文件。
Verified backup on file.	已有已验证的备份文件。
This device	本设备
Another device	其他设备
Before / after	修改前 / 修改后
The whole device file is replaced by the backup.	整个设备文件将被备份替换。
A check failed. The restore cannot proceed until it is resolved.	有一项检查未通过。在解决之前无法继续恢复。
Check the preview above, then confirm to restore the whole backup.	请检查上方预览，然后确认以恢复整个备份。
Technical Sources	技术来源
Third-Party Licenses	第三方许可证
Full Source Code	完整源代码
Author	作者
Relationship	使用关系
Key Technology	关键技术
Shipped in IPA	是否随 IPA 分发
Yes	是
No	否
Original code base	原始代码基础
Bundled code	直接集成的代码
Adapted code	改编的代码
Reused data	复用的数据
Design reference	设计参考
Research reference	研究参考
Test tool	测试工具
Build tool	构建工具
LilaShift is an unofficial enhancement project. It is not affiliated with Apple or any upstream project.	紫序是非官方增强项目，与 Apple 及各上游项目均无官方关联。
Modifying device features carries compatibility and data risks. Back up your device before applying changes.	修改设备功能存在兼容性和数据风险，应用更改前请备份设备。
The complete source code is provided under the applicable open-source licenses.	完整源代码依据适用的开源许可证提供。
The enhanced version is distributed under the GNU GPL v3.0. Its complete corresponding source is distributed with the release.	增强版遵循 GNU GPL v3.0 许可，发布时同时提供完整的对应源代码。
No license stated	未声明许可证
Tap a project for its author, relationship, key technology, license and source link.	点开一个项目可查看其作者、使用关系、关键技术、许可证与源码链接。
License texts shown here are bundled with the app. Research references and development tools are MIT- or GPL-licensed at their upstream repositories; their texts are not bundled because their code is not shipped in the app.	此处的许可证文本随应用一同分发。仅供研究参考的项目和开发工具遵循各自上游仓库的 MIT 或 GPL 许可。它们的代码未随应用分发，因此未附相应的许可证文本。
Restart Device	重启设备
Restart Your Device	重新启动设备
Some changes need a device restart to take effect. LilaShift cannot restart SpringBoard itself. Please restart your device manually: hold the side button and a volume button, then slide to power off, or use Settings → General → Shut Down.	部分更改需要重启设备才能生效。紫序无法自行重启 SpringBoard，请手动重启设备：按住侧边按钮和任一音量按钮，然后滑动关机；或前往“设置 → 通用 → 关机”。
Suspended	已暂停
Manual Restart	手动重启
LilaShift does not restart SpringBoard itself. After applying changes, restart your device manually if a feature does not appear.	紫序不会自行重启 SpringBoard。应用更改后，若某项功能未出现，请手动重启设备。
Share LilaShift	分享 LilaShift
Pre-release	预发布
Siri AI Mode	Siri AI 模式
Siri AI Mode Only	仅 Siri AI 模式
Enable Siri AI Mode	启用 Siri AI 模式
Restore Siri AI Mode	还原 Siri AI 模式
Switch Siri to AI mode alone — no eSIM, region, or other AI changes.	单独开启 Siri AI 模式，不动 eSIM、地区与其他 AI 能力。
Apple Intelligence is already enabled natively on this device — Siri AI Mode is experimental and usually unnecessary here.	本设备已原生支持 Apple Intelligence——Siri AI 模式是实验性的，通常不需要。
Restore Hardware Identity	恢复硬件标识
A verified original hardware backup matching this device and cache is required.	需要与此设备和缓存匹配的已验证原始硬件备份。
This device's hardware identity could not be verified.	无法验证此设备的硬件标识。
Restore only the original product, board, CPU and model number from this backup. AI and region settings are kept. Restart and test Face ID and dictation afterward.	仅从此备份恢复原始产品、主板、CPU 和型号。AI 与地区设置保持不变。之后请重启并测试面容 ID 与听写。
Clear & Rebuild Cache	清除并重建缓存
Deletes the system cache so iOS rebuilds it from the hardware on restart. A backup is taken first.	删除系统缓存，以便 iOS 在重启时根据硬件重新生成。会先创建备份。
Cache rebuilt. Restart the device to finish.	缓存已重建。请重启设备以完成。
Only a live device cache can be rebuilt. Read the device first.	只能重建实时设备缓存。请先读取设备。
# 1. China Siri voice gateway and Mandarin call screening must use a real IP direct connection (never a proxy)	# 1. 国行 Siri 语音主网关与普通话来电询问必须真实 IP 直连（严禁走代理）
# 2. Apple Intelligence region checks, PCC privacy compute relay and anonymous token issuance (pinned above GEOSITE,apple,DIRECT)	# 2. Apple Intelligence 区域定位校验、PCC 隐私计算中继与匿名令牌签发（置于 GEOSITE,apple,DIRECT 之上）
# 2. Apple Intelligence region checks, PCC privacy compute relay and anonymous token issuance (use a low-concurrency clean US node that supports UDP/QUIC)	# 2. Apple Intelligence 区域定位校验、PCC 隐私计算中继与匿名令牌签发（请使用支持 UDP/QUIC 的低并发干净美区节点）
# 3. Siri ChatGPT extension and visual intelligence (questions + Google image search)	# 3. Siri ChatGPT 扩展与视觉智能（提问 + Google 识图）
A system-level restart record was detected (%@).	检测到一条系统级重启记录（%@）。
Abnormal exit	异常退出
Access was denied.	访问被拒绝。
An app or daemon crashed abnormally.	某个 App 或守护进程异常崩溃。
AppGroup Browser	AppGroup 浏览器
Auditing supervision state…	正在审计监管状态…
Battery Telemetry	电池遥测
Battery health, cycle count and temperature are read from the system powerlog (read-only). They are not available through public iOS APIs. When the firmware does not grant the powerlog, the values are shown as unavailable — never guessed.	电池健康度、循环次数与温度取自系统 powerlog（只读）。公开 iOS API 不提供这些数据；若固件未授予 powerlog 访问权限，将显示为不可用，绝不凭空编造。
Checks whether this device carries a genuine MDM supervision profile or only a leftover fake-supervision residue file. Genuine MDM is never touched. Cleanup deletes only the residue file.	检查本设备是否装有真正的 MDM 监管配置文件，或仅剩一个伪监管残留文件。真正的 MDM 绝不会被触碰；清理仅删除残留文件。
Clean	清理
Clean Fake Supervision Residue	清理伪监管残留
Clean fake supervision residue?	清理伪监管残留？
Copied to the clipboard.	已复制到剪贴板。
Copy	复制
Could not access the App Group.	无法访问 App Group。
Could not create the query handle.	无法创建查询句柄。
Could not create the read-only snapshot: %@	无法创建只读快照：%@
Could not create the symbolic link.	无法创建符号链接。
Could not get write access to the module directory.	无法获取模块目录的写入权限。
Could not get write access to the proxy client's shared container.	无法获取代理客户端共享容器的写入权限。
Could not open the database snapshot: %@	无法打开数据库快照：%@
Could not resolve the system functions.	无法解析系统函数。
Crash Diagnostics	崩溃诊断
Crash, jetsam and panic reports already on this device, read-only. Cleaning deletes only the reports listed here; it never touches system logs.	本设备上已有的崩溃、Jetsam 与内核恐慌报告，只读。清理仅删除下方列出的报告，绝不触碰系统日志。
Crashes	崩溃
Cycle Count	循环次数
Delete All Reports	删除全部报告
Delete all diagnostic reports?	删除全部诊断报告？
Deleted %lld report(s).	已删除 %lld 份报告。
Design Capacity	设计容量
Error code %d	错误代码 %d
Fake Residue	伪监管残留
Fake supervision residue removed. A genuine MDM profile was not touched.	伪监管残留已清除，未触碰真正的 MDM 配置文件。
Format	格式
Generated Rules	已生成的规则
Generated by LilaShift: keeps China Siri and Mandarin call screening on a real-IP direct connection, while routing Apple Intelligence private cloud compute, region checks and visual intelligence to %@.	由 紫序 生成：保持国行 Siri 与普通话来电询问真实 IP 直连，同时将 Apple Intelligence 隐私云计算、区域校验与视觉智能分流至 %@。
Generates routing rules that keep China Siri and Mandarin call screening on a real-IP direct connection, while routing Apple Intelligence private cloud compute, region checks and visual intelligence to your overseas policy group. Generating writes nothing; injection writes one .sgmodule file into the detected proxy client's own shared container.	生成分流规则：让国行 Siri 与普通话来电询问保持真实 IP 直连，同时将 Apple Intelligence 隐私云计算、区域校验与视觉智能分流到你的海外策略组。生成不写入任何内容；注入仅向检测到的代理客户端自有共享容器写入一个 .sgmodule 文件。
Genuine MDM	真正的 MDM
Heavy performance restriction and dimming (Heavy)	重度性能限制与降亮度（重度）
Inject	注入
Inject into Proxy Client	注入到代理客户端
Inject module into this proxy client?	将模块注入此代理客户端？
Injection is only available for the Surge (.sgmodule) format.	注入仅适用于 Surge（.sgmodule）格式。
Jetsam	Jetsam
Jetsam memory protection event	Jetsam 内存保护事件
Keeps China Siri and Mandarin call screening on a real-IP direct connection, while routing Apple Intelligence private cloud compute, region checks and visual intelligence to %@ (make sure the selected US node has udp: true).	保持国行 Siri 与普通话来电询问真实 IP 直连，同时将 Apple Intelligence 隐私云计算、区域校验与视觉智能分流至 %@（请确保所选美区节点已开启 udp: true）。
Kernel panic / watchdog restart	内核恐慌 / 看门狗重启
Largest memory process: %@	占用内存最大的进程：%@
Largest: %@ · Killed: %@	最大：%@ · 已终止：%@
Latest Sample	最新采样
Level	电量
Light thermal intervention (Light / Fair)	轻度温控干预（轻微/一般）
LilaShift China Apple Intelligence & Call Screening Routing	紫序 国行 Apple 智能与来电询问分流
Max Capacity	最大容量
Moderate throttling and frame limiting (Moderate / Serious)	中度降频与限帧（中度/严重）
Module written: %@. Open %@ and enable it in the module list.	模块已写入：%@。请打开 %@ 并在模块列表中启用它。
No CloudConfigurationDetails.plist exists. The device carries no supervision residue.	不存在 CloudConfigurationDetails.plist，本设备没有监管残留。
No crash reports were found.	未找到崩溃报告。
No powerlog samples were found.	未找到 powerlog 采样。
No proxy client was detected. Install Surge, Shadowrocket, Quantumult X, Loon or Stash first.	未检测到代理客户端。请先安装 Surge、Shadowrocket、Quantumult X、Loon 或 Stash。
No reports were deleted.	未删除任何报告。
No shared AppGroup containers were found.	未找到共享 AppGroup 容器。
No shared containers could be read on this device.	在本设备上无法读取任何共享容器。
Nothing was removed. The residue may already be gone, or access was denied.	未删除任何内容。残留可能已不存在，或访问被拒绝。
Only a fake-supervision residue file was found (%@, IsSupervised with no MDM certificate chain). Cleaning it is safe.	仅发现一个伪监管残留文件（%@，只有 IsSupervised，没有 MDM 证书链），清理是安全的。
Only a fake-supervision residue file was found (IsSupervised with no MDM certificate chain). Cleaning it is safe.	仅发现一个伪监管残留文件（只有 IsSupervised，没有 MDM 证书链），清理是安全的。
Organization	组织
Overheat protection threshold triggered (Critical)	已触发过热保护阈值（危急）
Policy Group	策略组
Power	功率
Process crash report (%@)	进程崩溃报告（%@）
Proxy Rules	代理规则
Reading powerlog…	正在读取 powerlog…
Reports	报告
Result	结果
Safari Bookmarks	Safari 书签
Sampled	采样时间
Scan Again	重新扫描
Scanning diagnostic reports…	正在扫描诊断报告…
Scanning shared containers…	正在扫描共享容器…
Share	分享
Shared AppGroup containers on this device, read-only. A container is only listed when its group identity could be verified; browsing never writes or deletes anything.	本设备上的共享 AppGroup 容器，只读。只有能验证组身份的容器才会被列出；浏览绝不写入或删除任何内容。
Stash override rules (.stoverride / YAML)	Stash 覆盖规则（.stoverride / YAML）
State	状态
Summary	摘要
Supervision Audit	监管审计
Surge / Loon / Shadowrocket (.sgmodule)	Surge / Loon / Shadowrocket（.sgmodule）
System	系统
System diagnostic event (%@)	系统诊断事件（%@）
Target path is empty.	目标路径为空。
Temperature	温度
That path still cannot be read and written by this app.	此 App 仍无法读取和写入该路径。
That path still cannot be read by this app.	此 App 仍无法读取该路径。
The diagnostic reports container could not be opened on this system version.	在此系统版本上无法打开诊断报告容器。
The generated module text is empty.	生成的模块文本为空。
The kernel Jetsam mechanism cleared background processes after physical memory ran out.	物理内存耗尽后，内核 Jetsam 机制清理了后台进程。
The kernel refused the sandbox extension token for this path.	内核拒绝了此路径的沙盒扩展令牌。
The powerlog container could not be opened on this firmware.	在此固件上无法打开 powerlog 容器。
The sandbox query was denied.	沙盒查询被拒绝。
The target database does not exist or this app cannot read it: %@	目标数据库不存在，或此 App 无法读取它：%@
The target path does not exist.	目标路径不存在。
Thermal Events	散热事件
Thermal recovered to normal (Nominal)	温度已恢复正常（正常）
This AppGroup does not belong to a known proxy client.	此 AppGroup 不属于已知的代理客户端。
This container is empty or cannot be read.	此容器为空或无法读取。
This deletes only the leftover CloudConfigurationDetails.plist that contains nothing but IsSupervised and OrganizationName. A genuine MDM enrollment is never deleted, and the lock-screen footnote is untouched.	这仅删除那个只包含 IsSupervised 与 OrganizationName 的残留 CloudConfigurationDetails.plist。真正的 MDM 注册绝不会被删除，锁屏脚注也不受影响。
This deletes the crash, jetsam and panic reports listed above. It does not affect system logs or any app data.	这将删除上方列出的崩溃、Jetsam 与内核恐慌报告，不影响系统日志或任何 App 数据。
This device has a genuine MDM supervision profile (%@). It will never be deleted by this feature.	本设备装有真正的 MDM 监管配置文件（%@），本功能绝不会删除它。
This device has a genuine MDM supervision profile. It will never be deleted by this feature.	本设备装有真正的 MDM 监管配置文件，本功能绝不会删除它。
This writes one file (LilaShift-AppleIntelligence-CN.sgmodule) into the proxy client's own shared container. You still need to enable the module inside the proxy app. Removing the file fully reverses it.	这将向代理客户端自有共享容器写入一个文件（LilaShift-AppleIntelligence-CN.sgmodule）。你仍需在代理 App 内启用该模块；删除文件即可完全撤销。
Total Size	总大小
True Health	真实健康度
Unknown process	未知进程
Up	上一级
The app replaced this file. Its existing backup was kept.	该 App 替换了此文件，已保留其现有备份。
The original backup is invalid or belongs to another file. It was kept unchanged.	原始备份无效或属于其他文件，已保持原样。
Asset Tag	资产标签
Asset tag	资产标签
Asset tag applied. Restart the device to see it on the Lock Screen.	资产标签已应用。重新启动设备后即可在锁定屏幕上看到。
Asset tag removed. Restart the device to see the change.	资产标签已移除。重新启动设备后即可看到变化。
Choice	选择
Circular buttons	圆形按钮
Conditional	有条件
Containers with caches	含有缓存的容器
Current Asset Tag	当前资产标签
Custom images for the Phone app keypad buttons, staged the same way as launch images: every replaced file is backed up beside itself and can be restored. This is not a system-wide dialer theme — iOS has no public API for that — it replaces the cached button artwork the Phone app reads. After applying, toggle the appearance or restart the device; never force-quit the Phone app.	为电话 App 拨号盘按钮设置自定义图片，暂存方式与启动图相同：每个被替换的文件都会在旁边备份，之后可以还原。这不是系统级拨号盘主题——iOS 没有提供相关公开 API——它替换的是电话 App 自身读取的缓存按钮图片。应用后请切换外观或重新启动设备；切勿强制退出电话 App。
DeviceSupportsSiriHub is the on-device Siri Hub intent-routing slot. When SiriHub routing is on, enabling Siri AI can hang at “Adding Siri support”, so the staging guard blocks AI staging until it is off. The status below is the live system answer, read-only.	DeviceSupportsSiriHub 是设备端 Siri Hub 意图路由槽位。SiriHub 路由开启时，启用 Siri AI 可能卡在“正在添加 Siri 支持内容”，因此暂存守卫会在关闭它之前阻止 AI 暂存。下方状态是实时系统答案，只读。
Dialer Skin	拨号盘皮肤
Dialer skin applied with some invalid images skipped.	拨号盘皮肤已应用，部分无效图片已跳过。
Dialer skin applied. Toggle the appearance or restart the device to see it.	拨号盘皮肤已应用。请切换外观或重新启动设备查看。
Enable storage preset?	启用存储预设？
Enabling the storage preset can hide apps from the Home Screen. Only continue if you understand this.	启用存储预设可能会从主屏幕隐藏应用。只有理解这一点时才继续。
Every MobileGestalt key the app knows about, with its meaning and the open-source source it was verified against. Nothing here is guessed.	本 App 已知的所有 MobileGestalt 键，附含义与核实过的开源来源。这里没有任何猜测内容。
Export All	全部导出
Export Bookmarks	导出书签
Export Selected	导出所选
Import Theme	导入主题
Installation	安装方式
Key: waGD2UTpntjbDXD1r3oALQ. Not present in the 1.1.1 key set.	键：waGD2UTpntjbDXD1r3oALQ。1.1.1 键集合中没有。
MobileGestalt Keys	MobileGestalt 键
Model Cache Probe	模型缓存探测
No Voice Memos recordings were found.	未找到语音备忘录录音。
No backed-up keypad originals were found.	未找到已备份的拨号盘原始图片。
No model caches found here.	此处未找到模型缓存。
Only the readable system translation, voice-memo transcription and visual-analysis container caches are counted. The Apple Intelligence core model weights live in the MobileAsset read-only volume managed by protected daemons, so this probe does not and cannot report them.	仅统计可读的系统翻译、语音备忘录转录与视觉分析容器缓存。Apple Intelligence 核心模型权重位于受保护守护进程管理的 MobileAsset 只读卷中，因此本探测无法报告它们。
Original keypad images restored. Toggle the appearance or restart the device to see them.	已还原原始拨号盘图片。请切换外观或重新启动设备查看。
Preset Lab	预设实验室
Probe Again	再次探测
Probing model caches…	正在探测模型缓存…
Restore Originals	还原原始图片
Scanning recordings…	正在扫描录音…
SiriHub Guard	SiriHub 守卫
SiriHub Routing	SiriHub 路由
SiriHub routing is off. Siri AI staging is not blocked by this guard.	SiriHub 路由已关闭。此守卫不会阻止 Siri AI 暂存。
SiriHub routing is on. Enabling Siri AI while SiriHub is on can hang at “Adding Siri support”. Turn SiriHub off first, then try again.	SiriHub 路由已开启。SiriHub 开启时启用 Siri AI 可能卡在“正在添加 Siri 支持内容”。请先关闭 SiriHub，然后重试。
Staged changes	已暂存的更改
System Version	系统版本
The Phone app container could not be opened on this device.	无法在此设备上打开电话 App 容器。
The Voice Memos container could not be opened on this device.	无法在此设备上打开语音备忘录容器。
The asset tag could not be applied on this device.	无法在此设备上应用资产标签。
The asset tag could not be removed on this device.	无法在此设备上移除资产标签。
The asset tag is the text shown at the bottom of the Lock Screen (for example an owner or organization label). It is stored in the device-configuration plist and can be removed again at any time.	资产标签是显示在锁定屏幕底部的文字（例如所有者或组织标识）。它保存在设备配置 plist 中，随时可以移除。
The live SiriHub probe could not answer on this device, so SiriHub routing is unverified. Staging is not blocked on an unverified probe.	实时 SiriHub 探测无法在此设备上作答，因此 SiriHub 路由未验证。未验证的探测不会阻止暂存。
Theme imported. Review the images, then tap Apply.	主题已导入。请检查图片，然后点击“应用”。
Total files	文件总数
Total size	总大小
Try presets here before applying them. Staging a preset only marks it for the next apply; nothing is written until you tap Apply, which runs the same review, backup and readback as the main preset page. Groups and virtual entries are not listed here — they have their own apply paths.	先在这里试用预设，再应用。暂存预设只是为下一次应用做标记；在点击“应用”之前不会写入任何内容，应用时会执行与主预设页相同的检查、备份与回读。分组与虚拟条目不在此处列出——它们有各自的应用路径。
Unknown duration	未知时长
Voice Memo Export	语音备忘录导出
Which Apple Intelligence model caches are actually present on this device, read-only. The probe reports only what it finds — it never guesses a model is present.	此设备上实际存在哪些 Apple Intelligence 模型缓存，只读。探测仅报告实际找到的内容——绝不会猜测某个模型存在。
Your own Voice Memos recordings, read-only. Only the recordings the app can legitimately reach through the Voice Memos container are listed; nothing is deleted or modified. Export writes a ZIP of the selected recordings so you can share or back them up.	你自己的语音备忘录录音，只读。仅列出本 App 通过语音备忘录容器合法访问的录音；不会删除或修改任何内容。导出会将所选录音打包为 ZIP，方便分享或备份。
This build was not verified device-by-device on real hardware. The matrix below states the designed support range from the repository source and documentation, not a per-device test result. Anything marked “unverified” has not been confirmed on a real device with this build.	本版未在真机上逐机型验证。下表是根据仓库源码与文档得出的设计支持范围，不是逐机型测试结果。标为“未验证”的项表示尚未用本版在真机上确认。
Spatial Audio Recording	空间音频录制
Enable spatial audio recording in Voice Memos.	在语音备忘录中启用空间音频录制。
Responsive Shutter	灵敏快门
Lower the camera shutter-to-imaging latency for instant capture.	降低相机快门到成像的延迟，实现即时拍摄。
Hypertension Notifications	高血压通知
Enable hypertension trend evaluation and notifications in the Health app.	在健康 App 中启用高血压趋势评估与通知。
Could not read any recording audio file.	无法读取任何录音音频文件。
Files	文件
Size	大小
Remove	移除
Search keys	搜索键名
Search presets	搜索预设
Light	浅色
Dark	深色
Keypad appearance	拨号盘外观
App Audio Library	应用音频库
Apps that already have notification sounds or audio files	这里列出包含通知音或音频文件的 App
Existing Audio	已有音频
No Notification Sounds	未找到通知音
Play Current Audio	试听当前音频
Play Replacement	试听替换音频
Choose Audio	选择音频
Restore Original Audio	还原原始音频
Restore Audio	还原音频
Original audio restored.	已恢复原始音频。
Audio replaced.	已替换音频。
Not every sound listed is the current notification sound. Preview the sounds before replacing one.	列表中的音频不一定是当前通知音，可先试听，确认后再替换。
Some folders could not be read or the scan limit was reached.	部分目录无法读取，或已达到扫描上限。
Choose notification audio shorter than 30 seconds and smaller than 32 MB.	请选择短于 30 秒且小于 32 MB 的通知音频。
This audio format is not supported.	不支持此音频格式。
This format cannot be converted. Import audio with the same format, sample rate and channel count.	此格式暂不支持转换，请导入格式、采样率及声道数相同的音频。
Enter the notification sound's exact filename, including its extension.	请输入通知铃声的完整文件名，包含扩展名。
A file with this name already exists. Select it from the list to replace it.	同名文件已存在，请从列表中选择后替换。
No saved original was found for this sound. The app may have replaced it after the last edit.	找不到这个音频的原始备份，App 可能在编辑后替换了它。
Replace an app's notification sounds with your own audio.	用自己的音频替换 App 的通知音。
Nature	自然
City	城市
Abstract	抽象
Minimal	极简
Gradient	渐变
Other	其他
Portrait	竖向
Landscape	横向
Wallpaper	壁纸
This wallpaper already exists. Import it again to make a copy.	此壁纸已存在。再次导入可创建副本。
The wallpaper could not be saved and verified. Try again.	无法保存并验证此壁纸。请重试。
This wallpaper is damaged. Delete it and import it again.	此壁纸已损坏。请删除后重新导入。
Give the wallpaper a name of 1–64 characters.	请为壁纸设置一个 1–64 个字符的名称。
This iOS version blocks the mechanism. iOS 27.2.1 is no longer signed, so downgrading back is no longer possible. Do not upgrade further.	此 iOS 版本已封堵该机制。iOS 27.2.1 已停止签名，无法再降级回去。请勿继续升级。
The iOS build could not be confirmed, so the monitor cannot tell whether the mechanism is granted on this version.	无法确认 iOS 构建版本，因此监控器无法判断此版本是否允许使用该机制。
Supported: iOS 27.3 beta 1 and earlier (builds before 24C5049d).	支持：iOS 27.3 beta 1 及更早版本（早于 24C5049d 的构建）。
Builds from 24C5049d on are blocked; newer trains are blocked until the threshold is reviewed.	从 24C5049d 开始的构建已被阻止；在重新审查阈值之前，更高版本分支也会被阻止。
Build %@: blocked fail-closed — it is from a newer train than the reviewed threshold (24C5049d, iOS 27.3 beta 2), and support for this train has not been reviewed. %@	构建 %@：为安全起见已阻止——它属于比已审查阈值（24C5049d，iOS 27.3 beta 2）更新的版本分支，此分支的支持情况尚未审查。%@
Build %@: blocked — it is at or past 24C5049d (iOS 27.3 beta 2), where Apple blocked the mechanism. %@	构建 %@：已阻止——它等于或晚于 24C5049d（iOS 27.3 beta 2），Apple 已从该版本起封堵此机制。%@
The supported range could not be confirmed for this build.	无法确认此构建是否在支持范围内。
Verify integrity	验证完整性
Verify device identity	验证设备身份
Check iOS version	检查 iOS 版本
Preview changes	预览更改
Back up first	先备份
Write changes	写入更改
Read back and verify	回读并验证
Report	报告
Not run:	未执行：
integrity verification failed	完整性验证失败
This is a legacy backup with no recorded digest, so its integrity cannot be verified. No system changes were made.	这是未记录摘要的旧版备份，因此无法验证其完整性。未对系统进行任何更改。
legacy backup without explicit confirmation	旧版备份未经明确确认
Legacy backup — integrity not verified (no digest recorded).	旧版备份——完整性未经验证（未记录摘要）。
backup file not found	未找到备份文件
cache layout differs from this device	缓存布局与此设备不一致
This backup does not belong to this device.	此备份不属于本设备。
device identity mismatch	设备身份不匹配
This device.	本设备。
This iOS version blocks the mechanism.	此 iOS 版本已封堵该机制。
iOS version blocks the mechanism	iOS 版本已封堵该机制
iOS build could not be confirmed	无法确认 iOS 构建版本
restore preview has a failed check	恢复预览中有检查未通过
Restore preview checked.	恢复预览已检查。
pre-write backup failed	写入前备份失败
Backup saved.	备份已保存。
Pre-write backup missing. No system changes were made.	缺少写入前备份。未对系统进行任何更改。
pre-write backup missing	缺少写入前备份
restore execution failed	恢复执行失败
read-back mismatch	回读结果不一致
read-back failed	回读失败
Readback: verified.	回读：已验证。
Restore complete.	恢复完成。
Every database key, live: the first-read value, the staged value, and the live system answer side by side. A difference means a change is staged, or the live answer disagrees with it.	实时查看数据库中的每个键：并排显示首次读取值、暂存值和系统实时返回值。有差异表示更改已暂存，或系统实时返回值与其不一致。
Differences only	仅显示差异
Live values read at	实时值读取时间
stale	已过期
No monitor data yet — tap Refresh.	暂无监控数据——请点击刷新。
No keys match this filter.	没有符合此筛选条件的键。
MG Monitor	MG 监控
Not granted on this iOS version.	此 iOS 版本不允许使用。
build	构建
The iOS build could not be confirmed.	无法确认 iOS 构建版本。
Absent	不存在
Live	实时
Slot	槽位
Native baseline	原生基线
The live answer disagrees with the native baseline.	实时返回值与原生基线不一致。
Export this plist?	导出此 plist？
Export De-identified	去标识化导出
Export Full	完整导出
The full file contains this device's UDID and serial number. Anyone with the file can identify this device. De-identified removes the UDID, serial number and chip ID; the de-identified file cannot be restored.	完整文件包含本设备的 UDID 和序列号。任何持有该文件的人都能识别本设备。去标识化会移除 UDID、序列号和芯片 ID；去标识化后的文件不能用于恢复。
Diagnostics Centre	诊断中心
App Archive & Cache	应用存档与缓存
Wallpaper Library	壁纸库
Your own images: crop, convert, save to Photos.	处理自己的图片：裁剪、转换并保存到相册。
The export is not a dictionary plist.	导出内容不是字典类型的 plist。
The export is too large to de-identify safely.	导出内容过大，无法安全脱敏。
The export is nested too deeply to de-identify safely.	导出内容嵌套层级过深，无法安全脱敏。
The export has too many entries to de-identify safely.	导出内容条目过多，无法安全脱敏。
The de-identified export is too large to share.	脱敏后的导出内容过大，无法分享。
The de-identified export failed its safety check and was not shared.	脱敏导出未通过安全检查，未予分享。
Export cancelled.	导出已取消。
Export discarded.	导出已丢弃。
Discard	丢弃
Share Anyway	仍然分享
Some recordings could not be exported	部分录音无法导出
Preparing export…	正在准备导出…
Exported	已导出
Some temporary export files could not be removed	部分临时导出文件无法删除
Legacy backup on file — integrity not verified (no digest recorded).	已保存旧版备份——完整性未经验证（未记录摘要）。
Own Documents	本应用文稿
Own Cache	本应用缓存
App Group Data	App Group 数据
Shared Inbox	共享收件箱
Picked File	所选文件
The archive manifest does not match its contents.	存档清单与其内容不一致。
The archive entry does not match its recorded digest.	存档条目与其记录的摘要不一致。
The restored file could not be verified.	无法验证恢复后的文件。
Only archive files inside the archives directory can be deleted.	只能删除存档目录内的存档文件。
This archive version is not supported.	不支持此存档版本。
The picked file could not be archived.	无法将所选文件存档。
The archive is missing an entry.	存档中缺少一个条目。
Last Restore Report	上次恢复报告
This is a legacy backup with no recorded digest, so its integrity cannot be proven. Restore only if you trust this file.	这是没有记录摘要的旧版备份，无法证明其完整性。只有在信任此文件时才还原。
Export this backup?	导出此备份？
No issues found.	未发现问题。
Findings	检查结果
Export Report (JSON)	导出报告（JSON）
Export Report (Text)	导出报告（文本）
Exports contain no UDID, serial number or chip ID: the report redacts device identity at construction.	导出内容不含 UDID、序列号或芯片 ID；报告在生成时已移除设备身份信息。
No measurements yet. Durations appear here after a backup, restore, monitor refresh or apply.	暂无测量记录。执行备份、还原、监测刷新或应用更改后，此处会显示耗时。
Performance	性能
Real measured durations of operations on this device. Nothing here is estimated; an operation with no runs has no row.	这里显示本设备上各项操作的实际耗时，不包含估算值；从未执行的操作不会列出。
This report covers the iOS version sentinel, the device read state, the Apple Intelligence chain, monitor differences, the slot baseline, backups, restore reports, the device fingerprint, operation events and monitor staleness. Operation events and restore reports come from this session; the fingerprint comparison needs a stored fingerprint.	本报告涵盖 iOS 版本检查、设备读取状态、Apple 智能链路、监测差异、插槽基线、备份、还原报告、设备指纹、操作事件和监测数据时效性。操作事件与还原报告来自本次会话；指纹比较需要已有保存的指纹。
What This Report Covers	报告涵盖范围
Computing diagnostics…	正在计算诊断结果…
Diagnostics Not Available	诊断不可用
The report could not be computed.	无法生成报告。
Export Failed	导出失败
Runs	执行次数
Last	上次
Mean	平均
Read	读取
Anomaly	异常
The device model is unknown, so scope cannot be checked.	设备型号未知，无法检查适用范围。
This key does not apply to this device model.	此键不适用于此设备型号。
This key is not present in this iOS version.	此 iOS 版本中不存在此键。
This key cannot be read with MGCopyAnswer (it is an IODeviceTree query key).	无法通过 MGCopyAnswer 读取此键；它属于 IODeviceTree 查询键。
No live value: the key may be absent on this device, or the probe returned nothing.	没有实时值：此设备上可能不存在此键，或者探测未返回结果。
Live value is on.	实时值为开启。
Live value is off; this key may be staged.	实时值为关闭；此键可以暂存更改。
Live value is off; this key is read-only.	实时值为关闭；此键为只读。
Live value matches the native default.	实时值与原生默认值一致。
Informational key: the live value is shown, no enabled state applies.	信息键：显示实时值，不适用开启或关闭状态。
The restore did not complete. No system changes were made.	还原未完成，未对系统进行任何更改。
This image could not be converted. Choose another image.	无法转换此图片，请选择其他图片。
This image could not be cropped. Choose another image.	无法裁剪此图片，请选择其他图片。
Home background set. This only changes the background inside LilaShift.	已设置首页背景。这只会更改紫序应用内的背景。
Home background	首页背景
Use Default	使用默认值
Home background: Default lavender	首页背景：默认淡紫色
In-App Home Background	应用内首页背景
The home background only changes LilaShift itself. It never changes the system wallpaper.	首页背景只会更改紫序自身，不会更改系统壁纸。
Import from Photos	从照片导入
Import an Image File	导入图片文件
Category for new imports	新导入项目的分类
PNG, JPEG, or HEIC, up to 5 MB and 4096 pixels on the longest side.	支持 PNG、JPEG 或 HEIC，最大 5 MB，最长边不超过 4096 像素。
Favorites only	仅显示收藏
Import an image to start your library.	导入图片，开始建立你的图库。
LilaShift cannot set the system wallpaper directly. Save an image to Photos, then set it from Photos (Use as Wallpaper) or with the Shortcuts Set Wallpaper action.	紫序无法直接设置系统壁纸。请先将图片保存到照片，再从照片中选择“用作壁纸”，或使用快捷指令的“设定壁纸”操作。
This Device	此设备
Wallpaper not found	未找到壁纸
Name	名称
Favorite	收藏
Details	详情
Orientation	方向
Crop: %d × %d from %d × %d	裁剪：%d × %d，原图 %d × %d
This image is smaller than the device screen. The cropped copy will be upscaled and may look soft.	此图片小于设备屏幕。裁剪副本将被放大，可能略显模糊。
Save Cropped Copy (PNG)	保存裁剪副本（PNG）
Save Cropped Copy (JPEG)	保存裁剪副本（JPEG）
Crop for a Device	按设备裁剪
The crop fills the screen without stretching. The original is kept.	裁剪结果会填满屏幕而不拉伸，原图会保留。
Convert to PNG	转换为 PNG
Convert to JPEG	转换为 JPEG
Use as Home Background	用作首页背景
Save to Photos does not set the system wallpaper. Set it from Photos (Use as Wallpaper) or with the Shortcuts Set Wallpaper action. Home Background only changes LilaShift itself.	保存到照片不会设置系统壁纸。请从照片中选择“用作壁纸”，或使用快捷指令的“设定壁纸”操作。首页背景只会更改紫序自身。
Delete Wallpaper	删除壁纸
This only deletes the image from the LilaShift library.	这只会从紫序图库中删除此图片。
Delete this wallpaper?	删除此壁纸？
The cache layout changed under this edit. No system changes were made.	编辑期间缓存布局发生了变化，未对系统进行任何更改。
The pre-write backup has no recorded digest, so it cannot prove it covers the current device state. No system changes were made.	写入前备份没有记录摘要，无法证明它与设备当前状态一致。未对系统进行任何更改。
The pre-write backup does not match the current device state. No system changes were made.	写入前备份与设备当前状态不匹配，未对系统进行任何更改。
Application Support data is not cache.	Application Support 目录中的数据不是缓存。
Protected: looks like chat, login or account data.	已保护：疑似聊天、登录或账户数据。
The file cannot be deleted.	无法删除此文件。
This permanently deletes the crash, jetsam and panic reports listed above. The deletion cannot be undone — the files are removed, not moved to a recycle bin. iOS will regenerate new reports as crashes happen; deleted reports cannot be recovered. It does not affect any app data.	这会永久删除上方列出的崩溃、jetsam 和 panic 报告。删除操作无法撤销，文件会直接移除，不会进入回收站。iOS 会在以后发生崩溃时生成新报告，但已删除的报告无法恢复。此操作不会影响任何应用数据。
Can be fixed automatically	可以自动修复
Needs confirmation	需要确认
Needs a fresh backup	需要新建备份
Needs a device restart	需要重启设备
Not supported on this system	此系统不支持
Cannot confirm	无法确认
Diagnostics Report	诊断报告
Generated: %@	生成时间：%@
Device: %@	设备：%@
Supported range: %@	支持范围：%@
Summary: %@	摘要：%@
live read at %@	实时读取时间：%@
read failed:	读取失败：
not read yet	尚未读取
This iOS version blocks the mechanism	此 iOS 版本阻止了该机制
Build %@: %@	构建 %@：%@
unknown	未知
MobileGestalt read failed	MobileGestalt 读取失败
The read failed. Re-read the device.	读取失败，请重新读取设备。
Apple Intelligence keys are not staged	Apple 智能键尚未暂存
None of the 7 AI keys is staged, and the live answers show them off.	7 个 AI 键均未暂存，设备的实时回报也显示它们处于关闭状态。
Stage the AI preset (one-tap unlock or Apple Intelligence) so the 7 AI keys are staged.	暂存 AI 预设（一键解锁或 Apple Intelligence），使 7 个 AI 键进入暂存状态。
Staged AI values are not live yet	暂存的 AI 值尚未在设备上生效
%@: staged %@, live %@	%@: 暂存 %@，实时 %@
absent	不存在
unreadable	无法读取
Restart the device, then re-read: the staged AI values are not what the device reports live.	请重启设备后重新读取：暂存的 AI 值与设备的实时回报不一致。
An Apple Intelligence write did not verify	一次 Apple 智能写入未通过验证
Create a fresh backup, then retry the AI write.	请创建新备份，再重试 AI 写入。
Apple Intelligence changes await a restart check	Apple 智能更改待重启后检查
Applied but not yet verified after a restart: %@	已应用，但尚未在重启后验证：%@
Restart the device: the AI changes are applied but not yet verified after a restart.	请重启设备：AI 更改已应用，但尚未在重启后验证。
Apple Intelligence needs region LL	Apple 智能需要 LL 地区代码
Region code is %@, not LL.	地区代码为 %@，不是 LL。
Change the region code to LL: Apple Intelligence depends on it on non-native hardware.	请将地区代码改为 LL：非原生支持 Apple 智能的硬件依赖此设置。
%@: original %@, staged %@, live %@	%@: 原始 %@，暂存 %@，实时 %@
And %d more differing keys.	另有 %d 个键不一致。
Live values differ from the staged values	实时值与暂存值不一致
Restart the device, then re-read: the live values still differ from the staged values.	请重启设备后重新读取：实时值仍与暂存值不一致。
Apply or discard the staged changes, then re-read.	请应用或放弃暂存的更改，再重新读取。
%@: live %@, native baseline %@	%@: 实时 %@，原生基准 %@
An Apple Intelligence slot disagrees with its native baseline	一个 Apple 智能槽位与其原生基准不一致
Restore the slot to its native value from a verified backup.	请从已验证的备份中将该槽位恢复为原生值。
A backup could not be verified	一个备份未能通过验证
Create a fresh backup. A failed backup cannot be used to restore.	请创建新备份。验证失败的备份不能用于恢复。
Backups have no recorded digest	备份未记录校验摘要
Every verified backup is a legacy backup with no recorded digest, so integrity cannot be proven.	所有已验证的备份都是未记录校验摘要的旧版备份，因此无法证明其完整性。
Create a fresh backup with a recorded digest. Restore from a legacy backup only after explicit confirmation.	请创建带有校验摘要记录的新备份。只有在明确确认后，才从旧版备份恢复。
Verify the backups before relying on one.	请先验证备份，再依赖它进行操作。
Create a fresh backup before retrying the restore.	请先创建新备份，再重试恢复。
This iOS version blocks the mechanism. Stay on iOS 27.2.1 or below.	此 iOS 版本阻止了该机制。请保持在 iOS 27.2.1 或更低版本。
Review the restore preview: a check failed.	请检查恢复预览：有一项检查未通过。
The restore step failed. Check the restore report for the detail.	恢复步骤失败。请查看恢复报告了解详情。
The restore did not complete. Check the restore report for the failed step.	恢复未完成。请查看恢复报告，确认失败的步骤。
Backup “%@”: %@ — %@	备份“%@”：%@ — %@
A restore did not complete	一次恢复未完成
The stored fingerprint is from a different device	保存的指纹来自另一台设备
The stored fingerprint belongs to a different device, so the recorded support scope does not apply here.	保存的指纹属于另一台设备，因此记录的支持范围不适用于此设备。
The device fingerprint changed	设备指纹已更改
Review the changed fields. If the change is expected, re-capture the fingerprint.	请检查发生变化的字段。如果变化符合预期，请重新采集指纹。
Create a fresh backup, then retry the write.	请创建新备份，再重试写入。
The cache layout could not be resolved on this model and OS build.	无法解析此机型及系统构建版本的缓存布局。
The proposal touched a hardware-identity field. Remove it from the proposal.	方案涉及硬件身份字段，请将该项从方案中移除。
On native Apple Intelligence hardware, skip this item: the native slot stays off.	在原生支持 Apple 智能的硬件上，请跳过此项：原生槽位保持关闭。
The CacheData slot could not be located on this device's layout.	无法在此设备的布局中定位 CacheData 槽位。
Create a fresh backup. This record cannot be used to restore.	请创建新备份。此记录不能用于恢复。
If the region keeps reverting, restore from a verified backup.	如果地区设置持续回退，请从已验证的备份恢复。
Monitor values are stale	监控值已过期
The live values were read more than five minutes ago.	实时值的读取时间已超过五分钟。
Refresh the monitor to re-read the live values.	请刷新监控，重新读取实时值。
iOS offers no public API for an app to change the system wallpaper or another app's launch image. Save an image to Photos and set it manually. The Wallpaper Library can use one of your images as the background inside LilaShift.	iOS 未提供公开接口供应用更改系统壁纸或其他应用的启动图。请将图片保存到“照片”，然后手动设置。壁纸库可将你的某张图片用作 LilaShift 内部的背景。
Deleted	已删除
Freed	已释放
Skipped (protected)	已跳过（受保护）
Failed	失败
App Archive only archives this app's own data: its Documents, its cache, files you pick, data you share into the app, and authorized App Group data. It cannot read or delete another app's private data.	应用归档仅归档本应用自身的数据：Documents 目录、缓存、你选择的文件、你共享到本应用的数据，以及已授权的 App Group 数据。它无法读取或删除其他应用的私有数据。
Scope	范围
Archive Source	归档来源
Create Archive	创建归档
Archive created.	归档已创建。
Skipped symbolic links:	已跳过的符号链接：
Export Manifest	导出清单
No archives yet.	暂无归档。
Corrupt archive (manifest unreadable):	归档损坏（无法读取清单）：
Restore finished.	恢复已完成。
Pre-restore backup:	恢复前备份：
Archives	归档
Restoring first verifies the archive, then backs up the current state, so a failed restore can go back.	恢复时会先验证归档，再备份当前状态，以便在恢复失败时回退。
Measure Cache	统计缓存大小
Safe to delete	可安全删除
Showing the 25 largest files.	显示最大的 25 个文件。
Delete Selected	删除所选项
Clear App Caches	清除应用缓存
Cache Analysis	缓存分析
Only files this analysis lists as safe to delete can be selected. Documents, chat libraries and login state are never listed as deletable.	只能选择此分析列为可安全删除的文件。文档、聊天资料库和登录状态绝不会被列为可删除项。
Restore This Archive?	恢复此归档？
The archive will be verified first, then the current state is backed up before anything is written. Files:	将先验证归档，然后在写入任何内容前备份当前状态。文件：
Delete This Archive?	删除此归档？
The archive file will be deleted. This cannot be undone.	归档文件将被删除，此操作无法撤销。
Delete Selected Cache Files?	删除所选缓存文件？
Last access unknown	上次访问时间未知
The archive source could not be resolved.	无法确定归档来源。
Staging picked file…	正在暂存所选文件…
Creating archive…	正在创建归档…
Restoring archive…	正在恢复归档…
%d entries	%d 条记录
%d entries · %d errors · %d warnings · %d info	%d 条记录 · %d 个错误 · %d 个警告 · %d 条信息
%d selected (%d files, %@)	已选 %d 项（%d 个文件，%@）
(fat)	（通用二进制）
). The iOS sandbox may block unprivileged ICMP on this version.	）。iOS 沙盒可能会在此版本中阻止无特权的 ICMP。
A Mach-O load command is truncated.	Mach-O 加载命令被截断。
A Mach-O section header is truncated.	Mach-O 节头被截断。
A Mach-O section lies outside the file.	Mach-O 节超出了文件范围。
A Mach-O segment command is truncated.	Mach-O 段命令被截断。
A Mach-O segment declares too many sections.	Mach-O 段声明的节数量过多。
A code signature blob lies outside the file.	代码签名数据块超出了文件范围。
A dylib load command is truncated.	dylib 加载命令被截断。
A fat binary slice lies outside the file.	通用二进制的一个架构切片超出了文件范围。
A folder cannot be imported into itself.	文件夹不能导入到自身。
A found path is still pending verification until a maintainer confirms the app version on a real device.	已找到的路径仍待验证，须由维护者在真机上确认 App 版本后才算完成。
About this table	关于此表
Ad-hoc signature.	临时签名。
All kinds	全部类型
All sources	全部来源
An entry in the IPA exceeds the size limit.	IPA 中的一个条目超出了大小上限。
An entry in the IPA failed its checksum.	IPA 中的一个条目校验和失败。
An entry in the IPA looks like a decompression bomb.	IPA 中的一个条目疑似解压炸弹。
Announced Prefix	已公布前缀
Announced in BGP	已在 BGP 中公布
App	应用
App Groups:	应用组：
Aspect ratio	宽高比
Audit an IPA file on this device: Mach-O and signature parsing, threat verdicts and CVE radar. Read-only — never installed or executed.	审计本设备上的 IPA 文件：解析 Mach-O 与签名，给出威胁判定与 CVE 监测。只读——绝不安装或运行。
Available (important)	可用（重要）
Available (opportunistic)	可用（弹性）
Available disk space	可用磁盘空间
Avg	平均
Batch delete is not in this workflow.	此流程不包含批量删除。
Binaries	二进制文件
Biometric hardware is not available on this device.	此设备没有生物识别硬件。
Biometrics	生物识别
Biometrics are locked out. Unlock with the device passcode first.	生物识别已被锁定。请先使用设备密码解锁。
Brightness	亮度
Browse, multi-select and import folders.	浏览、多选并导入文件夹。
Bundle ID	Bundle ID
CVE Radar	CVE 雷达
Cache usage by app	各 App 缓存用量
Caches %@ (%d files) · Temporary %@ (%d files).	缓存 %@（%d 个文件）· 临时文件 %@（%d 个文件）。
Cannot open this container	无法打开此容器
Check against a real container	对照真实容器检查
Check against app	对照 App 检查
Check paths in this app's container	检查此 App 容器中的路径
Checking…	正在检查…
Choose IPA…	选择 IPA…
Choose an app	选择一个 App
Container could not be opened — not measured.	容器无法打开，未进行测量。
Container not located	未找到容器
Copied %d files (%@).	已复制 %d 个文件（%@）。
Could not pack the selection	无法打包所选内容
Could not resolve	无法解析
Count	次数
Cross-App Cache Usage	跨 App 缓存用量
Cross-App File Browser	跨 App 文件浏览器
Cross-app access is unavailable on this iOS version.	在此 iOS 版本上无法使用跨 App 访问。
Cross-app access works through iOS 27.3 beta 1. It is blocked from iOS 27.3 beta 2 on.	跨 App 访问在 iOS 27.3 beta 1 及更早版本上可用，自 iOS 27.3 beta 2 起被阻止。
Deselect All	取消全选
Destination	目标
Destination unreachable at hop	目标在第
Device Diagnostics	设备诊断
Direct syscalls (svc #0x80):	直接系统调用 (svc #0x80)：
Disk Space	磁盘空间
Display Zoom	显示缩放
Display Zoom is derived from the native scale exceeding the scale; verify it by toggling Display Zoom on the device.	显示缩放是根据原生缩放大于缩放比例推断得出的；请在设备上切换“显示缩放”加以验证。
Documents	文稿
Egress ASN / BGP	出口 ASN / BGP
Entries that could not be verified carry no score.	未能核实的条目不计分。
Export Report	导出报告
Export as JSON	导出为 JSON
Export as Text	导出为文本
Exported at: %@	导出时间：%@
Exposed	已暴露
Failed: %d items.	失败：%d 项。
FairPlay-encrypted binaries were skipped, so the verdict does not cover them.	已跳过 FairPlay 加密的二进制文件，因此判定结果不涵盖它们。
FairPlay-encrypted — static analysis skipped.	已受 FairPlay 加密——已跳过静态分析。
File Browser	文件浏览器
Filter by date	按日期筛选
Fixed:	已修复：
Found	已找到
Generic ad SDK	通用广告 SDK
Generic ad SDK hints in this container:	此容器中的通用广告 SDK 迹象：
High Risk	高风险
Holder unknown	持有者未知
Host or IP address	主机名或 IP 地址
ICMP socket unavailable (errno	ICMP 套接字不可用（错误码
IPA Security Audit	IPA 安全审计
Import Files…	导入文件…
Import Folder…	导入文件夹…
Import finished	导入完成
Info	信息
Invalid target:	无效目标：
Invert	反选
JSON	JSON
Jitter	抖动
Keep both	全部保留
Known Tool	已知工具
Known splash-ad paths for 7 apps, pending verification.	7 个 App 的已知开屏广告路径，待验证。
LilaShift operation log	LilaShift 操作日志
Loading…	正在加载…
Local network access denied. Allow local network access and try again.	本地网络访问被拒绝。请允许本地网络访问，然后重试。
Locating the app bundle…	正在定位 App 包…
Location	位置
Look Up Egress Info	查询出口信息
Loss	丢包
Low Power Mode	低电量模式
Max	最大
Maximum hops reached without arriving at the destination.	已达最大跳数，仍未到达目标。
Measure now	立即测量
Measured	测量于
Measured at %@.	测量于 %@。
Measured total: %@.	测量总计：%@。
Min	最小
Model not in the screen table	该机型不在屏幕参数表中
Needs Attention	需要注意
Network Diagnostics	网络诊断
Network unreachable. Check the connection or airplane mode.	网络不可达。请检查网络连接或飞行模式。
No CMS signature blob. The chain is not verified by this scanner.	没有 CMS 签名数据块。本扫描器未验证该证书链。
No Face ID or Touch ID hardware was detected.	未检测到面容 ID 或触控 ID 硬件。
No Mach-O binary was found in the app bundle.	在 App 包中未找到 Mach-O 二进制文件。
No Payload/*.app bundle was found in the IPA.	在 IPA 中未找到 Payload/*.app 包。
No address found for	未找到地址：
No apps found	未找到 App
No biometric is enrolled on this device.	此设备未录入任何生物识别信息。
No browsable folders	没有可浏览的文件夹
No device passcode is set.	未设置设备密码。
No egress information yet.	暂无出口信息。
No findings.	未发现问题。
No installed apps could be listed on this device.	无法列出此设备上已安装的 App。
No log entries match the current filters.	没有日志记录符合当前筛选条件。
No origin ASN reported for this IP.	未报告此 IP 的源 ASN。
No replies received: no latency can be reported.	未收到任何回复：无法报告延迟。
No table paths were found in this container. The app may have moved them in a newer version.	此容器中未找到任何表路径。该 App 可能已在新版本中移动了这些路径。
None	无
None of the 7 table apps are installed, or their containers could not be listed on this device.	7 个表 App 均未安装，或无法列出它们在此设备上的容器。
Not announced in BGP	未在 BGP 中公布
Not found	未找到
Not part of this audit: listing installed apps, lockdownd pairing, container forensics, and proxy shields. Those need a paired Mac, an exported snapshot, or a proxy client, and are not iOS-app capabilities.	本次审计不包括：列出已安装 App、lockdownd 配对、容器取证和代理防护。这些需要配对的 Mac、导出的快照或代理客户端，不是 iOS App 能够实现的功能。
Nothing selected.	未选择任何内容。
Nothing to pack: the selection has no files.	没有可打包的内容：所选内容中没有文件。
Nothing was found here, or the folder could not be read.	此处未找到任何内容，或无法读取该文件夹。
Nothing was found here.	此处未找到任何内容。
Offline	离线
Offline: only local ping and traceroute results are shown.	离线：仅显示本地 ping 与 traceroute 结果。
Online	在线
Opening the IPA…	正在打开 IPA…
Operation event	操作事件
PPI and screen size come from the model table, which does not cover this model.	PPI 和屏幕尺寸来自机型参数表，该表未收录此机型。
Pack as ZIP	打包为 ZIP
Partially verified	部分已验证
Patched	已修复
Paths change with app versions. Every path below is pending verification until it is confirmed on a real device. This page only recognises paths; it never locks or clears anything.	路径会随 App 版本变化。以下每条路径都待验证，须在真机上确认后才算完成。本页仅识别路径，绝不会锁定或清理任何内容。
Pending verification	待验证
Pick an IPA file to audit it on this device. The audit is read-only: the IPA is never installed, never executed, and the extracted files are deleted when the scan finishes.	选择一个 IPA 文件，在本设备上进行审计。审计为只读：IPA 不会被安装、不会被执行，解压出的文件会在扫描结束后删除。
Ping	Ping
Ping, traceroute and egress ASN — real measurements only.	Ping、traceroute 与出口 ASN——仅为真实测量结果。
Pinging a LAN address may ask for local-network permission. A full BGP AS-path map is not part of this card.	Ping 局域网地址时可能会请求本地网络权限。完整的 BGP AS 路径图不在本卡片的功能范围内。
Points	点
Public IP	公网 IP
RIPEstat is offline:	RIPEstat 离线：
RIPEstat returned HTTP	RIPEstat 返回了 HTTP
RIPEstat returned an unexpected response.	RIPEstat 返回了意外响应。
RTT chart	RTT 图表
Reached the destination in	到达目的地共经过
Read-only browsing of other apps' containers.	以只读方式浏览其他 App 的容器。
Read-only cache statistics per app. No cleanup here.	各 App 的只读缓存统计。此处不做清理。
Received	已接收
Replace	替换
Resolution	分辨率
SHA-256	SHA-256
Safe & Compliant	安全合规
Scale	缩放比例
Scan Failed	扫描失败
Scanning	正在扫描
Scanning binaries…	正在扫描二进制文件…
Scanning…	正在扫描…
Scores are the NVD-verified CVSS 3.1 values as of	分数是截至以下日期经 NVD 核实的 CVSS 3.1 值
Screen	屏幕
Screen Brightness	屏幕亮度
Screen size	屏幕尺寸
Screen, biometrics, Low Power Mode, brightness and disk space — read-only, from public iOS APIs.	屏幕、生物识别、低电量模式、亮度和磁盘空间——只读，来自公开 iOS API。
Search logs	搜索日志
Select All	全选
Select…	选择…
Send failed (errno	发送失败（错误码
Sensor	传感器
Session log	会话日志
Share as JSON	以 JSON 格式分享
Share as Markdown	以 Markdown 格式分享
Share as Plain Text	以纯文本格式分享
Skip	跳过
Skipped %d items.	已跳过 %d 项。
Splash Ad Cache Paths	开屏广告缓存路径
Splash-ad paths found: %d of %d (%@).	已找到开屏广告路径：%d / %d（%@）。
Standard	标准
Start	开始
Static analysis only reports what was found in this binary. It cannot prove an app is safe.	静态分析仅报告在此二进制文件中发现的内容，无法证明某个 App 是安全的。
Statistics only. This page never deletes anything.	仅显示统计信息。本页绝不会删除任何内容。
Stop	停止
Structured Log	结构化日志
Supported through %@.	支持至 %@。
Symbolic links are not imported.	符号链接不会被导入。
Text	文本
That item is protected and cannot be imported.	该项目受保护，无法导入。
The DER entitlements are truncated.	DER 权限数据被截断。
The DER entitlements exceed the recursion limit.	DER 权限数据超出了递归层数上限。
The DER entitlements have a malformed BOOLEAN.	DER 权限数据中有一个格式错误的 BOOLEAN。
The DER entitlements have a malformed INTEGER.	DER 权限数据中有一个格式错误的 INTEGER。
The DER entitlements have a malformed OID.	DER 权限数据中有一个格式错误的 OID。
The DER entitlements have a malformed length.	DER 权限数据的长度字段格式错误。
The DER entitlements have a malformed tag.	DER 权限数据的标签格式错误。
The DER entitlements use forbidden indefinite length.	DER 权限数据使用了禁用的不定长编码。
The IPA contains an unsafe entry path.	IPA 包含不安全的条目路径。
The IPA contains duplicate entries.	IPA 包含重复条目。
The IPA contains no entries.	IPA 不包含任何条目。
The IPA contains too many entries.	IPA 包含的条目过多。
The IPA could not be extracted.	无法解压 IPA。
The IPA is invalid or exceeds the size limit.	IPA 无效或超出了大小上限。
The IPA would extract to more than the size limit.	IPA 解压后的体积会超出大小上限。
The Mach-O header is truncated.	Mach-O 文件头被截断。
The Mach-O load commands lie outside the file.	Mach-O 加载命令超出了文件范围。
The XML entitlements are not a dictionary.	XML 权限数据不是一个字典。
The XML entitlements plist is malformed.	XML 权限 plist 格式错误。
The app container could not be located on this device.	在此设备上找不到该 App 容器。
The app container could not be opened on this device.	在此设备上无法打开 App 容器。
The app container could not be opened.	无法打开 App 容器。
The code signature command is truncated.	代码签名命令被截断。
The code signature declares a length outside the file.	代码签名声明的长度超出了文件范围。
The code signature header is truncated.	代码签名头被截断。
The code signature index is truncated.	代码签名索引被截断。
The code signature is not a SuperBlob.	代码签名不是 SuperBlob。
The code signature lies outside the file.	代码签名超出了文件范围。
The destination file could not be created.	无法创建目标文件。
The destination folder is not available.	目标文件夹不可用。
The device model could not be identified.	无法识别设备型号。
The encryption info command is truncated.	加密信息命令被截断。
The export folder is not available.	导出文件夹不可用。
The exported file contains only this audit's findings. No data leaves the device except through the share destination you choose.	导出的文件仅包含本次审计的发现。除你选择的分享目标外，不会有任何数据离开本设备。
The fat binary declares an impossible slice count.	通用二进制声明的切片数量不可能存在。
The fat binary header is truncated.	通用二进制文件头被截断。
The fat binary slice table is truncated.	通用二进制切片表被截断。
The file is not a Mach-O binary.	该文件不是 Mach-O 二进制文件。
The file is not a valid ZIP/IPA archive.	该文件不是有效的 ZIP/IPA 压缩包。
The file is too small to be a Mach-O binary.	该文件太小，不可能是 Mach-O 二进制文件。
The folder could not be read.	无法读取该文件夹。
The import stopped at the item limit.	导入已达到项目数量上限而停止。
The item could not be read.	无法读取该项目。
The log could not be exported.	无法导出日志。
The report could not be generated.	无法生成报告。
The requested path is not inside the app container.	请求的路径不在 App 容器内。
The scan was cancelled.	扫描已取消。
The selection is too large to pack into one archive.	所选内容太大，无法打包为单个压缩包。
The source is not a folder.	来源不是文件夹。
The symbol table command is truncated.	符号表命令被截断。
The symbol table lies outside the file.	符号表超出了文件范围。
This app's own operation events and session log, with level and keyword filters; sharing exports the entries shown.	按级别或关键词筛选紫序的操作记录和会话日志。分享时仅导出当前显示的条目。
This folder is empty.	此文件夹为空。
This is a LilaShift build. Rule needles are stored as plain strings in this app, so scanning LilaShift's own IPA can match string rules from the catalog itself; dylib and symbol rules cannot match that way.	这是 LilaShift 自身的构建。规则特征以纯文本形式存储在本 App 中，因此扫描 LilaShift 自身的 IPA 时，可能会命中规则库中的字符串规则；dylib 与符号规则不会以这种方式命中。
This log contains only this app's own operation events and session log lines. It contains no network request records.	本日志仅包含本 App 自身的操作事件与会话日志行，不含任何网络请求记录。
This log contains only this app's own operation events and session log lines. It contains no network request records: LilaShift makes almost no network requests of its own.	本日志仅包含本 App 自身的操作事件与会话日志行，不含任何网络请求记录：LilaShift 自身几乎不发出网络请求。
Timeout	超时
Total capacity	总容量
Traceroute	路由追踪
Unknown resolution error	未知的解析错误
Unprivileged ICMP needs no entitlement, but whether the iOS sandbox allows it on this iOS version must be verified on a real device. Timeouts and failures are shown as-is.	非特权 ICMP 不需要 entitlement，但 iOS 沙盒是否允许在本 iOS 版本上使用，须在真机上验证。超时与失败将按原样显示。
Unreachable	无法到达
Up One Level	返回上一级
Updated	已更新
Verdict	结论
Verified on device	已在设备上验证
Waiting for hops…	正在等待跃点…
Waiting for replies…	正在等待回复…
Your public IP and the network (ASN) that announces it, from RIPEstat. Online only.	你的公网 IP 及发布该 IP 的网络（ASN），数据来自 RIPEstat。仅在线可用。
Zoomed	放大
bytes	字节
hops.	跳。
timeout	超时
unknown time	未知时间
Brightness, reports, resource monitoring, wallpaper studio and local plist workspace — official APIs only.	屏幕亮度、智能报告、资源监控、壁纸工坊与本地 plist 工作区——仅用官方 API。
Official API Tools	官方接口工具
Critical	严重
Memory in MiB	内存（MiB）
Monitor session	监控会话
Normal	正常
Not measured	未测得
Resident memory	常驻内存
Sent	已发送
Session seconds	会话秒数
sec	秒
app.title	紫序	LilaShift
common.cancel	取消	Cancel
screen.heading	屏幕亮度	Display brightness
screen.actual	UIKit 当前读数	Current UIKit reading
screen.unavailable	当前未找到可用的内置屏幕。	No active built-in display is available.
screen.physicalOnly	模拟器和 Mac 不支持本功能的亮度写入。	Brightness writes are unavailable on simulators and Mac.
screen.target	目标亮度	Target brightness
screen.apply	应用到屏幕	Apply to screen
screen.restore	恢复原亮度	Restore original brightness
screen.discard	清除恢复记录（不改亮度）	Clear recovery record without changing brightness
screen.footer	这会改变内置屏幕实际亮度，不会永久更改系统设置。原值在本次会话中保留，进入后台时尝试恢复。锁屏或强退可能中断会话。若无法确认恢复，请使用控制中心调整。	Applies to the built-in display, not a permanent Settings value. The app saves the original in memory and attempts recovery when backgrounded. A lock or app termination can end the session. Use Control Center if recovery cannot be verified.
screen.confirmTitle	更改屏幕亮度？	Change display brightness?
screen.confirmWrite	写入并读回	Write and verify
screen.confirmBody	应用将先读取并保存原值，再写入目标值并从 UIKit 读回。	The app will read the current value, save it for recovery, write the requested value, then read it back from UIKit.
device.heading	设备信息（只读）	Device information (read-only)
device.system	系统版本	Operating system
device.family	设备类别	Device family
device.memory	物理内存	Physical memory
device.cpu	逻辑处理器	Logical processors
appearance.heading	应用外观	App appearance
appearance.mode	模式（仅本应用）	Mode (this app only)
appearance.system	跟随系统	Follow system
appearance.light	浅色	Light
appearance.dark	深色	Dark
limits.heading	不支持的写入	Unsupported writes
limits.body	本应用无法修改受保护的 MobileGestalt、eSIM 准入、Apple 智能资格、系统外观、钱包卡面或锁屏资源，也不提供这些操作的预览。	This app cannot change protected MobileGestalt values, eSIM availability, Apple Intelligence eligibility, system appearance, Wallet card art, or lock-screen assets. It does not offer previews of these actions.
limits.test	预发布 · 尚未完成真机验证。	Prerelease · Real-device validation pending.
status.applied	UIKit 读回值与目标一致。	UIKit readback matched the target.
status.restored	UIKit 读回值与保存的原值一致。	UIKit readback matched the saved original.
status.unchanged	当前读数与目标一致，没有写入。	The read value already matched the target; nothing was written.
status.busy	请先恢复上一次修改。	Restore the previous change first.
status.unavailable	无法获取读数，未记录成功。	Readback is unavailable; no success was recorded.
status.rejected	未确认目标值；读回值仍是原值。	Target was not confirmed; the original value was read back.
status.unverified	未能确认预期值，仍保留恢复记录。	The expected value could not be verified; the recovery record is still available.
status.conflict	读回值不一致；应用没有覆盖意外值。	Readback diverged; the app did not overwrite the unexpected value.
tools.heading	诊断与工具	Diagnostics and tools
network.title	网络出口检查	Internet egress check
network.check	使用 RIPEstat 检查	Check using RIPEstat
network.result	服务观测到的公网地址	Observed public address
network.scope	仅在点按“检查”时联网。RIPEstat 可看到本次请求的公网 IP，地址仅在本次会话中显示。应用不会上传诊断报告或图片。	Only sends a request when you tap Check. RIPEstat sees your connection's public IP. The app displays it for this session; it does not upload your diagnostics or photos.
network.failed	RIPEstat 未返回格式有效的公网地址，没有记录结果。	RIPEstat did not return a verified-format public address. No result was recorded.
Transparent report decoder	透明报告解码
Import a report or log file to decode it on this device. Nothing is uploaded.	导入报告或日志文件，在本机上解码，不上传任何内容。
Choose a file	选择文件
No file chosen yet.	尚未选择文件。
Could not read this file.	无法读取此文件。
Fault translator	故障翻译器
Paste system log text to translate it.	粘贴系统日志文本进行翻译。
Translate pasted text	翻译粘贴的文本
Load the sample log	载入示例日志
This is a built-in sample, not a real log.	这是内置示例，不是真实日志。
No known fault pattern was found in this text.	文本中未发现已知故障模式。
Egress, QUIC and TLS probe	出口与 QUIC / TLS 探针
Run the probe	运行探针
Model download progress	模型下载进度
Photos Clean Up (high-quality infill)	照片消除（高质量填充）
The probe only measures what this app can reach. It does not read system proxy settings and cannot judge Fake-IP addresses.	探针只测量本应用能到达的内容，不读取系统代理设置，也无法判断 Fake-IP 地址。
Report sections	报告分区
Possible proxy intercept	可能存在代理拦截
PCC blind-token leak (Code 32033)	PCC 盲签名令牌泄漏（代码 32033）
The blind-token domain failed, so the request leaked to a direct connection. Route issuer.apple.com through a US node that supports UDP, then restart the device.	盲签名令牌域名请求失败，请求泄漏到了直连。请把 issuer.apple.com 经支持 UDP 的美国节点分流，然后重启设备。
PCC QUIC blocked (UDP 443)	PCC QUIC 被阻断（UDP 443）
The UDP 443 path to the PCC relay timed out, so the QUIC handshake never completed. Switch to a node that allows UDP 443 and try again.	到 PCC 中继的 UDP 443 路径超时，QUIC 握手未完成。请换到允许 UDP 443 的节点再试。
PCC cooling down (Code 1009)	PCC 冷却中（代码 1009）
The device cached a cooldown timer, so new requests wait. Fix the routing rules first, then power the device off and on once to clear the cache.	设备已缓存冷却倒计时，新请求需要等待。请先修好分流规则，再关机重启一次以清除缓存。
PCC server quota (Code 1009)	PCC 服务端配额（代码 1009）
Apple's server is rate-limiting tokens for this route, usually because the node is shared. Stop retrying and wait a few hours.	Apple 服务端正在对此路由限流令牌，通常是因为节点被共享。请停止重试，等待几小时。
iOS 27.3 region policy lock	iOS 27.3 地区策略锁定
The system reads the region policy from hardware on this version, so the cached region cannot change it. Do not inject a slot -1 key; check compatibility instead.	该版本系统直接从硬件读取地区策略，缓存的地区改不了。请勿注入 slot -1 键，改查兼容性。
Siri gateway misrouted by proxy	Siri 网关被代理误路由
The Siri gateway went through a proxy or a Fake-IP address instead of a direct connection. Add a skip-proxy and always-real-ip rule for guzzoni.apple.com, then use a direct route.	Siri 网关走了代理或 Fake-IP 地址，而非直连。请为 guzzoni.apple.com 添加 skip-proxy 与 always-real-ip 规则，再走直连。
Personal Translator slot aborted (#266)	个人翻译槽位已中止（#266）
The #266 slot baseline is abnormal, so the model catalogue aborts. Re-run the one-tap unlock to repair the slot, then re-read the device.	#266 槽位基线异常，模型目录中止。请重新运行一键解锁修复槽位，再重新读取设备。
Model download in progress (UAF)	模型下载中（UAF）
The on-device model is still downloading. Wait for the download to finish and check the readiness of ASR, NLRouter and IntelligenceFlow again.	端侧模型仍在下载中。请等待下载完成，再检查 ASR、NLRouter 与 IntelligenceFlow 的就绪状态。
Live Monitoring Charts	实时监控图表
App memory curve	本 App 内存曲线
Memory pressure trend	内存压力趋势
Cumulative traffic	累计流量
App runtime	本 App 运行时长
Current memory	当前内存
Lowest memory	最低内存
Highest memory	最高内存
Average memory	平均内存
No samples yet	暂无采样
No pressure events observed yet	尚未观测到压力事件
Started at	启动于
Pressure level	压力等级
Cumulative MiB	累计 MiB
Scope: this app's own resident memory (task_info resident_size), not whole-device RAM. Samples every 2 seconds while this page is open, keeping the latest 120 points (about 4 minutes).	口径：本 App 自身常驻内存（task_info resident_size），非全系统内存；打开本页后每 2 秒采样一次，最多保留最近 120 个点（约 4 分钟）。
Scope: system memory-pressure events (DispatchSource memory-pressure source). 0 is normal, 1 is warning, 2 is critical. Only changes observed while this page is open are recorded; no event does not mean normal. Pressure cannot be attributed to one app.	口径：系统内存压力事件（DispatchSource 内存压力源），0 为正常、1 为警告、2 为严重；只记录打开本页后观测到的变化，无事件不代表正常；压力不能归因到某个 App。
Scope: RIPEstat HTTPS diagnostic traffic through URLSession since app launch (request and response header plus body bytes). Excludes cache hits, ping, traceroute, and other apps.	口径：自 App 启动以来、经 URLSession 的 RIPEstat HTTPS 诊断流量（请求与响应头加包体字节）；不含缓存命中、Ping、Traceroute 与其他 App。
Scope: time since this app launch (the monitor is created with the app). This is not system uptime; the error is within app launch time.	口径：自本次 App 启动以来的时长（监控器随 App 启动创建）；不是系统开机时间，误差在 App 启动耗时内。
Pressure events	压力事件
Samples	采样点数
上滑变身工坊	上滑变身工坊	Slide-to-Morph Studio
裸眼3D视差	裸眼3D视差	Naked-Eye 3D Parallax
AI 抠图破框	AI 抠图破框	AI Cutout
粒子流光	粒子流光	Particle Light
视频海报帧导出	视频海报帧导出	Video Poster Frame Export
昼夜双生	昼夜双生	Day & Night Pair
试穿预览	试穿预览	Try-On Preview
已导入壁纸管理	已导入壁纸管理	Imported Wallpaper Management
X-Ray 透视/导出	X-Ray 透视/导出	X-Ray & Export
2–3张图合成变身方案，导出静态PNG；不直写锁屏。	用 2 至 3 张图片合成变身效果，导出静态 PNG，不会更改锁屏。	2–3 photos become a morph plan; exports a static PNG, never writes the Lock Screen.
陀螺仪视差，立体深度25%–100%可调；导出静态PNG。	用陀螺仪预览视差效果，可在 25% 至 100% 之间调整景深，导出静态 PNG。	Gyroscope parallax with 25%–100% depth; exports a static PNG.
端侧Vision抠出主体，透明PNG可作视差前景。	使用设备上的 Vision 提取主体，导出透明 PNG 作为视差前景。	On-device Vision lifts the subject; the transparent PNG works as a parallax foreground.
8款粒子流光，熄屏自动休眠；渲染为静态PNG。	提供 8 种粒子流光效果，熄屏时自动暂停，可导出静态 PNG。	8 particle light styles that rest in Sleep; rendered as a static PNG.
按12/18/24FPS与150帧预算规划，导出海报帧PNG。	按每秒 12、18 或 24 帧规划，最多 150 帧。导出一张 PNG 海报。	Planned at 12/18/24 FPS within a 150-frame budget; exports a poster-frame PNG.
一对昼夜壁纸与双生清单，分别导出PNG。	分别导出昼夜两张 PNG 壁纸及配套清单。	A day/night wallpaper pair with a manifest; exports two PNGs.
手指拖动试穿变身与视差；仅为预览，不宣称帧率。	拖动预览变身和视差效果。预览不代表实际帧率。	Scrub the morph and parallax by hand; preview only, no frame rate claimed.
管理本App已导入的壁纸包，可批量删除本地副本。	管理已导入紫序的壁纸包，支持批量删除本地副本。	Manage packs imported into this app, with batch delete of local copies.
透视.tendies包结构与清单，检查路径安全，导出原包。	查看 .tendies 壁纸包的结构与清单，检查文件路径并导出原包。	Inspect a .tendies pack's structure and manifest, check path safety, export the original.
视频壁纸工坊	视频壁纸工坊	Video Wallpaper Studio
Everything here exports files only; nothing writes the Lock Screen directly.	这里只导出文件，不会更改锁屏。
Choose Sleep Image	选择熄屏画面
Choose Locked Image	选择锁屏画面
Choose Unlock Image	选择解锁画面
Choose AOD Image	选择 AOD 画面
AOD Frame	AOD 专属画面
Morph Preset	变身预设
Duration	时长
Spring Tension	弹簧张力
Scrub the morph	拖动查看变身过程
Export Morph Frame	导出变身帧
Pick two or three images to build the morph.	选两到三张图来制作变身。
Exports one scrubbed frame as a static PNG. The AOD frame, when set, stands in for Sleep at the start of the scrub.	导出当前帧为静态 PNG。设置了 AOD 画面时，它在变身开头代替熄屏画面。
Choose Background	选择背景图
Choose Foreground	选择前景图
Remove Foreground	移除前景
Center Layers	居中图层
Depth	立体深度
Drag to preview the parallax.	拖动预览视差。
Export Parallax PNG	导出视差 PNG
Exports a static 1080 × 1920 PNG at the current depth and shift. It does not set your wallpaper.	按当前深度与位移导出一张 1080 × 1920 静态 PNG，不会设置壁纸。
Use a JPG, PNG, or HEIC background and an optional PNG with transparency. Images stay on this device.	用 JPG、PNG 或 HEIC 背景，加一张可选的透明 PNG 前景。图片只留在本机。
Use a JPG, PNG, or HEIC background. Images stay on this device.	用 JPG、PNG 或 HEIC 背景。图片只留在本机。
Cut Out Subject	抠出主体
No foreground subject was found in this image.	这张图里没有找到前景主体。
Vision could not run on this image.	无法在这张图上运行 Vision。
Export Cutout PNG	导出抠图 PNG
The cutout runs on this device with the Apple Neural Engine. Nothing is uploaded.	抠图在设备上用 Apple Neural Engine 完成，不上传。
The transparent PNG can be picked as the foreground in the parallax studio.	这张透明 PNG 可以在视差工坊里选为前景。
Particle Style	粒子款式
Seed	种子
Export Particle PNG	导出粒子 PNG
In Sleep, the emitter rests: birth rate is zero, so the Always-On Display costs no extra standby power.	熄屏时粒子休眠（生成率为零），不增加待机耗电。
Exports a static 1080 × 1920 PNG of the particle still. It does not set your wallpaper.	导出粒子静帧的 1080 × 1920 静态 PNG，不会设置壁纸。
Choose Video	选择视频
Video Length	视频时长
Frame Rate	帧率
Frame Budget	帧预算
Loop	循环方式
Loop Frames	循环帧数
Over budget: shorten the clip or lower the frame rate.	超出预算：缩短视频或降低帧率。
Poster Frame	海报帧
Export Poster Frame	导出海报帧
This plans the frame budget and exports one poster frame. It does not build a live video Lock Screen.	这里只规划帧预算并导出一张海报帧，不生成动态锁屏。
This video could not be used. Choose another video.	无法使用这个视频，请选择其他视频。
Export Day PNG	导出昼间 PNG
Export Night PNG	导出夜间 PNG
Export Pair Manifest	导出双生清单
Day Variant	昼间版
Night Variant	夜间版
Manifest saved.	清单已保存。
Could not save the manifest.	无法保存清单。
The night variant is a moonlit grade of the day image.	夜间版是昼间图的月色调色。
Exports the day PNG, the night PNG, and an appearanceAware manifest JSON. Nothing is written to the Lock Screen.	导出昼间 PNG、夜间 PNG 与 appearanceAware 清单 JSON，不写锁屏。
Drag sideways to scrub the morph and parallax.	左右拖动试穿变身与视差。
Preview only: this animation is driven by the preview renderer. No frame rate is measured or claimed.	此动画仅供预览，未测量实际帧率。
Choose a background to start the try-on.	选一张背景图开始试穿。
PNG saved.	PNG 已保存。
Could not save PNG.	无法保存 PNG。
Could not render PNG.	无法渲染 PNG。
Choose Package	选择壁纸包
Read-only: the package is inspected, never extracted or installed.	只读：只透视检查，不解压、不安装。
File	文件
Entries	条目
Animation Files	动画文件
Images	图片
Property Lists	属性列表
Appearance Aware	支持昼夜双生
Manifest Keys	清单键
X-Ray Report	透视报告
Unsafe paths found in this package.	这个包里发现了不安全的路径。
No unsafe paths.	没有不安全的路径。
Export Original Package	导出原始包
No imported wallpapers yet.	暂无导入的壁纸。
Only packs imported into LilaShift are listed here. The system Lock Screen cannot be listed from the sandbox, and deleting here only removes the local copy.	这里只显示已导入紫序的壁纸包，不包括系统锁屏壁纸。删除操作仅移除本地副本。
Delete the selected wallpapers?	删除所选壁纸？
Deleted.	已删除。
Some wallpapers could not be deleted.	部分壁纸未能删除。
The wallpaper library could not be read.	无法读取壁纸库。
This package could not be opened.	无法打开这个包。
This package exceeds the 50 MiB limit.	这个包超过了 50 MiB 上限。
Wallet Card Skin	钱包卡面
Passcode Theme	锁屏密码键盘主题
Pairing File	配对文件
Choose artwork, add a nickname and a network, preview the card face, then export. Preview only — it never writes to Wallet.	选择图片、填写昵称与发卡网络，预览卡面后导出。仅供预览——不会写入 Wallet。
Slice one image across the ten lock-screen keys or cut a circle per key, then import or export a .passthm theme. Preview only — it never writes the lock screen.	将一张图横跨十个锁屏按键，或为每个按键裁切圆形，再导入或导出 .passthm 主题。仅供预览——不会写入锁屏。
Import a pairing file, check its structure, and export the original back. Structure only — it never proves the file works.	导入配对文件、检查其结构，并可导出原文件。仅检查结构——不能证明该文件可用。
Card Nickname	卡片昵称
Applet AID (optional)	应用 AID（可选）
Paste the card applet AID to detect its network. Leave it empty to skip detection.	粘贴卡片应用的 AID 以识别发卡网络，留空则跳过识别。
Network	发卡网络
Preview	预览
Export Wallet Skin (.zip)	导出钱包卡面（.zip）
Wallet skin exported.	钱包卡面已导出。
Could not export the wallet skin.	无法导出钱包卡面。
Could not open this image.	无法打开这张图片。
Choose a Wallet image first.	请先选择一张钱包图片。
Nicknames are at most 40 characters.	昵称最多 40 个字符。
Preview only. The exported ZIP holds the card faces, a transit PDF, your original image, and a summary. It never writes to Wallet.	仅供预览。导出的 ZIP 包含卡面、交通卡 PDF、原始图片与摘要，绝不会写入 Wallet。
Poster Layout	海报布局
Circle Layout	圆形布局
Number Labels	数字下标
English	英语
Ukrainian	乌克兰语
Russian	俄语
Zoom	缩放
Import .passthm Theme	导入 .passthm 主题
Export .passthm Theme	导出 .passthm 主题
Theme imported.	主题已导入。
Could not read this theme file.	无法读取该主题文件。
Theme exported.	主题已导出。
Could not export the theme.	无法导出主题。
Choose a theme image first.	请先选择一张主题图片。
Keys Found	已找到按键
Preview only. The theme exports the keys you chose, for the selected language and TelephonyUI-10. It never writes the lock screen.	仅供预览。主题将按所选语言与 TelephonyUI-10 导出所选按键，绝不会写入锁屏。
One image spans all ten keys, or each key gets its own circular cutout.	一张图横跨十个按键，或每个按键各取一个圆形裁切。
Reset Zoom	重置缩放
Imported Theme	已导入的主题
Import Pairing File	导入配对文件
No pairing file imported.	尚未导入配对文件。
Host ID	主机 ID
System BUID	系统 BUID
Missing Keys	缺失的键
Escrow Bag	托管包
Structure	结构
Structure Valid	结构有效
Structure Invalid	结构无效
Pairing file imported.	配对文件已导入。
Could not read this pairing file.	无法读取该配对文件。
Pairing file removed.	配对文件已移除。
File exported.	文件已导出。
Could not export the file.	无法导出文件。
Export Original File	导出原始文件
Remove Pairing File	移除配对文件
How to Get a Pairing File	如何获取配对文件
SideStore already created one: On My iPhone › SideStore › ALTPairingFile.mobiledevicepairing. On a Mac, copy /var/db/lockdown/<UDID>.plist; on Windows, copy the matching file from the Apple Lockdown folder, then send it to this device. On iOS 27 and later, on-device pairing runs from Settings › Privacy & Security › Developer Mode; LilaShift does not perform that handshake.	SideStore 已生成了一份：iPhone 的“我的 iPhone”› SideStore › ALTPairingFile.mobiledevicepairing。Mac 上复制 /var/db/lockdown/<UDID>.plist；Windows 上从 Apple Lockdown 文件夹复制对应文件，再发送到本设备。iOS 27 及以上可从“设置”›“隐私与安全”›“开发者模式”进行设备自配对；紫序不执行该配对操作。
This check only reads the file structure. It never proves the file works, and this app never pairs with a device.	本检查只读取文件结构，不能证明该文件可用；本应用也不会与设备配对。
Slice Mode	裁切方式
屏幕亮度写入	屏幕亮度写入	Screen Brightness Write
本地plist工作区	本地 plist 工作区	Local Plist Workspace
会话日志	会话日志	Session Log
导入plist副本	导入 plist 副本	Import Plist Copy
只编辑应用内的独立副本，不修改来源文件、系统设置或 MobileGestalt。	只编辑应用内的独立副本，不修改来源文件、系统设置或 MobileGestalt。	Edits only an independent copy inside the app. It never changes the source file, system settings, or MobileGestalt.
检查差异	检查差异	Check Differences
变更字段	变更字段	Changed Fields
这里只列出前25项。	仅显示前 25 项。	Only the first 25 items are listed here.
写入副本并校验	写入副本并校验	Write Copy and Verify
导出当前副本	导出当前副本	Export Current Copy
导出原始备份	导出原始备份	Export Original Backup
导出上次写入前的备份	导出上次写入前的备份	Export Backup Before Last Write
恢复上次写入前的备份	恢复上次写入前的备份	Restore Backup Before Last Write
恢复原始备份	恢复原始备份	Restore Original Backup
恢复并校验	恢复并校验	Restore and Verify
副本编辑	副本编辑	Copy Editing
写入前核对	写入前核对	Review Before Writing
备份与恢复	备份与恢复	Backup & Restore
用核对过的备份恢复当前副本？	使用已通过校验的备份恢复当前副本？	Restore the current copy from the verified backup?
日志级别	日志级别	Log Level
全部	全部	All
导出当前筛选结果	导出当前筛选结果	Export Current Filtered Results
仅本次应用会话内的真实操作，最多500条。不记录文件内容、路径或网络地址。	仅保留本次会话的操作记录，最多 500 条。不记录文件内容、路径或网络地址。	Only real actions from this app session, up to 500. File contents, paths, and network addresses are never recorded.
本次会话还没有可记录的操作。	本次会话暂无操作记录。	No actions have been recorded in this session yet.
没有匹配的日志。	没有匹配的日志。	No matching log entries.
未能导出日志	未能导出日志	Log Export Failed
应用外观	应用外观	App Appearance
深色、浅色或跟随系统，仅影响本应用，不会更改iOS的系统外观。	可选择深色、浅色或跟随系统。仅影响本应用，不会更改 iOS 的系统外观。	Dark, light, or follow system. Changes only this app, never the iOS appearance setting.
Device Pairing Guide	设备配对指引
Notification Sound Capture Guide	通知声音捕获指引
Steps	步骤
Needs another app	需要其他 App
Device Pairing & Sound Capture	设备配对与声音捕获
On this iPhone, go to Settings, then Privacy & Security → Developer Mode.	在这台 iPhone 上，打开“设置”，再进“隐私与安全性 → 开发者模式”。
Enter the 6-digit code	输入 6 位配对码
Check the pairing record	核对配对记录
In DVT Virtual Location, start the built-in loopback if available, or connect your selected loopback. Capture checks RSD port 49152; an ordinary proxy VPN is not enough.	在「DVT 虚拟定位」中启动可用的内置回环，或连接你选择的回环。采集会检查 RSD 端口 49152，普通代理 VPN 不能替代回环。
Privacy & Security → Developer Mode	隐私与安全性 → 开发者模式
Pair this iPhone once	这台 iPhone 只需配对一次
Check the local loopback	检查本机回环
Start Capture	开始采集
Stop Capture	停止采集
reloc.favorite.taipei_101.name	台北 101	Taipei 101
reloc.favorite.taipei_101.subtitle	台北市信义区	Xinyi District, Taipei
reloc.favorite.tokyo_station.name	东京站	Tokyo Station
reloc.favorite.tokyo_station.subtitle	日本东京都千代田区	Chiyoda City, Tokyo, Japan
reloc.gpx.error.invalid_xml	GPX 文件格式无效：%@	Invalid GPX XML format: %@
reloc.gpx.error.no_coordinates	该 GPX 文件中未找到有效坐标点。	No valid coordinates found in this GPX file.
reloc.gpx.error.too_large	GPX 文件体积超过 20 MB 限制。	GPX file exceeds the 20 MB size limit.
reloc.gpx.error.unreadable	无法读取所选 GPX 文件。	Unable to read the selected GPX file.
dvt.error.pair_verify_failed	配对验证失败	Pairing verification failed
dvt.error.srp_auth_failed	配对码不正确	Wrong pairing code
dvt.error.pairing_rejected	设备拒绝了配对	The device declined pairing
dvt.error.malformed_pairing_data	配对数据已损坏	Pairing data is corrupted
dvt.error.host_identity_mismatch	主机身份与配对记录不符	Host identity does not match the pairing record
dvt.error.dvt_service_not_found	未找到开发者定位服务	Developer location service not found
dvt.error.developer_disk_image_missing	缺少开发者磁盘镜像	Developer disk image is missing
dvt.error.developer_mode_not_enabled	未开启开发者模式	Developer Mode is not on
dvt.error.version_handshake_failed	版本握手失败	Version handshake failed
dvt.error.tunnel_failed	隧道建立失败	Failed to build the tunnel
dvt.error.vpn_unreachable	本机服务连接中断	Local service connection interrupted
dvt.error.session_lost	定位会话已断开	Location session was lost
dvt.error.dvt_channel_failed	定位通道打开失败	Failed to open the location channel
dvt.error.user_cancelled	已取消	Cancelled
dvt.error.no_pairing_record	没有配对记录	No pairing record
dvt.error.timed_out	操作超时	Timed out
dvt.error.invalid_argument	参数无效	Invalid argument
dvt.error.underlying	出现未知错误	An unknown error occurred
dvt.error.pairing_retry_blocked	上一配对还在退出	Previous pairing still winding down
dvt.error.pairing_publish_failed	未能广播本机配对服务	Could not advertise the pairing service
dvt.error.pairing_network_denied	没有可用的本地网络权限	Local Network access is unavailable
dvt.recovery.pair_verify_failed	请重新配对	Please pair again
dvt.recovery.srp_auth_failed	请检查 6 位配对码后重试	Check the 6-digit code and try again
dvt.recovery.pairing_rejected	请在设备上允许配对后重试	Allow pairing on the device and try again
dvt.recovery.malformed_pairing_data	请删除配对记录后重新配对	Delete the pairing record and pair again
dvt.recovery.host_identity_mismatch	请重新配对以更新主机身份	Pair again to update the host identity
dvt.recovery.dvt_service_not_found	请确认设备已连接开发者服务后重试	Make sure the developer service is reachable and try again
dvt.recovery.developer_disk_image_missing	请先挂载开发者磁盘镜像	Mount the developer disk image first
dvt.recovery.developer_mode_not_enabled	请在“设置 > 隐私与安全性 > 开发者模式”中开启	Turn it on in Settings > Privacy & Security > Developer Mode
dvt.recovery.version_handshake_failed	可能需要更新 LilaShift 或 iOS 版本	You may need to update LilaShift or iOS
dvt.recovery.tunnel_failed	请检查 VPN 连接后重试	Check the VPN connection and try again
dvt.recovery.vpn_unreachable	请检查当前回环与配对状态，解锁本机后重新检测。	Check loopback and pairing, unlock this device and try again.
dvt.recovery.session_lost	请重新开始定位会话	Start the location session again
dvt.recovery.dvt_channel_failed	请重新开始定位会话	Start the location session again
dvt.recovery.user_cancelled	可随时重新开始配对	You can start pairing again any time
dvt.recovery.no_pairing_record	请先完成配对	Pair the device first
dvt.recovery.timed_out	设备无响应，请重试	The device did not respond. Try again.
dvt.recovery.invalid_argument	请检查输入后重试	Check the input and try again
dvt.recovery.underlying	请重试，若反复出现请反馈	Try again, and report it if it keeps happening
dvt.recovery.pairing_retry_blocked	请稍等，待上一配对退出后再重试。	Wait for the previous pairing to finish winding down, then retry.
dvt.recovery.pairing_local_network	请在“设置 > 隐私与安全性 > 本地网络”中允许 LilaShift，然后回到 App 重试。若仍失败，请导出配对诊断。	Allow LilaShift in Settings > Privacy & Security > Local Network, then return to the app and try again. Export pairing diagnostics if it still fails.
dvt.recovery.pairing_bonjour_configuration	当前安装包未声明配对服务，请更新 LilaShift。	This build lacks the required Bonjour service declaration. Update LilaShift.
dvt.status.idle	就绪	Ready
dvt.status.pairing	正在配对…	Pairing…
dvt.status.verifying	正在验证配对…	Verifying pairing…
dvt.status.connecting	正在连接…	Connecting…
dvt.status.handshaking	正在握手…	Handshaking…
dvt.status.opening_channel	正在打开定位通道…	Opening the location channel…
dvt.status.simulating	正在模拟定位	Simulating location
dvt.status.clearing	正在恢复真实定位…	Restoring real location…
dvt.status.disconnected	已断开	Disconnected
dvt.status.recovering	正在恢复定位…	Recovering location simulation…
dvt.status.confirmation_pending	正在确认定位是否生效…	Confirming the simulated location…
dvt.status.confirmation_unconfirmed	未确认定位已生效	Location not confirmed
dvt.status.confirmation_confirmed	定位已确认生效	Location confirmed
dvt.pairing.code_title	配对码	Pairing Code
dvt.pairing.code_hint	在“设置”中输入此 6 位码完成配对	Enter this 6-digit code in Settings to finish pairing
dvt.pairing.countdown	剩余 %d 秒	%d seconds left
dvt.pairing.cancel	取消配对	Cancel Pairing
dvt.pairing.start_title	与本机配对	Pair with This Device
dvt.pairing.start_hint	LilaShift 将作为配对宿主广播，iPhone 须在“设置”里完成配对。配对码只显示一次，完成后即失效。	LilaShift broadcasts as the pairing host; finish pairing in Settings on the iPhone. The code is shown once and expires when pairing finishes.
dvt.honesty.simulated_by_software	开发者模拟定位（isSimulatedBySoftware）	Developer-simulated location (isSimulatedBySoftware)
dvt.honesty.apps_may_refuse	自带定位校验的应用（如 Pokémon GO、钉钉增强校验）会拒绝开发者模拟位置，这是预期行为，无法绕过。	Apps with their own location checks (such as Pokémon GO or DingTalk's enhanced check) refuse developer-simulated locations. This is expected and cannot be bypassed.
dvt.honesty.map_not_proof	会话显示“已模拟”不等于地图蓝点已移动，请以地图 App 为准。	A session showing “simulating” does not mean the map's blue dot has moved — check in a map app.
dvt.honesty.developer_mode_note	须先在“设置”中开启开发者模式。	Developer Mode must be turned on in Settings first.
dvt.honesty.unverified_note	DVT 在 iOS 27.0.1 上尚未真机验证，定位是否生效以实际地图为准。	DVT has not been verified on a real iOS 27.0.1 device; whether the location takes effect must be checked on a real map.
dvt.coexistence.dvt_running	DVT 定位正在运行	DVT location is running
dvt.coexistence.exclusive	模拟期间只生效这一个模拟位置；停止后恢复真实定位。	While simulating, only this simulated location is active; stopping restores the real location.
dvt.map.add_favorite	加入收藏	Save to Places
dvt.map.dropped_pin	落点	Dropped Pin
dvt.map.favorite_name_placeholder	输入收藏名称	Enter a name
dvt.map.favorites	收藏	Places
dvt.map.gpx_export	导出 GPX	Export GPX
dvt.map.gpx_import	导入 GPX	Import GPX
dvt.map.gpx_point	GPX 定位点	GPX Point
dvt.map.gpx_route_unsupported	DVT 只支持单点定位，不支持轨迹播放。	DVT supports a single fixed point only, not route playback.
dvt.map.no_favorites	暂无收藏地点	No saved places yet
dvt.map.search	搜索地点	Search Places
dvt.map.search_placeholder	搜索地点或输入“纬度, 经度”	Search places or enter “latitude, longitude”
dvt.map.search_privacy	搜索使用 Nominatim 服务，查询会发送到该服务。	Search uses the Nominatim service; your query is sent to it.
dvt.map.style_hybrid	混合	Hybrid
dvt.map.style_satellite	卫星	Satellite
dvt.map.style_standard	标准	Standard
dvt.map.tap_hint	点按地图落点	Tap the map to drop a pin
dvt.mechanisms.empty	暂无机制记录	No mechanisms yet
dvt.mechanisms.title	匹配机制	Matching Mechanisms
dvt.mechanism.vpn_ok	本机服务已响应	Local service responded
dvt.mechanism.pair_verify_ok	配对验证通过	Pairing verified
dvt.page.title	DVT 虚拟定位	DVT Virtual Location
dvt.page.subtitle	开发者模拟定位（需要配对和本机回环）	Developer location simulation (requires pairing and local loopback)
dvt.catalog.title	虚拟定位	Virtual Location
dvt.catalog.subtitle	自由选择位置，模拟移动路线	Choose any location and simulate a route
dvt.pairing.discovery_note	配对开始后，请去“设置 > 隐私与安全性 > 开发者模式 > 与 App 配对”完成配对。	After pairing starts, finish it in Settings > Privacy & Security > Developer Mode > Pair with App.
dvt.pairing.forget	忘记配对	Forget Pairing
dvt.pairing.forget_confirm	确定要删除本机保存的配对记录吗？删除后须重新配对。	Delete the pairing record saved on this device? You will need to pair again.
dvt.pairing.fresh_identity_note	每次重新配对都会生成新的配对身份，须重走“设置”里的配对流程。	Each re-pairing creates a new pairing identity and requires the Settings pairing flow again.
dvt.pairing.no_code_yet	暂无配对码	No code yet
dvt.pairing.start_button	开始配对	Start Pairing
dvt.pairing.success	配对成功	Paired
dvt.pairing.unknown	配对状态未知	Pairing status unknown
dvt.pairing.unknown_hint	无法读取钥匙串中的配对记录，请稍后重试。	The pairing record in the keychain could not be read. Try again later.
dvt.pairing.step_code	输入 App 显示的 6 位配对码	Enter the 6-digit code shown by the app
dvt.pairing.step_developer_mode	在“设置”中开启开发者模式	Turn on Developer Mode in Settings
dvt.pairing.step_pair	在“开发者模式”里点“与 App 配对”，选择 LilaShift	In Developer Mode, tap “Pair with App” and choose LilaShift
dvt.pairing.phase_waiting	正在等待设备连接…	Waiting for the device to connect…
dvt.pairing.phase_connected	设备已连上，正在握手…	Device connected — handshaking…
dvt.pairing.phase_unresponsive	设备已连上，但握手没有回应	Device connected, but the handshake is not responding
dvt.pairing.phase_unresponsive_hint	请确认设备仍在配对页，或点重试重新开始。	Check the device is still on the pairing screen, or retry.
dvt.pairing.timeout_no_connection	超时：设备一直没有连接（广播已发出，未收到连接）。	Timed out: the device never connected (advertised, no connection arrived).
dvt.pairing.timeout_connected	超时：设备已连上，但握手没有回应。	Timed out: the device connected but the handshake never answered.
dvt.pairing.timeout_code_delivered	超时：配对码已发出，但配对没有完成。	Timed out: the code was delivered but pairing did not finish.
dvt.pairing.notification_denied	通知横幅不可用（未授权）：请记下上方配对码，或从剪贴板粘贴。	Notification banners are unavailable (not authorized): note the code above or paste it from the clipboard.
dvt.pairing.retry_blocked	上一配对还在退出，请稍等再重试。	The previous pairing is still winding down — please wait before retrying.
dvt.pairing.retry_blocked_recheck	重新检查	Check Again
dvt.pairing.retry_button	重试	Retry
dvt.pairing.diagnostics_title	配对诊断日志	Pairing Diagnostics
dvt.pairing.diagnostics_empty	暂无诊断记录。	No diagnostic entries yet.
dvt.pairing.diagnostics_export	导出诊断日志	Export Diagnostics
dvt.pairing.keepalive_title	紫序配对	LilaShift Pairing
dvt.pairing.keepalive_subtitle	正在等待设备连接	Waiting for the device to connect
dvt.session.no_coordinate	请先在地图上选一个坐标	Pick a coordinate on the map first
dvt.session.rebuild	重建会话	Rebuild Session
dvt.session.start	开始定位	Start Location
dvt.session.stop	停止并恢复真实定位	Stop & Restore Real Location
dvt.session.vpn_required	请先验证回环和配对	Verify loopback and pairing first
dvt.vpn.appstore_button	去 App Store 下载	Get it on the App Store
dvt.vpn.checking	正在检查本机服务…	Checking local service…
dvt.vpn.connected	VPN 已连接	VPN connected
dvt.vpn.interface_only	已检测到 VPN 接口，但开发者服务无响应	VPN interface found, but the developer service is not responding
dvt.vpn.launch_prompt_hint	开启后，每次打开 App 时会提示你去连接 VPN；连接动作仍须你手动点按。	When on, opening the app prompts you to connect to the VPN; connecting still needs your tap.
dvt.vpn.launch_prompt_toggle	启动时提示连接 VPN	Prompt to connect VPN on launch
dvt.vpn.manual_hint	若已安装 LocalDevVPN 但打不开，请手动打开它并连接。	If LocalDevVPN is installed but will not open, open it manually and connect.
dvt.vpn.not_checked	尚未检查 VPN 连接	VPN connection not checked yet
dvt.vpn.not_connected	VPN 未连接	VPN not connected
dvt.vpn.not_installed	未安装 LocalDevVPN	LocalDevVPN is not installed
dvt.vpn.open_button	打开所选通道	Open selected tunnel
dvt.vpn.prompt_body	请开启所选的本机回环，再回到紫序检查本机服务和配对状态。	Start the selected loopback, then return to check the service and pairing.
dvt.vpn.prompt_later	稍后再说	Later
dvt.vpn.prompt_title	检查本机通道	Check local connection
dvt.vpn.recheck	重新检查	Check Again
dvt.vpn.title	VPN 连接	VPN Connection
dvt.confirmation.failure.timed_out	确认超时：未能在时限内读到定位。	Confirmation timed out: no location reading arrived in time.
dvt.confirmation.failure.location_unavailable	读不到本机定位。	No location reading available.
dvt.confirmation.failure.not_simulated	读到的定位不是模拟定位。	The reading is not a simulated location.
dvt.confirmation.failure.coordinate_mismatch	读到的坐标与目标不一致。	The reading does not match the target coordinate.
dvt.confirmation.failure.authorization_denied	定位权限被拒绝。	Location permission was denied.
My Device	我的设备
Device Status	设备状态
Smart Enhancements	智能增强
Recent Activity	最近操作
Pending Items	待处理事项
All Features	全部功能
Location & Device	定位与设备
System Management	系统管理
Diagnostics & Monitoring	诊断与监控
Data & Security	数据与安全
About & Help	关于与帮助
Tutorial	使用教程
FAQ	常见问题
Feedback	反馈入口
Needs a device condition	需要设备条件
Preview only	仅预览
Not implemented	尚未实现
Preview and export only — nothing is changed.	仅预览与导出，不修改系统。
Read-only — nothing is changed.	只读，不修改系统。
No recovery needed	无需恢复
Stop the simulation on the DVT page.	在 DVT 页停止模拟。
Restore from the Backups page.	在备份页恢复。
What it does	用途
What it changes	实际修改内容
Device requirements	设备要求
System requirements	系统要求
Modifies the system	是否修改系统
Verification status	验证状态
How to recover	如何恢复
Sort by Frequency	按使用频率排序
No recent activity yet.	最近暂无操作。
No pending items.	暂无待处理事项。
软件更新	软件更新	Software Update
有新版本	有新版本	Update Available
远程资源中心	远程资源中心	Remote Resource Center
消息中心	消息中心	Message Center
Open App Language Settings	打开应用语言设置
LilaShift follows iOS language settings. If Preferred Language is shown in App Settings, choose Simplified Chinese there.	紫序正在跟随系统语言。如 iOS 应用设置中有“首选语言”，可在那里选择简体中文。
Import MobileGestalt File	导入 MobileGestalt 文件
Live probe — AI enabled	实时探针——AI 已启用
Not enabled	未启用
Not supported	不支持
Update Available	有可用更新
Public device info comes from system APIs. Document features need this device's MobileGestalt plist — import it here, or share it to LilaShift from Files.	公开设备信息来自系统 API。文档功能需要本设备的 MobileGestalt plist——可在此导入，或从“文件”分享到 LilaShift。
Live device reading is unavailable on this installation: the system MobileGestalt cache is outside the app's permitted storage and no authorized live-read service is present. The public device information shown here comes from system APIs. To use document features, import this device's MobileGestalt plist file.	本安装环境无法实时读取设备：系统 MobileGestalt 缓存不在本应用允许的存储范围内，且当前没有已授权的实时读取服务。此处显示的公开设备信息来自系统 API。如需使用文档功能，请导入本设备的 MobileGestalt plist 文件。
This plist is a device-bound export from LilaShift and its proof verified. Import it?	此 plist 是 LilaShift 导出的设备绑定文件，内置证明已验证。是否导入？
This plist could not be verified as belonging to this device, because a trusted device identity is unavailable on this installation. You can import it as a read-only preview; restoring from it stays locked. Import as preview?	无法验证此 plist 属于本设备，因为当前安装环境无法获取可信设备身份。你可以将其作为只读预览导入；从中恢复仍被锁定。是否作为预览导入？
Read Device Status	读取设备状态
Apps that are not shown in the audio library can use this capture to obtain their notification-sound paths once the log channel is available.	未出现在声音库中的 App，可以在日志通道就绪后通过这项采集获得它们的通知音路径。
Capture Notification Sounds	采集通知音
Capture Status	采集状态
Capture checks the pairing record, the LocalDevVPN tunnel and the device log service in order, then listens to the device log while notification sounds play.	采集会依次检测配对记录、LocalDevVPN 隧道与设备日志服务，然后在通知音播放时监听设备日志。
Capture failed.	采集失败。
Capture listens to the device system log while a notification sound plays, and records which app played which sound file for the App Audio Library. The checks run in LilaShift; on this build the device log channel is not yet available, so the capture page runs the pairing, tunnel and service checks and then stops with that reason shown — it never pretends a sound was captured.	采集会在通知音播放时监听设备系统日志，记录哪个 App 播放了哪个声音文件，供 App 声音库使用。各项检测在紫序内运行；当前版本尚无法打开设备日志通道，因此采集页会依次完成配对、隧道与日志服务检测，然后停下并显示原因——绝不假装已采集到声音。
Capture stopped.	采集已停止。
Captured Apps	已采集的 App
Captured Notification Sounds	已采集的通知音
Capturing — let a notification play its sound now.	正在采集——现在让一条通知播放它的声音。
Checking the LocalDevVPN tunnel…	正在检测 LocalDevVPN 隧道…
Checking the device log service…	正在检测设备日志服务…
Checking the pairing record…	正在检测配对记录…
Enter the 6-digit code shown in LilaShift, in the Dynamic Island, or in the notification.	输入紫序中、灵动岛上或通知里显示的 6 位配对码。
I Understand, Get Started	我已了解，开始使用
In Developer Mode, tap Pair with App and choose LilaShift.	在开发者模式中，点「与 App 配对」并选择紫序。
In LilaShift, open the App Audio Library and tap the capture button in the toolbar to open Capture Notification Sounds.	在紫序中打开 App 声音库，点工具栏中的采集按钮，打开「采集通知音」。
In LilaShift, open the DVT Virtual Location page and tap Pair with This Device. LilaShift broadcasts as the pairing host and waits for this iPhone to connect.	在紫序中打开 DVT 虚拟定位页，点「与此设备配对」。紫序会以配对主机身份广播，等待这台 iPhone 连接。
Just Look Around First	先随便看看
No pairing record is saved. Pair this iPhone on the DVT Virtual Location page first — see the Device Pairing Guide.	尚未保存配对记录。请先在 DVT 虚拟定位页配对这台 iPhone——见设备配对指引。
No sounds captured yet.	尚未采集到任何声音。
Not Saved	未保存
Open Capture Notification Sounds	打开采集通知音
Opening the device log channel…	正在打开设备日志通道…
Pair once: LilaShift reuses the saved record whenever a device service needs the tunnel, including notification-sound capture. To remove it, use Forget Pairing on the DVT Virtual Location page. After pairing, Settings → Developer Mode keeps a LilaShift entry: it only works while LilaShift is waiting for a pairing connection inside the app. Tapping it at any other time shows a connection-interrupted message — that is normal, ignore it; every device service starts from inside LilaShift.	只需配对一次：每当设备服务需要隧道时，紫序都会复用已保存的记录，通知音采集也不例外。如需移除，请在 DVT 虚拟定位页使用「忘记配对」。配对完成后，系统设置 → 开发者模式里会留一个 LilaShift 条目：它只在紫序 App 内开着配对等待时有用，平时点它提示连接中断属正常现象，不用管；设备服务都从紫序 App 内发起。
After pairing, Settings → Developer Mode keeps a LilaShift entry: it only works while LilaShift is waiting for a pairing connection inside the app. Tapping it at any other time shows a connection-interrupted message — that is normal, ignore it; every device service starts from inside LilaShift.	配对完成后，系统设置 → 开发者模式里会留一个 LilaShift 条目：它只在紫序 App 内开着配对等待时有用，平时点它提示连接中断属正常现象，不用管；设备服务都从紫序 App 内发起。
dvt.pairing.host_idle	配对主机：未开启等待	Pairing host: not waiting
dvt.pairing.host_waiting	配对主机：等待连接中	Pairing host: waiting for a connection
Pair this iPhone in LilaShift first (see the Device Pairing Guide). Capture reads the saved pairing record, and it cannot start without it.	先在紫序中配对这台 iPhone（见设备配对指引）。采集会读取已保存的配对记录，没有它无法开始。
Pairing Record	配对记录
Pairing connects this iPhone to LilaShift itself, so LilaShift can open the device services it needs over the selected local loopback. Pairing runs in LilaShift: start it on the DVT Virtual Location page, finish it in Settings, and the record is saved in the Keychain.	配对后，紫序可通过所选本机回环访问这台 iPhone 的设备服务。在「DVT 虚拟定位」中开始配对，在「设置」中完成，配对记录保存在钥匙串中。
Pairing runs in LilaShift; capture checks report their result on the capture page.	配对在紫序内运行；采集检测的结果会在采集页上报告。
Ready.	已就绪。
Saved	已保存
Start pairing in LilaShift	在紫序中开始配对
Stopped — see below.	已停止——见下方说明。
Tap Pair with App and choose LilaShift	点「与 App 配对」并选择紫序
Tap Start Capture. The page checks the pairing record, the tunnel and the device log service in order; if the log channel is not available it stops and shows why, and records nothing.	点「开始采集」。页面会依次检测配对记录、隧道与设备日志服务；如果日志通道不可用，就会停下并显示原因，不记录任何内容。
The LocalDevVPN tunnel did not answer on its RSD port (49152). Open LocalDevVPN, connect the loopback tunnel, then try again.	LocalDevVPN 隧道在其 RSD 端口（49152）上没有响应。请打开 LocalDevVPN，接通回环隧道后重试。
The device log channel is not yet available in LilaShift's device library, so capture stops here and records nothing. The pairing, tunnel and service checks above all passed.	设备日志通道在紫序的设备库中尚不可用，因此采集到此停止，不记录任何内容。上方的配对、隧道与服务检测均已通过。
The saved pairing record could not be verified. Pair this iPhone again on the DVT Virtual Location page.	已保存的配对记录无法通过验证。请在 DVT 虚拟定位页重新配对这台 iPhone。
This device does not offer the log service (com.apple.os_trace_relay) over the tunnel, so there is no log stream to capture from.	这台设备没有经隧道提供日志服务（com.apple.os_trace_relay），因此没有可采集的日志流。
Verifying the pairing record…	正在验证配对记录…
When pairing finishes, the DVT page shows this device's name and model and saves the pairing record in the Keychain. If the saved pairing record is missing, pair this iPhone again.	配对完成后，DVT 页会显示这台设备的名称与型号，并把配对记录存入钥匙串。如果已保存的配对记录丢失，请重新配对这台 iPhone。
While capture is running, let the app send you a notification so its sound plays, then tap Stop Capture and review the list. Each entry shows the app and the sound file name with its location, such as Library/Sounds. A system default tone has no file to replace.	采集运行期间，让目标 App 给你发一条通知，使它的声音播放出来，然后点「停止采集」并查看列表。每条记录都会显示 App 与声音文件名及其位置，例如 Library/Sounds。系统默认提示音没有可替换的文件。
%d apps	%d 个应用
%d files	%d 个文件
Add Custom Icon	新增自定义图标
All backups are saved in-place inside the target system directories, so they can still be restored after reinstalling LilaShift.	所有备份都原地保存在目标系统目录里，卸载重装紫序后仍可还原。
All badges cleared. Refresh SpringBoard to apply (or force-restart if they don't clear).	已清除全部角标，刷新 SpringBoard 生效（如未变化请强制重启）。
All custom icons removed and original layout restored. Refresh SpringBoard to apply.	已清除全部自定义图标并恢复原始桌面布局，刷新 SpringBoard 生效。
App Badges	应用红点角标
App badge values	应用角标值
Apple Card and Apple Cash render in real time with Metal and have no static artwork, so a replacement will not show.	Apple Card 和 Apple Cash 用 Metal 实时渲染，没有静态卡面，换了也不会显示。
Applying changes…	正在应用…
Applying custom icon…	正在应用自定义图标…
Apps	应用列表
Artwork replaced	已换卡面
Auto-hide original app & replace in place	自动隐藏原图标并原地替换
Backup History	备份记录
Badge updated. Refresh SpringBoard to apply (or force-restart if it doesn't update).	角标已修改，刷新 SpringBoard 生效（如未变化请强制重启）。
Badges restored. Refresh SpringBoard to apply.	应用角标已恢复，刷新 SpringBoard 生效。
Bars	格数
Battery percentage	电量百分比
Breadcrumb text	面包屑文字
Bundle ID (e.g. com.tencent.xin)	Bundle ID（如 com.tencent.xin）
Card	卡片
Card Info	卡片信息
Cards	卡片
Carrier	运营商
Carrier name	运营商名称
Carrier text	运营商文字
Cellular bars	蜂窝信号格数
Change Card Face	更换卡面
Change Icon Image	更换图标图片
Changes written directly to disk. Reboot your device immediately without respringing — cfprefsd ignores disk writes on respring and may overwrite them.	修改已写入。请立刻强制重启手机（音量+ → 音量- → 长按电源键），切勿普通关机或刷新 SpringBoard。
Changes written. Refresh SpringBoard to apply them.	修改已写入，刷新 SpringBoard 生效。
Checking access…	正在检查访问通道…
Choose Icon Image	选择图标图片
Choose from Home Screen	从桌面应用中选择
Clear All	全部清除
Clear All App Badges	一键清除全部红点角标
Clear all app badges?	清除所有应用的红点角标？
Clearing all badges…	正在清除全部角标…
Clock text	时钟文字
Could not list cards:	未能读取卡片列表：
Could not obtain a lease:	未能取得访问许可：
Could not obtain access through the sandbox token channel. This iOS version may have patched it, or the app signature is not accepted by the helper service. LilaShift's other features are unaffected.	无法通过沙盒令牌通道取得访问权限。此 iOS 版本可能已修复该通道，或应用签名不被辅助服务接受。紫序的其他功能不受影响。
Could not obtain access:	未获得访问权限：
Could not reach the helper service:	未能连接辅助服务：
Crop & Preview	裁剪与预览
Current badges are backed up first. Restoring that backup later clears every badge again — including new ones that arrive after the backup — then writes the backed-up values back.	会先备份当前角标。之后还原该备份时，会先清掉全部角标——包括备份之后新到的角标——再把备份值写回。
Custom App Icons	自定义应用图标
Custom icon applied. Refresh SpringBoard to see it on your Home Screen.	自定义图标已写入，刷新 SpringBoard 后在桌面生效。
Display Name	图标显示名称
Drag to reposition and pinch to zoom.	拖动图片调整位置，双指缩放调整范围。
Enable at least one status bar override before applying.	请先开启至少一项状态栏覆盖再点应用。
Enter a display name for the icon.	请输入图标显示名称。
Enter a valid Bundle ID (for example com.tencent.xin).	请输入有效的 Bundle ID（例如 com.tencent.xin）。
Failed:	失败：
Hide Alarm	隐藏闹钟图标
Hide Bluetooth	隐藏蓝牙图标
Hide Focus	隐藏专注模式
Hide Icons	隐藏图标
Hide Location	隐藏定位箭头
Hide Rotation Lock	隐藏方向锁定
Hide Silent Bell	隐藏静音铃铛
Hide VPN	隐藏 VPN 图标
Home Screen Apps	桌面应用
Home Screen icons and layout	主屏幕图标与布局
Icon Image	图标图片
Later	稍后
Loading app badges…	正在读取应用角标…
Moves the original app icon into the App Library and places the custom icon in its exact Home Screen spot after a SpringBoard refresh.	刷新 SpringBoard 后，原应用图标将自动移入 App 资源库，新图标直接出现在原位置。
Needs the token access channel; if this iOS version has patched it, the page explains why it is unavailable.	需要令牌访问通道；若此 iOS 版本已修复该通道，页面会说明不可用原因。
Network type	网络制式
New Custom Icon	新建自定义图标
No .pkpass found in the Passes directory	Passes 目录里没有 .pkpass
No badge backup found.	未找到角标备份。
Not connected	未连接
Number or text (empty to clear)	输入数字或文字（留空清除）
Original app icon restored. Refresh SpringBoard to apply.	已还原原应用图标，刷新 SpringBoard 生效。
Original preferences restored on disk. Reboot your device immediately without respringing so cfprefsd loads the restored file.	原始偏好已恢复。请立刻强制重启手机（音量+ → 音量- → 长按电源键），切勿普通关机或刷新 SpringBoard。
Original preferences restored. Refresh SpringBoard to apply.	已还原原始偏好，刷新 SpringBoard 生效。
Original status bar restored. Restart your device without refreshing SpringBoard.	已还原原始状态栏。请直接重启设备，不要刷新 SpringBoard。
Output	输出
Override the carrier name, clock, battery and signal bars, or hide status icons. Needs the token access channel; originals are backed up in place.	覆盖运营商名称、时钟、电量与信号格，或隐藏状态图标。需要令牌访问通道；原始状态原地备份。
Override the cellular name shown in the status bar. The second SIM only appears on a dual-SIM device.	覆盖状态栏里显示的运营商名称。副卡只在双卡设备上显示。
Personalization Backups	个性化备份
Puts the original pre-write artwork files back.	把写入前的原始卡面文件放回去。
Read/write failed:	读写失败：
Refresh SpringBoard	重新整理 SpringBoard
Reload the Home Screen so status bar, icon, badge and other system changes take effect. This does not restart your device.	重新载入主画面，让状态栏、图标、角标等系统变更生效。不会重启设备。
Reloads the Home Screen (SpringBoard) so changes to the status bar, app icons, badges and other system personalization take effect.	重新载入主画面（SpringBoard），让状态栏、应用图标、角标等系统个性化变更生效。
Your device will not restart. The screen may go black for a few seconds, then return to the Lock Screen or Home Screen.	不会重启设备。屏幕可能会黑几秒，然后回到锁定屏幕或主画面。
Save any unsaved work in other apps first.	请先保存其他应用中未保存的内容。
Refresh SpringBoard now?	现在重新整理 SpringBoard？
Reloads the Home Screen process	重新载入主画面进程
Refreshing SpringBoard…	正在刷新 SpringBoard…
Remove All Custom Icons & Restore Layout	移除所有自定义图标并还原布局
Replace Home Screen app icons with your own images via WebClips. Needs the token access channel; the original layout is backed up in place.	用 WebClip 把主屏幕应用图标换成自己的图片。需要令牌访问通道；原始布局原地备份。
Replace the artwork of a real Wallet card. Needs the token access channel; the original artwork is backed up in place before writing.	替换钱包里真实卡片的卡面。需要令牌访问通道；写入前原始卡面原地备份。
Replaces the back-to-app breadcrumb shown at the top left.	替换左上角显示的返回应用面包屑。
Reset Crop	重置裁剪
Respring did not finish.	刷新未完成。
Restore All & Original Layout	还原全部图标与原始布局
Restore Original Card Face	还原原始卡面
Restore all custom icons?	还原全部自定义图标？
Restore backed-up app badges	还原备份的应用角标
Restore failed:	还原失败：
Restore from Personalization Backups, or the restore button on the tool page.	在「个性化备份」还原，或用工具页的还原按钮。
Restore original status bar	还原原始状态栏
Restore the in-place backups of the status bar, custom icons, app badges and wallet card faces — they survive reinstalling the app.	还原状态栏、自定义图标、应用角标与钱包卡面的原地备份——卸载重装后仍在。
Restore this card?	还原这张卡面？
Restored %d files. Force-quit Wallet and reopen it to apply.	已还原 %d 个文件。强退「钱包」再打开生效。
Restores the four personalization backups	还原四项个性化备份
Restoring	还原
Restoring…	正在还原…
Retry	重试
Running diagnostics…	正在运行诊断…
Satellite	卫星
Scanning Wallet…	正在扫描钱包…
Search apps or Bundle ID	搜索应用名或 Bundle ID
Second SIM bars	副卡信号格数
Second SIM name	副卡名称
Set, change or clear the red notification badge on any app. Needs the token access channel; current badges are backed up before every change.	设置、修改或清除任意应用的红点角标。需要令牌访问通道；每次修改前先备份当前角标。
Shown value	显示值
Status Bar	状态栏
Status bar archive removed. Reboot your device immediately without respringing — respringing causes SpringBoard to write the old override back from systemstatusd.	已删除状态栏覆盖归档。请立刻重启手机，切勿刷新 SpringBoard——刷新会让 SpringBoard 把 systemstatusd 内存里的旧覆盖重新写回磁盘。
Status bar override file	状态栏覆盖文件
Status bar overrides written. Refresh SpringBoard to apply.	状态栏覆盖已写入。刷新 SpringBoard 生效。
Status bar overrides written. Refresh SpringBoard to apply. When restoring later, reboot immediately without respringing.	状态栏覆盖已写入，刷新 SpringBoard 生效。以后还原时请立刻重启手机，不要刷新 SpringBoard。
Status bar restored. Refresh SpringBoard to apply.	已还原状态栏。刷新 SpringBoard 生效。
Subtitle	副标题
Target App	目标应用
Themed Icons	已自定义图标
This build is signed with an application-identifier that belongs to another app, so the helper service refuses the connection. Re-sign with a wildcard profile or one whose app id matches this app.	此构建的签名 application-identifier 属于其他应用，辅助服务拒绝连接。请用通配描述文件，或 app id 与本应用一致的描述文件重新签名。
This removes all custom-icon WebClips and restores the Home Screen layout saved before the first custom icon was applied. Apps installed or rearranged since then will move back to that earlier layout.	这会移除全部自定义图标 WebClip，并恢复首次应用自定义图标前保存的主屏幕布局。此后安装或挪动过的应用会回到当时布局。
Updating badge…	正在修改角标…
Wallet Card Face	钱包卡面
Wallet card artwork files	钱包卡面文件
Wi-Fi bars	Wi-Fi 格数
Writing	写入
Wrote %d files (sha256 %@…). Force-quit Wallet and reopen it to refresh the artwork.	已写入 %d 个文件（sha256 %@…）。强退「钱包」再打开刷新卡面。
applicationState.db not found.	未找到应用角标数据库。
could not build StatusBarOverrides.archive	生成 StatusBarOverrides.archive 失败
verification failed:	校验失败：
verification failed: StatusBarOverrides.archive	回读校验失败：StatusBarOverrides.archive
verification failed: statusBarOverrides	回读校验失败：statusBarOverrides
Paste Sandbox Token (blobswap)	粘贴沙盒令牌（blobswap）
Sandbox Token	沙盒令牌
If this build is signed with a certificate bound to another bundle id, install the blobswap helper, tap Active there to generate tokens, copy them, and paste them here. The tokens are saved on this device and reused on launch.	如果这个包是用绑其他包名的证书签的，先装 blobswap 助手，在里面点 Active 生成令牌，复制后粘贴到这里。令牌会保存在本机，每次打开自动生效。
Paste from Clipboard	从剪贴板粘贴
Import Tokens	导入令牌
Imported %d token(s). Checking access again…	已导入 %d 条令牌，正在重新检查权限…
No valid token found. Copy the full token text from blobswap and try again.	没找到有效令牌。从 blobswap 复制完整的令牌文本再试。
Clear Saved Tokens	清除已保存的令牌
Or paste a blobswap sandbox token below — that works with any certificate.	或者在下面粘贴 blobswap 沙盒令牌，任何证书都能用。
The imported sandbox token does not cover /private/var/mobile/Library, which these tools need. In the token helper, also generate a token for /private/var/mobile/Library, then copy it back and import it here.	已导入的沙盒令牌缺少 /private/var/mobile/Library 路径，而这些工具需要它。请回令牌助手补生成 Library 令牌，再复制回来导入。
Customize the first screen when an app opens	自定义应用开启时的第一画面
Customize the system look and experience	自定义系统外观与使用体验
Check the network in one tap and pinpoint connection issues	一键检测网络，快速定位连接问题
Explore more practical features	探索更多实用功能
Move Up	上移
Move Down	下移
More Tools Cards	更多工具卡片
Show or hide each group on the More Tools page. Advanced diagnostics always stays.	选择在更多工具页显示哪些分组。高级诊断始终保留。
Diagnostics Sections	诊断分区
Reorder and show or hide the diagnostics rows on the More Tools page. The order is saved on this device only.	在更多工具页对诊断行重新排序、显示或隐藏。顺序仅保存在本设备上。
%d of %d shown	已显示 %d/%d
Catalog preview: %@	目录预览：%@
All diagnostics sections are hidden. Re-enable them in System Personalization.	诊断分区已全部隐藏，请在系统个性化重新开启。
A single HTTPS line can be a subscription address fetched over the network, or an HTTPS proxy node stored locally. Choose which one this is; it will not be reclassified automatically.	单行 HTTPS 既可以是需要联网获取的订阅地址，也可以是本地保存的 HTTPS 代理节点。请选择用途，选错不会自动改判。
Automatic selection	自动优选
Choose candidate nodes to switch to	选择要切换的候选节点
Current mode	当前模式
Current node	当前节点
Global direct uses no node, so there is nothing to switch. Disconnect first to reconnect in a proxy mode.	全局直连不使用节点，没有可切换的节点。如需改用代理模式，请先断开再重新连接。
Import as a subscription address	作为订阅地址导入
Import as an HTTPS node	作为 HTTPS 节点导入
Local text is parsed only on this device and sends no request to any server. Node credentials stay on this device.	本地文本只在本机解析，不会向任何服务器发送请求。节点凭据仅保存在本机。
No QR code was found in that photo. Choose a clearer photo with the whole code visible, or paste instead.	照片中未识别到二维码。请换一张更清晰、二维码完整的照片，或改用剪贴板粘贴。
No tunnel extension in this package	此包未包含隧道扩展
Point the camera at a QR code. It fills the form when recognized and does not import automatically.	将二维码对准取景框，识别后自动填入，不会自动导入。
Subscription address or HTTPS node?	这是订阅地址还是 HTTPS 节点？
That photo contains several QR codes, so it is unclear which one to import. Crop it to a single code and try again.	照片中有多个二维码，无法确定要导入哪一个。请裁剪到只剩一个二维码后重试。
The clipboard has no text to paste. Copy a node or subscription address first.	剪贴板中没有可粘贴的文本。请先复制节点或订阅地址。
The connection could not be established and remains disconnected. Check the node and signing entitlements, then try again.	连接未能建立，已保持断开。请检查节点可用性与签名权限后重试。
The current node is no longer in the library. The existing connection is unaffected; choose a new node before switching.	当前节点已不在资料库中，现有连接不受影响；切换前请先选择新节点。
The previously selected node is no longer in the library. Choose another node.	上次选择的节点已不在资料库中，请重新选择。
This is already the current selection. Choose a different node to switch.	已是当前选择，换一个节点后才能切换。
This package does not contain the LilaShiftPacketTunnel extension, so no VPN connection can start on this device. Nodes and subscriptions can still be imported and managed. Use the complete package with the tunnel extension, signed with a certificate and profiles that grant packet-tunnel-provider (Network Extension). A free Apple ID (Personal Team) has no such entitlement.	当前安装包不含 LilaShiftPacketTunnel 隧道扩展，无法在本机建立 VPN 连接。节点与订阅仍可导入和管理；需要使用带隧道扩展的完整包，并用带 packet-tunnel-provider（Network Extension）权限的证书与描述文件签名，免费 Apple ID（Personal Team）没有该权限。
This file type is not supported. Share a MobileGestalt plist, an IPA, a .p12 certificate, a provisioning profile, a GPX route, a network configuration, or a wallpaper pack.	不支持这种文件类型。请分享 MobileGestalt plist、IPA、.p12 证书、描述文件、GPX 路线、网络配置或壁纸包。
The shared file is too large to import.	分享的文件太大，无法导入。
Open LilaShift to import the GPX route in Virtual Location.	打开紫序，在虚拟定位中导入 GPX 路线。
Open LilaShift to finish importing in App Signing.	打开紫序，在应用签名中完成导入。
WeChat Liquid Glass	微信液态玻璃
Liquid Glass Customization	液态玻璃定制
System-level Liquid Glass switches written to the global preference domain: gray fallback material, per-surface rim highlights, Dock and Lock Screen glass, forcing glass in older apps, highlight and border opacity, with original-value backup, read-back verification and reset-all. Needs the token access channel; reboot to apply.	系统级液态玻璃开关，写入全局偏好域：灰底回退材质、分区去亮边、Dock 与锁屏玻璃、强制老 App 启用、高光与边框透明度；原值备份、回读确认、可重置全部。需要 令牌通道，重启生效。
Turn on the Liquid Glass interface inside WeChat and other apps by writing each app's own local experiment switch. Needs the token access channel; the original state is backed up before the first write.	写入各应用自身的本地实验开关，开启微信等应用内的液态玻璃界面。需要令牌访问通道；首次写入前会备份原始状态。
Turn on the Liquid Glass interface inside WeChat and other apps, by writing each app's own local experiment switch. No injection and no re-signing of the target app.	写入各应用自身的本地实验开关，开启微信等应用内的液态玻璃界面。不注入、不重签目标应用。
Needs the token access channel; if this iOS version has patched it, this page explains why it is unavailable.	需要令牌访问通道；若当前 iOS 版本已修复该通道，本页会说明不可用的原因。
New Feature	新功能
Turn on Liquid Glass inside WeChat and QQ. Backs up the original switch first.	开启微信与 QQ 内的液态玻璃。会先备份原始开关状态。
WeChat	微信
QQ	QQ
Weibo	微博
Taobao	淘宝
Xiaohongshu	小红书
Bilibili	哔哩哔哩
X	X
WeCom	企业微信
Catalogued	已收录
Not Checked	未检查
Check Status	检查状态
Catalogued with its verified switch; the writer for this app is not in LilaShift yet, so there is no toggle here.	已收录其已核实的开关；紫序尚未实现该应用的写入，因此这里没有开关。
Liquid Glass is on	液态玻璃已开启
Liquid Glass is off	液态玻璃未开启
Cache locked	缓存已锁定
Access token	访问令牌
If writes fail with an access error, this build's certificate may not be accepted by the helper service. Paste a blobswap sandbox token instead — that works with any certificate.	若写入因访问错误失败，可能是当前证书不被辅助服务接受。改为粘贴 blobswap 沙盒令牌——任何证书都能用。
Fully quit the app first	请先完全退出该应用
Swipe the app away in the app switcher so it is fully quit, then confirm. Writing while it is running can be overwritten when it syncs. The original state is backed up before the first write.	在多任务界面上滑结束该应用，确保完全退出后再确认。运行中写入可能被它同步时覆盖。首次写入前会备份原始状态。
I quit it — Enable	已退出，开启
I quit it — Disable	已退出，关闭
I quit it — Restore	已退出，还原
Written. Fully quit the app, then reopen it to see Liquid Glass.	已写入。请完全退出该应用后重新打开，即可看到液态玻璃。
Turned off. Fully quit the app, then reopen it.	已关闭。请完全退出该应用后重新打开。
Restored to the original state. Fully quit the app, then reopen it.	已还原到原始状态。请完全退出该应用后重新打开。
Could not find the data container for	找不到该应用的数据容器：
Make sure the app is installed and has been opened and signed in at least once.	请确认已安装该应用，并至少打开登录过一次。
Could not find the experiment cache for	找不到该应用的实验缓存：
Open the app, sign in, fully quit it, then try again.	请打开该应用登录，再完全退出后重试。
No signed-in account switch was found for	没有找到已登录账号的开关：
No original-state backup exists for	没有该应用的原始状态备份：
Read-back verification failed; the original files were restored.	回读校验失败，已恢复原始文件。
WeChat/QQ local experiment switch	微信/QQ 本地实验开关
Use Restore on the tool page to put the original switch state back.	在工具页点「还原」，即可恢复原始开关状态。
System Ringtone Import	系统铃声导入
Bark Push	Bark 推送
Send pushes to a Bark-compatible server (public service or self-hosted) and keep the call format for your own scripts. The key stays in the keychain; receiving stays with the Bark app.	向 Bark 兼容服务器（官方服务或自建）发送推送，并保留调用格式供自己的脚本使用。Key 存放在钥匙串中；接收仍由 Bark 应用完成。
Import audio as a ringtone file, verify it, and manage imported tones. Needs the token access channel; appearance in Settings is not guaranteed.	导入音频为铃声文件并校验，可管理已导入铃声。需要 令牌通道；不保证在「设置」中出现。
App Container Manager	应用容器管理
Browse verified app data containers, measure cache, and clear only cache folders with confirmation.	浏览已核实的应用数据容器，测量缓存，确认后只清理缓存目录。
True Cache Cleaner	真清缓存
Measure and really delete safe cache files in this app and other apps, with a freed-space report.	测量并真实删除本应用与其他应用的安全缓存文件，报告释放量。
Camera Pro Switches	相机专业开关
Toggle Camera histogram, pro indicators and capture options. Backs up first; reboot to apply.	开关相机直方图、专业指示器与拍摄选项。先备份，重启生效。
Metal Performance HUD	Metal 性能 HUD
Force the Metal performance overlay on Metal apps. Backs up first; reboot to apply.	在 Metal 应用上强制显示性能浮层。先备份，重启生效。
Freeze Clock Second Hand	时钟秒针冻结
Stop the live second hand on the Clock app icon. Backs up first; reboot to apply.	停住时钟图标上的实时秒针。先备份，重启生效。
App Data Migration	应用数据迁移
Export an app's Documents and preferences to a verified archive and restore it with rollback backup.	把应用的文档与偏好导出为带校验的迁移包，恢复时带回滚备份。
Duplicate File Finder	重复文件查找
Find identical files by size and SHA-256 in a folder you pick, then delete extras with confirmation.	在所选文件夹按大小与 SHA-256 找完全相同的文件，确认后删除多余副本。
System Adjust	系统调整
Status-bar build number, Clock second-hand freeze and wallpaper parallax switches with original-value backup, read-back verification and restore. Items without a reliable iOS 27 write path are labelled not wired. Needs the token access channel; reboot to apply.	状态栏构建号、时钟秒针冻结与壁纸视差开关，写入前备份原值、回读校验、可还原。无可靠 iOS 27 写路的项目标注未打通。需要 令牌通道；重启生效。
Camera Adjust	相机调整
Camera histogram, telephoto PIP, pro indicators, timer single-shot, preserve settings, night starburst mitigation, C2PA provenance and orientation overlay. Backs up first; reboot to apply.	相机直方图、长焦画中画、专业参数指示器、倒计时单拍、保留全部设置、夜景星芒抑制、C2PA 真实性凭证与方向指示叠加层。写入前备份；重启生效。
App Source Store	应用源商店
Subscribe to AltStore-format sources, browse apps, and one-tap download, sign and install. Enable auto-update and auto-renewal to check for newer versions before expiry.	订阅 AltStore 格式源，浏览应用，一键下载、签名、安装。开启自动更新和自动续签后，才会在到期前检查新版本。
Wi-Fi File Sharing	Wi-Fi 文件分享
Share and receive files over your local Wi-Fi with a one-time PIN. Stops when you leave the page.	用一次性 PIN 在局域网分享与接收文件，离开页面自动停止。
Home Screen Presets	桌面整套预设
Save the whole desktop — layout plus applied custom-icon theme — under a name, switch between saved looks, and restore the original desktop. Switching auto-saves the current desktop first. Needs the token access channel.	整套保存桌面布局与当前图标主题，命名后随时切换，也可恢复原状；切换前自动保存当前桌面。需要 令牌通道。
Online Icon Themes	在线图标主题
Browse Cowabunga-format online icon-theme sources, download a theme, and apply it to apps on this home screen with the original layout backed up. Clock and Calendar are skipped by default.	浏览 Cowabunga 格式在线图标主题源，下载后应用到本机桌面已有应用，原布局先备份可恢复；时钟与日历默认跳过。
Plugin Injection	插件注入
Import dylib, deb, framework, bundle and appex plugins into a library with dependency checks (ElleKit and friends), then inject the selected ones into other apps while signing. Missing dependencies block signing unless the weak-link downgrade is explicitly on.	把 dylib、deb、framework、bundle、appex 插件导入插件库并检查依赖（ElleKit 等），签名时把所选插件注入其他应用。缺少依赖会拦下签名，除非明确开启弱链接降级。
Shortcuts Actions	快捷指令动作集
Four Shortcuts actions wired to the real engines: set virtual location, stop virtual location, refresh all sideloaded apps and check sideload expiry. Run them from Shortcuts, Siri or an automation beside Auto Restore After Unlock.	四个接通真实引擎的快捷指令动作：设定虚拟定位、停止虚拟定位、刷新全部侧载应用、侧载到期查询。可在快捷指令、Siri 或自动化中运行，与解锁后自动恢复配合。
Set Virtual Location	设定虚拟定位
Stop Virtual Location	停止虚拟定位
Refresh All Sideloaded Apps	刷新全部侧载应用
Sideload Expiry Check	侧载到期查询
Favorite Place	收藏地点
Latitude	纬度
Longitude	经度
Place Name	地点名称
Set the virtual location to a favorite place or typed coordinates through the DVT channel. Connect a local loopback tunnel and verify pairing first.	通过 DVT 设置收藏地点或输入坐标。需先连接本机回环并完成配对。
Stop the running virtual location and let iOS return to the real location.	停止正在运行的虚拟定位，系统恢复真实定位。
Re-sign every recorded sideloaded app and this LilaShift package with the saved signing material. Apps with paused renewal are skipped and reported.	用已保存的签名资料重签全部已记录的侧载应用和紫序自身。续签已暂停的应用会跳过并在结果里说明。
Report when this LilaShift package and every recorded sideloaded app expire, soonest first.	返回紫序自身和全部已记录侧载应用的到期时间，最早到期排最前。
Check this app's splash-ad targets	检查这个应用的开屏广告目标
Each found target will be cleared and locked, then verified by read-back. Whitelisted or missing targets are skipped.	每个找到的目标都会先清空并锁死，然后回读校验。在白名单里或不存在的目标会跳过。
Every lock and restore is verified by reading the target back. A failure shows the real reason and changes nothing else.	每次锁死和恢复都会回读目标来校验。失败时会显示真实原因，并且不改动其他任何东西。
Found · %@	已找到 · %@
How it works	工作原理
Invalid target path.	目标路径不合法。
Known splash-ad paths for 23 apps, pending verification.	已收录 23 个应用的开屏广告路径，待真机验证。
Listing the directory failed: %@	列出目录失败：%@
Lock	锁死
Lock all	全部锁死
Lock all found targets	锁死全部找到的目标
Lock all found targets?	锁死全部找到的目标？
Lock verification failed: the directory mode did not read back as 0555.	锁死校验失败：目录权限回读不是 0555。
Lock verification failed: the emptied file no longer parses.	锁死校验失败：清空后的文件已无法解析。
Lock verification failed: the file mode did not read back as 0444.	锁死校验失败：文件权限回读不是 0444。
Lock verification failed: the placeholder did not read back as an empty 0444 file.	锁死校验失败：占位符回读不是空的 0444 文件。
Locked	已锁死
Locked: contents cleared, placeholder in place, directory read back as 0555.	已锁死：内容已清空，占位符已就位，目录回读为 0555。
Locked: file emptied to a legal payload and read back as 0444.	已锁死：文件已清空为合法内容，回读为 0444。
Locking clears a splash-ad cache target, drops in a read-only placeholder and locks the folder so the ad SDK cannot rebuild it. Only locally cached splash ads are stopped; ads loaded live over the network can still appear — pair this with a proxy ad-blocking ruleset for both.	锁死会清空一个开屏广告缓存目标，放入一个只读占位符，并把文件夹锁住，让广告 SDK 没法再重建它。只能拦住本地缓存的开屏广告；纯联网实时加载的广告仍可能出现——建议再配合代理去广告规则，两边一起用。
None of the table apps are installed, or their containers could not be listed on this device.	表格里的应用都没有安装，或者这台设备列不出它们的容器。
Protected path component: %@	受保护的路径组件：%@
Restore all	全部恢复
Restore all locked targets	恢复全部已锁死的目标
Restore all locked targets?	恢复全部已锁死的目标？
Restore also needs this access channel. After a reboot, open LilaShift and let access re-establish before restoring. Restoring a config file only restores write access; the app rebuilds its own ad config.	恢复也需要这条访问通道。重启后，先打开紫序让访问重新建立，再执行恢复。恢复配置文件只会恢复写入权限；应用会自己重建它的广告配置。
Restore verification failed: the directory mode did not read back as 0755.	恢复校验失败：目录权限回读不是 0755。
Restore verification failed: the file mode did not read back as 0644.	恢复校验失败：文件权限回读不是 0644。
Restore verification failed: the placeholder is still present.	恢复校验失败：占位符仍然存在。
Restored: directory read back as 0755 and the placeholder is gone.	已恢复：目录回读为 0755，占位符已移除。
Restored: file read back as 0644. Its previous contents are not restored; the app rebuilds its own ad config.	已恢复：文件回读为 0644。它之前的内容不会被还原；应用会自己重建它的广告配置。
Splash Ad Cache Lock	开屏广告缓存锁死
Splash ad locking is unavailable on this iOS version.	当前 iOS 版本不能用开屏广告锁死。
Step %@ failed on %@: %@	步骤 %@ 在 %@ 上失败：%@
Target does not exist.	目标不存在。
Target escapes the app container.	目标超出了应用容器范围。
Target is a symbolic link; refused.	目标是符号链接，已拒绝。
Cannot open	打不开
Lock verification failed: the file contents did not read back as the empty payload.	锁定校验失败：文件内容回读与空载荷不一致。
Target is inside a system area; refused.	目标位于系统区域，已拒绝。
Target is not inside an app data or AppGroup container; refused.	目标不在应用数据或 AppGroup 容器内，已拒绝。
Target resolves outside the app container; refused.	目标解析后超出应用容器范围，已拒绝。
Target is not owned by the mobile user; refused.	目标不属于 mobile 用户，已拒绝。
Target is owned by %@, not mobile; refused.	目标属于 %@，不是 mobile，已拒绝。
Targets	目标
The app container could not be opened on this device, so no target state can be read.	这台设备打不开应用容器，所以读不到目标状态。
The app container could not be opened, so the restore could not run. The target stays locked; restore also needs this access channel.	应用容器打不开，恢复没法执行。目标会保持锁死；恢复也需要这条访问通道。
The app container could not be opened; the access channel is unavailable on this device or iOS version.	应用容器打不开；这台设备或当前 iOS 版本上访问通道不可用。
This feature reaches other apps' containers through the same access channel as the cross-app browser. From iOS 27.3 beta 2 that channel is blocked, so locking cannot run here. This is an access-channel limit, not a MobileGestalt limit.	这个功能走的是和跨应用浏览器同一条访问通道，去访问其他应用的容器。从 iOS 27.3 beta 2 起这条通道被封堵，所以在这里锁死跑不了。这是访问通道的限制，不是 MobileGestalt 的限制。
Unavailable on this device	这台设备不可用
The legacy container channel is blocked on this iOS version.	旧的容器访问通道在此 iOS 版本已被封堵。
Access channel on this iOS version	此 iOS 版本的访问通道
This page probes the token and helper channel on the device instead of refusing up front. Choose an app and run the check: if that channel reaches the container, locking works here; if it cannot, the result names the real reason.	本页会在设备上实测令牌与助手通道，而不是预先拒绝。选择一个应用并运行检查：如果该通道能到达容器，锁死在这里就能用；如果到不了，结果会写明真实原因。
The access channel reported a grant, but the container still could not be opened.	访问通道报告已授权，但容器仍然打不开。
Writing the empty payload failed: %@	写入空内容失败：%@
eSIM Setup Wizard (China 18 Pro Max)	国行 eSIM 写卡向导（18 Pro Max）
Apps are cleaned in tiers: Library/Caches and tmp are the safe tier; folders outside them need per-item confirmation; Spotlight, Keychain, CloudKit and system databases are hard-excluded and never offered.	按档清理：Library/Caches 与 tmp 是安全档；之外的文件夹需要逐项确认；Spotlight、钥匙串、CloudKit 和系统数据库被硬排除，从不提供清理入口。
Cache Cleanup & Storage Analysis	缓存清理与存储分析
Caches %@ · tmp %@	缓存 %@ · tmp %@
Clean crash logs	清理崩溃日志
Clean crash logs?	清理崩溃日志？
Clean failed: %@	清理失败：%@
Clean this app's cache?	清理这个应用的缓存？
Crash logs	崩溃日志
Crash logs are diagnostic records under Library/Logs/CrashReporter. Deleting them loses troubleshooting material and nothing else.	崩溃日志是 Library/Logs/CrashReporter 下的诊断记录，删除只会失去排障材料，没有其他影响。
Experimental on this iOS version	当前 iOS 版本为实验状态
Freed %@ (verified by read-back).	已释放 %@（回读校验）。
Measure crash logs	测量崩溃日志
Measured %d apps · %@ cleanable in total	已测量 %d 个应用 · 可清合计 %@
Measuring %@ failed.	测量 %@ 失败。
On iOS 27.3 the container access channel is restricted: the primary channel is blocked and only the fallback channel remains, which is not verified on this version. Scanning and cleaning still run, but every result is verified by read-back and failures show the real reason.	iOS 27.3 上容器访问通道受限：主通道已被封堵，只剩降级通道，且该通道未在此版本验证。扫描与清理仍会运行，但每个结果都回读校验，失败显示真实原因。
Read-back of %@ failed after cleaning.	清理后回读 %@ 失败。
Read-back of the crash logs failed after cleaning.	清理后回读崩溃日志失败。
Scan app caches	扫描应用缓存
Scan more apps	继续扫描更多应用
Scanning %d of %d apps…	正在扫描 %d/%d 个应用…
Scanned %d of %d apps.	已扫描 %d/%d 个应用。
%d app(s) timed out and were skipped — results are partial.	%d 个应用读取超时已跳过，结果为部分统计。
Scan stopped. Showing partial results.	扫描已停止，显示部分结果。
Storage Analysis	存储分析
The crash log directory could not be opened.	崩溃日志目录打不开。
The system data container is never cleaned.	系统数据容器从不清理。
tmp files cannot be recovered after cleaning. The app rebuilds its cache as needed.	清理后 tmp 文件不可恢复。应用会按需重建缓存。
Media & Health Slots	影像与健康槽位
Built into this device	本机自带
Already on from the factory — no change needed.	已原生开启，无需修改
This slot could not be resolved on this device, so the switch is unavailable.	本机未能解析此功能槽位，开关不可用
The iOS 27.3 MobileGestalt cache race did not obtain access this time. Under the system limit it succeeds only intermittently: keep the iPhone unlocked with the screen on and try reading again.	iOS 27.3 的设备读取竞速这次没有拿到访问权。它在系统限制下只是概率成功：保持手机解锁、屏幕亮着，再试一次读取。
No App Group was found in the final signature.	最终签名中没有任何 App Group。
The only usable App Group belongs to the host app (such as LiveContainer), so access was refused to protect its certificate and data. Give the host an extra unused App Group, or install LilaShift standalone.	唯一可用的 App Group 属于宿主应用（如 LiveContainer），为保护其证书与数据已拒绝访问。请给宿主多签一个未使用的 App Group，或独立安装紫序。
Signed App Groups found in the final signature: %@	最终签名中读到的 App Group：%@
Device reading did not get through this time. On iOS 27.3 it relies on a system parent-authorization race that succeeds only intermittently, so this failure is not a signing problem: keep the iPhone unlocked with the screen on and read again. Re-signing, switching certificates or reinstalling will not help.	这次设备读取没有成功。iOS 27.3 上，读取只能走系统父授权竞速，本身就是概率成功，所以这次失败不是签名问题：保持手机解锁、屏幕亮着，再读一次即可。重签、换证书、重装都解决不了。
Device reading did not get through this time. This system (iOS 27.3.1 or a later 27.3 patch) reads through the stable route that 27.3.1 restored — not the iOS 27.3 race — so this failure is not a signing problem: keep the iPhone unlocked with the screen on and read again. Re-signing, switching certificates or reinstalling will not help.	这次设备读取没有成功。本机系统（iOS 27.3.1 或更高的 27.3 补丁版本）走的是 27.3.1 恢复的稳定读取路线，不是 iOS 27.3 的竞速，所以这次失败不是签名问题：保持手机解锁、屏幕亮着，再读一次即可。重签、换证书、重装都解决不了。
The system container manager component is unavailable on this build (its symbols are missing), so device reading cannot start. This is a system limitation, not a signing problem; re-signing, switching certificates or reinstalling will not help.	本机系统构建缺少容器管理组件（符号缺失），设备读取无法启动。这是系统限制，不是签名问题；重签、换证书、重装都解决不了。
The stable (legacy) query route did not produce an access token on this system, so device reading cannot start. Keep the iPhone unlocked with the screen on and read again; re-signing, switching certificates or reinstalling will not help.	稳定（旧式）查询路线在当前系统上没有产出访问令牌，设备读取无法启动。请保持 iPhone 解锁、屏幕亮着，再读一次；重签、换证书、重装都解决不了。
Device reading did not get through this time. The stable route restored in iOS 27.3.1 did not get through, and the fallback race did not obtain access either: keep the iPhone unlocked with the screen on and try reading again.	这次设备读取没有成功。iOS 27.3.1 恢复的稳定路线没能读通，兜底的竞速也没拿到访问权：保持手机解锁、屏幕亮着，再试一次读取。
The signing's application identifier belongs to a different bundle id, so the system service refused the connection (error 4097) and device reading cannot start. Reinstall from the official direct-install page so the installed bundle id matches the signing; signing again under another mismatched bundle id fails the same way.	签名里的应用标识属于另一个包名，系统服务因此拒绝连接（错误 4097），设备读取无法开始。请到官网直装页重新安装，让安装包名与签名对齐；换一个对不上的包名再签，还是会同样失败。
Device reading timed out before access could be confirmed. Try reading again.	设备读取超时，未能在时限内确认访问权限。请重新读取。
Access was granted but the MobileGestalt cache is not writable, so the write was stopped before it started.	已取得访问授权，但 MobileGestalt 缓存不可写，写入已在开始前停止。
Could not inspect the device file before writing (pre-check failed, errno=%d).	写入前无法检查设备文件（预检失败，errno=%d）。
Could not open the device file for writing (open failed, errno=%d).	无法打开设备文件进行写入（打开失败，errno=%d）。
Could not verify the opened device file (descriptor check failed, errno=%d).	无法验证已打开的设备文件（描述符检查失败，errno=%d）。
Protected App Groups in the final signature: %@	最终签名中的受保护 App Group：%@
Registration note: device reading can only start when the signing's application identifier matches the installed bundle id — a mismatch is refused by the system service (error 4097). On iOS 27.3 the read is a race that succeeds only intermittently, even with every App ID capability enabled; iOS 27.3.1 restored the stable reading route.	注册说明：设备读取能否开始，取决于签名应用标识与安装包名是否一致——不一致会被系统服务拒绝（错误 4097）。iOS 27.3 上，读取是概率成功的竞速，App ID 的能力全部勾选也一样；iOS 27.3.1 已恢复稳定读取路线。
Verified. This iOS build blocks the legacy mechanism, but live device access was granted, so the restore can proceed.	已验证。本系统构建封堵了旧机制，但实际设备访问已取得，可以继续恢复。
This iOS build blocks the direct mechanism, but live access works	此 iOS 构建封堵了直连机制，但实际访问可用
Live device access was verified on this device; the newer access route is in use.	已在本机验证实际设备访问可用，正在使用新访问通道。
No action is needed while live access keeps working.	实际访问保持可用期间，无需任何操作。
The write did not match the readback. The previous file was restored.	写入内容与回读不一致，已恢复写入前的文件。
Custom Resolution	自定义分辨率
Custom resolution is unavailable on this iOS version.	当前 iOS 版本不能用自定义分辨率。
This feature writes through the token channel. On blocked builds the channel cannot be established, so no size can be written or restored here.	本功能通过 令牌通道写入。在被封堵的系统版本上通道无法建立，因此这里既不能写入也不能恢复尺寸。
Apply this resolution?	应用这个分辨率？
Write and verify	写入并校验
Restore the native resolution?	恢复原生分辨率？
Restore from backup	从备份恢复
The pre-write backup is put back and verified by read-back. A respring or reboot applies it.	写前备份会被放回并回读校验，注销或重启后生效。
Respring now	立即注销
Native (no override)	本机原生（无覆盖）
The preferences file could not be read through the access channel. Check the token state on the Signing Health page, then reopen this page.	通过访问通道读不到偏好文件。请到「签名体检」页核对令牌状态，然后重新打开本页。
Experimental feature. Values shown here are always read back from the system preferences file, never remembered from the last write. iOS 27.3 writability of this channel is not verified yet.	实验功能。这里显示的值一律从系统偏好文件回读，不用上次写入的记忆值。iOS 27.3 上这条通道能否写通尚未实测。
Model or dimensions	机型或尺寸
Same-aspect presets are listed first. Tapping a preset only fills the fields below — nothing is written until you apply.	同宽高比的预设排在前面。点预设只是把宽高填进下面的输入框，点「应用」之前不会写入任何东西。
Width	宽
Height	高
Lock aspect ratio	锁定宽高比
This size changes the aspect ratio by more than 2%. The status bar and Dynamic Island may sit offset — this is structural on notch and Dynamic Island models.	这个尺寸的宽高比与原生相差超过 2%。状态栏与灵动岛可能错位——在刘海与灵动岛机型上这是结构性的。
Custom size	自定义尺寸
Each dimension must stay within 50%–150% of this device's native size; out-of-band values are blocked, not written.	宽和高都必须在这台设备原生尺寸的 50%–150% 之间；超出范围的值会被拦截，不会写入。
Restore native resolution	恢复原生分辨率
Respring to take effect	注销生效
Applying writes the canvas size and verifies it by read-back, then asks for a respring (sometimes a full reboot is needed). Before writing, the original preferences file is backed up inside LilaShift; restore always puts that backup back.	应用会写入画布尺寸并回读校验，然后提示注销（个别情况需要整机重启）。写入前，原偏好文件会备份在紫序里；恢复永远是把那份备份放回去。
After a respring, reopen LilaShift and confirm the display looks right within 90 seconds. Without a confirmation the override is cleared automatically and the native size comes back.	注销后重新打开紫序，在 90 秒内确认显示正常。没有确认，覆盖会被自动清除并恢复原生尺寸。
Known limitation: on notch and Dynamic Island models the status bar, sensor housing and Live Activity pill are positioned by hardware data, so a different canvas can leave them offset. Some apps also lay out poorly at non-native sizes.	已知限制：刘海与灵动岛机型的状态栏、传感器开孔与灵动岛药丸位置由硬件数据决定，画布不同可能让它们错位。部分应用在非原生尺寸下布局也会不适配。
Before you start	使用前须知
Change the system rendering canvas size with model presets or a custom size. Experimental: the original preferences file is backed up first, sizes must stay within 50%–150% of native, and an unconfirmed apply restores the native size automatically.	用机型预设或自定义尺寸修改系统渲染画布。实验功能：写前备份原文件，尺寸必须在原生的 50%–150% 内，应用后未确认会自动恢复原生。
Region Mode	地区模式
Region Code Only (LL)	仅改区域（LL）
Full US (LL + LL/A)	完整美版（LL + LL/A）
Writes only the region code; China-model dual-SIM compatibility is preserved.	只写地区代码，保留国行双卡兼容。
Full US also changes the sales region and the model number. If the sales suffix or the model number does not match the hardware, the system may rebuild the entire device configuration cache from factory values at restart, and this change and all previous ones will be lost. China-model dual-SIM may also be affected. Region Code Only has none of these risks.	完整美版会同时改销售地区和型号。销售后缀或型号与硬件不符时，系统可能在重启时按出厂值重建整个设备配置缓存，本次及以往改动会全部丢失；国行双卡也可能受影响。仅改区域没有这些风险。
This device's model is not in the supported table, so Full US will not write a model number.	本机型号不在支持表内，完整美版将不写型号。
Also write the US model number	同时写入美国监管型号
Full US also changes the sales region. If the sales suffix does not match the hardware, the system may rebuild the entire device configuration cache from factory values at restart, and this change and all previous ones will be lost. China-model dual-SIM may also be affected. Region Code Only has none of these risks.	完整美版会同时改销售地区。销售后缀与硬件不符时，系统可能在重启时按出厂值重建整个设备配置缓存，本次及以往改动会全部丢失；国行双卡也可能受影响。仅改区域没有这些风险。
The model number is a hardware-identity field. One that does not match the hardware can affect identity-bound services (Face ID, iMessage and FaceTime activation) and can make the system rebuild the whole cache at restart. Apple Intelligence does not need it, so it is off by default.	监管型号是硬件身份字段。与硬件不符的型号可能影响按身份校验的服务（面容 ID、iMessage 与 FaceTime 激活），也可能让系统在重启时重建整个缓存。苹果智能并不需要它，因此默认关闭。
The identity transaction declares fields outside the hardware identity. No system changes were made.	身份事务声明了硬件身份之外的字段。未做任何更改。
The identity transaction's declared value for a hardware field does not match the staged change. No system changes were made.	身份事务为某个硬件字段声明的值与暂存改动不一致。未做任何更改。
The container root could not be listed.	容器根目录无法列出。
No installed apps could be listed on this device. The app inventory channel returned nothing — screenshot this page and send it back.	这台设备上列不出任何已安装应用。应用清单通道没有返回任何内容，请把本页截图反馈。
No installed apps could be listed on this device at all, so the table apps cannot be checked either. The app inventory channel returned nothing — screenshot this page and send it back.	这台设备上根本列不出任何已安装应用，因此表格里的应用也无法检查。应用清单通道没有返回任何内容，请把本页截图反馈。
None of the apps in the splash-ad table are installed on this device.	开屏广告表格里的应用都没有安装在这台设备上。
%d apps were skipped because their containers could not be located (the container-resolution channel is restricted on this iOS version); they were not measured.	%d 个应用因无法定位其容器（此 iOS 版本限制了容器解析通道）被跳过，未测量。
%d table apps are installed, but their containers could not be located on this device (the container-resolution channel is restricted on this iOS version), so their targets cannot be checked.	%d 个表格里的应用已安装，但这台设备无法定位它们的容器（此 iOS 版本限制了容器解析通道），因此无法检查它们的目标。
%d table apps are installed, but their containers could not be located on this device (the container-resolution channel is restricted on this iOS version), so their paths cannot be checked.	%d 个表格里的应用已安装，但这台设备无法定位它们的容器（此 iOS 版本限制了容器解析通道），因此无法检查它们的路径。
%d table apps are installed, but their containers could not be located on this device, so they are not listed above.	%d 个表格里的应用已安装，但这台设备无法定位它们的容器，因此未列在上方。
1. Open Settings → Cellular and pick the SIM you changed.	1. 打开「设置 → 蜂窝网络」，选择你改过的那张卡。
2. Under Voice & Data, check that the Standalone 5G switch is now shown, and turn it on.	2. 在「语音与数据」里确认已出现「独立 5G」开关，并把它打开。
3. Make a call and confirm it stays on 5G if you enabled VoNR.	3. 打一通电话；若已开启 VoNR，确认通话保持在 5G。
4. If a slot has no service, come back here and use Restore default for that slot, then restart again.	4. 若某个卡槽无服务，回到本页对该卡槽点「恢复默认」，再重启一次。
Access channel	访问通道
After restarting	重启之后
Allow targets that cannot be verified	允许无法验证的目标
An iOS update can rebuild these bindings and quietly undo the change; the status above always shows the binding actually in place.	iOS 更新可能重建这些绑定并悄悄撤销改动；上方状态始终显示实际生效的绑定。
Apply the recommended setup	一键应用推荐方案
Apply to this slot	应用到此卡槽
Both slots go back to their original bindings and the directory permission is restored. The changes only take effect after a restart.	双卡都回到原始绑定，目录权限也一并还原。改动在重启后才生效。
BundleLinks directory	BundleLinks 目录
BundleLinks is locked. Unlock it below before changing a binding.	BundleLinks 已锁定。先在下方解锁，再更改绑定。
CMHK	CMHK（中国移动香港）
CTM	CTM（澳门电讯）
CTM Macau profile. Its own configuration includes the standalone 5G and VoNR switches, which appear after a restart.	澳门电讯（CTM）配置。其自身配置带有独立 5G 与 VoNR 开关，重启后出现。
Carrier code	运营商代码
Change binding	更改绑定
Change the carrier binding?	更改运营商绑定？
Changes take effect after a restart. Needs the token access channel; if this iOS version has patched it, this page explains why it is unavailable.	改动在重启后生效。需要令牌访问通道；若此 iOS 版本已封堵该通道，本页会说明不可用原因。
China Broadnet	中国广电
China Mobile (CMCC)	中国移动（CMCC）
China Mobile Hong Kong profile. Its own configuration includes the standalone 5G and VoNR switches, which appear after a restart.	中国移动香港（CMHK）配置。其自身配置带有独立 5G 与 VoNR 开关，重启后出现。
China Telecom	中国电信
China Unicom	中国联通
Current status	当前状态
Currently bound	当前绑定
Direct (no sandbox)	直通（无沙盒）
Directory state	目录状态
Done. Restart the iPhone for the change to take effect, then check Settings → Cellular → Voice & Data.	完成。重启 iPhone 让改动生效，然后到「设置 → 蜂窝网络 → 语音与数据」确认。
Each planned slot is backed up first, and the changes only take effect after a restart.	每个计划中的卡槽都会先备份，改动在重启后才生效。
For devices using one physical QPE card with an eSIM setup: the one-tap recommendation then only plans slot 1 and leaves slot 2 untouched. Individual slot settings below are not affected.	适用于单张实体 QPE 卡加 eSIM 的设备：开启后一键推荐只规划卡槽 1，不动卡槽 2。下方各卡槽的单独设置不受影响。
Generic non-public-network profile. Its own configuration includes the standalone 5G and VoNR switches, which appear after a restart. Community experience often prefers it on Qualcomm-baseband models.	通用非公用网络配置。其自身配置带有独立 5G 与 VoNR 开关，重启后出现。社区经验在高通基带机型上常优先选它。
Helper service	助手服务
Lock BundleLinks	锁定 BundleLinks
Lock BundleLinks (0555)	锁定 BundleLinks（0555）
Lock BundleLinks after switching	切换后锁定 BundleLinks
Lock BundleLinks?	锁定 BundleLinks？
Lock supported on this route	当前通道支持锁定
Locked (0555)	已锁定（0555）
Locking is not offered on this access route: it cannot be verified that the directory could be unlocked again afterwards.	当前访问通道不提供锁定：无法确认之后还能把目录解开。
Locking makes the directory read-only so the binding cannot be rewritten casually. It is optional and off by default; restore stays possible after unlocking.	锁定后目录变只读，绑定不会被随意改写。此项可选、默认关闭；解锁后仍可恢复。
No original backup exists for this slot yet. It is created automatically before the first switch.	此卡槽还没有原始备份。它会在第一次切换前自动创建。
No usable carrier bundle was found for this target on this device.	这台设备上没有找到该目标可用的运营商包。
NonPublicNetwork	NonPublicNetwork（非公用网络）
On some access routes the system bundle folder cannot be read, so a target's existence cannot be confirmed before writing. Off by default: unverified targets are refused. Turning this on writes the binding on trust and relies on the read-back check and the backup.	在某些访问通道下系统运营商包目录不可读，写入前无法确认目标是否存在。默认关闭：无法验证的目标会被拒绝。开启后将凭信任写入绑定，靠回读校验与备份兜底。
Operations and warnings are recorded here.	操作与警告记录在这里。
Original · kept permanently	原始备份 · 永久保留
Puts both slots back on their original bindings and restores the directory permission recorded before the first lock.	把双卡放回各自的原始绑定，并还原第一次锁定前记录的目录权限。
QPE + eSIM single-SIM mode	QPE + eSIM 单卡模式
Re-read status	重新读取状态
Reading the current carrier bindings…	正在读取当前运营商绑定…
Rebinds each SIM slot to another carrier bundle already on this iPhone, so the system shows that bundle's own standalone 5G and VoNR switches. The current binding is backed up before anything changes, and the first backup of each slot is kept permanently.	把每个卡槽换绑到这台 iPhone 已有的另一个运营商包，系统便会显示该包自带的独立 5G 与 VoNR 开关。任何改动前先备份当前绑定，每个卡槽的第一份备份永久保留。
Recommended setup	推荐方案
Restore both slots to default	双卡恢复默认
Restore default	恢复默认
Restore everything	全部恢复
Restore the original binding?	恢复原始绑定？
Sandbox token	沙盒令牌
Single-SIM mode	单卡模式
Slot 1	卡槽 1
Slot 2	卡槽 2
Slot plan:	卡槽方案：
Standalone 5G: with the CMHK, CTM or NonPublicNetwork profile bound, the system's own Standalone 5G switch appears under Settings → Cellular → Voice & Data after a restart, because those profiles carry it.	独立 5G：绑定 CMHK、CTM 或 NonPublicNetwork 配置后，重启后在「设置 → 蜂窝网络 → 语音与数据」会出现系统自带的「独立 5G」开关，因为这些包本身带有它。
Target carrier bundle	目标运营商包
The bound bundle no longer exists on this device. Restore the original binding below before relying on this slot.	当前绑定的包已不在这台设备上。依赖此卡槽前，先在下方恢复原始绑定。
The current binding is backed up first, and the change only takes effect after a restart.	当前绑定会先备份，改动在重启后才生效。
The current carrier bindings could not be read. Check the access channel, then reopen this page.	无法读取当前运营商绑定。检查访问通道后重新打开本页。
The directory becomes read-only. You can unlock it here at any time; switching and restoring need it unlocked first.	目录将变只读。你随时可在此解锁；切换与恢复需先解锁。
The directory becomes writable again, so bindings can be changed or restored.	目录恢复可写，便可更改或恢复绑定。
The operation did not complete. See the log below for details.	操作未完成。详情见下方日志。
The recommendation is a starting point: every slot can also be set individually below.	推荐只是起点：下方也可逐卡单独设置。
The stock China Mobile profile. The standalone 5G and VoNR switches stay hidden, exactly as shipped.	出厂的中国移动配置。独立 5G 与 VoNR 开关保持隐藏，与出厂一致。
The target carrier bundle cannot be confirmed to exist from this access route, so nothing was written. You can allow unverified targets under Advanced, at your own risk.	当前访问通道无法确认目标运营商包存在，因此没有写入任何内容。你可在「高级」里允许未验证目标，风险自担。
Unlock	解锁
Unlock BundleLinks	解锁 BundleLinks
Unlock BundleLinks?	解锁 BundleLinks？
Unlocked	未锁定
VoNR voice calls: the same profiles carry the VoNR switch, so calls can stay on 5G instead of dropping to 4G.	VoNR 通话：同样的配置带有 VoNR 开关，通话可保持在 5G，不必回落到 4G。
What changes	会改动什么
already on a profile with the standalone switches; keeping it.	已在带独立开关的配置上，保持不变。
the original binding saved before the first switch is put back, and the change only takes effect after a restart.	将放回第一次切换前保存的原始绑定，改动在重启后才生效。
Standalone 5G	独立 5G
Rebind each SIM slot to a carrier bundle already on the device (CMCC, CMHK, CTM, NonPublicNetwork) so the target bundle's own standalone 5G and VoNR switches appear after a restart. Original binding backed up permanently, every write read back and verified.	把每张卡换绑到设备已有的运营商包（移动、CMHK、CTM、NonPublicNetwork），重启后由目标包自身的配置显示独立 5G 与 VoNR 开关；原绑定永久备份，每次写入回读校验。
Loading app icons…	正在载入应用图标…
Directory permission control (chmod probe)	目录权限控制（chmod 探针）
Rebinding write access	换绑写入能力
Unavailable on this access route	当前通道不可用
Not probed (directory is locked)	未探查（目录已锁定）
Probe failed	探查失败
This access route cannot change the links inside BundleLinks, so nothing was changed. The system said:	当前访问通道无法修改 BundleLinks 内的链接，因此没有改动任何内容。系统返回：
This access route cannot see the system carrier bundle folder, so it cannot be confirmed whether the bound bundle still exists. That does not mean it was deleted, and the binding itself is not a problem.	当前访问通道看不到系统运营商包目录，无法确认所绑定的包是否仍然存在。这不代表包已被删除，绑定本身也没有问题。
The current access route can read the carrier bindings but cannot change them. Changing a binding needs a route that can write inside BundleLinks; so far only an install whose app itself runs without a sandbox is confirmed to work. The controls on this page open automatically when the route can write.	当前访问通道可以读取运营商绑定，但无法修改。修改绑定需要能在 BundleLinks 内写入的通道；目前只有应用本体脱离沙盒运行的安装方式确认可行。当前通道具备写入能力时，本页的操作控件会自动启用。
The current route cannot write, so this switch has no effect.	当前通道无法写入，这个开关不起作用。
This route cannot unlock the directory. Unlock it from the same install that locked it.	当前通道无法解锁该目录。请用当初锁定它的同一安装方式解锁。
Reading the bindings works on every access route; changing them needs a route that can write inside BundleLinks (so far only an install whose app itself runs without a sandbox is confirmed). This page opens or closes its controls to match what the current route can actually do.	读取绑定在任何访问通道下都可以；修改绑定需要能在 BundleLinks 内写入的通道（目前只有应用本体脱离沙盒运行的安装方式确认可行）。本页会根据当前通道的实际能力启用或禁用操作控件。
Local lab profile	本地自造包
Builds a local carrier bundle from this slot's current profile, with the standalone 5G and VoNR switches switched on inside its carrier.plist, then binds the slot to that bundle. Restoring the default binding undoes it completely.	以该卡槽当前的运营商配置为底，在本机生成一个本地运营商包，把独立 5G 与 VoNR 开关写进它的 carrier.plist，再把该卡槽绑定到这个包。恢复默认绑定即可完全撤销。
Build local profile and apply	生成本地包并应用
Already on the local lab profile.	已在使用本地自造包。
The current carrier binding could not be read, so no local profile was built and nothing was changed.	读不到当前卡槽的运营商绑定，未生成本地包，也未做任何更改。
This access route cannot see the system carrier bundle folder, so the current carrier profile could not be read to build a local profile from. Nothing was changed.	当前访问通道看不到系统运营商包目录，读不到当前运营商配置，无法以它生成本地包，也未做任何更改。
This access route cannot see the system carrier bundle folder, so the current carrier profile cannot be read and no local profile can be built.	当前访问通道看不到系统运营商包目录，读不到当前运营商配置，无法生成本地包。
The local profile could not be built or verified, so the binding was not changed.	本地包生成或校验失败，绑定未更改。
Whether this iPhone accepts a locally built carrier bundle can only be confirmed on the device after a restart. If the slot loses service or the switches do not appear, restore the default binding and restart again.	本机是否接受本地自造包，只能在重启后真机确认。若某卡槽无服务或开关未出现，恢复默认绑定并再次重启即可。
A local carrier bundle is built from the current profile and this slot is bound to it. The current binding is backed up first, and the change only takes effect after a restart.	将以当前配置生成本地运营商包，并把该卡槽绑定到它。会先备份当前绑定，更改在重启后生效。
Rebinding only changes which profile the system reads; the carrier bundles already on this iPhone are never edited. The local lab profile is the one exception: it is a copy built and owned by LilaShift, and the original profile file is kept inside it unchanged.	换绑只改变系统读取哪一份配置，iPhone 上原有的运营商包从不修改。本地自造包是唯一的例外：它由紫序生成并管理，原始配置文件在包内原样保留。
One-tap unlock standalone 5G	一键解锁独立 5G
For each slot, a local carrier bundle is built from the slot's current profile with the standalone 5G and VoNR switches switched on, and the slot is bound to it. The current binding is backed up first, and the change only takes effect after a restart.	将以每个卡槽当前的运营商配置为底生成本地运营商包，把独立 5G 与 VoNR 开关写进包里，再把卡槽绑定到它。会先备份当前绑定，更改在重启后生效。
The current access route can read the bindings but cannot change them, so one-tap unlock is unavailable here.	当前访问通道只能读取绑定、不能修改，无法在这里一键解锁。
The other slot is done; restart the iPhone for the change to take effect.	另一个卡槽已完成，重启 iPhone 后生效。
Advanced options	高级选项
Unlock standalone 5G?	解锁独立 5G？
Enable iPadOS mode: Stage Manager, floating windows and iPad app support.	启用 iPadOS 模式：台前调度、浮动窗口与 iPad 应用支持。
A device restart is required. Experimental: may cause instability or boot loops. Do not use with an alphanumeric passcode, and do not turn off Show Dock in Stage Manager.	需要重新启动设备。实验性功能：可能造成不稳定或启动循环。不要与字母数字密码同时使用，也不要关闭台前调度中的「显示程序坞」。
MobileGestalt is missing CacheData, so iPadOS mode cannot be enabled.	MobileGestalt 缺少 CacheData，因此无法启用 iPadOS 模式。
CacheData marker validation failed. No changes were made.	CacheData 标记验证失败。未做任何更改。
CacheData is too short to apply iPadOS mode safely.	CacheData 太短，无法安全启用 iPadOS 模式。
The iPadOS marker was not found in CacheData.	在 CacheData 中找不到 iPadOS 标记。
Lock cache after enabling	开启后锁定缓存防回写
On by default: without the lock, WeChat rewrites the switch on its next refresh. If WeChat ignores the switch while locked, turn this off and try again.	默认开启：不锁定微信会在下次刷新时把开关改回去。若锁定后微信不认开关，再关掉此项重试。
TikTok	TikTok
Bilibili International	哔哩哔哩国际版
Dianping	大众点评
JD	京东
Facebook	Facebook
Instagram	Instagram
Messenger	Messenger
YouTube	YouTube
System logs	系统日志
Measure system logs	测量系统日志
Clean system logs	清理系统日志
Clean system logs?	清理系统日志？
Everything under Library/Logs, crash reports included. Same material, wider sweep.	Library/Logs 下的全部内容，含崩溃报告。同样的材料，范围更广。
Scan extension & group containers	扫描扩展与共享组容器
No extension or group container over 64 KB of cache was found (smaller ones are not reported).	没有发现缓存超过 64 KB 的扩展或共享组容器（更小的不上报）。
Extension & group containers	扩展与共享组容器
App-extension (PluginKitPlugin) and shared group (AppGroup) containers, measured with the same Caches + tmp rule as apps.	应用扩展（PluginKitPlugin）与共享组（AppGroup）容器，按与应用相同的 Caches + tmp 口径测量。
Clean this container's cache?	清理这个容器的缓存？
The system log directory could not be opened.	系统日志目录无法打开。
Sideload Updates	侧载更新追踪
Track GitHub releases for apps you sideloaded, compare them against the installed version you recorded, and get a badge and a local notification when a real update lands. Installed versions come only from you, an imported IPA or a manifest — never a guess.	追踪你侧载应用的 GitHub 发布，与你登记的已装版本对比，有真更新时以角标和本地通知提醒。已装版本只来自手填、导入的 IPA 或清单，绝不猜测。
Probe Mode	探查模式
Scan other apps' own config files for liquid-glass related keys, flip verified boolean hits transactionally, and run clearly labelled experimental guessed writes. Nothing counts as supported before a verified scan hit.	扫描其他应用自己的配置文件寻找液态玻璃相关键，命中的布尔值可事务化翻转；另有明确标注的实验猜测写。没有经验证的扫描命中，就不算已支持。
Profile Switches & Lock Screen Footnote	描述文件开关与锁屏脚注
Edit configuration-profile restriction switches and the Lock Screen footnote in the profiles container, with originals backed up first and restorable. UserSettings changes need a restart.	编辑描述文件容器里的限制开关与锁屏脚注，原文件先备份可恢复。UserSettings 改动需重启生效。
OTA Update Block	OTA 更新阻断
Block system OTA updates in two layers: the software-update preference switch and the internal device flags. Each layer shows its read-back state and can be toggled separately.	双层阻断系统 OTA 更新：软件更新偏好开关与设备内部标志。两层分别显示回读状态、可分别开关。
Disable Screen Time	停用屏幕使用时间
Move the Screen Time agent preference files aside into a backup so the agent stays inactive, and restore them at any time. State is read back from disk.	把屏幕使用时间代理的偏好文件移开备份使其保持停用，随时可恢复。状态以磁盘回读为准。
AirDrop Everyone Always On	隔空投送所有人常开
Keep AirDrop discoverable by everyone past the 10-minute fallback, including on China-model devices. Effective immediately, no restart needed.	让隔空投送保持所有人可发现、超过 10 分钟不回退，国行机型同样适用。即时生效，不需重启。
UIKit Private Keys	UIKit 私有键
Write private UIKit preference keys for all apps, one system app, or one third-party app container, with per-key value editors and read-back verification.	按全局、系统 App 或第三方 App 容器三种作用域写 UIKit 私有偏好键，逐键编辑、回读校验。
System Apps	系统 App 入口
Open built-in apps that are hidden from the Home Screen, or add a launcher icon for them. Launcher icons use the same WebClip mechanism as icon themes, recorded under their own source.	打开被隐藏的内置系统 App，或为它添加主屏幕启动图标。启动图标与图标主题同机制、来源单独标记。
X In-App Glass	X 应用内玻璃
Flip the Liquid Glass redesign switch inside the X app itself (feature-switch override archive and persisted gate). Separate from the X container glass in the glass catalog.	切换 X 应用内部的功能开关归档与持久化门闩。与玻璃目录里的 X 容器玻璃是不同层，分开注册。
Home Screen Organizer	主屏幕整理
Sort apps by name, dissolve folders, keep layout snapshots, or ask your own AI endpoint for a plan. Every change is previewed first and verified for app and widget conservation after writing.	按名称排序、解散文件夹、保存布局快照，或用自备 AI 端点生成方案。所有改动先预览，写后复验 App 与小组件守恒。
App Sound Files	应用声音文件
Preview, replace and restore the sound files apps keep in their containers. Files are format-checked and backed up before any change.	试听、替换与恢复应用容器内的声音文件。替换前校验格式并备份原文件。
Siri AI Device Identity	Siri AI 设备身份
Two-stage device identity for the Siri AI route: back up the original identity, stage a supported spoof target, then restore only the identity keys after the model download.	Siri AI 路线的两阶段设备身份：先备份原始身份，再暂存受支持的伪装目标，模型下载完成后只恢复身份键。
Apple Watch System Settings	Apple Watch 系统设置
The watch-side Gestalt catalog: faces, display, controls, sensors, voice and Siri AI keys, plus region and resolution. Shown for reference until the watch-side helper is ready; nothing here is verified on hardware.	手表侧 Gestalt 目录：表盘、显示、控制、传感器、语音与 Siri AI 键，以及地区与分辨率。手表端组件就绪前仅作目录展示，全部未经真机验证。
Delete Launch Images	删除启动图
Launch images deleted. The system regenerates them on the next launch.	启动图已删除，系统会在下次打开时重新生成。
Top Level	顶层
Top-level keys cannot be renamed or deleted.	顶层键不可重命名或删除。
CacheExtra is edited through its own fields, not as a top-level value.	CacheExtra 通过它自己的字段编辑，不作为顶层值编辑。
Top-level keys cannot be renamed. Edit the existing key instead.	顶层键不可重命名，请改为编辑已有键。
That top-level key no longer exists. Read the document again.	该顶层键已不存在，请重新读取文档。
Done — not yet proof of effect. Restart the iPhone, then check Settings → Cellular → Voice & Data: the change counts as accepted only if the Standalone 5G switch appears there.	已完成——但这还不是生效证明。重启 iPhone 后，打开设置 → 蜂窝网络 → 语音与数据：只有在那里看到独立 5G 开关出现，才算系统已接受这次变更。
The other slot's binding was updated; restart the iPhone and check its Standalone 5G switch in Settings.	另一张卡的绑定已更新；重启 iPhone 后，在设置中查看它的独立 5G 开关。
Standalone 5G state	独立 5G 状态
The binding could not be read, so no standalone state can be given for this slot.	当前绑定读取失败，无法给出这张卡的独立 5G 状态。
Bound to a carrier profile that cannot be positively identified, so no cross-carrier change is recommended for this slot.	这张卡绑定的是无法确切识别的运营商配置，因此不推荐为它跨运营商变更。
The bound stock profile carries no standalone 5G switch of its own.	当前绑定的原厂配置本身不带独立 5G 开关。
A profile carrying the standalone switches is bound. Whether the system accepted it is unconfirmed until the switch appears in Settings after a restart.	已绑定带独立 5G 开关的配置。系统是否接受，要等重启后在设置中看到开关出现才能确认，目前未确认。
The local lab profile is bound. Whether the system accepts it is unconfirmed until the switch appears in Settings after a restart.	已绑定本地自造包。系统是否接受，要等重启后在设置中看到开关出现才能确认，目前未确认。
The current binding could not be read, so no recommendation can be made for this slot.	当前绑定读取失败，无法为这张卡给出推荐。
Standalone 5G evidence	独立 5G 证据
Device standalone 5G support	设备是否支持独立 5G
Current data line	当前数据卡
Plan includes standalone 5G	套餐是否开通独立 5G
Bound carrier profile	当前绑定的运营商配置
Carrier configuration version	运营商配置版本
Standalone switch shown in Settings	设置中是否显示独立 5G 开关
System accepted the current binding	系统是否已接受当前绑定
Current network type	当前网络制式
Check on the device	请在设备上查看
Unconfirmed	未确认
The system does not tell apps the device's standalone capability, which line is the current data line, or whether a plan includes standalone 5G, so those stay unknown here instead of being filled in with guesses.	系统不会告诉应用设备是否支持独立 5G、哪张卡是当前数据卡、套餐是否开通独立 5G，所以这几项在这里保持未知，不会用猜测填充。
Whether the system accepted a binding, and whether the current network is NR, NSA or LTE, can only be confirmed on the device after a restart — in Settings, and with your carrier for plan questions.	系统是否接受了绑定、当前网络是 NR、NSA 还是 LTE，只能在重启后在设备上确认——在设置中查看，套餐问题向运营商核实。
Standalone 5G: the CMHK, CTM and NonPublicNetwork profiles carry the system's Standalone 5G switch. With one of them bound, the switch can appear under Settings → Cellular → Voice & Data after a restart; whether it does is decided by the system, and this page cannot confirm it.	独立 5G：CMHK、CTM 和 NonPublicNetwork 配置带有系统的独立 5G 开关。绑定其中之一后，重启后开关可能出现在设置 → 蜂窝网络 → 语音与数据中；是否出现由系统决定，本页无法确认。
5. If the Standalone 5G switch does not appear, the system did not accept the binding: restore the default binding for that slot and restart again. Your carrier can confirm whether your plan includes standalone 5G and whether your area has standalone coverage.	5. 如果独立 5G 开关没有出现，说明系统没有接受这次绑定：为这张卡恢复默认绑定后再次重启。你的套餐是否开通独立 5G、所在地区是否有独立 5G 覆盖，可向运营商核实。
Accessibility	辅助功能
Accessory developer mode	配件开发者模式
Alternate Camera UI layout	相机备用界面布局
Always show Dual Capture PIP indicator	始终显示双摄同录 PIP 指示器
Always show focus distance	始终显示对焦距离
Always show lens aperture	始终显示镜头光圈
Always show shutter speed	始终显示快门速度
Always show white balance	始终显示白平衡
Announce all silent pastes	所有静默粘贴都弹出提示
AssistiveTouch bubble mode	辅助触控气泡模式
Auto Smart Framing	自动智能取景
Boosts drum and percussion tactile feedback in Music Haptics.	增强音乐触感中鼓与打击乐的触感反馈。
Boosts vocal tactile feedback in Music Haptics.	增强音乐触感中的人声触感反馈。
C2PA provenance capture	C2PA 来源信息拍摄
Camera	相机
Camera Features	相机功能
Cinematic audio mixing	电影感音频混音
Clipboard	剪贴板
Date & Time	日期与时间
Developer	开发者
Disable Universal Clipboard only	仅停用通用剪贴板
Disables audio capture when recording video in Camera.	在相机录制视频时停用音频采集。
Don’t lock after a crash	崩溃后不锁定
Draws the red/green engineering indicators during Lock Screen authentication.	在锁屏认证时绘制红/绿工程指示标记。
Dual front & rear video	前后双摄同录
Embeds tamper-evident C2PA authenticity metadata into captured photos.	将防篡改的 C2PA 真实性元数据嵌入所拍照片。
Enables Center Stage / Smart Framing capability on older models.	在旧机型上启用人物居中 / 智能取景能力。
Enables Cinematic audio capture capability on older models.	在旧机型上启用电影感音频采集能力。
Enables Night mode on Ultra Wide and Telephoto lenses on older models.	在旧机型上为超广角与长焦镜头启用夜景模式。
Enables Safari’s built-in automatic dark appearance for light websites (iOS 27+).	为浅色网站启用 Safari 内置的自动深色外观 (iOS 27+)。
Enables TrueVideo capture capability on older models.	在旧机型上启用 TrueVideo 拍摄能力。
Enables automatic Smart Framing adjustment on older models.	在旧机型上启用智能取景自动调整。
Enables simultaneous front and rear video recording in Camera.	允许在相机中同时录制前置与后置视频。
Enables the accessory developer options.	启用配件开发者选项。
Enables the floating bubble interaction style for AssistiveTouch.	为辅助触控启用悬浮气泡交互样式。
Enables the iOS 27 Personal Photographer guided capture mode.	启用 iOS 27 的个人摄影师引导拍摄模式。
Enables top-bar capture indicators in the Camera viewfinder.	在相机取景器顶栏启用拍摄指示器。
External display high refresh rate & VRR	外接显示器高刷新率与 VRR
Forces the Metal performance overlay on apps that render with Metal.	对使用 Metal 渲染的应用强制开启 Metal 性能叠加层。
Forces the top paste banner even for silently allowed background reads.	即使是被静默允许的后台读取，也强制显示顶部粘贴横幅。
Freeze the Clock icon second hand	定格时钟图标秒针
Hide Back Tap confirmation banner	隐藏轻点背面确认横幅
Hide low power alerts	隐藏低电量提醒
Hide the Dynamic Island UI	隐藏灵动岛界面
Hide the back-to-app breadcrumb	隐藏「返回上一个应用」面包屑提示
Hide the charging banner	隐藏充电横幅
Hides the low-battery prompts. It does not turn on Low Power Mode.	隐藏电量不足提示，不会打开低电量模式。
Hides the on-screen charging notice. Charging itself is unchanged.	隐藏屏幕上的充电提示，充电本身不受影响。
Keeps the device unlocked after a SpringBoard crash instead of returning to the Lock Screen.	SpringBoard 崩溃后保持设备解锁，不再回到锁定屏幕。
Keeps the front camera PIP status indicator visible in the viewfinder.	在取景器中持续显示前置摄像头的 PIP 状态指示。
Keeps the live exposure duration visible in the viewfinder.	在取景器中持续显示实时曝光时长。
Keeps the live manual focus position indicator visible in the viewfinder.	在取景器中持续显示实时手动对焦位置指示。
Keeps the live physical aperture readout visible in the viewfinder.	在取景器中持续显示实时物理光圈读数。
Keeps the live white balance visible in the viewfinder.	在取景器中持续显示实时白平衡。
Keeps the screen from auto-dimming and locking while connected to power.	接入电源时，屏幕不会自动变暗和锁定。
Live histogram	实时直方图
Lock Screen	锁定屏幕
Metal performance HUD	Metal 性能 HUD
Music Haptics enhanced percussion	音乐触感打击乐增强
Music Haptics enhanced vocals	音乐触感人声增强
Mute video recording audio	视频录制静音
Night starburst mitigation	夜间星芒减弱
On a device with a Dynamic Island, screenshots keep showing it even with no Live Activity.	在配备灵动岛的设备上，即使没有实时活动，截屏中也会保留显示灵动岛。
Orientation guide overlay	方向参考线叠加
Personal Photographer mode	个人摄影师模式
Play sound on paste	粘贴时播放声音
Plays a system alert sound whenever an app reads or pastes from the clipboard.	每当应用从剪贴板读取或粘贴时，播放系统提示音。
Preserve all Camera settings	保留所有相机设置
Reduces bright point-light starburst glare in night photos.	减少夜间照片中明亮点光源的星芒眩光。
Remembers all Camera modes, controls, and parameters across launches.	记住所有相机模式、控制项与参数，下次打开时保留。
Removes Safari’s 500-tab limit.	移除 Safari 的 500 个标签页上限。
Removes the top-left “back to …” chip after following a link into another app.	移除点开链接跳到其他应用后，左上角出现的「返回 …」小标记。
Replaces the status-bar clock area with the system build number.	将状态栏的时钟区域替换为系统构建版本号。
Safari	Safari
Safari automatic dark mode for web pages	Safari 网页自动深色模式
Sets AppleICUTimeFormatStrings so system time displays seconds. Force-restart after applying.	设置 AppleICUTimeFormatStrings，使系统时间显示秒数。应用后需强制重启。
Show Dynamic Island in screenshots	在截图中显示灵动岛
Show authentication debug lines	显示认证调试线条
Show build number in the status bar	在状态栏显示构建版本号
Show seconds in system time (HH:mm:ss)	系统时间显示秒 (HH:mm:ss)
Show supervision text on Lock Screen	在锁屏显示监督文字
Shows a corner framing preview window when zoomed in.	放大变焦时，在角落显示构图预览窗口。
Shows a real-time luminance/color histogram in the Camera viewfinder.	在相机取景器中显示实时亮度/颜色直方图。
Shows the Camera orientation overlay guide.	显示相机方向参考线叠加层。
Shows the device-supervision line on the Lock Screen.	在锁定屏幕上显示设备监督文字行。
Single shot on timer (no 10-burst)	定时拍照单张 (不连拍 10 张)
Smart Framing	智能取景
Stay awake while charging	充电时保持唤醒
Stops cross-device clipboard sync while keeping Handoff enabled.	停止跨设备剪贴板同步，同时保持接力开启。
Stops the live second hand on the Clock app icon.	停止「时钟」应用图标上实时转动的秒针。
Suppresses the software Dynamic Island while using the device. The physical cutout stays.	使用设备时隐藏软件层面的灵动岛，物理开孔保持不变。
Suppresses the top notification banner when triggering Back Tap.	触发轻点背面时，不再显示顶部通知横幅。
Takes a single photo instead of a 10-photo burst when using the self-timer.	使用自拍定时时只拍一张，而不是连拍 10 张。
Telephoto zoom PIP	长焦变焦 PIP
TrueVideo	TrueVideo
Ultra Wide & Telephoto Night mode	超广角与长焦夜景模式
Unlimited Safari tabs	Safari 标签页无上限
Unlocks high refresh rate and Variable Refresh Rate (VRR) on external USB-C displays.	为外接 USB-C 显示器解锁高刷新率与可变刷新率 (VRR)。
Uses the alternate iPhone layout in Camera.	在相机中使用备用 iPhone 布局。
Watch Cross-Version Pairing	手表跨版本配对
Access Probe	访问探针
One tap runs a real access attempt and reports every channel: signing, route, token layer, App Groups and the cache read. Results land in the session log.	点一次即运行一次真实访问尝试，逐通道报告：签名、路线、令牌层、App Group 与缓存读取。结果写入会话日志。
Hide apps smaller than	隐藏小于此体积的应用
%d apps are hidden by the size filter and will not be cleaned.	%d 个应用被体积筛选隐藏，不会被清理。
Viewfinder pro indicators	取景器专业指示器
Control Center Layout	控制中心布局
Installed Wallpapers	已装壁纸画廊
Preview card face full size	全尺寸预览卡面
No preview available	无可用预览
This backup holds no decodable card artwork.	这份备份里没有可解码的卡面图。
The sandbox denied the lookup of the VoiceShortcuts service (mach-lookup). Check the signing entitlements and that the app is not running inside a host sandbox such as LiveContainer.	沙盒拒绝了对 VoiceShortcuts 服务的查找（mach-lookup）。请检查签名权限，并确认本应用没有运行在 LiveContainer 等宿主沙盒内。
The signature carries no application-identifier, so the VoiceShortcuts service will not answer. Re-sign with a profile that includes an application identifier.	当前签名缺少 application-identifier，VoiceShortcuts 服务不会应答。请使用包含 application-identifier 的描述文件重新签名。
The signature's application-identifier belongs to a different bundle id, so the VoiceShortcuts service refused the connection (4097). Re-sign using the certificate's own bundle id.	签名的 application-identifier 属于另一个包名，VoiceShortcuts 服务拒绝了连接（4097）。请使用证书自身的 Bundle ID 重新签名。
The signing identity looks consistent, but the VoiceShortcuts service did not answer or the connection was interrupted. Make sure the Shortcuts app is present and has been opened once, then retry.	签名身份看起来一致，但 VoiceShortcuts 服务未应答或连接已中断。请确认系统「快捷指令」App 存在且至少打开过一次，然后重试。
Add to Cache Cleaner	加入缓存清理
Always select	总是选中
Select by hand	手动选择
Custom cache folders	自定义缓存文件夹
Large caches over 50 MB	50 MB 以上的大缓存
Invert selection	反选
Clear selection	清空选择
Clean selected	清理所选
Cleaning log	清理日志
No custom cache folders yet. Long-press a folder in the cross-app browser to add one.	尚无自定义缓存文件夹。在跨应用浏览器中长按一个文件夹即可添加。
Added to the cache cleaner.	已加入缓存清理。
Last measured %@	上次测量 %@
Scan restored from the last session (measured %@).	已恢复上次会话的扫描结果（测量于 %@）。
Resume scan	继续扫描
Container Fallback Scan	容器兜底扫描
Fallback scan	兜底扫描
From the app graph	来自应用图谱
From the fallback scan	来自兜底扫描
Scan fallback containers	扫描兜底容器
Folder Analysis	文件夹深度分析
Top 100 largest files	最大的 100 个文件
Analyze folder	分析文件夹
Folders	文件夹
Identity changed since the scan; skipped for safety.	扫描后文件身份已变化，为安全起见已跳过。
The target is on the protected system path list.	目标位于受保护的系统路径名单中。
Totals were measured through the access channel; the largest-file list is not available on this route.	总量经访问通道测量；此路线无法提供最大文件列表。
The walk hit the file cap; totals are a lower bound.	遍历已达文件上限；总量为下限值。
Preference Key Catalog	偏好键批目录
Grouped preference-key batches with original-value backup, per-group restore and read-back values on every row. Internal diagnostics groups start collapsed.	分组偏好键批：原值备份、按组还原、每行显示回读值。内部诊断组默认折叠。
Off (key absent)	关（键不存在）
Unset	未设置
Applied. Read-back values are shown on each row; restart the device (or the owning app) for the system to pick the new values up.	已应用。每行显示回读值；重启设备（或对应应用）后系统才会采用新值。
Coming Soon Tip	即将推出提示
Update UI State	更新界面状态
Auto Update	自动更新
Install & Delay	安装与延迟
Version & MDM	版本与设备管理
Battery & Power	电池与电源
SSO & Personalization	单点登录与个性化
Space & Reserve	空间与预留
Splat & Rollback	Splat 与回滚
Advanced & Testing	高级与测试
Photos	照片
Settings	设置
Phone	电话
Demo Mode	演示模式
Gestures	手势
Hardware Buttons	硬件按钮
Notifications	通知
Spotlight	聚焦搜索
Animations	动画
Alerts	提醒
Writing Direction	书写方向
Wi-Fi	无线局域网
Call History	通话记录
Settings & Phone Hidden Options	设置与电话隐藏选项
The Settings and Phone key batches from the preference key catalog, as one filtered list.	偏好键批目录中「设置」与「电话」两组键，合并为一个过滤列表。
Auto download deleted build	自动下载已删除的构建
Enabled auto download of deleted builds	启用已删除构建的自动下载
Auto download override interval	自动下载覆盖间隔
Overrides the auto download interval to a specified number of seconds	将自动下载间隔覆盖为指定秒数
Auto install retry delay	自动安装重试延迟
Delay before scheduling another auto installation	再次安排自动安装前的延迟
Auto install security response	自动安装安全响应
Auto install Rapid Security Response	自动安装快速安全响应
Auto install security response force OFF	自动安装安全响应强制关闭
Forces the auto install Rapid Security Reponse setting OFF for client option and asset attribute	为客户端选项与资源属性强制关闭自动安装快速安全响应
Auto install security response force ON	自动安装安全响应强制开启
Forces the auto install Rapid Security Reponse setting ON for client option and asset attribute	为客户端选项与资源属性强制开启自动安装快速安全响应
Auto install security response (previous)	自动安装安全响应（先前）
Auto install Rapid Security Response (previous user specified setting). Probably not what you're looking for. You likely want to use SUAutoInstallSecurityResponse	自动安装快速安全响应（先前用户指定的设置）。可能不是你想要的；你多半要使用 SUAutoInstallSecurityResponse
Auto install system data files	自动安装系统数据文件
Auto install system and data files	自动安装系统与数据文件
Auto install system data files force OFF	自动安装系统数据文件强制关闭
Forces the auto install system and data files setting OFF for client option and asset attribute	为客户端选项与资源属性强制关闭自动安装系统与数据文件
Auto install system data files force ON	自动安装系统数据文件强制开启
Forces the auto install system and data files setting ON for client option and asset attribute	为客户端选项与资源属性强制开启自动安装系统与数据文件
Auto SU end delta	自动 SU 结束增量
Sets automatic installation end time to N seconds after prepare completes	将自动安装结束时间设为准备完成后的 N 秒
Auto SU start delta	自动 SU 开始增量
Sets automatic installation start time to N seconds after prepare completes.	将自动安装开始时间设为准备完成后的 N 秒。
Auto SU unlock end delta	自动 SU 解锁结束增量
Sets automatic installation unlock end time to N seconds after prepare completes	将自动安装解锁结束时间设为准备完成后的 N 秒
Auto SU unlock start delta	自动 SU 解锁开始增量
Sets automatic installation unlock start time to N seconds after prepare completes	将自动安装解锁开始时间设为准备完成后的 N 秒
Auto scan override interval	自动扫描覆盖间隔
Overrides the auto scan interval to a specified number of seconds	将自动扫描间隔覆盖为指定秒数
Auto update force OFF	自动更新强制关闭
Forces the auto install setting OFF for client option and asset attribute	为客户端选项与资源属性强制关闭自动安装设置
Auto update force ON	自动更新强制开启
Forces the auto install setting ON for client option and asset attribute	为客户端选项与资源属性强制开启自动安装设置
Automatic update V2 enabled	已启用自动更新 V2
Enables/Disabled automatic update client setting	启用/禁用自动更新客户端设置
Automatic update V2 enabled (previous)	已启用自动更新 V2（先前）
Enables/Disabled automatic update client setting (previous user specified setting). Probably not what you're looking for. You likely want to use SUAutomaticUpdateV2Enabled	启用/禁用自动更新客户端设置（先前用户指定的设置）。可能不是你想要的；你多半要使用 SUAutomaticUpdateV2Enabled
Banner delay	横幅延迟
Sets the delay value in seconds for presenting auto update banner (30 minutes by default)	设置显示自动更新横幅的延迟秒数（默认 30 分钟）
Buddy initiated scan	Buddy 发起的扫描
If set to true, scans will be buddy-initiated	设为 true 时，扫描将由 buddy 发起
Disable auto download	禁用自动下载
Disabled automatic downloads of software update assets	禁用软件更新资源的自动下载
Disable auto download jitter	禁用自动下载抖动
If set to true, disable jitter for auto downloads	设为 true 时，禁用自动下载抖动
Disable auto install jitter	禁用自动安装抖动
If set to true, disable jitter for auto installations	设为 true 时，禁用自动安装抖动
Inbox updaterd initiated scan	Inbox updaterd 发起的扫描
if set to true, scans will be initiated with inboxupdaterd	设为 true 时，扫描将由 inboxupdaterd 发起
Scan weekly internally	内部每周扫描
Changes the auto scan interval to once a week for internal builds	将内部构建的自动扫描间隔改为每周一次
Delay in minutes	以分钟计的延迟
Sets the managed update delay period interval to be in minutes instead of days	将受管理更新延迟期的单位设为分钟而非天
Disable full replacement fallback	禁用整包替换回退
Disabled full replacement fallback if prepare fails with patching error	准备阶段出现补丁错误时禁用整包替换回退
Force full replacement	强制整包替换
Forces the device to only return full replacement update assets	强制设备只返回整包替换更新资源
Should delay updates	应延迟更新
Enables managed update delay period	启用受管理更新延迟期
Skip apply	跳过应用阶段
If set to true, skip the apply phase.	设为 true 时，跳过应用阶段。
Skip download	跳过下载
If set to true, skip the download and the apply phases.	设为 true 时，跳过下载与应用阶段。
Update delay interval	更新延迟间隔
Sets the managed update delay period to specified number of days. Requires SUShouldDelayUpdates = true	将受管理更新延迟期设为指定天数。需要 SUShouldDelayUpdates = true
Allow same build updates	允许同构建更新
Allows device to update to the same build version as currently installed version	允许设备更新到与当前安装相同的构建版本
Check for update from factory	出厂时检查更新
Sets mandatory update dictionary value SUMandatoryUpdateCheckForUpdateFromFactory	设置强制更新字典值 SUMandatoryUpdateCheckForUpdateFromFactory
Check for update on erase	抹除时检查更新
Sets mandatory update dictionary value SUMandatoryUpdateCheckForUpdateOnErase	设置强制更新字典值 SUMandatoryUpdateCheckForUpdateOnErase
Disable availability alerts	禁用可用性提醒
Disabled SU availability alerts	禁用 SU 可用性提醒
Disable build number comparison	禁用构建号比较
Disables build version number comparison	禁用构建版本号比较
Disable managed request	禁用受管理请求
Disables managed update requests	禁用受管理更新请求
MDM software update path	MDM 软件更新路径
Sets the MDM user initiated scan SU path 0 = Default 1 = slow lane 2 = fast lane	设置 MDM 用户发起扫描的 SU 路径：0 = 默认，1 = 慢通道，2 = 快通道
Query customer builds	查询客户构建
If set to true, MobileAsset query for SU, brain and doc asset will have NULL ReleaseType	设为 true 时，SU、brain 与 doc 资源的 MobileAsset 查询将使用 NULL ReleaseType
Requested PMV	请求的 PMV
Simulates an MDM administrator pushing a requested product marketing version	模拟 MDM 管理员推送请求的产品营销版本
Update required from factory	出厂要求更新
Sets mandatory update dictionary value SUMandatoryUpdateRequiredFromFactory	设置强制更新字典值 SUMandatoryUpdateRequiredFromFactory
Update required on erase	抹除时要求更新
Sets mandatory update dictionary value SUMandatoryUpdateRequiredOnErase	设置强制更新字典值 SUMandatoryUpdateRequiredOnErase
Use empty patches	使用空补丁
If set to true, MobileAsset query for SU, brain and doc asset will use Empty ReleaseType	设为 true 时，SU、brain 与 doc 资源的 MobileAsset 查询将使用 Empty ReleaseType
Allow same splat update	允许同版本 Splat 更新
Allow updating Splat to the same version as currently installed splat	允许将 Splat 更新到与当前安装相同的版本
Allow splat update	允许 Splat 更新
Allow Splat software updates	允许 Splat 软件更新
Alternate audience	备用受众
If set, use this audience to perform the alternate scan	设置后，使用该受众执行备用扫描
Always promote alternate	总是提升备用更新
If set to true, always promote the alternate update	设为 true 时，总是提升备用更新
Disable alternate scan	禁用备用扫描
If set to true, disable the alternate scan	设为 true 时，禁用备用扫描
Disable rollback	禁用回滚
Disabled Splat rollback	禁用 Splat 回滚
Disable splombo	禁用 Splombo
If set to false, enable splombo	设为 false 时，启用 splombo
Fake splat installed	伪造 Splat 已安装
Fake Splat installed	伪造 Splat 已安装
Override splat combo build version	覆盖 Splat 组合构建版本
Set to override the build version of the associated splat for a splombo	设置后覆盖 splombo 关联 Splat 的构建版本
Preferences suggested rollback splat version	偏好建议的回滚 Splat 版本
Suggested rollback splat version	建议的回滚 Splat 版本
Splat follow up delay override	Splat 跟进延迟覆盖
Override the 7-day follow-up delay for splat-only updates (in seconds). For testing purposes only.	覆盖仅 Splat 更新的 7 天跟进延迟（秒）。仅供测试。
Splat scan interval	Splat 扫描间隔
Auto-scan interval for splat updates	Splat 更新的自动扫描间隔
Disable purge on newer update found	发现更新版本时禁用清除
If set to true, prepared updates will not be purged if a newer update is located	设为 true 时，发现更新版本后不清除已准备的更新
Software update reserve disabled	软件更新预留已禁用
Enable/Disable the reserve space feature	启用/禁用预留空间功能
Software update reserve size	软件更新预留大小
override the reserve size for software update on the device	覆盖设备上软件更新的预留大小
Space override cleanup time	空间覆盖清理时间
Number of seconds for the cleanup to finish; even => success; odd => failure.	清理完成的秒数；偶数 => 成功；奇数 => 失败。
Space override have enough space	空间覆盖：空间充足
If set to false, the device will report an error of insufficient space	设为 false 时，设备将报告空间不足错误
Space override max PSUS optional size	空间覆盖：PSUS 可选最大大小
Number of bytes allowed to stage psus optional assets	允许暂存 psus 可选资源的字节数
Space override need app offload	空间覆盖：需要卸载应用
If set to true, AppOffload will be needed (if enabled)	设为 true 时，将需要 AppOffload（若已启用）
Space override need cache delete	空间覆盖：需要删除缓存
If set to true, CacheDelete will be needed (if enabled)	设为 true 时，将需要 CacheDelete（若已启用）
Space override need mobile asset suspend	空间覆盖：需要挂起移动资源
If set to true, MobileAssetSuspend will be needed (if enabled)	设为 true 时，将需要 MobileAssetSuspend（若已启用）
System growth margin size	系统增长余量大小
override the system growth estiamtion of the new software update	覆盖新软件更新的系统增长估算
Use space overrides	使用空间覆盖
If set to true, skip all actual space operations and use the overrides	设为 true 时，跳过全部实际空间操作并使用覆盖值
Battery info override plugged in	电池信息覆盖：已接通电源
If set to true, battery will be considered as plugged-in. If false, battery will be considered as not plugged in. This overrides SUIgnoreBatteryInfo	设为 true 时，电池将被视为已接通电源；设为 false 时视为未接通。覆盖 SUIgnoreBatteryInfo
Battery info override wireless charging	电池信息覆盖：无线充电
If set to true, battery will be considered as wirelessly charging. If false, battery will be considered as wirelessly charging. This overrides SUIgnoreBatteryInfo	设为 true 时，电池将被视为无线充电中；设为 false 时同样被视为无线充电中。覆盖 SUIgnoreBatteryInfo
Battery level override	电池电量覆盖
Set this to a numerical value from 0 to 100 to override the current battery level. This overrides SUIgnoreBatteryInfo	设为 0 到 100 的数值以覆盖当前电池电量。覆盖 SUIgnoreBatteryInfo
Customer power policies	客户电源策略
If set to true, customer power policies will be used on internal build	设为 true 时，内部构建将使用客户电源策略
Disable user Wi-Fi only period	禁用用户仅 Wi-Fi 时段
Disables wifi-only download period, allowing cellular download immediately	禁用仅 Wi-Fi 下载时段，允许立即使用蜂窝网络下载
Ignore battery info	忽略电池信息
If set to true, battery will be considered as plugged-in and fully charged	设为 true 时，电池将被视为已接通电源且已充满
Network monitor override	网络监视器覆盖
Set this to override the network monitor.	设置后覆盖网络监视器。
Override allow auto download on battery	覆盖：允许电池供电时自动下载
If set to true, allow auto-downloading on battery	设为 true 时，允许电池供电时自动下载
Override auto download on battery delay	覆盖：电池供电时自动下载延迟
Delay before auto-downloading on battery after the update is fully-unramped	更新完全解除限制后，电池供电时自动下载前的延迟
SSO token for personalization	个性化 SSO 令牌
If set, use this token for personalization	设置后，使用该令牌进行个性化
SSO username for personalization	个性化 SSO 用户名
If set, use this username for personalization	设置后，使用该用户名进行个性化
Suppress SSO token in download	下载时抑制 SSO 令牌
If set to true, suppress issuing apple connect SSO token when downloading SU asset.	设为 true 时，下载 SU 资源时不签发 Apple Connect SSO 令牌。
Suppress SSO token in install	安装时抑制 SSO 令牌
If set to true, suppress issuing apple connect SSO token when installing SU.	设为 true 时，安装 SU 时不签发 Apple Connect SSO 令牌。
Analytics submission interval	分析提交间隔
Sets the time interval(in minutes) for the submission of Analytics events	设置分析事件提交的时间间隔（分钟）
Bypass system root warning	绕过系统根警告
If set to true, updates won't be blocked on live fs	设为 true 时，更新不会被 live fs 阻止
Disable follow ups	禁用跟进
If set to true, don't post followups	设为 true 时，不发布跟进
Enable pre SU staging	启用 SU 预暂存
If set to true, enable pre SU staging in SUCore	设为 true 时，在 SUCore 中启用 SU 预暂存
Enable pre SU staging for optional assets	为可选资源启用 SU 预暂存
If set to true, enable pre SU staging for optional assets in SUCore	设为 true 时，在 SUCore 中为可选资源启用 SU 预暂存
Enable rapid return to service	启用快速恢复服务
Enable Rapid Return to Service for testing	启用快速恢复服务（测试用）
Fake install failure	伪造安装失败
If set to true, force an installation failure	设为 true 时，强制安装失败
Keybag state	钥匙包状态
Set this to override the keybag state.	设置后覆盖钥匙包状态。
Override carrier download policy properties	覆盖运营商下载策略属性
Override carrier download policy properties. Don't set via sus_tool; use defaults write instead	覆盖运营商下载策略属性。不要通过 sus_tool 设置；改用 defaults write
Override documentation path	覆盖文档路径
Path to override the documentation (presented in the pane)	覆盖文档的路径（显示在面板中）
Override granular ramping	覆盖细粒度分级发布
If set to true, descriptors will be considered granularly ramped	设为 true 时，描述符将被视为已细粒度分级发布
Override ramping	覆盖分级发布
If set to true, descriptors will be considered ramped	设为 true 时，描述符将被视为已分级发布
Override session ID ramping portion	覆盖会话 ID 分级发布部分
To override the ramping portion of the session id	覆盖会话 ID 的分级发布部分
Recommended update interval	推荐更新间隔
Interval time in seconds between recommended update notifications	推荐更新通知之间的间隔秒数
Test get off sample rate	测试 Get-Off 采样率
The sample rate (probability) of enabling the Get-Off testing flow	启用 Get-Off 测试流程的采样率（概率）
Unmet constraints	未满足的约束
Simulates unmet installation constraints	模拟未满足的安装约束
Use XPC activity scheduler	使用 XPC 活动调度器
If set to true, the SUCoreXPCActivity scheduler will be used for scheduling	设为 true 时，将使用 SUCoreXPCActivity 调度器进行调度
Scan results caching duration	扫描结果缓存时长
How long, in minutes, to cache discovered scan results when the platform supports it.	平台支持时，缓存已发现扫描结果的时长（分钟）。
Keep previous Mocking Kit session	保留先前的 Mocking Kit 会话
Keeps Mocking Kit test-plan sessions alive after test execution. Internal test infrastructure; usually a no-op on a retail device.	在测试执行后保留 Mocking Kit 测试计划会话。内部测试基础设施；在零售设备上通常无作用。
Skip Mocking Kit PID validation	跳过 Mocking Kit PID 校验
Bypasses the Process ID validation for Mocking Kit test-plan sessions. Internal test infrastructure.	绕过 Mocking Kit 测试计划会话的进程 ID 校验。内部测试基础设施。
RecoveryOS profile installed	RecoveryOS 描述文件已安装
Marks the RecoveryOS (NeRD) profile as installed for Constellation status display criteria.	将 RecoveryOS（NeRD）描述文件标记为已安装，用于 Constellation 状态显示条件。
Force show Coming Soon tip	强制显示即将推出提示
Forcibly shows the Software Update Coming Soon tip regardless of its actual status.	无论实际状态如何，强制显示软件更新即将推出提示。
Force hide Coming Soon tip	强制隐藏即将推出提示
Forcibly hides the Software Update Coming Soon tip regardless of its display criteria.	无论显示条件如何，强制隐藏软件更新即将推出提示。
Coming Soon tip title	即将推出提示标题
Overrides the title shown in the Coming Soon tip.	覆盖即将推出提示中显示的标题。
Coming Soon tip message	即将推出提示消息
Overrides the message body shown in the Coming Soon tip.	覆盖即将推出提示中显示的消息正文。
Coming Soon tip SF Symbol	即将推出提示 SF 符号
Overrides the SF Symbol image name shown in the Coming Soon tip (for example: sparkles).	覆盖即将推出提示中显示的 SF 符号图像名（例如 sparkles）。
Coming Soon tip Learn More link	即将推出提示「了解更多」链接
Overrides the URL opened by the tip Learn More link.	覆盖提示「了解更多」链接打开的 URL。
Needs alert after OTA update	OTA 更新后需要提醒
Marks that the post-OTA update-complete alert should be presented. State flag.	标记应显示 OTA 更新完成提醒。状态标志。
Last OS version	上一个系统版本
The last OS version recorded by the Software Update UI. State value.	软件更新界面记录的上一个系统版本。状态值。
Software update state	软件更新状态
Overrides the Software Update UI state value. Experimental; may show an inaccurate state.	覆盖软件更新界面的状态值。实验性；可能显示不准确的状态。
Load all settings bundles	加载全部设置包
Shows Settings panels for apps that ship a settings bundle but are normally hidden.	显示那些带有设置包但通常隐藏的应用的设置面板。
Index internal settings for search	为搜索索引内部设置
Lets Spotlight index internal and hidden Settings pages so they appear in search.	让聚焦搜索索引内部与隐藏的设置页面，使其出现在搜索结果中。
Desktop-style navigation bar	桌面式导航栏
Uses the wide desktop-style navigation bar layout in Settings. On by default on some layouts — turn off to force the standard bar.	在设置中使用宽幅桌面式导航栏布局。某些布局默认开启——关闭可强制使用标准栏。
Always re-index settings search	总是重新索引设置搜索
Forces the Settings Spotlight indexer to rebuild its index on every launch.	强制设置的聚焦索引器在每次启动时重建索引。
Disable settings search indexing	禁用设置搜索索引
Stops the Settings Spotlight indexer from running. Don't combine with the Always option.	停止运行设置的聚焦索引器。不要与「总是」选项同时使用。
Skip legacy specifier actions	跳过旧版说明符动作
Advanced: makes Settings ignore legacy specifier actions. Some rows may stop responding — leave off unless you need it.	高级：让设置忽略旧版说明符动作。部分行可能停止响应——非必要请保持关闭。
Show class-name overlay	显示类名覆盖层
Overlays the private class name on each Settings list and cell. Only visible on internal (debug) builds.	在每个设置列表与单元格上覆盖显示私有类名。仅在内部（调试）构建可见。
Highlight cell text labels	高亮单元格文字标签
Tints Settings cell title and detail labels to debug their layout.	为设置单元格的标题与详情标签着色，以调试其布局。
Write federated-stats strings	写入联合统计字符串
Developer flag that makes the Settings indexer emit federated-statistics strings.	开发者标志，让设置索引器输出联合统计字符串。
Always show Weibo settings	总是显示微博设置
Forces the Weibo sharing settings to appear regardless of region.	无论地区如何，强制显示微博分享设置。
Section path in search results	搜索结果中的分区路径
Shows the section breadcrumb under each Settings search result. On by default — turn off to hide it.	在每个设置搜索结果下方显示分区面包屑。默认开启——关闭可隐藏。
Settings search	设置搜索
Search is on by default — turn off to disable it. Only read on internal (debug) builds; no effect on release iOS.	搜索默认开启——关闭可禁用。仅在内部（调试）构建读取；对正式版 iOS 无效。
Show toggles in search results	在搜索结果中显示开关
Shows inline switches in Settings search results. Only read on internal (debug) builds.	在设置搜索结果中显示内嵌开关。仅在内部（调试）构建读取。
Force Face ID interlock (test)	强制 Face ID 互锁（测试）
Makes Settings treat Face ID as bio-locked out (affects the passcode/Face ID flow). Only read on internal (debug) builds — no effect on release iOS.	让设置将 Face ID 视为生物识别已锁定（影响密码/Face ID 流程）。仅在内部（调试）构建读取——对正式版 iOS 无效。
Hide conference calls in Recents	在最近通话中隐藏会议通话
Leaves multiway (conference) calls out of the Recents list. Mainly affects the CarPlay Recents view.	将多方（会议）通话排除在最近通话列表之外。主要影响 CarPlay 的最近通话视图。
Force CarPlay hardware interface	强制 CarPlay 硬件界面
CarPlay (Stark) debug flag that forces the hardware interface. No effect unless connected to CarPlay.	CarPlay（Stark）调试标志，强制使用硬件界面。未连接 CarPlay 时无效。
Raise to answer	抬起接听
Answer an incoming call by raising the phone to your ear. Read by callservicesd from the telephony defaults — domain may vary by build.	将手机抬到耳边接听来电。由 callservicesd 从电话默认值读取——域可能因构建而异。
Disable call proximity sensor	禁用通话接近传感器
Keeps the screen on during a call instead of blanking it near your face. Only read on internal (debug) builds — no effect on release iOS.	通话时保持屏幕亮起，而不是靠近脸部时熄屏。仅在内部（调试）构建读取——对正式版 iOS 无效。
Always render aperture fill on GPU	总是在 GPU 上渲染光圈填充
Forces the system aperture (Dynamic Island) fill to always render on the GPU.	强制系统光圈（灵动岛）填充总是在 GPU 上渲染。
Never render aperture fill on GPU	从不在 GPU 上渲染光圈填充
Forces the system aperture (Dynamic Island) fill to never render on the GPU.	强制系统光圈（灵动岛）填充从不在 GPU 上渲染。
Show aperture on cloned displays	在克隆显示器上显示光圈
Keeps the system aperture (Dynamic Island) visible when the display is mirrored/cloned.	显示器镜像/克隆时保持系统光圈（灵动岛）可见。
Dynamic Island state logging	灵动岛状态日志
Diagnostics flag that adds the system aperture to state captures (sysdiagnose). On by default — turn off to stop collecting it.	诊断标志，将系统光圈加入状态捕获（sysdiagnose）。默认开启——关闭可停止收集。
Minimum Lock Screen idle time	锁屏最小空闲时间
Minimum time the Lock Screen stays idle before it dims/locks. Stored in seconds; set it in seconds below.	锁屏变暗/锁定前保持空闲的最短时间。以秒存储；在下方以秒设置。
Enable gestures	启用手势
Writes the GesturesEnabled preference.	写入 GesturesEnabled 偏好。
Wake gesture haptic	唤醒手势触感
Plays a haptic tap when the raise-to-wake gesture fires (CoreMotion).	抬起唤醒手势触发时播放触感轻点（CoreMotion）。
App Store debug gesture	App Store 调试手势
Enables the hidden debug gesture in the App Store app.	启用 App Store 应用中隐藏的调试手势。
iMessage diagnostics	iMessage 诊断
Enables the iMessage diagnostics logging preference.	启用 iMessage 诊断日志偏好。
IDS diagnostics	IDS 诊断
Enables the Identity Services (IDS) diagnostics logging preference.	启用身份服务（IDS）诊断日志偏好。
VC diagnostics	VC 诊断
Enables the FaceTime/VideoConference diagnostics logging preference.	启用 FaceTime/视频会议诊断日志偏好。
Force right-to-left layout	强制从右到左布局
Forces the whole system UI into right-to-left writing direction, regardless of language. Refresh SpringBoard after applying.	无论语言如何，强制整个系统界面使用从右到左的书写方向。应用后刷新 SpringBoard。
Force left-to-right layout	强制从左到右布局
Forces the whole system UI into left-to-right writing direction, regardless of language. Refresh SpringBoard after applying.	无论语言如何，强制整个系统界面使用从左到右的书写方向。应用后刷新 SpringBoard。
Store demo app lock	商店演示应用锁
Locks the device to the demo app. Combine with other demo flags for full store-demo behaviour.	将设备锁定到演示应用。结合其他演示标志实现完整的商店演示行为。
Allow testing store demo mode	允许测试商店演示模式
Permits SpringBoard's store-demo code paths to run.	允许 SpringBoard 的商店演示代码路径运行。
Menu bar demo mode	菜单栏演示模式
Enables a menu-bar demo mode (iPad). Numeric value.	启用菜单栏演示模式（iPad）。数值。
Store demo mode	商店演示模式
Turns Apple Store demo mode on. May lock the Home Screen and delete web clips on reboot.	开启 Apple Store 演示模式。重启后可能锁定主屏幕并删除网页剪辑。
Lock Home Screen icons	锁定主屏幕图标
While demo mode is on, prevents rearranging or editing Home Screen icons.	演示模式开启时，阻止重新排列或编辑主屏幕图标。
Demo program number	演示项目编号
Demo program ID (numeric).	演示项目 ID（数值）。
Nano press demo mode	Nano 按压演示模式
Apple Watch press/demo mode. iOS 27 only.	Apple Watch 按压/演示模式。仅 iOS 27。
Disable app snapshots	禁用应用快照
Stops SpringBoard from taking the App Switcher preview snapshots when you leave an app.	阻止 SpringBoard 在离开应用时拍摄应用切换器预览快照。
Disable icon fly-in animation	禁用图标飞入动画
Skips the animation of Home Screen icons flying in after unlocking or closing an app.	跳过解锁或关闭应用后主屏幕图标飞入的动画。
Force all apps to support limited resizing	强制全部应用支持有限缩放
Lets every app be resized into the new limited window sizes, even apps that do not opt in.	让每个应用都能缩放到新的有限窗口尺寸，即使应用未选择加入。
Force Butterfly	强制 Butterfly
Forces the internal “Butterfly” layout mode on.	强制开启内部「Butterfly」布局模式。
Show Home Screen search button	显示主屏幕搜索按钮
Shows the Search button above the dock on the Home Screen.	在主屏幕 Dock 上方显示搜索按钮。
Horizontal Reachability	水平便捷访问
Enables horizontal Reachability on devices that support it.	在支持的设备上启用水平便捷访问。
Require fresh touch	需要全新触摸
Requires a new, fresh touch before certain gestures are recognized.	某些手势被识别前需要一次全新的触摸。
Show hinge angle HUD	显示铰链角度 HUD
Shows a developer overlay with the device hinge angle (foldable hardware).	显示带有设备铰链角度的开发者覆盖层（折叠硬件）。
Corner Pocket	Corner Pocket
Writes the undocumented CornerPocket flag to SpringBoard as a dictionary ({ Enabled = true }). Experimental — test whether it has any effect on your build. Refresh SpringBoard after applying.	将未公开的 CornerPocket 标志以字典形式（{ Enabled = true }）写入 SpringBoard。实验性——请测试它在你的构建上是否有效。应用后刷新 SpringBoard。
System aperture edge insets	系统光圈边缘边距
Experimental — the Dynamic Island's edge insets. iOS normally computes this at runtime, so a typed value may be ignored. Format: {top, left, bottom, right}. Leave empty to remove. Refresh SpringBoard after applying.	实验性——灵动岛的边缘边距。iOS 通常在运行时计算，输入值可能被忽略。格式：{top, left, bottom, right}。留空可删除。应用后刷新 SpringBoard。
System aperture frames	系统光圈帧
Experimental — the Dynamic Island's frame. iOS normally derives this from the hardware cutout, so a typed value may be ignored. Format: {{x, y}, {w, h}}. Leave empty to remove. Refresh SpringBoard after applying.	实验性——灵动岛的帧。iOS 通常从硬件开孔推导，输入值可能被忽略。格式：{{x, y}, {w, h}}。留空可删除。应用后刷新 SpringBoard。
Visualize touches	可视化触摸
Shows on-screen touch points system-wide (backboardd).	在整个系统显示屏幕触摸点（backboardd）。
Hide Apple logo on launch	启动时隐藏 Apple 标志
Hides the Apple logo shown during boot/launch (backboardd).	隐藏开机/启动时显示的 Apple 标志（backboardd）。
Visualize hit-test regions	可视化命中测试区域
Outlines touch hit-test regions on screen system-wide (backboardd).	在整个系统屏幕上勾勒触摸命中测试区域（backboardd）。
Visualize mouse pointer	可视化鼠标指针
Shows a debug overlay for the mouse/trackpad pointer (backboardd).	显示鼠标/触控板指针的调试覆盖层（backboardd）。
Show build number	显示构建号
Shows the iOS build number overlaid on screen (backboardd).	在屏幕上覆盖显示 iOS 构建号（backboardd）。
Show Wi-Fi Aware UI	显示 Wi-Fi Aware 界面
Reveals the hidden Wi-Fi Aware interface in Settings.	显示设置中隐藏的 Wi-Fi Aware 界面。
Show Wi-Fi UI	显示 Wi-Fi 界面
Reveals additional hidden Wi-Fi interface options in Settings.	显示设置中其他隐藏的 Wi-Fi 界面选项。
Disable Spotlight shortcuts	禁用聚焦快捷指令
Turns off suggested app shortcuts in Spotlight search.	关闭聚焦搜索中建议的应用快捷指令。
Disable Spotlight search domains	禁用聚焦搜索域
Excludes certain result categories from Spotlight search.	将某些结果类别排除在聚焦搜索之外。
Disable malloc stack logging	禁用 malloc 栈日志
Stops SpringBoard from auto-recording memory allocation stacks (a debugging aid).	阻止 SpringBoard 自动记录内存分配栈（调试辅助）。
Dynamic Jetsam memory limits	动态 Jetsam 内存限制
Lets SpringBoard vary per-app memory (Jetsam) limits dynamically.	让 SpringBoard 动态调整每应用内存（Jetsam）限制。
Suppress alerts during Keynote	Keynote 期间抑制提醒
Hides system alerts while a Keynote presentation is running.	Keynote 演示运行时隐藏系统提醒。
Suppress “No SIM” alert	抑制「无 SIM」提醒
Stops the “No SIM Card Installed” alert from appearing.	阻止「未安装 SIM 卡」提醒出现。
Hardware button hint droplets	硬件按钮提示水滴
Shows the hint droplets near the hardware buttons (e.g. Action button / Camera Control).	在硬件按钮附近显示提示水滴（例如操作按钮/相机控制）。
Keep button hints in screenshots	在截图中保留按钮提示
Keeps the hardware-button hint droplets visible in snapshots and screenshots.	让硬件按钮提示水滴在快照与截图中保持可见。
Shows notification banners even while the screen is being shared or recorded.	即使屏幕正在共享或录制，也显示通知横幅。
Show internal widgets	显示内部小组件
Enables internal and debug widgets in the widget gallery.	在小组件库中启用内部与调试小组件。
Oneness unlock prototyping	Oneness 解锁原型
Internal unlock-flow prototyping flag from SpringBoardFoundation; effect is gated to internal builds.	来自 SpringBoardFoundation 的内部解锁流程原型标志；效果仅限内部构建。
Disable Home button	禁用 Home 按钮
Disables the Home button. Use with caution on devices that rely on it.	禁用 Home 按钮。在依赖它的设备上请谨慎使用。
Disable Home double-press	禁用 Home 双击
Turns off the double-press Home button shortcut.	关闭双击 Home 按钮快捷方式。
Enable system gestures	启用系统手势
Enables the system edge and multitasking gestures.	启用系统边缘与多任务手势。
Hide Lock Screen notifications	隐藏锁屏通知
Hides notifications on the Lock Screen.	隐藏锁屏上的通知。
Show legal text on Lock Screen	在锁屏显示法律文本
Shows regulatory/legal text on the Lock Screen.	在锁屏上显示监管/法律文本。
Battery widget always available	电池小组件总是可用
Keeps the battery widget available regardless of device support.	无论设备支持如何，保持电池小组件可用。
Use Duet in Notification Center	在通知中心使用 Duet
Uses the Duet suggestion engine inside Notification Center.	在通知中心内使用 Duet 建议引擎。
Show internal apps	显示内部应用
Reveals internal/hidden Apple system apps on the Home Screen.	在主屏幕上显示内部/隐藏的苹果系统应用。
Play sound on wake	唤醒时播放声音
Plays a sound each time the device wakes.	设备每次唤醒时播放声音。
Disable Photos diagnostics	禁用照片诊断
Turns off the Photos diagnostics logging switch.	关闭照片诊断日志开关。
Location override	位置覆盖
Overrides whether Photos location uses the app or the General setting.	覆盖照片位置使用应用设置还是通用设置。
Include Screenshots	包含截屏
Includes screenshots in the main Photos library.	将截屏包含在照片主图库中。
Include Shared with You	包含与你共享
Includes Shared with You items in the library.	将「与你共享」项目包含在图库中。
Include from My Mac	包含来自我的 Mac
Includes items synced from your Mac.	包含从你的 Mac 同步的项目。
Shared album comment badges	共享相簿评论角标
Shows comment badges on shared albums.	在共享相簿上显示评论角标。
Disable internal Photos UI	禁用照片内部界面
Hides the Photos internal (debug) UI.	隐藏照片的内部（调试）界面。
All Photos aspect fit	所有照片纵横比适应
Fits items to aspect ratio in the All Photos grid.	在所有照片网格中按纵横比适应项目。
All Photos aspect fit (compact)	所有照片纵横比适应（紧凑）
Aspect-fits the All Photos grid in compact width.	在紧凑宽度下按纵横比适应所有照片网格。
Photos grid aspect fit	照片网格纵横比适应
Fits items to aspect ratio in the photos grid.	在照片网格中按纵横比适应项目。
Photos grid aspect fit (compact)	照片网格纵横比适应（紧凑）
Aspect-fits the photos grid in compact width.	在紧凑宽度下按纵横比适应照片网格。
Curation footer shown	精选页脚已显示
Marks the curation footer as already shown.	将精选页脚标记为已显示。
Curation footer animation shown	精选页脚动画已显示
Marks the completed-curation footer animation as shown.	将精选完成页脚动画标记为已显示。
Curated library zoom level	精选图库缩放级别
Zoom level for the curated library view.	精选图库视图的缩放级别。
All Photos columns	所有照片列数
Number of columns in the All Photos grid.	所有照片网格的列数。
Library item columns	图库项目列数
Preferred individual-item columns in the library.	图库中偏好的单项列数。
Photos grid columns	照片网格列数
Number of columns in the photos grid.	照片网格的列数。
Grid item columns	网格项目列数
Preferred individual-item columns in the grid.	网格中偏好的单项列数。
Search item columns	搜索项目列数
Preferred individual-item columns in search.	搜索中偏好的单项列数。
Radar prompt answered count	Radar 提示已答数量
Number of answered questions in the last feedback prompt.	上次反馈提示中已回答问题的数量。
Info panel last widget	信息面板上次小组件
Identifier of the last snapped info-panel widget.	上次吸附的信息面板小组件标识符。
Phone layout	电话布局
Layout mode for the Phone app.	电话应用的布局模式。
Tap Recents to call	点按最近通话即拨号
Tapping a recent entry places the call directly.	点按最近通话条目直接拨打电话。
Load data without UI	无界面加载数据
Loads Phone data without showing its UI.	加载电话数据而不显示其界面。
Phone safe mode	电话安全模式
Runs the Phone app in safe mode.	以安全模式运行电话应用。
Force Recents crash (debug)	强制最近通话崩溃（调试）
Debug: forces a crash in Recents. Internal use.	调试：强制最近通话崩溃。内部使用。
Finished loading content	内容加载完成
Marks Phone content as finished loading.	将电话内容标记为加载完成。
Keypad debug	拨号键盘调试
Debug: shows keypad debug labels. Internal use.	调试：显示拨号键盘调试标签。内部使用。
Wi-Fi calling alert count	Wi-Fi 通话提醒次数
How many times the Wi-Fi calling failure alert has shown.	Wi-Fi 通话失败提醒已显示的次数。
Filter unknown callers as new	将未知来电者过滤为新来电
Treats unknown callers as new callers when filtering.	过滤时将未知来电者视为新来电者。
Debug allowed handle	调试允许句柄
Debug: an allowed call handle. Internal use.	调试：一个允许的通话句柄。内部使用。
Max junk level	最大垃圾级别
Junk-call filtering threshold.	垃圾通话过滤阈值。
Disable Business Connect calling	禁用 Business Connect 通话
Disables Business Connect calling (1 to disable).	禁用 Business Connect 通话（1 为禁用）。
Show subscription list	显示订阅列表
Shows the carrier subscription list.	显示运营商订阅列表。
Disable Continuity Capture	禁用接续捕获
Disables Continuity Capture during calls.	通话期间禁用接续捕获。
Sensitive UI during calls	通话期间敏感界面
Allows sensitive UI during calls instead of hiding it.	通话期间允许敏感界面，而不是隐藏它。
Call history iCloud sync	通话记录 iCloud 同步
Enables iCloud sync for call history.	启用通话记录的 iCloud 同步。
Keep calls interval	通话保留间隔
How long call history is kept (interval type).	通话记录保留时长（间隔类型）。
Enable Tap to Radar	启用 Tap to Radar
Enables the Tap-to-Radar diagnostics shortcut.	启用 Tap-to-Radar 诊断快捷方式。
Skip internal Spotlight manifests	跳过内部聚焦清单
Skips internal manifests during Settings Spotlight indexing.	在设置聚焦索引期间跳过内部清单。
Computing checksum…	正在计算校验和…
Copied	已复制
Could not read this item.	无法读取此项。
Created	创建时间
Directory	文件夹
Get Info	文件信息
Inode	Inode
Links	硬链接数
Modified	修改时间
Open As…	打开方式…
Owner	所有者
Permissions	权限
Regular File	普通文件
Symbolic Link	符号链接
Tap a row to copy its value.	点按任意一行即可复制其内容。
(%@ failed: errno %d — %@)	(%@ 失败：errno %d — %@)
The backup copy did not verify, so nothing was changed.	备份副本校验未通过，未做任何更改。
Path	路径
%@ %@ permission is missing — add bit %@.	%@的%@权限缺失——请添加权限位 %@。
Apply Permissions	应用权限
Diagnosis	诊断
Enter an octal value between 0000 and 7777.	请输入 0000 到 7777 之间的八进制值。
Execute	执行
Fix Permissions in One Tap	一键修复权限
Octal	八进制
Permissions are now %@.	权限现在是 %@。
The original permissions are recorded in the operation log before every change, and the result is verified by reading the file back.	每次更改前都会把原始权限记入操作日志，更改后回读文件校验结果。
The permissions read back as %@ instead of %@, so the change did not take effect.	回读到的权限是 %@ 而不是 %@，更改未生效。
This file can be read.	此文件可以读取。
This file cannot be opened for reading.	此文件无法打开读取。
Add Item	添加项
Back	返回
Binary	二进制
False	否
New Key	新键
Number	数字
Plist Editor	Plist 编辑器
Save	保存
Saved.	已保存。
The original format and file are kept: saving writes in place after a backup.	保留原始格式与文件：保存前先备份，然后原位写入。
The saved file did not read back with the same content, so the save is reported as failed.	保存后的文件回读内容不一致，因此本次保存报告为失败。
True	是
%d unsaved byte changes	%d 处未保存的字节更改
Enter a hex pattern or text to find.	请输入要查找的十六进制模式或文本。
Find	查找
Find Next	查找下一个
Hex Editor	十六进制编辑器
Jump	跳转
Next Page	下一页
Not found.	未找到。
Offset	偏移
Offset %@	偏移 %@
Previous Page	上一页
The file size changed during the save, so the save is reported as failed.	保存期间文件大小发生变化，因此本次保存报告为失败。
The file size never changes: edits overwrite bytes in place.	文件大小永不改变：编辑只原位覆写字节。
The saved bytes did not read back as written, so the save is reported as failed.	保存的字节回读与写入不一致，因此本次保存报告为失败。
Add Row	添加行
Column	列
Commit Changes	提交更改
Editing works on a copy. Commit runs an integrity check first, backs up the original, then writes the copy back. If the original database has an uncheckpointed WAL file, commit is refused.	编辑在副本上进行。提交时先做完整性检查，再备份原件，然后把副本写回。如果原数据库带有未检查点的 WAL 文件，提交会被拒绝。
Export CSV	导出 CSV
Next	下一个
Rows	数据行
SQLite Browser	SQLite 浏览器
Schema	表结构
Set to NULL	设为 NULL
Tables	数据表
The database copy could not be opened for editing.	数据库副本无法打开编辑。
The integrity check failed, so nothing was written back.	完整性检查未通过，未写回任何内容。
The original database has an uncheckpointed WAL sidecar file, so the commit is refused. Open the database in its app once so it checkpoints, then try again.	原数据库带有未检查点的 WAL 附属文件，因此拒绝提交。请先在该数据库所属应用中打开一次使其完成检查点，然后重试。
The written-back database did not pass its integrity check. The backup copy is kept in the backup folder.	写回后的数据库未通过完整性检查。备份副本保留在备份文件夹中。
Views	视图
Not valid UTF-8; shown as Latin-1.	不是有效的 UTF-8；按 Latin-1 显示。
Text Editor	文本编辑器
This file is read-only in the text editor (too large or not UTF-8).	此文件在文本编辑器中为只读（过大或不是 UTF-8）。
Image Preview	图片预览
Media Player	媒体播放
Pause	暂停
Play	播放
Quick Look	快速查看
Custom Inspectors	自定义检查器
New Inspector	新建检查器
Run	运行
Script	脚本
The script runs in a sandbox with a 2 second limit. It receives the file content read-only as content (text) or contentBase64, plus fileName and byteLength. Set result or end with an expression.	脚本在沙箱中运行，限时 2 秒。它以只读方式接收文件内容：文本形式为 content，二进制为 contentBase64，另有 fileName 与 byteLength。设置 result 或以表达式结尾即可输出。
The script timed out after 2 seconds.	脚本在 2 秒后超时。
Untitled	未命名
Delete File Directly	直接删除文件
Delete Media	删除媒体
Delete from Photos Library	从 Photos 图库删除
Deleting from the Photos library moves the item to Recently Deleted, where the system keeps it for about 30 days. Its thumbnails are removed too.	从 Photos 图库删除会把项目移到「最近删除」，系统在那里保留约 30 天。其缩略图也会一并移除。
Deleting the file directly removes only the file. Thumbnails the Photos library generated can remain behind.	直接删除文件只移除文件本身。Photos 图库生成的缩略图可能残留。
No matching item was found in the Photos library.	在 Photos 图库中未找到匹配的项目。
Photos access is needed to delete from the library.	需要相册权限才能从图库删除。
This folder is protected media storage and is never deleted.	此文件夹是受保护的媒体存储，永不删除。
Ad Hoc	Ad Hoc 签名
Architecture	架构
Encrypted	已加密
Entitlements	Entitlements
Fat Binary	通用二进制（多架构）
Linked Libraries	链接库
Mach-O Info	Mach-O 信息
Segments	段
Signature	签名
Signed	已签名
Thin Binary	单架构二进制
Unsigned	未签名
A tar entry runs past the end of the archive.	某个 tar 条目超出归档末尾。
A tar header checksum did not match.	tar 头校验和不匹配。
Extract Archive	解压归档
Extracted %d files.	已解压 %d 个文件。
The compressed stream could not be opened.	无法打开压缩流。
The compressed stream ended early.	压缩流提前结束。
The deb container has no data archive.	此 deb 容器没有数据归档。
The deb container is not an ar archive.	此 deb 容器不是 ar 归档。
The gzip header is invalid.	gzip 头无效。
This archive type is not supported.	不支持这种归档类型。
System Overwrite & Cleanup	系统覆盖与清理
Overwrite a file under /private/var/mobile with a chosen source (snapshot first, read-back verified, restorable), edit wallet pass number suffixes, and clean known jailbreak-tool residue in Library. Targets outside the file channel are refused, not faked.	把所选源文件覆盖到 /private/var/mobile 下的目标（先快照、写后回读、可还原），编辑钱包卡号尾号，清理 Library 内已知越狱残留。文件通道之外的目标如实拒绝，不假做。
Show hidden icons on the Home Screen	在主屏幕显示隐藏图标
Writes SBIconVisibility so SpringBoard lists icons it normally hides. May need a SpringBoard database rebuild and reboot to take effect.	写入 SBIconVisibility，让 SpringBoard 列出平时隐藏的图标。可能需要重建 SpringBoard 数据库并重启才生效。
Home Screen	主屏幕
Liquid Glass	液态玻璃
Single-tap status bar opens Control Center	单击状态栏打开控制中心
Opens Control Center with a single tap on the status bar instead of swiping down.	单击状态栏即可打开控制中心，无需下滑。
Show numeric signal RSSI (dBm)	显示数字信号强度 RSSI（dBm）
Displays numeric cellular RSSI signal strength in the status bar.	在状态栏以数字显示蜂窝信号 RSSI 强度。
Suppress “No SIM Card Installed” alert	屏蔽“未安装 SIM 卡”弹窗
Permanently hides the “No SIM Card Installed” popup on SIM-free devices.	在无 SIM 卡设备上永久隐藏“未安装 SIM 卡”弹窗。
Allow notifications while screen sharing	屏幕共享时允许通知横幅
Continues showing notification banners during screen recording or AirPlay mirroring.	录屏或隔空播放镜像期间继续显示通知横幅。
Force all apps to support window resizing	强制所有应用支持窗口缩放
Allows every app to be resized in windowed / foldable multitasking, even apps that do not opt in.	让所有应用都能在窗口/折叠多任务中缩放，即使应用本身未适配。
Skip unlock icon fly-in animation	跳过解锁图标飞入动画
Skips the Home Screen icon fly-in transition when unlocking or closing apps.	解锁或关闭应用时跳过主屏幕图标飞入过渡。
Disable App Switcher snapshots	禁用应用切换器快照
Stops SpringBoard from capturing app preview snapshots when leaving an app.	离开应用时不再生成应用预览快照。
Disable wallpaper & icon parallax	禁用壁纸与图标视差
Turns off the tilt parallax motion effect on Home Screen icons and wallpaper.	关闭主屏幕图标与壁纸的倾斜视差动效。
Don’t truncate Quick Action titles	不截断快捷操作标题
Shows full multi-word action titles when long-pressing Home Screen app icons.	长按主屏幕应用图标时显示完整的快捷操作标题。
Haptic tap on Raise to Wake	抬起唤醒时触感轻点
Plays a subtle haptic tap whenever Raise to Wake turns on the screen.	抬起唤醒点亮屏幕时播放轻微触感反馈。
Show hidden internal system widgets	显示隐藏的内部系统小组件
Unlocks internal system diagnostic widgets in the Home Screen widget gallery.	在主屏幕小组件库中解锁内部系统诊断小组件。
Large app icons	大图标
Uses the larger default icon size on the Home Screen.	在主屏幕使用更大的默认图标尺寸。
Disable live icons	关闭动态图标
Stops live icon updates (such as Clock and Calendar) on the Home Screen.	停止主屏幕动态图标（如时钟、日历）的实时更新。
Dim Home Screen wallpaper	主屏幕壁纸变暗
Darkens the wallpaper behind the Home Screen icons.	调暗主屏幕图标背后的壁纸。
App Library in dock (iPad)	App 资源库进 Dock（iPad）
Shows the App Library button in the iPad dock.	在 iPad 的 Dock 中显示 App 资源库按钮。
Pin Home Screen sidebar (iPad)	固定主屏幕侧边栏（iPad）
Keeps the iPad Home Screen sidebar pinned open.	让 iPad 主屏幕侧边栏保持固定展开。
Never sleep	永不睡眠
Stops the screen from auto-locking or sleeping on idle. Can increase battery drain and burn-in risk.	空闲时屏幕不自动锁定或睡眠。可能增加耗电与烧屏风险。
Screen longevity auto-dim	屏幕长寿自动变暗
Allows the display to auto-dim for screen longevity after the dim interval.	在变暗间隔后允许显示屏为屏幕长寿自动变暗。
Disable auto-dim	关闭自动变暗
Stops the screen from automatically dimming before it locks.	屏幕在锁定前不再自动变暗。
Low battery warning level	低电量提醒阈值
Sets the battery percentage at which the low-battery alert appears to 20%.	把低电量提醒出现的电量百分比设为 20%。
Show cellular type with Wi-Fi	Wi-Fi 下显示蜂窝类型
Shows the cellular type in the status bar while on Wi-Fi.	连接 Wi-Fi 时在状态栏显示蜂窝网络类型。
Always show Bluetooth indicator	常显蓝牙指示
Always shows the regulatory Bluetooth status indicator.	始终显示监管蓝牙状态指示。
Show ringer state	显示铃声状态
Shows the silent/ringer state in the status bar.	在状态栏显示静音/铃声状态。
Support vertical bars	支持垂直状态栏
Enables the vertical status-bar layout where supported.	在支持的设备上启用垂直状态栏布局。
Show recording status bar override	显示录屏状态栏指示
Shows the status bar override indicator while the screen is being recorded.	录屏期间显示状态栏覆盖指示。
Hide screen-sharing status bar override	隐藏屏幕共享状态栏指示
Suppresses the status bar override that appears on this device during screen sharing.	屏幕共享期间抑制本机出现的状态栏覆盖指示。
Status bar: internal bundles	状态栏：内部包
Enables internal status-bar item bundles.	启用内部状态栏项目包。
Status bar: unknown bundles	状态栏：未知包
Enables unknown status-bar item bundles.	启用未知状态栏项目包。
Status bar: unknown background activities	状态栏：未知后台活动
Shows unknown background-activity status items.	显示未知后台活动状态项。
Status bar: unknown items	状态栏：未知项
Shows unknown status-bar items.	显示未知状态栏项。
Performance-trace status icon	性能跟踪状态图标
Shows the Control Center performance-trace indicator in the status bar.	在状态栏显示控制中心性能跟踪指示。
Show build number in UIKit apps	在 UIKit 应用中显示构建号
Shows the iOS build number in the status bar of UIKit apps.	在 UIKit 应用的状态栏显示 iOS 构建号。
Hide date in status bar (iPad)	隐藏状态栏日期（iPad）
Hides the date in the iPad status bar of UIKit apps.	隐藏 UIKit 应用中 iPad 状态栏的日期。
Hide AM/PM in status bar (iPad)	隐藏状态栏上午/下午（iPad）
Hides the AM/PM suffix in the iPad status bar of UIKit apps.	隐藏 UIKit 应用中 iPad 状态栏的上午/下午后缀。
Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it.	受设备能力门控的相机功能。在支持的设备上强制开启；不支持的设备上无效果。
ProRes video control	ProRes 视频控制
RAW (Linear DNG) control	RAW（线性 DNG）控制
Photo format control (RAW/HEIF)	照片格式控制（RAW/HEIF）
PAL video formats	PAL 视频制式
Responsive (zero-lag) shutter	响应式（零延迟）快门
Enhanced video stabilization	增强视频防抖
Action mode low-light	运动模式弱光
Auto low-light video	自动弱光视频
Mix audio with other apps	与其他应用混音
Audio wind removal	音频风噪消除
Lock white balance in video	视频中锁定白平衡
Content-aware distortion correction	内容感知畸变校正
Mirror front camera	镜像前置摄像头
Semantic development (RAW styling)	语义显影（RAW 风格）
Depth suggestion in Photo mode	照片模式景深建议
HDR 10-bit video	HDR 10 位视频
Super-wide auto macro	超广角自动微距
Live Text / image analysis in viewfinder	取景器实况文本/图像分析
Modern HDR behavior	现代 HDR 行为
HDR keep normal photo	HDR 保留普通照片
Smart framing auto-zoom	智能取景自动变焦
Smart framing auto-rotation	智能取景自动旋转
Lock button as shutter	锁定按钮作快门
Debug transient assets	调试临时资源
Debug burst respects encoding	调试连拍遵循编码设置
Disable outer refraction	关闭外缘折射
Removes the outer edge refraction on Liquid Glass surfaces.	移除液态玻璃表面的外缘折射。
Hide Wi-Fi	隐藏 Wi-Fi
Hide Cellular	隐藏蜂窝信号
Hide Battery	隐藏电池
Hide Clock	隐藏时钟
Hide Personal Hotspot	隐藏个人热点
%d files · %@ · deleted %@	%d 个文件 · %@ · 删除于 %@
%d item(s) will move to Recently Deleted, where they can be restored.	%d 项将移入最近删除，可在那里恢复。
Absolute path	绝对路径
Add system group	添加系统分组
Add to Favorites	加入收藏
Added groups appear in the browser's locations when the system resolves them.	系统能解析的分组会出现在浏览器的位置列表中。
Added to Favorites.	已加入收藏。
Allow deleting	允许删除
An item with that name already exists.	已存在同名项目。
App Bundle	应用包
Apple	苹果
Backed up	已备份
Both switches are off by default; shortcut file actions stay inert until the matching switch is on.	两个开关默认关闭；打开对应开关前，快捷指令的文件动作不会执行。
Browser settings	浏览器设置
Bundle ID copied.	已复制包名。
Container path copied.	已复制容器路径。
Copied, but the original could not be moved to Recently Deleted; both copies remain.	已复制，但原件未能移入最近删除，两份副本都保留。
Copy Bundle ID	复制包名
Copy Container Path	复制容器路径
Copy Path	复制路径
Created date	创建日期
Delete moves items to Recently Deleted, where they can be restored.	删除会先把项目移入最近删除，可在那里恢复。
Delete permanently	彻底删除
Deleted files land here first and can be restored.	删除的文件先到这里，可以恢复。
Deleting always moves items to Recently Deleted first; permanent deletion only happens there, on request.	删除总是先移入最近删除；彻底删除只在最近删除页经明确操作执行。
Deleting is turned off in file settings.	文件设置中已关闭删除。
Deleting switch, reopen-last-folder, browser appearance and system groups.	删除开关、重开上次文件夹、浏览器外观与系统分组。
Done: %d item(s). Failed: %d item(s).	完成 %d 项，失败 %d 项。
Done: %d item(s). Moved or copied items were verified by read-back.	完成 %d 项。移动或复制的项目已回读校验。
Enter an absolute path starting with /.	请输入以 / 开头的绝对路径。
Extract ZIP	解压 ZIP
Extracted into %@.	已解压到 %@。
File Settings	文件设置
File found in %@.	文件位于 %@。
File operation	文件操作
File settings	文件设置
Files are copied here before they are overwritten, so the original can be restored.	文件被覆写前会先复制到这里，原件可以恢复。
Files you delete in the browser land here first and can be restored.	在浏览器中删除的文件先到这里，可以恢复。
Filter	过滤
Font size: %.0f pt	字号：%.0f pt
Go	前往
Go to Path	前往路径
Group identifier, e.g. group.com.example.app	分组标识，如 group.com.example.app
Grouped	分组
Installed	已安装
Keep data before restore	恢复前保留数据
Largest Files	最大文件
List style	列表样式
Modified date	修改日期
Move Here	移动到这里
Move to Folder	移动到文件夹
Move to Folder…	移动到文件夹…
Move to Recently Deleted?	移入最近删除？
Move…	移动…
New File	新建文件
New Folder	新建文件夹
No file or folder was found at %@.	在 %@ 没有找到文件或文件夹。
No files found	没有找到文件
No matching files were found.	没有找到匹配的文件。
No safety backups	暂无安全备份
Not installed	未安装
Nothing measurable was found here, or the folder could not be read.	这里没有可测量的内容，或文件夹无法读取。
Only the largest 100 files are shown.	仅显示最大的 100 个文件。
Open any absolute path, or paste one from the clipboard.	打开任意绝对路径，或从剪贴板粘贴路径。
Open this folder	打开此文件夹
Organize	整理
Originals copied aside before overwrites, ready to restore.	覆写前先把原件复制到一旁，随时可恢复。
Paste path from clipboard	从剪贴板粘贴路径
Path copied.	已复制路径。
Permanently deleted.	已彻底删除。
Plain	平铺
Recent folders	最近文件夹
Recently Deleted	最近删除
Recently Deleted is empty	最近删除为空
Rename	重命名
Reopen last folder	重开上次文件夹
Restore original	恢复原件
Restored to its original location.	已恢复到原来的位置。
Safety Backups	安全备份
Search	搜索
Search Inside Folders	在文件夹内搜索
Search Inside Folders…	在文件夹内搜索…
Search file names in all subfolders	在所有子文件夹中搜索文件名
Shortcuts access	快捷指令访问
Shortcuts can read files	快捷指令可读取文件
Shortcuts can write files	快捷指令可写入文件
Show folder sizes	显示文件夹大小
Show inode	显示 inode
Show item counts	显示条目数
Sort by	排序方式
System Data (read-only)	系统数据（只读）
System groups	系统分组
The archive contains a symbolic link: %@	压缩包包含符号链接：%@
The archive contains an unsafe path: %@	压缩包包含不安全的路径：%@
The archive could not be read.	无法读取压缩包。
The archive entry is encrypted: %@	压缩包条目已加密：%@
The backup could not be restored.	备份未能恢复。
The clipboard does not contain a path.	剪贴板中没有路径。
The copy failed.	复制失败。
The file could not be created.	文件未能创建。
The file could not be verified after creation.	文件创建后未能校验。
The folder could not be verified after creation.	文件夹创建后未能校验。
The item could not be deleted.	该项未能删除。
The item could not be moved to Recently Deleted.	该项未能移入最近删除。
The item could not be restored.	该项未能恢复。
The name is empty.	名称为空。
The operation failed.	操作失败。
The original was restored.	原件已恢复。
The rename could not be verified and was rolled back.	重命名未能校验，已回滚。
The search stopped at its limit; results are partial.	搜索已到达上限，结果不完整。
Third-party	第三方
This favorite's folder could not be found. The app may have been removed.	找不到这条收藏的文件夹，该应用可能已被移除。
This location is read-only.	此位置为只读。
Type or paste an absolute path. Folders outside this app are listed through the existing container access; a path that cannot be reached is reported, never faked.	输入或粘贴绝对路径。本应用之外的文件夹经既有容器通道列出；无法到达的路径会如实报告，绝不伪造。
inode %llu	inode %llu
Safety Backup	安全备份
Safety backup created.	安全备份已创建。
The safety backup could not be created.	安全备份未能创建。
Boot-safety gate refused key %@: %@	开机安全门已拒绝键 %@: %@
Guard: supervision cannot be switched on from this app. On a device without a genuine MDM enrollment, writing IsSupervised is refused everywhere, so a retail device cannot be pushed into the Setup Assistant 403 loop. Switching supervision off is never blocked.	护栏：本应用无法开启监督模式。没有真实 MDM 注册记录的设备在任何位置写 IsSupervised 都会被拒绝，零售设备不会被推进设置助理 403 循环。关闭监督永远不受拦截。
%@ · score %d · %@	%@ · 评分 %d · %@
%d candidates found.	找到 %d 个候选。
%d candidates, %@ in total.	共 %d 个候选，合计 %@。
Ad SDK Sniffer	广告 SDK 嗅探
Add rule	添加规则
Back up and clean	备份并清理
Back up and clean selected app	备份并清理所选应用
Back up and clean?	备份并清理？
Cached media	缓存媒体
Candidates	候选
Candidates are copied into an in-app backup bundle first; only verified copies are deleted from the app container.	候选文件会先复制到应用内备份包，只有校验通过的副本才会从应用容器中删除。
Cleaned. %@ freed. Backup bundle: %@	清理完成，释放 %@。备份包：%@
Cleaning failed: %@	清理失败：%@
Custom rules	自定义规则
Deep Slimming	深度瘦身
Deep slimming targets regenerable bulk: large static cache folders, logs, temporary downloads, cached media and offline resources. Databases, executables and protected folders are never touched. Everything cleaned is backed up inside this app first and can be restored.	深度瘦身处理可再生的大块内容：大型静态缓存文件夹、日志、临时下载、缓存媒体与离线资源。数据库、可执行文件与受保护文件夹永不触碰。清理内容会先备份在本应用内，可随时还原。
Export custom rules (JSON)	导出自定义规则（JSON）
Export failed: %@	导出失败：%@
Exported rules carry only bundle IDs and container-relative paths. Importing merges new rules in; it never replaces the built-in table and never rescans containers.	导出的规则只包含包名与容器相对路径。导入会把新规则合并进来，永不替换内置路径表，也不会重新扫描容器。
Finds splash-ad SDK folders that are not in the path table yet, and manages custom rules (JSON import/export).	查找尚未收录进路径表的开屏广告 SDK 文件夹，并管理自定义规则（JSON 导入/导出）。
Import custom rules (JSON)	导入自定义规则（JSON）
Import failed: %@	导入失败：%@
Imported %d new rules.	已导入 %d 条新规则。
List installed apps	列出已装应用
Logs	日志
Measure slimming candidates	测量瘦身候选
No slimming candidates found in this container.	此容器中没有找到瘦身候选。
No unknown ad SDK folders were found in this container.	此容器中没有找到未知的广告 SDK 文件夹。
Not in the table?	路径表里没有？
Offline resources	离线资源
Rule added. It now appears in the lock page's check for this app.	规则已添加。它现在会出现在锁定页对这个应用的检查中。
Scan app containers	扫描应用容器
Scans app containers for splash-ad SDK folders that are not in the path table yet, using SDK folder names and the magic bytes of extensionless media files. Scanning is read-only; a candidate only becomes a rule when you add it.	按 SDK 文件夹名与无扩展名媒体文件的魔数，扫描应用容器中尚未收录进路径表的开屏广告 SDK 文件夹。扫描只读；候选只有在你添加后才会成为规则。
Share exported rules	分享导出的规则
Sniff this container	嗅探此容器
Suspected ad SDK folder	疑似广告 SDK 文件夹
Temporary downloads	临时下载
%d bookmarks loaded.	已加载 %d 个书签。
%d cached files, %@	%d 个缓存文件，%@
%d proxy clients detected.	检测到 %d 个代理客户端。
A copied recording failed size verification and was removed; the export stopped.	一份复制的录音未通过大小校验，已删除，导出停止。
AI Tri-Channel Diagnostics	AI 三通道诊断
AppGroup Hub	AppGroup 枢纽
Audio intelligence capability (live)	音频智能能力（实时）
Baseline channel	基线通道
Cache layout resolved: %d slots, CacheUUID %@	缓存布局已解析：%d 个槽位，CacheUUID %@
Check needed	需要检查
Checks the on-device models that voice-memo transcription, translation and media analysis depend on, and reads the related capability slots live. An inaccessible target is shown as such — it is never reported as healthy.	检查语音备忘录转写、翻译与媒体分析依赖的端侧模型，并实时读取相关能力槽位。无法访问的目标会如实显示，永不报为健康。
Compare now	立即对比
Country code in the report	报告中的国家码
Enabled — this can freeze Siri	已开启——这可能让 Siri 卡死
Export all, de-duplicated (flat names)	全部导出（去重、平坦命名）
Export bookmarks	导出书签
Exported %d recordings (%d hard-link duplicates skipped), %@ copied to %@.	已导出 %d 条录音（跳过 %d 条硬链接重复），%@ 已复制到 %@。
Factory-restricted on this device	本机出厂受限
Factory: %@ · Current: %@ · Live: %@	原厂：%@ · 当前：%@ · 实时：%@
Fail	失败
For each key, three sources are compared: the factory backup value, the current configuration value, and the live system answer. Disagreement is shown, not hidden. This page is read-only.	每个键对比三个来源：原厂备份值、当前配置值与系统实时值。不一致会如实显示，不会隐藏。本页只读。
Free key name	自由键名
Free key probe	自由键探针
Free storage	可用空间
Import Apple Intelligence report (JSON)	导入 Apple 智能报告（JSON）
Injection writes the selected format's native file. An existing file is backed up next to it first, and the written file is verified by reading it back.	注入会写入所选格式的原生文件。已有文件会先在同目录备份，写入后会回读校验。
Key comparison	键对比
Live region code	实时地区码
Load bookmarks	加载书签
Loon plugin (.plugin)	Loon 插件（.plugin）
MG Three-Source Probe	MG 三源探针
Mainland green-tea gate	大陆 green-tea 门禁
Model / transcription caches present	模型/转写缓存已存在
Network channel	网络通道
No Safari bookmarks could be read from the shared snapshot.	无法从共享快照读取 Safari 书签。
No shared AppGroup containers could be identified on this device.	本机没有识别到共享 AppGroup 容器。
Not locked	未锁定
Not probed yet	尚未探测
Not readable	不可读
Nothing downloaded yet	尚未下载任何内容
Offline report import	离线报告导入
On-device	端侧
On-device model asset containers readable	端侧模型资源容器可读
One place for everything shared-container: which App Groups exist on this device, which of them belong to proxy clients, the routing-rule tools, and a read-only export of Safari bookmarks from the shared snapshot.	共享容器的一切集中在这里：本机有哪些 App Group、哪些属于代理客户端、分流规则工具，以及从共享快照只读导出 Safari 书签。
Open region settings	打开地区设置
Pass	通过
Personal translator capability (live)	个人翻译能力（实时）
Present	已存在
Primary blocker	主阻塞项
Primary blocker: %@ (%@)	主阻塞项：%@（%@）
Private relay TLS (mask-api)	私有中继 TLS（mask-api）
Probe this key	探测此键
Proxy client	代理客户端
Quantumult X rules (.conf)	Quantumult X 规则（.conf）
Read-back verification of the injected file failed; the previous file was restored.	注入文件的回读校验失败，已恢复先前文件。
Readable	可读
Reads the Safari shared group's Bookmarks.db snapshot and exports the bookmark list as text. Read-only: the database is copied to a snapshot before parsing, never opened in place.	读取 Safari 共享组的 Bookmarks.db 快照并将书签列表导出为文本。只读：数据库先复制为快照再解析，永不原地打开。
Requests	请求数
Retry the access grant	重试授权
Run model check	运行模型检查
Run the network probe again	重新运行网络探测
Run tri-channel check	运行三通道检查
Runtime channel	运行时通道
Safari bookmarks	Safari 书签
Shared groups	共享组
Siri gateway TLS (guzzoni)	Siri 网关 TLS（guzzoni）
Siri home hub routing	Siri 家庭中枢路由
Sources disagree	来源不一致
Suggested action: %@	建议操作：%@
System locale region	系统区域设置
TLS handshake failed	TLS 握手失败
TLS handshake succeeded	TLS 握手成功
The current configuration could not be loaded on this device.	本机无法加载当前配置。
The de-duplicated export failed; no partial folder was kept as a result.	去重导出失败，未保留不完整文件夹。
The live value could not be read.	无法读取实时值。
The probe could not answer.	探针无法给出结果。
The report file is too large to parse offline.	报告文件过大，无法离线解析。
The report is parsed on this device only; nothing is uploaded. A country code inside the report is the report's own claim — the live measured code is the baseline channel above.	报告只在本机解析，不上传任何内容。报告内的国家码是报告自身的说法，实测码见上方基线通道。
The selected file is not a valid Apple Intelligence report structure.	所选文件不是有效的 Apple 智能报告结构。
This writes one file (%@) into the proxy client's own shared container. You still need to enable the module inside the proxy app. Removing the file fully reverses it.	这会向代理客户端自己的共享容器写入一个文件（%@）。仍需在代理应用内启用该模块。删除该文件即可完全还原。
Three channels are checked separately: the on-device baseline (region and gates), the network path to Apple's AI gateways, and the runtime assets. The first failing item is named as the primary blocker, with the action that addresses it. A channel that cannot be probed is reported as unknown, never as passing.	三个通道分别检查：端侧基线（地区与门禁）、到苹果 AI 网关的网络路径、运行时资源。第一个失败项会被点名为主阻塞项，并给出对应操作。无法探测的通道报未知，永不报通过。
Unknown use case	未知用例
Voice Memo AI Model Check	语音备忘录 AI 模型体检
%@ backups, %@ total	%@ 份备份，共 %@
%@, provenance %@	%@，来源 %@
Audit both vaults	审计双金库
Both vaults hold a digest-verified copy.	双金库都持有摘要校验通过的副本。
Both vaults verified	双金库均已校验
Build full backup package	构建全量备份包
Digest mismatch	摘要不一致
Dual-Vault Backup	双金库备份
Full Backup Package	全量备份包
Incomplete	不完整
Inspect a full backup package	检查全量备份包
Inspecting validates the manifest and every item's SHA-256 and parses each backup. Extracted backups land in Documents for the standard backup-import flow; the live cache is not written.	检查会校验清单与每个条目的 SHA-256 并解析每份备份。解出的备份落在 Documents 中，走标准备份导入流程；不会写入实时缓存。
Mirror earliest backup to system vault	将最早备份镜像到系统金库
Missing	缺失
No mirrored copy yet	尚无镜像副本
Package built and verified by read-back.	备份包已构建并回读校验通过。
Package verified: %d items, %@ total. Backups extracted to %@ for import.	备份包校验通过：%d 个条目，共 %@。备份已解出到 %@ 以供导入。
Packages & Vaults	备份包与金库
Packs all of this app's own backups — every Gestalt backup in the sandbox vault and the Home Screen layout snapshot index — into one self-describing package with a SHA-256 manifest. The finished package is verified by reading it back before it can be shared. Other apps' data is never included.	把本应用自己的全部备份——沙盒金库中的每份 Gestalt 备份与桌面布局快照索引——打包成一个带 SHA-256 清单的自描述包。成品包在分享前会回读校验。绝不包含其他应用的数据。
Redundancy	冗余状态
Redundancy is incomplete — see the vault status above.	冗余不完整——见上方金库状态。
Restore from package	从备份包恢复
Sandbox vault	沙盒金库
Share full backup package	分享全量备份包
System vault	系统金库
System vault matches live cache	系统金库与实时缓存匹配
The selected file is not a valid full backup package, or an item failed its SHA-256 check.	所选文件不是有效的全量备份包，或某个条目未通过 SHA-256 校验。
Two independent copies of the earliest known-good state are kept: the sandbox vault inside this app, and the system vault stored next to the system cache, which survives uninstalling and reinstalling the app. Both copies are verified by SHA-256 here; a copy that fails verification is shown as failed.	最早已知良好状态保留两份独立副本：本应用内的沙盒金库，以及存放在系统缓存旁边的系统金库——卸载重装应用后仍在。这里对两份副本做 SHA-256 校验，校验失败的副本会如实显示为失败。
Vault status	金库状态
Clear Badges & Respring	清角标并刷新主屏幕
Clear App Badge	清除单个应用角标
Clears all Home Screen red notification badges.	清除主屏幕上所有应用的红色角标。
Clears all badges or a single app's badge, then refreshes SpringBoard.	清除全部角标或单个应用的角标，然后刷新主屏幕。
Clears the Home Screen red notification badge for a single app.	清除单个应用在主屏幕上的红色角标。
Reload the home screen to apply system changes	重新加载主屏幕，使系统更改生效
Leave empty to clear all apps.	留空表示清除全部应用。
Control Center Controls	控制中心控件
LilaShift also offers three Control Center controls: Clear Badges & Respring, Clear All App Badges and Refresh SpringBoard.	紫序还提供三个控制中心控件：清角标并刷新、清全部角标、刷新主屏幕。
To add them, open Control Center, touch and hold an empty area, tap Add a Control, then search for LilaShift.	添加方法：打开控制中心，长按空白处，点「添加控件」，然后搜索紫序。
iOS only lets you add Control Center controls by hand — apps cannot add them for you, so they appear in the picker only after this app has been installed.	iOS 只允许手动添加控制中心控件，应用无法代为添加；安装本应用后，它们才会出现在控件选择列表中。
A cloud backup exists for this device, but its encryption key is not in this Keychain, so it cannot be decrypted here. Import the key file from your old install, or export a fresh backup file from it instead.	这台设备有一份云备份，但它的加密密钥不在本机钥匙串里，在这里无法解密。请从旧安装导入密钥文件，或从旧安装重新导出一份备份文件。
A cloud backup from %@ is available for this device. Restoring adds its backups to the backup list.	这台设备有一份 %@ 的云备份可用。恢复会把其中的备份加入备份列表。
Automatic backup	自动备份
Back up now	立即备份
Backed up %@ · %@. Current local records stay untouched; restored backups appear in the backup list.	备份于 %@ · %@。本机现有记录不会被动；恢复出的备份会出现在备份列表里。
Backup file	备份文件
Backup uploaded.	备份已上传。
Bind this device	绑定这台设备
Binding code	绑定码
Bound device	已绑定设备
Bound to this device (…%@).	已绑定这台设备（…%@）。
Cloud Backup	云备份
Cloud backup encrypts your backups on this device before uploading. The server only stores ciphertext — it never sees your data or your key.	云备份会先在本机加密你的备份再上传。服务器只存密文——它看不到你的数据，也看不到你的密钥。
Cloud versions	云端版本
Encrypted backup file is ready to share.	加密备份文件已生成，可以分享了。
Export encrypted backup file	导出加密备份文件
Export key file	导出密钥文件
Get a binding code from your device page on the install site (it recognises this device), then enter it here. Codes work once and expire in 10 minutes.	在安装站的本机设备页（它能认出这台设备）生成一个绑定码，再回到这里输入。绑定码只能用一次，10 分钟内有效。
Import backup file	导入备份文件
Import key file	导入密钥文件
Keep the exported file somewhere safe. It is encrypted with the same key; without the key it cannot be opened.	把导出的文件存放在安全的地方。它用同一把密钥加密；没有密钥就打不开。
Key file is ready to share. Store it like a password.	密钥文件已生成。像保管密码一样保管它。
Key imported. Cloud and exported backups can now be decrypted on this device.	密钥已导入。云备份和导出的备份文件现在可以在这台设备上解密了。
Key missing on this device	本机缺少密钥
Not now	暂不
Reinstalling with a different signing identity or Keychain group can make your old key unavailable. Export the encrypted backup and keep the key file separately before switching.	重装时若签名身份或钥匙串访问组变化，可能读不到旧密钥。切换前请导出加密备份，并将密钥文件分开保管。
Restore cloud backup?	恢复云备份？
Restore now	立即恢复
Restored %d backups into the backup list. Apply one from the Backups page to write it back to the device.	已把 %d 份备份恢复进备份列表。到备份页选一份应用，才会真正写回设备。
Share backup file	分享备份文件
Share key file	分享密钥文件
That file is not a valid key file.	这个文件不是有效的密钥文件。
The backup could not be decrypted. No changes were made.	备份无法解密。没有做任何改动。
The cloud backup key is not available in this device's Keychain.	云备份密钥不在本机钥匙串里。
The cloud backup server returned an error (%d).	云备份服务器返回错误（%d）。
The encryption key stays in this device's Keychain and syncs through iCloud Keychain when it is on. If the key is lost, cloud backups cannot be decrypted — not even by us.	加密密钥只保存在本机钥匙串里，开启 iCloud 钥匙串时会同步过去。密钥一旦丢失，云备份就无法解密——我们也不行。
The key file unlocks every cloud and exported backup. Anyone who has it can read your backups — store it like a password.	密钥文件能解开全部云备份和导出的备份。谁拿到它都能读你的备份——像保管密码一样保管它。
The selected file is not a valid cloud backup, or an item failed its SHA-256 check.	所选文件不是有效的云备份，或某个条目未通过 SHA-256 校验。
The server did not accept this device's cloud backup token. Bind the device again.	服务器没有接受这台设备的云备份令牌。请重新绑定设备。
This device is no longer bound for cloud backup.	这台设备已解除云备份绑定。
This device is not bound for cloud backup yet.	这台设备还没有绑定云备份。
Unbind	解绑
When on, changes are uploaded (encrypted) the next time you return to the app.	开启后，有改动时会在你下次回到 App 时（加密）上传。
App memory	应用内存
Memory pressure events	内存压力事件
SpringBoard	系统桌面
· %d media files	· %d 个媒体文件
%@ splash cache · score %d	%@ 开屏缓存 · 评分 %d
%d registry entries were dropped: their targets no longer exist (the app was updated or removed), so nothing was locked there any more.	%d 条登记已移除：它们的目标已不存在（应用已更新或删除），那里已经没有锁定了。
Across all apps	跨全部应用
Already locked	已锁定
An app that cannot be checked is never counted as having no splash ads.	无法检查的应用不会被算作没有开屏广告。
Could not be checked	无法检查
Custom rule	自定义规则
Each target is verified by read-back after locking; failures are reported one by one and never stop the rest.	每个目标锁定后都会回读验证；失败逐项报告，不会中断其余项。
Feature sniff	特征嗅探
Full-device scan	全机扫描
Generic ad SDK name — purpose unconfirmed	通用广告 SDK 名称 — 用途未确认
Generic names and lower sniff scores can belong to features other than splash ads. They stay unselected until you check them yourself.	通用名称和较低的嗅探分数可能属于开屏广告以外的功能。它们默认不勾选，等你自己确认。
Generic signature	通用特征
Likely splash-ad caches	疑似开屏广告缓存
Lock %d selected targets	锁定所选 %d 个目标
Lock %d targets across %d apps?	锁定 %d 个目标（分布在 %d 个应用）？
Lock results	锁定结果
Lock them	锁定
Locked through LilaShift	经紫序锁定
Locking clears each directory first and then seals it read-only; a mixed-use directory would lose its contents. Check low-confidence rows before including them.	锁定会先清空目录再封为只读；混用的目录会丢失其中内容。勾选低置信项前请先核对。
Low-confidence hits (off by default)	低置信命中（默认不勾）
One scan across every installed app — path table, generic names and the feature sniffer — with evidence and confidence on every row, one cross-app lock run, and a registry with one-tap restore-all.	一次扫完所有已装应用——内置路径表、通用名称与容器特征嗅探——每行带证据与置信分级，跨应用一键锁定，并有可一键全部还原的本机登记。
Path table	路径表
Registry & restore	登记与还原
Restore everything locked through LilaShift?	还原所有经紫序锁定的目标？
Scan all apps & lock in one go	扫描全部应用并一键锁定
Scan all apps	扫描全部应用
Scanned %d of %d apps	已扫描 %d / %d 个应用
Scans every installed app once: the built-in path table, the generic SDK names and the container feature sniffer together. A hit means an ad SDK or splash-cache signature was found — not a promise that the app shows a splash ad today. Locking only touches locally cached splash material; ads fetched live over the network still need proxy rules.	一次扫完每个已装应用：内置路径表、通用 SDK 名称与容器特征嗅探一起上。命中只代表发现了广告 SDK 或开屏缓存特征，不保证该应用今天一定会弹开屏广告。锁定只处理本地已缓存的开屏素材；实时联网拉取的开屏广告仍需配合代理规则。
Splash Ads: Scan & Lock	开屏广告：扫描与锁定
The access channel could not open this container.	访问通道打不开这个容器。
The container for this app could not be located on this device.	这台设备上定位不到这个应用的容器。
The registry is only an index — restore checks each target's live state first. Restore re-opens permissions and removes the placeholder; cache contents already cleared are rebuilt by the app itself.	登记只是索引——还原前会先核对每个目标的实时状态。还原会恢复权限并删除占位文件；已被清空的缓存内容由应用自己重建。
Lock this target?	锁定这个目标？
Clear All App Caches?	清除全部应用缓存？
Rolled back to the pre-write backup automatically.	已自动回滚到写入前的备份。
Automatic rollback FAILED — restore the pre-write backup manually from the backup library.	自动回滚失败——请从备份库手动恢复写入前的备份。
Not provided yet: shortcut file actions are reserved; the gates take effect when they land.	尚未提供：快捷指令文件动作还在预留中，动作上线后门控开关才会生效。
Open Network Hub	打开网络中心
Network Hub	网络中心
Set US Region	设置美国地区
Bundle Identifier	应用标识符
Clear every app badge through the badge store, verified by read-back.	通过角标存储清除全部应用角标，并回读验证。
Clear the badge of one app, by bundle identifier, verified by read-back.	按应用标识符清除单个应用的角标，并回读验证。
Open LilaShift and refresh SpringBoard.	打开紫序并刷新主屏幕。
Clear every app badge, then open LilaShift and refresh SpringBoard.	清除全部应用角标，然后打开紫序并刷新主屏幕。
Internal automation: set the device region to US (LL / LL/A) with the given regulatory model, verified by read-back.	内部自动化：按给定的监管型号把设备地区设为美国（LL / LL/A），并回读验证。
'''
entries = {}
for line in TRANSLATIONS.strip().splitlines():
    if not line.strip():
        continue
    parts = line.split('\t')
    if len(parts) not in (2, 3):
        raise ValueError(f'bad TRANSLATIONS line: {line!r}')
    key, value = parts[0], parts[1]
    # Dotted keys (e.g. screen.heading) are not English text, so they carry
    # an explicit en value as a third field; sentence keys default en to the key.
    en_text = parts[2] if len(parts) == 3 else key
    entries[key] = {'localizations': {lang: {'stringUnit': {'state': 'translated', 'value': text}} for lang, text in [('en', en_text), ('zh-Hans', value)]}}
for translation_file in sorted((ROOT / 'localization').glob('*.json')):
    locale = translation_file.stem
    translations = json.loads(translation_file.read_text(encoding='utf-8'))
    missing = set(entries) - set(translations)
    if missing:
        raise ValueError(f'{locale}: missing {len(missing)} translations')
    for key in entries:
        entries[key]['localizations'][locale] = {'stringUnit': {'state': 'translated', 'value': translations[key]}}
# The committed catalog keeps keys in sorted order (Xcode convention);
# emit sorted so a regeneration is byte-identical (see D-35).
(ROOT / 'GestaltX/Localizable.xcstrings').write_text(json.dumps({'sourceLanguage': 'en', 'strings': dict(sorted(entries.items())), 'version': '1.0'}, ensure_ascii=False, indent=2) + '\n', encoding='utf-8', newline='\n')
print(f'Generated {len(entries)} strings in {len(next(iter(entries.values()))["localizations"])} locales.')
