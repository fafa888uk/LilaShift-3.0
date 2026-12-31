// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Hand-reviewed Simplified Chinese names for the most-used MobileGestalt
/// keys (W4).
///
/// Every entry below was written and checked by hand against the key's
/// English meaning (the curated `MGKeysTable` row or the Apple Wiki
/// description). Nothing here is machine translation copied in
/// unchecked, and nothing is guessed: keys without a reviewed entry
/// simply have no Chinese name, and the UI must show
/// `missingChineseNameLabel` ("暂无中文名") for them instead of
/// inventing a translation.
///
/// Coverage: all 82 curated keys (`MGKeysTable.all`) plus 45 widely
/// used Apple Wiki keys (device identity, radios, cameras, display),
/// 127 keys in total. The remaining ~820 Apple Wiki keys keep their
/// English plain name until a reviewer translates them.
///
/// Keys are the obfuscated 22-character keys, except
/// `UIParallaxCapability`, which is a plaintext key.
enum MGKeyChineseNames {
    /// The missing-Chinese-name status, in Chinese: this feature's
    /// subject is Chinese names, so the status value itself is the
    /// stable Chinese source string (search must never treat it as
    /// a name — see `MGKeysTable.matching`). UI surfaces that want
    /// the label in the interface language use
    /// `displayMissingChineseNameLabel`.
    static let missingChineseNameLabel = "暂无中文名"

    /// `missingChineseNameLabel` localized for display.
    static var displayMissingChineseNameLabel: String {
        LilaCopy.localized("暂无中文名", "No Chinese name yet")
    }

    /// Number of keys with a reviewed Chinese name.
    static var translatedKeyCount: Int { names.count }

