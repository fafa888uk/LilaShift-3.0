//
//  TikTokCodec.m
//  直板也要玻璃 —— TikTok 配置归档编解码
//
//  移植自 GlassAssistant 2.0.0（ssdsl0126，GPL-3.0-or-later，基于 WCDuoGlass）
//  的 Sources/TikTokCodec.m；仅将本地化文本改为本项目直接字符串。
//  Zstandard 单文件库来自 facebook/zstd 1.5.7（BSD，见 Vendor/Zstd/LICENSE）。
//

#import "TikTokCodec.h"
#import "Vendor/Zstd/zstd.h"
#import <dlfcn.h>

static NSString *const TKGroup = @"ttk_tabbar_liquid_glass_config";
static NSArray *TKKeys(void) {
    // 2026-12-27（60000029）：候选子键 full_bar_background_tabs 由只观察
    // 提升为写入集第三键。两台真机（iOS 27.0.1 / 27.3.1、抖音 41.6.0）
    // 探查 v6 定案：ab_chunk 目录不存在、组内双键已写对且冷启动保留
    // 但界面无效果，该候选键是文件侧最后一个未试落点。状态读取的
    // main / nonFullscreen 仍只取前两键；还原路径按基线逐键处理，
    // 基线没有该键时删除，与原有两键语义一致。
    return @[@"ttk_tabbar_liquid_glass_enabled",
             @"ttk_tabbar_non_fullscreen_liquid_glass_enabled",
             @"ttk_tabbar_liquid_glass_full_bar_background_tabs"];
}
static id TKFail(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"TikTokCodec" code:1
                                           userInfo:@{NSLocalizedDescriptionKey: message}];
    return nil;
}
static BOOL TKBool(id object) {
    return object && CFGetTypeID((__bridge CFTypeRef)object) == CFBooleanGetTypeID();
}
static CFTypeID (*TKUIDType)(void);
static uint32_t (*TKUIDValue)(CFTypeRef);
static CFTypeRef (*TKUIDCreate)(CFAllocatorRef, uint32_t);
static BOOL TKUIDReady(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        TKUIDType = dlsym(RTLD_DEFAULT, "_CFKeyedArchiverUIDGetTypeID");
        TKUIDValue = dlsym(RTLD_DEFAULT, "_CFKeyedArchiverUIDGetValue");
        TKUIDCreate = dlsym(RTLD_DEFAULT, "_CFKeyedArchiverUIDCreate");
    });
    return TKUIDType && TKUIDValue && TKUIDCreate;
}
static id TKUID(NSUInteger value) {
    return CFBridgingRelease(TKUIDCreate(kCFAllocatorDefault, (uint32_t)value));
}

static id TKInputFail(NSError **error, NSInteger code, NSString *message, NSData *data) {
    // 只记录长度及八字节格式标记，不记录配置内容。
    NSMutableString *header = [NSMutableString string];
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < MIN(data.length, 8); i++) [header appendFormat:@"%02x", bytes[i]];
    NSString *description = [NSString stringWithFormat:@"%@（%lu 字节，头部 %@）", message,
                             (unsigned long)data.length, header.length ? header : @"空"];
    if (error) {
        *error = [NSError errorWithDomain:@"TikTokCodec" code:code userInfo:@{
            NSLocalizedDescriptionKey: description,
            @"抖音BlobLength": @(data.length),
            @"抖音BlobHeader": header
        }];
    }
    return nil;
}

@interface TKArchive : NSObject
@property NSMutableDictionary *plist;
@property NSMutableArray *objects;
@property NSMutableDictionary *root;
@property NSMutableDictionary *group;
@property NSDictionary *rootRefs;
@property BOOL compressed;
- (instancetype)initWithData:(NSData *)data error:(NSError **)error;
- (id)resolve:(id)reference;
- (id)add:(id)object;
- (NSDictionary *)refs:(NSDictionary *)object error:(NSError **)error;
- (NSDictionary *)config:(NSError **)error;
- (NSData *)encode:(NSDictionary *)config error:(NSError **)error;
@end

@implementation TKArchive

- (id)resolve:(id)reference {
    if (!reference || CFGetTypeID((__bridge CFTypeRef)reference) != TKUIDType()) return nil;
    uint32_t index = TKUIDValue((__bridge CFTypeRef)reference);
    return index < self.objects.count ? self.objects[index] : nil;
}

- (id)add:(id)object {
    [self.objects addObject:object];
    return TKUID(self.objects.count - 1);
}

