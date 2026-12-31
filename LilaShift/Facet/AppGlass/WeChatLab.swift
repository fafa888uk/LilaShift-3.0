// SPDX-License-Identifier: GPL-3.0-only
//
//  WeChatLab.swift
//  WeChat Lab (微信实验室): grouped WeChat experiment switches.
//  Feature ids, experiment keys, values, categories and the
//  Simplified-Chinese/English copy below are transcribed from
//  WCLab (huami1314, GPL-3.0) Sources/Resources/WCLabFeatures.json
//  at f4ca825; every upstream Swift file carries an SPDX
//  GPL-3.0-only header (verified 2026-12-20). No upstream code
//  is copied: writes go through LilaShift's own WeChatExptEngine
//  and token channel, with per-feature backup/restore.
//
//  The manifest is built in on purpose. Upstream fetches a
//  remote JSON with no signature; LilaShift does not fetch an
//  unsigned remote manifest that names experiment keys to
//  write into another app. A remote manifest may only be added
//  behind signature verification with this built-in list as the
//  offline fallback.

import Foundation

struct WeChatLabKey: Equatable, Sendable {
    let key: String
    let value: String
}

struct WeChatLabFeature: Identifiable, Equatable, Sendable {
    let id: String
    let categoryID: String
    let titleZH: String
    let titleEN: String
    let descZH: String
    let descEN: String
    let keys: [WeChatLabKey]

    var title: String { LilaCopy.localized(titleZH, titleEN) }
    var summary: String { LilaCopy.localized(descZH, descEN) }
}

struct WeChatLabCategory: Identifiable, Equatable, Sendable {
    let id: String
    let titleZH: String
    let titleEN: String
    let symbol: String
    var title: String { LilaCopy.localized(titleZH, titleEN) }
}