    /// Obfuscated key -> reviewed Chinese name.
    static let names: [String: String] = [
        // MARK: - Curated keys (MGKeysTable.all)
        "cT44WE1EohiwRzhsZ8xEsw": "操作按钮",
        "TusANsf9Lfe3P/9fIXXSrQ": "随时唤醒 Siri",
        "2OOJf1VhaM7NxfRok3HbWQ": "常亮显示",
        "j8/Omm6s1lsmTDFsXjsBfA": "常亮时间显示",
        "aoJSd/MXk7M40NgXTM6x+g": "常亮显示翻页小组件",
        "qqrspu7CpuPdZwSDxNY+Fg": "常亮翻页条目数上限",
        "ykpu7qyhqFweVMKtxNylWA": "常亮显示鲜艳度",
        "A62OafQ85EJAiiqKn4agtg": "Apple 智能",
        "EqrsVvjcYDdxHBiQmGhAWw": "Apple 内部功能",
        "yhHcB0iH0d1XzPO/CFd3ow": "Apple Pencil",
        "rb2tKZxlj0Gm2tBmUQSLqQ": "音频智能",
        "aVL5GE3tx0LSCI/ErfrJGA": "音频混合",
        "Rq0MF/w+gXM66Ii4fkWOzg": "电池型号信息（旧硬件）",
        "QHxt+hGLaBPbQJbXiUJX3w": "开机铃声",
        "e0HV2blYUDBk/MsMEQACNA": "呼吸紊乱测量",
        "CwvKxM2cEogD3p+HYgaW0Q": "相机控制",
        "oOV1jhJbdV3AddkcCg0AEA": "相机控制",
        "XriAxQ+JY1z5nt5f3ftXVw": "相机触感反馈",
        "PR+xeEtTAiUN0R25+EYGfw": "CarPlay 2",
        "37NVydb//GP/GrhuTN+exg": "充电上限",
        "HCzWusHQwZDea6nNhaKndw": "碰撞检测 SOS",
        "dI30ovtFUIeLioNQKDMbGQ": "并发高性能低功耗麦克风",
        "5pYKlGnYYBzGvAlIU8RjEQ": "芯片",
        "UIParallaxCapability": "关闭壁纸视差",
        "CoWnN4xo783YGn4wLrUatA": "DisplayPort 输出",
        "nfR1IphTGCaoFNu3NrCtWQ": "动态满电（旧硬件）",
        "YlEtTtHlNesRBMal1CqRaA": "灵动岛",
        "iyfxmLogGVIaH7aEgqwcIA": "国行机型标志",
        "YgYIIViDt1kgzyIsIV61vA": "手写合成",
        "V9pLLbPQhyb75bbdTioZVw": "硬件段位感",
        "oYicEKzVTz4/CxxE05pEgQ": "硬件主板型号",
        "JkZlE8z9YwHjE1hnbMhcgA": "HDR 延迟处理",
        "a1r7npIrhXsZ7SmKRKC1eA": "HDR 照片显示",
        "SMgTCc2v9AU2ziIHRX8qww": "助听器音频均衡",
        "RyXm3yMC4ejlFvwlEI509w": "助听器低功耗音频",
        "u3c0R+31Df4SUTHrICQkTg": "助听器功耗降低",
        "7brdL5xrEUWnlF9C0kdg5A": "高亮常亮显示",
        "4fh9efw4o1yaFqkXNCXoeA": "高血压通知",
        "m4xs4mhvxnAopYrApoLDMw": "指令跟随模型剪枝",
        "LBJfwOEzExRxzlAnSuI7eg": "内部构建",
        "Oji6HRoPi7rH7HPdWVakuw": "内部设置包",
        "aadL+4GFBDe6DdsUD2HGGw": "商店演示模式",
        "9MZ5AdH43csAUajl/dU+IQ": "iPad 应用兼容",
        "bGUN8lS6sYzy3xhePubp8A": "静音时保留快门声",
        "Bim3FC83Te8QX1kfSpqYKQ": "静音时保留快门声（旧设备）",
        "oPeik/9e8lQWMszEjbPzng": "启动图",
        "yK+xavymRGZ3xWc1tb8XDg": "旧版地区信息",
        "SAGvsp6O6kAQ4fEfDJpC4Q": "Liquid Glass 低功耗渲染",
        "97JDvERpVwO+GHtthIh7hA": "型号",
        "4snMZS8LJkSctKypt2m+xA": "非国行机型标志",
        "O/7gbXWA5X2IRPVtDRU+bw": "设备端 Siri",
        "K/R1GfGfCkXvEhaPS2Vrng": "设备端 Siri",
        "1eBwtCIwbIDdC80wiyzfow": "P3 色域视频录制",
        "M1n2sAqf33NAOgZRGxQYBA": "个人翻译",
        "XNCjqOupLM/S8fNyxRNQTA": "照片消除",
        "m9ORTKMgu9A+zF+A61Zz5A": "照片本地光效",
        "h9jDsbgj7xIVeIQ8S3/X3Q": "机型标识",
        "6IejgN+1Fmu5/QrZFOIeNw": "脉宽调制（PWM）",
        "h63QSdBCiT/z0WU6rdQv6Q": "销售地区代码",
        "zHeENZu+wbg7PUprwNwBWg": "地区信息",
        "P4ZJVy/zYuLy4ejRKP+0DA": "地区相机快门放宽",
        "gQDt76Te0SPw7N8oTLrBFw": "响应式快门",
        "XYlJKKkj2hztRP1NWWnhlw": "安全研究设备",
        "a3n5T9sFtlyQ74NEp9ESxg": "Siri AI 模式",
        "waGD2UTpntjbDXD1r3oALQ": "Siri 中枢",
        "X6NGcYcvHmbqlR8hLXASJA": "空间音频录制",
        "/EVOCjM/Nmb2roP5ebtEFA": "空间 FaceTime 音频",
        "SjQQ07G8UacM7E69G7dPbg": "空间超取",
        "qeaj75wk3HF4DwQ8qbIi7g": "多任务小窗",
        "mG0AnH/Vy1veoqoLRAIgTA": "悬浮实时应用",
        "UCG5MkVahJxG1YULbbd5Bg": "覆盖层应用",
        "ZYqko/XM5zD3XBfN5RmaXA": "固定应用",
        "nVh/gwNpy7Jv1NOk00CMrw": "画中画镜像",
        "uKc7FPnEO++lVhHWHFlGbQ": "iPad 机型标识",
        "YlK+0xmxNWhNn/+r8SM8kA": "立体声录制",
        "yZf3GTRMGTuwSV/lD7Cagw": "轻点唤醒",
        "8gVfz9/8R1OtWBBtI0o/+Q": "日光时长",
        "Lcu6Zck+C/+AMO8qULacDw": "色调映射",
        "2OK50OGmkXM1ospsh766WQ": "120Hz 触控采样",
        "lyJZrSDc8J8eQ5Zb7A1Rvw": "触控式相机控制",
        "E4vGMChwcVRKD8hMVxnRvg": "美国血氧",
        "hiHut/WR+B9Lx/vd0WyeNg": "无线局域网鉴别（WAPI）",
        "fu+4kyf8VcMBtgbMyJlLtg": "运动超强模式",
        // MARK: - Widely used Apple Wiki keys
        "+3Uf0Pm5F8Xy7Onyvko0vA": "设备类别",
        "0uthiXrHZ212KvcJizKHEw": "主板编号",
        "566JrJVMlDfnslGpwUzNlQ": "芯片编号",
        "VasUgeSzVyHdB27g2XpN0g": "序列号",
        "re6Zb+zwFKJNlkQTUeT+/w": "设备唯一标识（UDID）",
        "rkqlwPcRHwixY4gapPjanw": "设备名称",
        "ivIu8YTDnBSrYv/SN4G8Ag": "产品名称",
        "mZfUC7qo4pURNhyMHZ62RQ": "系统构建版本",
        "qNNddlUK+B/YlooNoymwgA": "系统版本",
        "LeSRsiLoJCMhjn6nd6GWbQ": "固件版本",
        "k5lVWbXuiZHLA17KGiVUAA": "蓝牙地址",
        "gI6iODv8MZuiP0IA+efJCw": "Wi-Fi 地址",
        "eZS2J+wspyGxqNYZeZ/sbA": "Wi-Fi 地址（二进制）",
        "l/n0Z7pMB8k0GyTKz3v3Tw": "飞行模式",
        "IBqcPacFMPIX8HMWob444A": "隔空投送",
        "67A3BpQkCRe1ihx0Me4lgg": "ARKit",
        "39ZkJVEsL4pmCXbg+89QmQ": "加速度计",
        "lo3szoQ4sLy7o3+ZD0GcAQ": "环境光传感器",
        "AJFQheZDyUbvI6RmBMT9Cg": "基带",
        "7DfjbzhvH/GDkhio1dv8fA": "安全隔区",
        "+N9mZUAHooNvMiQnjeTJ8g": "神经网络引擎",
        "PpmzzBVLpZVubmP0tCIymg": "无线充电",
        "/6FWCRjN1yRdUABG9vF8ow": "Wi-Fi 通话",
        "8Shl+AdVKo09f1Sldkb0kA": "触控 ID",
        "8olRm6C1xqr7AJGpLRnpSw": "面容 ID",
        "byGRtH44VNik9CzN/QKLCw": "NFC",
        "g7YQ1Djxh4YiKlEeaoGhzg": "主屏宽度",
        "OjzOua0LkOegX7pQdgMksw": "主屏高度",
        "mumHZHMLEfAuTkkd28fHlQ": "设备颜色",
        "JhEU414EIaDvAz8ki5DSqw": "机身颜色",
        "f2DlVMUVcV+MeWs/g2ku+g": "当前电池容量",
        "SBe5o/DMF5Z94MS+ZzmBCA": "NFC 支持",
        "mtHZd1H8XJ2DMVtNVUSkag": "Wi-Fi",
        "P6z8eNrRPcv0AcKPML0iow": "Wi-Fi",
        "XSLlJd/8sMyXO0qtvvUTBQ": "蓝牙",
        "2IDxmg5KyAMBBi/b0rojgQ": "蜂窝网络最高制式",
        "6iI7/9cVUGIjdrSvIXEt4A": "后置摄像头",
        "Mk4ZslaChmO+6s3h7L1w6Q": "1080p 视频",
        "yMmSdMRKEHRTCQ72ltCH1w": "隔空播放镜像",
        "4ec+Q3FdQ1N0HeNpOPsmfA": "雷电接口",
        "0AJUv/uYPsRiZNGpWJ7zfg": "Siri 朗读信息",
        "e4ZSDal1Fg7QfCA7rlNmSQ": "实时活动",
        "BWoQXWXYITrPRpFyc9xTLw": "USB-C 接口",
        "4fT83+9coO3VAUnlxuOOcw": "教育多用户",
        "5lAK1Xp+ezh1Qu+4jnHAOg": "紧急 SOS",
    ]