- (NSDictionary *)refs:(NSDictionary *)object error:(NSError **)error {
    if (![object isKindOfClass:NSDictionary.class]) return TKFail(error, @"抖音 归档字典结构异常");
    NSDictionary *type = [self resolve:object[@"$class"]];
    if (![type isKindOfClass:NSDictionary.class] ||
        ![@[@"NSDictionary", @"NSMutableDictionary"] containsObject:type[@"$classname"]]) {
        return TKFail(error, @"抖音 归档字典类型不受支持");
    }
    NSArray *keys = object[@"NS.keys"], *values = object[@"NS.objects"];
    if (![keys isKindOfClass:NSArray.class] || ![values isKindOfClass:NSArray.class] || keys.count != values.count) {
        return TKFail(error, @"抖音 归档引用不完整");
    }
    NSMutableDictionary *refs = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < keys.count; i++) {
        id key = [self resolve:keys[i]];
        if (![key isKindOfClass:NSString.class] || refs[key] || ![self resolve:values[i]]) {
            return TKFail(error, @"抖音 归档存在重复键或无效引用");
        }
        refs[key] = values[i];
    }
    return refs;
}

- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
    if (!(self = [super init])) return nil;
    const uint8_t head[] = {0x74, 0x74, 0x7a, 0x69, 0x70, 1};
    if (data.length < 8 || data.length > 64 * 1024 * 1024) {
        return TKInputFail(error, 101, @"抖音 主配置长度不受支持，未修改文件", data);
    }
    BOOL binaryPlist = memcmp(data.bytes, "bplist00", 8) == 0;
    self.compressed = memcmp(data.bytes, head, 6) == 0;
    if (!binaryPlist && !self.compressed) {
        return TKInputFail(error, 102, @"抖音 主配置头部不受支持（支持 bplist00 和 ttzip 01），未修改文件", data);
    }
    if (!TKUIDReady()) {
        if (error) {
            *error = [NSError errorWithDomain:@"TikTokCodec" code:100 userInfo:@{
                NSLocalizedDescriptionKey: @"抖音 数据头部正确，但当前系统的归档 UID 接口不可用，未修改文件"
            }];
        }
        return nil;
    }
    NSData *raw = data;
    if (self.compressed) {
        const void *bytes = (const uint8_t *)data.bytes + 6;
        size_t length = data.length - 6;
        unsigned long long size = ZSTD_getFrameContentSize(bytes, length);
        if (size == ZSTD_CONTENTSIZE_ERROR ||
            (size != ZSTD_CONTENTSIZE_UNKNOWN && size > 128 * 1024 * 1024)) {
            return TKFail(error, @"抖音 Zstandard 数据无效或过大");
        }
        if (size == ZSTD_CONTENTSIZE_UNKNOWN) {
            // 未记录解压尺寸的帧按流增长，避免在小内存设备上预分配 128 MB。
            ZSTD_DStream *stream = ZSTD_createDStream();
            if (!stream) return TKFail(error, @"无法创建 抖音 解压缓冲区");
            size_t status = ZSTD_initDStream(stream);
            ZSTD_inBuffer input = {bytes, length, 0};
            NSMutableData *decoded = [NSMutableData data];
            uint8_t buffer[64 * 1024];
            BOOL valid = !ZSTD_isError(status);
            while (valid) {
                size_t before = input.pos;
                ZSTD_outBuffer output = {buffer, sizeof(buffer), 0};
                status = ZSTD_decompressStream(stream, &output, &input);
                if (ZSTD_isError(status) || decoded.length + output.pos > 128 * 1024 * 1024) {
                    valid = NO;
                    break;
                }
                [decoded appendBytes:buffer length:output.pos];
                if (status == 0 && input.pos == input.size) break;
                if ((input.pos == input.size && output.pos == 0) ||
                    (input.pos == before && output.pos == 0)) {
                    valid = NO;
                    break;
                }
            }
            ZSTD_freeDStream(stream);
            if (!valid) return TKFail(error, @"抖音 Zstandard 数据截断、损坏或过大");
            raw = decoded;
        } else {
            NSMutableData *decoded = [NSMutableData dataWithLength:(NSUInteger)size];
            size_t count = ZSTD_decompress(decoded.mutableBytes, decoded.length, bytes, length);
            if (ZSTD_isError(count)) return TKFail(error, @"抖音 Zstandard 解压失败");
            decoded.length = count;
            raw = decoded;
        }
    }
    id plist = [NSPropertyListSerialization propertyListWithData:raw
                                                         options:NSPropertyListMutableContainersAndLeaves
                                                          format:NULL error:error];
    if (![plist isKindOfClass:NSDictionary.class] ||
        ![plist[@"$archiver"] isEqual:@"NSKeyedArchiver"] ||
        ![plist[@"$objects"] isKindOfClass:NSArray.class] ||
        [plist[@"$objects"] count] > 2000000 ||
        ![plist[@"$top"] isKindOfClass:NSDictionary.class]) {
        return TKFail(error, @"抖音 主配置归档结构不受支持");
    }
    self.plist = plist;
    self.objects = plist[@"$objects"];
    self.root = [self resolve:plist[@"$top"][@"root"]];
    self.rootRefs = [self refs:self.root error:error];
    if (!self.rootRefs) return nil;
    id groupRef = self.rootRefs[TKGroup];
    if (groupRef) {
        self.group = [self resolve:groupRef];
        if (![self refs:self.group error:error]) return nil;
    }
    return self;
}

