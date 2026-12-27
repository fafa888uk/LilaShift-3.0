//
//  TikTokCodec.h
//  直板也要玻璃 —— TikTok 配置归档编解码
//
//  TikTok 的 Libra groupData / abtest 启动快照均为 NSKeyedArchiver 归档，
//  外层封装可能是 bplist00 或 ttzip 01 + Zstandard。
//  本文件移植自 GlassAssistant 2.0.0（ssdsl0126，GPL-3.0-or-later，基于 WCDuoGlass）
//  的 Sources/TikTokCodec.{h,m}，保留原有 GPL-3.0-or-later 许可。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TikTokCodec : NSObject

/// 读取归档中 ttk_tabbar_liquid_glass_config 布尔键的状态（main / nonFullscreen 报前两键，第三键随归档一并校验）。
+ (nullable NSDictionary *)blobState:(NSData *)data error:(NSError **)error;

/// 改写三个玻璃开关：enabled 为目标值；original 非空时按原始字段逐键还原（缺失则删除）。
+ (nullable NSData *)patchBlob:(NSData *)data
                       enabled:(BOOL)enabled
                      original:(nullable NSData *)original
                         error:(NSError **)error;

/// 解析 FvS1 头的辅助缓存 chunk / __metadata（JSON 正文）。
+ (nullable NSDictionary *)chunkObject:(NSData *)data error:(NSError **)error;

/// 以 FvS1 头 + 小端长度 + 排序 JSON 重新编码辅助缓存对象。
+ (nullable NSData *)encodeChunk:(NSDictionary *)object error:(NSError **)error;

/// 读取普通字典配置对象中的玻璃开关。
+ (nullable NSDictionary *)configurationState:(NSDictionary *)root error:(NSError **)error;

/// 改写普通字典配置对象（用于辅助缓存 chunk / __metadata）。
+ (nullable NSDictionary *)patchConfiguration:(NSDictionary *)root
                                       enabled:(BOOL)enabled
                                      original:(nullable NSDictionary *)original
                                         error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