enum WeChatLabCatalog {
    /// Built-in manifest revision (upstream JSON timestamp).
    static let manifestTimestamp = 1797263003
    static let categories: [WeChatLabCategory] = [
        WeChatLabCategory(id: "visual", titleZH: "界面与视觉", titleEN: "Interface", symbol: "sparkles"),
        WeChatLabCategory(id: "chat", titleZH: "聊天体验", titleEN: "Chats", symbol: "bubble.left.and.bubble.right"),
        WeChatLabCategory(id: "moments", titleZH: "朋友圈", titleEN: "Moments", symbol: "camera.aperture"),
        WeChatLabCategory(id: "utility", titleZH: "实用功能", titleEN: "Tools", symbol: "wrench.and.screwdriver"),
        WeChatLabCategory(id: "experimental", titleZH: "实验性", titleEN: "Experimental", symbol: "testtube.2"),
    ]
    static let features: [WeChatLabFeature] = [
        WeChatLabFeature(id: "clicfg_ios26_redesign_enabled", categoryID: "visual",
                         titleZH: "液态玻璃界面", titleEN: "Liquid Glass Interface",
                         descZH: "在非 iPhone Duo 机型上启用微信 8.0.81 液态玻璃界面设计。", descEN: "Turns on WeChat 8.0.81's Liquid Glass design on iPhones other than iPhone Duo.",
                         keys: [WeChatLabKey(key: "clicfg_ios26_redesign_enabled", value: "1")]),
        // Duo search style (checklist item 1b reconciliation,
        // 2026-12-26): upstream WeChat tooling treats this as a
        // second, separately numbered switch next to the Liquid
        // Glass redesign key — its own feature id, its own
        // backup/restore, never bundled into the glass feature.
        // It was missing from both this catalog and the glass
        // page's key set; added here only, no duplicate.
        WeChatLabFeature(id: "clicfg_ios_websearch_duo_new_style", categoryID: "visual",
                         titleZH: "Duo 搜索新样式", titleEN: "Duo Search Style",
                         descZH: "微信搜索换用 Duo 新样式界面。与液态玻璃界面是两个独立开关，分别开关、分别还原。", descEN: "WeChat Search uses the new Duo-style interface. This is a separate switch from Liquid Glass Interface, with its own on/off and restore.",
                         keys: [WeChatLabKey(key: "clicfg_ios_websearch_duo_new_style", value: "1")]),
        WeChatLabFeature(id: "clicfg_video_msg_new_interaction", categoryID: "visual",
                         titleZH: "全屏视频新交互", titleEN: "New Full-Screen Video Controls",
                         descZH: "全屏看视频换用新的底部控制条和进度条，可保存视频帧；开了液态玻璃界面要一起打开。", descEN: "Full-screen video gets the new bottom controls and progress bar, and you can save video frames. Turn this on together with Liquid Glass Interface.",
                         keys: [WeChatLabKey(key: "clicfg_video_msg_new_interaction", value: "1")]),
        WeChatLabFeature(id: "clicfg_main_frame_menu_search_entry", categoryID: "visual",
                         titleZH: "首页右上角搜索", titleEN: "Search Button on Chats",
                         descZH: "首页顶部搜索框滑出后，在右上角加号旁显示搜索入口（8.0.71+）。", descEN: "After the search bar scrolls away on Chats, a search button appears next to + at the top right (8.0.71+).",
                         keys: [WeChatLabKey(key: "clicfg_main_frame_menu_search_entry", value: "1")]),
        WeChatLabFeature(id: "clicfg_main_session_aggregation_enable", categoryID: "visual",
                         titleZH: "双击未读视图", titleEN: "Double-Tap for Unread",
                         descZH: "双击底部「微信」标签打开未读消息聚合视图。", descEN: "Double-tap the Chats tab to open a view of all unread messages.",
                         keys: [WeChatLabKey(key: "clicfg_main_session_aggregation_enable", value: "1")]),
        WeChatLabFeature(id: "clicfg_apns_content_new_setting_ui", categoryID: "visual",
                         titleZH: "通知显示头像", titleEN: "Profile Photos in Notifications",
                         descZH: "启用系统通知设置中的头像显示选项。", descEN: "Adds the option to show profile photos in notification settings.",
                         keys: [WeChatLabKey(key: "clicfg_apns_content_new_setting_ui", value: "1")]),
        WeChatLabFeature(id: "dark_bubble_style", categoryID: "visual",
                         titleZH: "深色气泡", titleEN: "Dark Bubbles",
                         descZH: "深色模式下聊天气泡换用新配色。", descEN: "Chat bubbles use new colors in Dark Mode.",
                         keys: [WeChatLabKey(key: "clicfg_dark_bubble_style", value: "1")]),
        WeChatLabFeature(id: "new_contacts_search", categoryID: "visual",
                         titleZH: "通讯录独立搜索", titleEN: "Contacts Search",
                         descZH: "换用新版通讯录：顶部入口合并，点搜索框进只搜联系人的独立搜索页，不再跳到全局搜索。", descEN: "Switches to the new Contacts: the top entries are merged, and the search bar opens a page that searches only contacts instead of global search.",
                         keys: [WeChatLabKey(key: "clicfg_use_new_contacts_vc", value: "1"), WeChatLabKey(key: "clicfg_use_contacts_search_page", value: "1")]),
        WeChatLabFeature(id: "clicfg_new_friend_time_display_open_switch", categoryID: "visual",
                         titleZH: "新的朋友显示时间", titleEN: "Times in New Friends",
                         descZH: "「新的朋友」列表每条申请下面显示时间。", descEN: "Shows the time under each request in New Friends.",
                         keys: [WeChatLabKey(key: "clicfg_new_friend_time_display_open_switch", value: "1")]),
        WeChatLabFeature(id: "clicfg_chat_album_pagesheet_mode", categoryID: "chat",
                         titleZH: "聊天窗半屏相册", titleEN: "Half-Sheet Photos in Chats",
                         descZH: "聊天窗口点击相册时，以半屏 Sheet 方式展开相册选择器。", descEN: "Tapping Photos in a chat opens the photo picker as a half-height sheet.",
                         keys: [WeChatLabKey(key: "clicfg_chat_album_pagesheet_mode", value: "1")]),
        WeChatLabFeature(id: "clicfg_voip_open_contact_profile", categoryID: "chat",
                         titleZH: "通话中进对方资料页", titleEN: "Open Profile During a Call",
                         descZH: "通话中点击对方头像可进入其资料页。", descEN: "During a call, tap the other person's avatar to open their profile.",
                         keys: [WeChatLabKey(key: "clicfg_voip_open_contact_profile", value: "1")]),
        WeChatLabFeature(id: "clicfg_voip_mp_horizontal_split_ios", categoryID: "chat",
                         titleZH: "多人视频通话水平分屏", titleEN: "Horizontal Split in Group Video Calls",
                         descZH: "多人视频通话时画面以水平分屏方式排列。", descEN: "In a group video call, participants are arranged in a horizontal split layout.",
                         keys: [WeChatLabKey(key: "clicfg_voip_mp_horizontal_split_ios", value: "1")]),
        WeChatLabFeature(id: "clicfg_voip_float_card_layout_wrap_ios", categoryID: "chat",
                         titleZH: "来电悬浮卡长昵称换行", titleEN: "Wrap Long Names on Call Banner",
                         descZH: "来电顶部悬浮卡片在昵称过长时自动换行显示。", descEN: "The incoming-call banner at the top wraps long nicknames onto multiple lines.",
                         keys: [WeChatLabKey(key: "clicfg_voip_float_card_layout_wrap_ios", value: "1")]),
        WeChatLabFeature(id: "clicfg_voip_non_duo_layout_menu_ios", categoryID: "chat",
                         titleZH: "视频通话我的画面调节", titleEN: "Adjust Your Own Video in Calls",
                         descZH: "视频通话时可通过菜单调节自己画面的位置与布局。", descEN: "During a video call, use a menu to adjust the position and layout of your own picture.",
                         keys: [WeChatLabKey(key: "clicfg_voip_non_duo_layout_menu_ios", value: "1")]),
        WeChatLabFeature(id: "fav_multi_select_send", categoryID: "chat",
                         titleZH: "收藏多选发送", titleEN: "Multi-Select Favorites to Send",
                         descZH: "进入收藏后可多选条目，批量转发发送给好友或群。", descEN: "In Favorites, select several items and forward them to friends or groups at once.",
                         keys: [WeChatLabKey(key: "clicfg_fav_new_multselect", value: "1"), WeChatLabKey(key: "clicfg_fav_chat_multi_select_enable", value: "1")]),
        WeChatLabFeature(id: "clicfg_voice_trans_emoji_recommend", categoryID: "chat",
                         titleZH: "语音转文字联动推荐表情", titleEN: "Sticker Suggestions in Voice-to-Text",
                         descZH: "语音转文字输入时联动推荐表情。", descEN: "Suggests stickers while using voice-to-text input.",
                         keys: [WeChatLabKey(key: "clicfg_voice_trans_emoji_recommend", value: "1")]),
        WeChatLabFeature(id: "clicfg_voice_trans_at_user", categoryID: "chat",
                         titleZH: "语音转文字支持 @人", titleEN: "Mentions in Voice-to-Text",
                         descZH: "语音转文字输入支持 @ 成员。", descEN: "Voice-to-text input supports @mentioning people.",
                         keys: [WeChatLabKey(key: "clicfg_voice_trans_at_user", value: "1")]),
        WeChatLabFeature(id: "clicfg_image_edit_add_to_emoticon", categoryID: "chat",
                         titleZH: "图片编辑后加为表情", titleEN: "Add Edited Image to Stickers",
                         descZH: "图片编辑完成后可直接添加到表情。", descEN: "After editing an image, add it directly to your stickers.",
                         keys: [WeChatLabKey(key: "clicfg_image_edit_add_to_emoticon", value: "1")]),
        WeChatLabFeature(id: "clicfg_multimsg_copy_open_type", categoryID: "chat",
                         titleZH: "新版多选复制", titleEN: "New Multi-Select Copy",
                         descZH: "启用微信新版消息多选复制（8.0.71+，复制后使用微信自带粘贴发送）。", descEN: "Turns on WeChat's new copy for multiple selected messages (8.0.71+). Use WeChat's own paste to send them.",
                         keys: [WeChatLabKey(key: "clicfg_multimsg_copy_open_type", value: "1")]),
        WeChatLabFeature(id: "clicfg_msg_media_group_enabled", categoryID: "chat",
                         titleZH: "图片堆叠合并", titleEN: "Stacked Photos",
                         descZH: "连续发送的多张图片折叠为堆叠卡片展示。", descEN: "Several photos sent in a row are shown as one stacked card.",
                         keys: [WeChatLabKey(key: "clicfg_msg_media_group_enabled", value: "2")]),
        WeChatLabFeature(id: "moments_hdr_videos", categoryID: "moments",
                         titleZH: "朋友圈 HDR 视频", titleEN: "HDR Videos in Moments",
                         descZH: "朋友圈支持 HDR 视频播放与导出。", descEN: "Moments can play and export HDR videos.",
                         keys: [WeChatLabKey(key: "clicfg_moments_can_play_hdr_videos", value: "1"), WeChatLabKey(key: "clicfg_moments_can_export_hdr_videos", value: "1")]),
        WeChatLabFeature(id: "clicfg_moments_publish_progress_enable", categoryID: "moments",
                         titleZH: "朋友圈发布进度条", titleEN: "Posting Progress Bar in Moments",
                         descZH: "发布朋友圈时显示上传进度条。", descEN: "Shows an upload progress bar while posting to Moments.",
                         keys: [WeChatLabKey(key: "clicfg_moments_publish_progress_enable", value: "1")]),
        WeChatLabFeature(id: "moments_flutter_user_page", categoryID: "moments",
                         titleZH: "朋友圈个人页改版", titleEN: "New Moments Profile",
                         descZH: "新版 Flutter 个人页：年/月/日分栏与相册入口，「我 → 朋友圈」走新版入口。", descEN: "The new Flutter profile page with year/month/day sections and an album entry. Me → Moments opens the new page.",
                         keys: [WeChatLabKey(key: "clicfg_moments_flutter_user_page", value: "1"), WeChatLabKey(key: "clicfg_moments_jump_to_self_page", value: "1")]),
        WeChatLabFeature(id: "moments_like_easter_egg", categoryID: "moments",
                         titleZH: "朋友圈点赞彩蛋", titleEN: "Easter Eggs for Likes in Moments",
                         descZH: "浏览朋友圈、自己发的动态被点赞、个人相册页显示点赞彩蛋。", descEN: "Shows Easter eggs for likes while browsing Moments, when your own posts get likes, and on your album page.",
                         keys: [WeChatLabKey(key: "clicfg_moments_like_easter_egg_browse_enabled_2026", value: "1"), WeChatLabKey(key: "clicfg_moments_like_easter_egg_post_enabled_2026", value: "1"), WeChatLabKey(key: "clicfg_moments_like_easter_egg_album_enabled_2026", value: "1")]),
        WeChatLabFeature(id: "moments_like_easter_egg_confetti", categoryID: "moments",
                         titleZH: "点赞彩蛋撒花", titleEN: "Confetti for Like Easter Eggs",
                         descZH: "点赞彩蛋带撒花效果，不受活动时间限制。需同时开启「朋友圈点赞彩蛋」。", descEN: "Adds confetti to Easter eggs for likes, regardless of campaign dates. Turn on Easter Eggs for Likes in Moments as well.",
                         keys: [WeChatLabKey(key: "clicfg_moments_like_easter_egg_confetti_enabled_2026", value: "1"), WeChatLabKey(key: "clicfg_moments_like_easter_egg_confetti_ignore_active_time_2026", value: "1")]),
        WeChatLabFeature(id: "moments_post_without_action_sheet", categoryID: "moments",
                         titleZH: "发朋友圈直接进相册", titleEN: "Post to Moments from Photos",
                         descZH: "点朋友圈右上角相机不再弹出「拍摄 / 从相册选择」，直接进相册，拍摄按钮放在相册里。", descEN: "The camera button at the top right of Moments opens your photos directly instead of asking Camera / Choose from Photos. The camera button is inside the photo picker.",
                         keys: [WeChatLabKey(key: "clicfg_moments_post_without_action_sheet", value: "1")]),
        WeChatLabFeature(id: "clicfg_voip_ignore_ability_enhancement", categoryID: "utility",
                         titleZH: "1小时内隐藏来电", titleEN: "Hide Calls for 1 Hour",
                         descZH: "来电铃声页新增「1 小时内隐藏他的来电」选项（8.0.72+）。", descEN: "Adds “Hide his calls for 1 hour” to the incoming call screen (8.0.72+).",
                         keys: [WeChatLabKey(key: "clicfg_voip_ignore_ability_enhancement", value: "1")]),
        WeChatLabFeature(id: "clicfg_fav_turn_to_note_in_longclick_ios_enable", categoryID: "utility",
                         titleZH: "收藏长按转笔记", titleEN: "Long-Press Favorite to Note",
                         descZH: "长按收藏条目可直接转为笔记。", descEN: "Long-press a favorite item to turn it into a note.",
                         keys: [WeChatLabKey(key: "clicfg_fav_turn_to_note_in_longclick_ios_enable", value: "1")]),
        WeChatLabFeature(id: "clicfg_fav_live_photo_ios", categoryID: "utility",
                         titleZH: "收藏支持实况图", titleEN: "Live Photos in Favorites",
                         descZH: "收藏支持保存与查看实况照片（8.0.81+）。", descEN: "Favorites can save and view Live Photos (8.0.81+).",
                         keys: [WeChatLabKey(key: "clicfg_fav_live_photo_ios", value: "1")]),
        WeChatLabFeature(id: "clicfg_contact_remark_voice_input_open_switch", categoryID: "utility",
                         titleZH: "备注页语音输入", titleEN: "Voice Input on Remark Page",
                         descZH: "联系人备注页支持语音输入（8.0.79+）。", descEN: "The contact remark page supports voice input (8.0.79+).",
                         keys: [WeChatLabKey(key: "clicfg_contact_remark_voice_input_open_switch", value: "1")]),
        WeChatLabFeature(id: "clicfg_ting_single_audio_auto_play", categoryID: "utility",
                         titleZH: "连续朗读", titleEN: "Continuous Read Aloud",
                         descZH: "启用旧版「从当前听」连续朗读能力。", descEN: "Brings back the old Continue Playing option for reading messages aloud one after another.",
                         keys: [WeChatLabKey(key: "clicfg_ting_single_audio_auto_play", value: "1")]),
        WeChatLabFeature(id: "clicfg_quick_edit_contact_remark_switch", categoryID: "utility",
                         titleZH: "个人主页快速备注", titleEN: "Quick Remarks on Profiles",
                         descZH: "联系人个人主页右上角新增快速编辑备注入口。", descEN: "Adds a button at the top right of a contact's profile to edit the remark quickly.",
                         keys: [WeChatLabKey(key: "clicfg_quick_edit_contact_remark_switch", value: "1")]),
        WeChatLabFeature(id: "clicfg_inviter_user_all_member_can_see", categoryID: "utility",
                         titleZH: "群成员进群方式可见", titleEN: "See How Members Joined",
                         descZH: "非群主与管理员也可在群成员资料中查看邀请人或扫码进群方式。", descEN: "Members who aren't the owner or an admin can also see on a member's profile who invited them or whether they joined by QR code.",
                         keys: [WeChatLabKey(key: "clicfg_inviter_user_all_member_can_see", value: "1")]),
        WeChatLabFeature(id: "clicfg_login_passkey_entry_ios", categoryID: "experimental",
                         titleZH: "通行密钥", titleEN: "Passkey",
                         descZH: "国区账号也能在「账号与安全」里创建通行密钥。", descEN: "Accounts registered in mainland China can also create a passkey in Account Security.",
                         keys: [WeChatLabKey(key: "clicfg_login_passkey_entry_ios", value: "1")]),
    ]