- (NSDictionary *)config:(NSError **)error {
    if (!self.group) return @{};
    NSDictionary *refs = [self refs:self.group error:error];
    if (!refs) return nil;
    NSMutableDictionary *group = [NSMutableDictionary dictionary];
    for (NSString *key in TKKeys()) if (refs[key]) group[key] = [self resolve:refs[key]];
    return @{TKGroup: group};
}

- (NSData *)encode:(NSDictionary *)config error:(NSError **)error {
    // 写入新布尔对象与新字典引用，不能更改被其他实验共享的旧对象。
    NSMutableDictionary *group = self.group ? [self.group mutableCopy] : [NSMutableDictionary dictionary];
    NSMutableArray *keys = self.group ? [self.group[@"NS.keys"] mutableCopy] : [NSMutableArray array];
    NSMutableArray *values = self.group ? [self.group[@"NS.objects"] mutableCopy] : [NSMutableArray array];
    if (!self.group) {
        group[@"$class"] = [self add:@{@"$classname": @"NSDictionary",
                                       @"$classes": @[@"NSDictionary", @"NSObject"]}];
    }
    for (NSString *name in TKKeys()) {
        NSUInteger index = NSNotFound;
        for (NSUInteger i = 0; i < keys.count; i++) {
            if ([[self resolve:keys[i]] isEqual:name]) { index = i; break; }
        }
        id value = config[TKGroup][name];
        if (!value) {
            if (index != NSNotFound) {
                [keys removeObjectAtIndex:index];
                [values removeObjectAtIndex:index];
            }
        } else if (index != NSNotFound) {
            values[index] = [self add:value];
        } else {
            [keys addObject:[self add:name]];
            [values addObject:[self add:value]];
        }
    }
    group[@"NS.keys"] = keys;
    group[@"NS.objects"] = values;
    NSMutableArray *rootKeys = [self.root[@"NS.keys"] mutableCopy];
    NSMutableArray *rootValues = [self.root[@"NS.objects"] mutableCopy];
    NSUInteger groupIndex = NSNotFound;
    for (NSUInteger i = 0; i < rootKeys.count; i++) {
        if ([[self resolve:rootKeys[i]] isEqual:TKGroup]) { groupIndex = i; break; }
    }
    BOOL remove = !config[TKGroup] && keys.count == 0;
    if (remove && groupIndex != NSNotFound) {
        [rootKeys removeObjectAtIndex:groupIndex];
        [rootValues removeObjectAtIndex:groupIndex];
    } else if (!remove) {
        id groupRef = [self add:group];
        if (groupIndex == NSNotFound) {
            [rootKeys addObject:[self add:TKGroup]];
            [rootValues addObject:groupRef];
        } else {
            rootValues[groupIndex] = groupRef;
        }
    }
    NSMutableDictionary *root = [self.root mutableCopy];
    root[@"NS.keys"] = rootKeys;
    root[@"NS.objects"] = rootValues;
    NSMutableDictionary *top = [self.plist[@"$top"] mutableCopy];
    top[@"root"] = [self add:root];
    self.plist[@"$top"] = top;
    NSData *raw = [NSPropertyListSerialization dataWithPropertyList:self.plist
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0 error:error];
    if (!raw) return nil;
    // 格式由当前数据决定，不按机型或版本分支，也不拿备份的封装覆盖当前封装。
    if (!self.compressed) return raw;
    NSMutableData *compressed = [NSMutableData dataWithLength:ZSTD_compressBound(raw.length)];
    size_t n = ZSTD_compress(compressed.mutableBytes, compressed.length, raw.bytes, raw.length, 3);
    if (ZSTD_isError(n)) return TKFail(error, @"抖音 Zstandard 压缩失败");
    compressed.length = n;
    const uint8_t head[] = {0x74, 0x74, 0x7a, 0x69, 0x70, 1};
    NSMutableData *out = [NSMutableData dataWithBytes:head length:6];
    [out appendData:compressed];
    return out;
}