    /// Obfuscated key -> reviewed Chinese description (one short clause,
    /// translated from the key's English meaning, same keys as `names`).
    static let descriptions: [String: String] = [
        // MARK: - Curated keys (MGKeysTable.all)
        "cT44WE1EohiwRzhsZ8xEsw": "显示操作按钮设置页。",
        "TusANsf9Lfe3P/9fIXXSrQ": "支持始终聆听“嘿 Siri”。",
        "2OOJf1VhaM7NxfRok3HbWQ": "熄屏时锁屏保持可见。",
        "j8/Omm6s1lsmTDFsXjsBfA": "支持常亮时间显示。",
        "aoJSd/MXk7M40NgXTM6x+g": "在锁屏上启用常亮翻页小组件。",
        "qqrspu7CpuPdZwSDxNY+Fg": "设置允许的常亮翻页条目数。",
        "ykpu7qyhqFweVMKtxNylWA": "调节常亮显示的渲染效果。",
        "A62OafQ85EJAiiqKn4agtg": "启用 Apple 智能生成式模型。",
        "EqrsVvjcYDdxHBiQmGhAWw": "显示内部菜单。",
        "yhHcB0iH0d1XzPO/CFd3ow": "显示 Apple Pencil 设置。",
        "rb2tKZxlj0Gm2tBmUQSLqQ": "宣传 iOS 27 音频智能能力。",
        "aVL5GE3tx0LSCI/ErfrJGA": "为支持的媒体启用音频混合能力。",
        "Rq0MF/w+gXM66Ii4fkWOzg": "旧硬件是否显示电池型号信息。",
        "QHxt+hGLaBPbQJbXiUJX3w": "开机时播放提示音。",
        "e0HV2blYUDBk/MsMEQACNA": "是否支持呼吸紊乱测量。",
        "CwvKxM2cEogD3p+HYgaW0Q": "显示相机控制设置。",
        "oOV1jhJbdV3AddkcCg0AEA": "显示相机控制设置。",
        "XriAxQ+JY1z5nt5f3ftXVw": "是否支持相机触感反馈。",
        "PR+xeEtTAiUN0R25+EYGfw": "是否支持 CarPlay 2。",
        "37NVydb//GP/GrhuTN+exg": "显示充电上限设置。",
        "HCzWusHQwZDea6nNhaKndw": "在 SOS 设置中显示碰撞检测。",
        "dI30ovtFUIeLioNQKDMbGQ": "是否支持并发高性能低功耗麦克风。",
        "5pYKlGnYYBzGvAlIU8RjEQ": "芯片标识，如 A 系列芯片平台。",
        "UIParallaxCapability": "让壁纸不再随设备晃动而移动。",
        "CoWnN4xo783YGn4wLrUatA": "宣传 DisplayPort 输出支持。",
        "nfR1IphTGCaoFNu3NrCtWQ": "旧硬件是否支持动态满电。",
        "YlEtTtHlNesRBMal1CqRaA": "启用灵动岛能力。",
        "iyfxmLogGVIaH7aEgqwcIA": "表示该设备为中国大陆市场机型。",
        "YgYIIViDt1kgzyIsIV61vA": "宣传手写合成模型能力。",
        "V9pLLbPQhyb75bbdTioZVw": "是否支持硬件段位感。",
        "oYicEKzVTz4/CxxE05pEgQ": "硬件主板标识。",
        "JkZlE8z9YwHjE1hnbMhcgA": "是否支持 HDR 延迟处理。",
        "a1r7npIrhXsZ7SmKRKC1eA": "为照片启用真正的 HDR 渲染。",
        "SMgTCc2v9AU2ziIHRX8qww": "是否支持助听器音频均衡。",
        "RyXm3yMC4ejlFvwlEI509w": "是否支持助听器低功耗音频。",
        "u3c0R+31Df4SUTHrICQkTg": "是否支持助听器功耗降低。",
        "7brdL5xrEUWnlF9C0kdg5A": "常亮显示可达到更高亮度。",
        "4fh9efw4o1yaFqkXNCXoeA": "在健康 App 中启用高血压趋势评估与通知。",
        "m4xs4mhvxnAopYrApoLDMw": "是否支持指令跟随剪枝模型。",
        "LBJfwOEzExRxzlAnSuI7eg": "将设备标记为内部构建。",
        "Oji6HRoPi7rH7HPdWVakuw": "显示 Apple 内部设置包。",
        "aadL+4GFBDe6DdsUD2HGGw": "将设备标记为商店演示模式。",
        "9MZ5AdH43csAUajl/dU+IQ": "允许 iPhone 使用 iPad 应用兼容类型。",
        "bGUN8lS6sYzy3xhePubp8A": "静音时保留快门声。",
        "Bim3FC83Te8QX1kfSpqYKQ": "旧设备上静音时保留快门声。",
        "oPeik/9e8lQWMszEjbPzng": "启动图（开屏画面）键。",
        "yK+xavymRGZ3xWc1tb8XDg": "旧版地区信息记录。",
        "SAGvsp6O6kAQ4fEfDJpC4Q": "使用低功耗 Liquid Glass 渲染。",
        "97JDvERpVwO+GHtthIh7hA": "设备型号，如 A 开头的硬件型号。",
        "4snMZS8LJkSctKypt2m+xA": "表示该设备不是中国大陆市场机型。",
        "O/7gbXWA5X2IRPVtDRU+bw": "是否支持设备端 Siri。",
        "K/R1GfGfCkXvEhaPS2Vrng": "在设备端处理 Siri。",
        "1eBwtCIwbIDdC80wiyzfow": "视频能否以 P3 色域录制。",
        "M1n2sAqf33NAOgZRGxQYBA": "宣传个人翻译能力。",
        "XNCjqOupLM/S8fNyxRNQTA": "宣传照片消除（Clean Up）能力。",
        "m9ORTKMgu9A+zF+A61Zz5A": "照片是否支持本地光效。",
        "h9jDsbgj7xIVeIQ8S3/X3Q": "设备机型标识，如 iPhone18,4。",
        "6IejgN+1Fmu5/QrZFOIeNw": "宣传 PWM 屏幕支持。",
        "h63QSdBCiT/z0WU6rdQv6Q": "设备销售地区代码，如 LL。",
        "zHeENZu+wbg7PUprwNwBWg": "地区信息记录。",
        "P4ZJVy/zYuLy4ejRKP+0DA": "是否支持地区相机快门放宽。",
        "gQDt76Te0SPw7N8oTLrBFw": "降低快门时滞，实现即时拍摄。",
        "XYlJKKkj2hztRP1NWWnhlw": "更改安全研究设备能力标志。",
        "a3n5T9sFtlyQ74NEp9ESxg": "将 SiriMode 设为 2，开启 Siri AI 模式。",
        "waGD2UTpntjbDXD1r3oALQ": "是否支持 Siri 中枢。",
        "X6NGcYcvHmbqlR8hLXASJA": "在语音备忘录中启用空间音频录制。",
        "/EVOCjM/Nmb2roP5ebtEFA": "为 FaceTime 启用空间音频播放。",
        "SjQQ07G8UacM7E69G7dPbg": "是否支持空间超取。",
        "qeaj75wk3HF4DwQ8qbIi7g": "显示多任务小窗支持。",
        "mG0AnH/Vy1veoqoLRAIgTA": "是否支持 Medusa 悬浮实时应用。",
        "UCG5MkVahJxG1YULbbd5Bg": "是否支持 Medusa 覆盖层应用。",
        "ZYqko/XM5zD3XBfN5RmaXA": "是否支持 Medusa 固定应用。",
        "nVh/gwNpy7Jv1NOk00CMrw": "是否支持 Medusa 画中画镜像。",
        "uKc7FPnEO++lVhHWHFlGbQ": "设备类别是否为 iPad。",
        "YlK+0xmxNWhNn/+r8SM8kA": "多个麦克风可立体声录音。",
        "yZf3GTRMGTuwSV/lD7Cagw": "轻点屏幕唤醒设备。",
        "8gVfz9/8R1OtWBBtI0o/+Q": "是否支持日光时长统计。",
        "Lcu6Zck+C/+AMO8qULacDw": "是否支持色调映射。",
        "2OK50OGmkXM1ospsh766WQ": "设备以 120Hz 检测触控。",
        "lyJZrSDc8J8eQ5Zb7A1Rvw": "是否支持触控式相机控制。",
        "E4vGMChwcVRKD8hMVxnRvg": "是否支持美国合规血氧功能。",
        "hiHut/WR+B9Lx/vd0WyeNg": "是否支持 WAPI 无线局域网鉴别。",
        "fu+4kyf8VcMBtgbMyJlLtg": "是否支持运动超强模式。",
        // MARK: - Widely used Apple Wiki keys
        "+3Uf0Pm5F8Xy7Onyvko0vA": "该设备的设备类别。",
        "0uthiXrHZ212KvcJizKHEw": "设备的主板编号。",
        "566JrJVMlDfnslGpwUzNlQ": "芯片的 CPID 编号。",
        "VasUgeSzVyHdB27g2XpN0g": "硬件序列号，与“设置-通用-关于本机”一致。",
        "re6Zb+zwFKJNlkQTUeT+/w": "设备唯一标识 UDID。",
        "rkqlwPcRHwixY4gapPjanw": "设备名称。",
        "ivIu8YTDnBSrYv/SN4G8Ag": "系统版本文件中的产品名称。",
        "mZfUC7qo4pURNhyMHZ62RQ": "已安装系统的构建版本。",
        "qNNddlUK+B/YlooNoymwgA": "已安装系统的版本号。",
        "LeSRsiLoJCMhjn6nd6GWbQ": "启动该设备的 iBoot 版本。",
        "k5lVWbXuiZHLA17KGiVUAA": "蓝牙模块的 MAC 地址。",
        "gI6iODv8MZuiP0IA+efJCw": "内置 Wi-Fi 的 MAC 地址。",
        "eZS2J+wspyGxqNYZeZ/sbA": "内置 Wi-Fi 的 MAC 地址（二进制）。",
        "l/n0Z7pMB8k0GyTKz3v3Tw": "设备当前是否处于飞行模式。",
        "IBqcPacFMPIX8HMWob444A": "设备支持隔空投送。",
        "67A3BpQkCRe1ihx0Me4lgg": "设备可以使用 ARKit。",
        "39ZkJVEsL4pmCXbg+89QmQ": "设备有加速度计硬件。",
        "lo3szoQ4sLy7o3+ZD0GcAQ": "设备有环境光传感器。",
        "AJFQheZDyUbvI6RmBMT9Cg": "设备有基带（蜂窝射频）。",
        "7DfjbzhvH/GDkhio1dv8fA": "设备有安全隔区处理器。",
        "+N9mZUAHooNvMiQnjeTJ8g": "芯片含有神经网络引擎核心。",
        "PpmzzBVLpZVubmP0tCIymg": "设备可以无线充电。",
        "/6FWCRjN1yRdUABG9vF8ow": "主卡支持 Wi-Fi 通话。",
        "8Shl+AdVKo09f1Sldkb0kA": "设备有触控 ID。",
        "8olRm6C1xqr7AJGpLRnpSw": "设备有面容 ID 硬件。",
        "byGRtH44VNik9CzN/QKLCw": "设备有 NFC 射频硬件。",
        "g7YQ1Djxh4YiKlEeaoGhzg": "设备内置显示屏的宽度。",
        "OjzOua0LkOegX7pQdgMksw": "设备内置显示屏的高度。",
        "mumHZHMLEfAuTkkd28fHlQ": "设备整体颜色的枚举值。",
        "JhEU414EIaDvAz8ki5DSqw": "设备机身颜色的枚举值。",
        "f2DlVMUVcV+MeWs/g2ku+g": "电池容量，单位毫安时。",
        "SBe5o/DMF5Z94MS+ZzmBCA": "设备有 NFC 硬件。",
        "mtHZd1H8XJ2DMVtNVUSkag": "含有 Wi-Fi 射频。",
        "P6z8eNrRPcv0AcKPML0iow": "含有 Wi-Fi 射频。",
        "XSLlJd/8sMyXO0qtvvUTBQ": "硬件支持蓝牙。",
        "2IDxmg5KyAMBBi/b0rojgQ": "支持的调制解调器类型，如 EDGE、3G、HSDPA。",
        "6iI7/9cVUGIjdrSvIXEt4A": "设备至少有一颗后置摄像头。",
        "Mk4ZslaChmO+6s3h7L1w6Q": "是否支持 1080p 视频。",
        "yMmSdMRKEHRTCQ72ltCH1w": "设备支持隔空播放屏幕镜像。",
        "4ec+Q3FdQ1N0HeNpOPsmfA": "USB-C 接口支持雷电。",
        "0AJUv/uYPsRiZNGpWJ7zfg": "是否支持 Siri 朗读收到的信息。",
        "e4ZSDal1Fg7QfCA7rlNmSQ": "是否支持实时活动。",
        "BWoQXWXYITrPRpFyc9xTLw": "设备使用 USB-C 接口。",
        "4fT83+9coO3VAUnlxuOOcw": "设备支持教育多用户。",
        "5lAK1Xp+ezh1Qu+4jnHAOg": "长按实体键可触发紧急 SOS 呼叫。",
    ]

    /// The reviewed Chinese name for a key, or `nil` when no reviewer
    /// has translated it yet. Callers must show
    /// `missingChineseNameLabel` for `nil`, never a guess.
    static func chineseName(forKey key: String) -> String? {
        // Reviewed names are Simplified source; Traditional UI gets
        // the Hans-Hant transform, matching LilaCopy behaviour.
        names[key].map { LilaCopy.localized($0, $0) }
    }

    /// The reviewed Chinese description for a key, or `nil` when the
    /// key has no reviewed Chinese name.
    static func chineseDescription(forKey key: String) -> String? {
        descriptions[key].map { LilaCopy.localized($0, $0) }
    }
}