    static func feature(id: String) -> WeChatLabFeature? {
        features.first { $0.id == id }
    }

    static func features(in categoryID: String) -> [WeChatLabFeature] {
        features.filter { $0.categoryID == categoryID }
    }

    /// Structural validation used by tests and config import:
    /// unique ids, known categories, non-empty well-formed keys.
    static func validate(_ features: [WeChatLabFeature]) -> [String] {
        var problems: [String] = []
        var seen = Set<String>()
        let categoryIDs = Set(categories.map(\.id))
        for feature in features {
            if !seen.insert(feature.id).inserted {
                problems.append("duplicate feature id \(feature.id)")
            }
            if !categoryIDs.contains(feature.categoryID) {
                problems.append("unknown category \(feature.categoryID) for \(feature.id)")
            }
            if feature.keys.isEmpty {
                problems.append("feature \(feature.id) has no keys")
            }
            for entry in feature.keys {
                if entry.key.isEmpty || entry.value.isEmpty
                    || entry.key.contains(where: { $0.isWhitespace }) {
                    problems.append("malformed key in \(feature.id)")
                }
            }
        }
        return problems
    }
}

/// Exportable/importable switch configuration (feature id -> on).
/// Only ids present in the built-in catalog are accepted on
/// import; unknown ids are reported, never written blindly.
struct WeChatLabConfig: Codable, Equatable, Sendable {
    var version: Int = 1
    var enabledFeatureIDs: [String]