@end

@implementation TikTokCodec

+ (NSDictionary *)configurationState:(NSDictionary *)root error:(NSError **)error {
    id group = root[TKGroup];
    if (group && ![group isKindOfClass:NSDictionary.class]) {
        return TKFail(error, @"抖音 玻璃实验不是字典格式");
    }
    for (NSString *key in TKKeys()) {
        if (group[key] && !TKBool(group[key])) return TKFail(error, @"抖音 玻璃实验不是布尔格式");
    }
    return @{@"main": group[TKKeys()[0]] ?: @NO,
             @"nonFullscreen": group[TKKeys()[1]] ?: @NO};
}

+ (NSDictionary *)patchConfiguration:(NSDictionary *)root
                             enabled:(BOOL)enabled
                            original:(NSDictionary *)original
                               error:(NSError **)error {
    if (![self configurationState:root error:error] ||
        (original && ![self configurationState:original error:error])) return nil;
    NSMutableDictionary *out = [root mutableCopy];
    NSMutableDictionary *group = [root[TKGroup] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *key in TKKeys()) {
        if (original) {
            if (original[TKGroup][key]) group[key] = original[TKGroup][key];
            else [group removeObjectForKey:key];
        } else {
            group[key] = @(enabled);
        }
    }
    if (original && !original[TKGroup] && !group.count) [out removeObjectForKey:TKGroup];
    else out[TKGroup] = group;
    return out;
}

+ (NSDictionary *)blobState:(NSData *)data error:(NSError **)error {
    TKArchive *archive = [[TKArchive alloc] initWithData:data error:error];
    if (!archive) return nil;
    NSDictionary *config = [archive config:error];
    if (!config) return nil;
    NSDictionary *state = [self configurationState:config error:error];
    if (!state) return nil;
    NSMutableDictionary *result = [state mutableCopy];
    result[@"encoding"] = archive.compressed ? @"ttzip-zstd" : @"bplist";
    return result;
}

+ (NSData *)patchBlob:(NSData *)data enabled:(BOOL)enabled original:(NSData *)original error:(NSError **)error {
    TKArchive *archive = [[TKArchive alloc] initWithData:data error:error];
    if (!archive) return nil;
    NSDictionary *config = [archive config:error], *baseline = nil;
    if (!config) return nil;
    if (original) {
        TKArchive *saved = [[TKArchive alloc] initWithData:original error:error];
        if (!saved) return nil;
        baseline = [saved config:error];
        if (!baseline) return nil;
    }
    NSDictionary *patched = [self patchConfiguration:config enabled:enabled original:baseline error:error];
    if (!patched) return nil;
    if ([patched isEqual:config]) return data;
    NSData *out = [archive encode:patched error:error];
    if (!out || ![self blobState:out error:error]) return nil;
    return out;
}

+ (NSDictionary *)chunkObject:(NSData *)data error:(NSError **)error {
    const uint8_t head[] = {0x46, 0x76, 0x53, 0x31, 1, 0, 0, 0};
    uint32_t size = 0;
    if (data.length < 12 || data.length > 64 * 1024 * 1024 || memcmp(data.bytes, head, 8)) {
        return TKFail(error, @"抖音 辅助缓存头部不受支持");
    }
    memcpy(&size, (const uint8_t *)data.bytes + 8, 4);
    if (CFSwapInt32LittleToHost(size) != data.length - 12) {
        return TKFail(error, @"抖音 辅助缓存长度不一致");
    }
    id object = [NSJSONSerialization JSONObjectWithData:[data subdataWithRange:NSMakeRange(12, data.length - 12)]
                                                options:NSJSONReadingMutableContainers error:error];
    return [object isKindOfClass:NSDictionary.class] ? object : TKFail(error, @"抖音 辅助缓存不是 JSON 字典");
}

+ (NSData *)encodeChunk:(NSDictionary *)object error:(NSError **)error {
    NSData *raw = [NSJSONSerialization dataWithJSONObject:object
                                                  options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                    error:error];
    if (!raw || raw.length > 64 * 1024 * 1024) return TKFail(error, @"抖音 辅助缓存无法编码或过大");
    const uint8_t head[] = {0x46, 0x76, 0x53, 0x31, 1, 0, 0, 0};
    uint32_t size = CFSwapInt32HostToLittle((uint32_t)raw.length);
    NSMutableData *out = [NSMutableData dataWithBytes:head length:8];
    [out appendBytes:&size length:4];
    [out appendData:raw];
    return out;
}

@end