    func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    func encodedBase64() throws -> String {
        try encodedJSON().base64EncodedString()
    }

    /// Accepts raw JSON or Base64-encoded JSON (upstream formats).
    static func decode(_ text: String) throws -> WeChatLabConfig {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let data: Data
        if trimmed.hasPrefix("{") {
            data = Data(trimmed.utf8)
        } else if let decoded = Data(base64Encoded: trimmed) {
            data = decoded
        } else {
            throw WeChatLabError.message(LilaCopy.localized(
                "配置内容无法识别：需要 JSON 或 Base64 文本。",
                "Unrecognized config: expected JSON or Base64 text."))
        }
        let config = try JSONDecoder().decode(WeChatLabConfig.self, from: data)
        guard config.version == 1 else {
            throw WeChatLabError.message(LilaCopy.localized(
                "不支持的配置版本 \(config.version)。",
                "Unsupported config version \(config.version)."))
        }
        return config
    }

    /// Splits imported ids into catalog-known and unknown.
    func partitioned() -> (known: [WeChatLabFeature], unknownIDs: [String]) {
        var known: [WeChatLabFeature] = []
        var unknown: [String] = []
        for id in enabledFeatureIDs {
            if let feature = WeChatLabCatalog.feature(id: id) {
                if !known.contains(feature) { known.append(feature) }
            } else {
                unknown.append(id)
            }
        }
        return (known, unknown)
    }
}

enum WeChatLabError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}
