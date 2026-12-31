//
//  ZBXHSStore.m
//  直板也要玻璃 —— 小红书液态玻璃（com.xingin.discover）
//
//  按公开配置资料（RedGlassSwitch 的 activation-profile / phone-profile 与
//  MMKV v3 存储格式）重写：
//    Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files/
//        storage.infra.configCenter.representation      （JSON 配置）
//    Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/
//        specialCharacter/c79ecfc23ec6bfdefa17a0faa8d3e7aa       （MMKV v3 数据）
//        specialCharacter/c79ecfc23ec6bfdefa17a0faa8d3e7aa.crc   （MMKV 元数据）
//
//  9.59.1（9591806）二进制复核：
//    +[XYLiquidGlass enabled] = iOS≥26.0 && 配置 ios_liquid_glass_enable（默认 true）
//                               && +[XYDevice isFoldable]
//    -[XYTabbarController useLiquidGlass] = iOS≥27.1 && isFoldable
//                               && +[DeviceUtility useLiquidGlass]（内部就是 isFoldable）
//    +[XYDevice isFoldable] 先用 machineModelName 对硬编码数组 ["iPhone Duo"] 做前缀匹配，
//    不中再读 defaultPermanent 的数组键 ios_device_foldable_arr（逐项 NSString 非空且
//    machineModelName hasPrefix: 该项）；ios_device_foldable_use_once 默认 true，为 true 时
//    结果在进程内 dispatch_once 缓存。因此写入家族通用前缀（iPhone / iPad / iPod）即可命中
//    所有同家族设备、不锁死具体机型，且要在小红书完全退出时写入。
//
//  模式：
//    0 全局版（activation-profile）—— 打开全部已识别的玻璃开关；
//    1 直板优化版（phone-profile）—— 保留首页/底栏/消息/我的/直播玻璃，
//       关闭笔记/搜索/视频等 Duo 布局开关。
//  representation JSON 与 MMKV 同时写入并保持一致（按 RedGlass 1.1.4 的写入逻辑复核）：
//    布尔键 → JSON true/false 与 MMKV 1 字节 0/1；
//    机型键 → JSON 的原生字符串数组（不是 base64 字符串）与 MMKV 的 NSKeyedArchiver 归档数据；
//    缓存键 → 布尔 true（确保折叠判定只执行一次）。
//  机型数组保留已有合法条目并追加当前家族的通用前缀（iPhone / iPad / iPod），总数不超过 64 项。
//

//  ── LilaShift 移植注记（2026-12-26）──────────────────────────────
//  本文件移植自 GlassForSlabs v2.2（VincentGan260，GPL-3.0）的
//  Sources/ObjC/ZBXHSStore.m，写入机制与上游逐项一致（configCenter
//  JSON + MMKV v3 双写、机型家族前缀匹配、全局版/直板优化版双
//  profile、旧锁解除）。适配只有依赖替换一处：上游 ZBBackend /
//  ZBStores 改由本目录 ZBGlassCompat 适配层提供。目标 bundle ID
//  与上游相同（com.xingin.discover），无其他改动。紫序的开关
//  映射到上游 applyMode(1) 直板优化版——与紫序此前自研写法的
//  profile 取向（关 Duo 布局键）一致。

#import "ZBXHSStore.h"
#import "ZBGlassCompat.h"
#import <zlib.h>
#import <sys/sysctl.h>
#import <objc/message.h>
#import <dlfcn.h>

static NSString *const kXHSBundle = @"com.xingin.discover";
static NSString *const kXHSRepRel = @"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files/storage.infra.configCenter.representation";
static NSString *const kXHSMMKVRel = @"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/specialCharacter/c79ecfc23ec6bfdefa17a0faa8d3e7aa";

#pragma mark - 小工具

static uint32_t ZBReadU32(const uint8_t *p) {
    uint32_t v = 0; memcpy(&v, p, 4); return v;
}
static void ZBWriteU32(NSMutableData *d, NSUInteger off, uint32_t v) {
    [d replaceBytesInRange:NSMakeRange(off, 4) withBytes:&v length:4];
}

static void RGVarintPut(NSMutableData *d, uint32_t v) {
    do {
        uint8_t b = (uint8_t)(v & 0x7f);
        v >>= 7;
        if (v) b |= 0x80;
        [d appendBytes:&b length:1];
    } while (v);
}

/// 读取一个 LEB128 varint（最多 5 字节，第 5 字节仅低 4 位有效）。
static BOOL RGVarintGet(const uint8_t *p, NSUInteger len, NSUInteger *off, uint32_t *out) {
    uint32_t v = 0;
    for (int i = 0; i < 5; i++) {
        if (*off >= len) return NO;
        uint8_t b = p[(*off)++];
        if (i == 4 && (b & 0xf0)) return NO;
        v |= (uint32_t)(b & 0x7f) << (7 * i);
        if (!(b & 0x80)) { if (out) *out = v; return YES; }
    }
    return NO;
}

static NSString *XHSDeviceIdentifier(void) {
    char buf[128] = {0}; size_t n = sizeof(buf);
    // iOS 上 hw.model 返回主板代号（本机为 V53AP），hw.machine 才是 iPhone18,1 这类机型标识。
    if (sysctlbyname("hw.machine", buf, &n, NULL, 0) == 0) {
        NSString *s = [NSString stringWithUTF8String:buf];
        if (s.length) return s;
    }
    memset(buf, 0, sizeof(buf));
    n = sizeof(buf);
    if (sysctlbyname("hw.model", buf, &n, NULL, 0) != 0) return @"iPhone";
    return [NSString stringWithUTF8String:buf] ?: @"iPhone";
}

#pragma mark - MMKV v3（小红书）

/// 解码 MMKV v3。返回 YES 时 dict 为 key -> NSData 值。
static BOOL RGMMKVDecode(NSData *data, NSData *meta, NSMutableDictionary<NSString *, NSData *> **dictOut, NSString **errOut) {
    NSString *err = nil;
    if (![data isKindOfClass:NSData.class] || data.length < 8 || data.length > 0x2000000) err = @"MMKV 数据大小不受支持";
    if (!err && (![meta isKindOfClass:NSData.class] || meta.length < 0x70 || meta.length > 0x10000)) err = @"MMKV 元数据大小不受支持";
    const uint8_t *d = data.bytes, *m = meta.bytes;
    uint32_t ver = 0, eff = 0, crc = 0;
    if (!err) {
        ver = ZBReadU32(m + 4);
        eff = ZBReadU32(d + 0);
        crc = ZBReadU32(m + 0);
        if (ver != 3) err = @"MMKV 版本不受支持";
        else if (eff == 0 || data.length - 4 < eff) err = @"MMKV 有效长度不受支持";
        else if (ZBReadU32(m + 0x1c) != eff) err = @"MMKV 有效长度与元数据不一致";
        else {
            for (int i = 0x0c; i < 0x1c; i++) if (m[i] != 0) { err = @"MMKV 配置为加密格式，未进行修改"; break; }
        }
    }
    if (!err && (uint32_t)crc32(0L, d + 4, eff) != crc) err = @"MMKV 数据与校验文件不匹配";
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    if (!err) {
        const uint8_t *p = d + 4; NSUInteger len = eff, off = 0;
        uint32_t hdr = 0;
        if (!RGVarintGet(p, len, &off, &hdr)) err = @"MMKV 头无法解析";
        NSUInteger guard = 0;
        while (!err && off < len) {
            uint32_t klen = 0, vlen = 0;
            if (++guard > 20000) { err = @"MMKV 条目数过多"; break; }
            if (!RGVarintGet(p, len, &off, &klen) || klen == 0 || klen > 0x1000 || off + klen > len) { err = @"MMKV 键长度无效"; break; }
            NSString *key = [[NSString alloc] initWithBytes:p + off length:klen encoding:NSUTF8StringEncoding];
            off += klen;
            if (!key.length) { err = @"MMKV 键不是有效 UTF-8"; break; }
            if (!RGVarintGet(p, len, &off, &vlen) || off + vlen > len) { err = @"MMKV 值长度无效"; break; }
            if (vlen > 0) dict[key] = [NSData dataWithBytes:p + off length:vlen];
            else [dict removeObjectForKey:key];
            off += vlen;
        }
        if (!err && off != len) err = @"MMKV 条目未完全解析";
    }
    if (err) { if (errOut) *errOut = err; return NO; }
    if (dictOut) *dictOut = dict;
    return YES;
}

/// 编码 MMKV v3：保留旧数据空间与元数据格式，更新 CRC / 序号 / 长度字段。
static BOOL RGMMKVEncode(NSDictionary<NSString *, NSData *> *dict, NSData *oldData, NSData *oldMeta,
                         NSData **outData, NSData **outMeta, NSString **errOut) {
    NSString *err = nil;
    NSMutableDictionary *check = nil;
    if (!RGMMKVDecode(oldData, oldMeta, &check, &err)) { if (errOut) *errOut = err; return NO; }
    const uint8_t *om = oldMeta.bytes;
    const uint8_t *od = oldData.bytes;
    uint32_t oldSeq = ZBReadU32(om + 8);
    if (oldSeq == 0xffffffff) { if (errOut) *errOut = @"MMKV 序列号溢出"; return NO; }

    NSMutableData *payload = [NSMutableData data];
    // 头部占位 varint（与解码器“跳过头 varint”对应）
    RGVarintPut(payload, 0xffffff);

    NSArray<NSString *> *keys = [dict.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in keys) {
        if (![key isKindOfClass:NSString.class] || key.length == 0) { if (errOut) *errOut = @"MMKV 键类型无效"; return NO; }
        NSData *ks = [key dataUsingEncoding:NSUTF8StringEncoding];
        NSData *val = dict[key];
        if (![val isKindOfClass:NSData.class]) { if (errOut) *errOut = @"MMKV 值类型无效"; return NO; }
        if (ks.length == 0 || ks.length > 0x1000) { if (errOut) *errOut = @"MMKV 键长度超出范围"; return NO; }
        if (val.length > 0xfffffff) { if (errOut) *errOut = @"MMKV 值长度超出范围"; return NO; }
        RGVarintPut(payload, (uint32_t)ks.length);
        [payload appendData:ks];
        RGVarintPut(payload, (uint32_t)val.length);
        if (val.length) [payload appendData:val];
    }
    if (payload.length + 4 > oldData.length) {
        if (errOut) *errOut = @"MMKV 配置增长超过原文件空间，未进行修改";
        return NO;
    }

    uint32_t newLen = (uint32_t)payload.length;
    NSMutableData *newData = [NSMutableData dataWithLength:oldData.length];
    memcpy((uint8_t *)newData.mutableBytes + 4, payload.bytes, payload.length);
    ZBWriteU32(newData, 0, newLen);
    uint32_t crc = (uint32_t)crc32(0L, payload.bytes, (uInt)payload.length);

    NSMutableData *newMeta = [oldMeta mutableCopy];
    uint32_t oldEff = ZBReadU32(od);
    if (ZBReadU32(om + 0x68) == oldEff) {
        ZBWriteU32(newMeta, 0x68, newLen);
        ZBWriteU32(newMeta, 0x6c, crc);
    }
    ZBWriteU32(newMeta, 0x00, crc);
    ZBWriteU32(newMeta, 0x08, oldSeq + 1);
    ZBWriteU32(newMeta, 0x1c, newLen);
    ZBWriteU32(newMeta, 0x20, newLen);
    ZBWriteU32(newMeta, 0x24, crc);

    NSMutableDictionary *verify = nil;
    if (!RGMMKVDecode(newData, newMeta, &verify, &err) || ![verify isEqualToDictionary:dict]) {
        if (errOut) *errOut = @"MMKV 写入前往返校验失败";
        return NO;
    }
    if (outData) *outData = newData;
    if (outMeta) *outMeta = newMeta;
    return YES;
}

static NSData *XHSArchiveObject(id obj, NSError **err) {
    NSData *d = nil;
    if (@available(iOS 11.0, *)) {
        d = [NSKeyedArchiver archivedDataWithRootObject:obj requiringSecureCoding:NO error:err];
    }
    return d;
}

static const NSUInteger kXHSMaxModelLength = 0x41;

static NSArray *XHSUnarchiveArray(NSData *data) {
    if (![data isKindOfClass:NSData.class] || !data.length) return nil;
    id obj = nil;
    @try {
        NSSet *classes = [NSSet setWithObjects:NSArray.class, NSMutableArray.class, NSString.class, nil];
        obj = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
    } @catch (__unused NSException *e) { obj = nil; }
    if (![obj isKindOfClass:NSArray.class]) {
        @try { obj = [NSKeyedUnarchiver unarchiveObjectWithData:data]; } @catch (__unused NSException *e) { obj = nil; }
    }
    return [obj isKindOfClass:NSArray.class] ? obj : nil;
}

/// 写入折叠机型数组的家族通用前缀（iPhone / iPad / iPod）。
/// 小红书 isFoldable 用 [machineModelName hasPrefix:数组项] 匹配；写通用前缀即可让
/// 所有满足系统条件的同家族设备命中，不锁死具体机型。
static NSString *XHSFamilyPrefix(NSString *ident) {
    for (NSString *family in @[@"iPhone", @"iPad", @"iPod"]) {
        if ([ident hasPrefix:family]) return family;
    }
    return @"iPhone";
}

/// 小红书视角的当前机型名（machineModelName）：profile 映射的营销名（如 iPhone18,1 → iPhone 17 Pro），
/// 未映射时退回设备标识。仅用于本地语义校验、关闭时移除命中项与日志展示，不写入配置。
static NSString *XHSMatchName(NSDictionary *profile, NSString *ident, NSString **outModelName) {
    NSDictionary *modelNames = [profile[@"deviceModelNames"] isKindOfClass:NSDictionary.class] ? profile[@"deviceModelNames"] : nil;
    NSString *modelName = [modelNames[ident] isKindOfClass:NSString.class] ? modelNames[ident] : nil;
    if (outModelName) *outModelName = modelName;
    return modelName.length ? modelName : ident;
}

/// 过滤机型数组：保留合法、去重后的字符串条目；matchName 非空时移除会让当前机型命中折叠判定的条目
/// （[matchName hasPrefix:条目]）。
static NSMutableArray<NSString *> *XHSFilteredModelList(NSArray *items, NSString *matchName) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    if (![items isKindOfClass:NSArray.class]) return out;
    for (id item in items) {
        if (![item isKindOfClass:NSString.class]) continue;
        NSString *s = (NSString *)item;
        if (s.length == 0 || s.length >= kXHSMaxModelLength) continue;
        if (matchName.length && [matchName hasPrefix:s]) continue;
        if (![out containsObject:s]) [out addObject:s];
    }
    return out;
}

/// 机型数组里是否存在能让当前机型命中 isFoldable 的条目（[matchName hasPrefix:条目]）。
static BOOL XHSModelArrayMatches(NSArray *array, NSString *matchName) {
    if (![array isKindOfClass:NSArray.class] || !matchName.length) return NO;
    for (id item in array) {
        if (![item isKindOfClass:NSString.class]) continue;
        NSString *s = (NSString *)item;
        if (s.length && [matchName hasPrefix:s]) return YES;
    }
    return NO;
}

/// 根据 representation JSON 与 MMKV 的实际内容判断玻璃是否生效，并给出各项明细。
static BOOL XHSEvaluateEnabled(NSDictionary *rep, NSDictionary *mmkv, NSDictionary *profile,
                               NSString *matchName,
                               BOOL *jsonMaster, BOOL *jsonModel, BOOL *mmkvMaster, BOOL *mmkvModel) {
    // 主开关：缺省时按应用默认值 true 处理
    BOOL jm = YES;
    id rv = rep[@"ios_liquid_glass_enable"];
    if (rv != nil) {
        if ([rv isKindOfClass:NSNumber.class]) jm = [rv boolValue];
        else if ([rv isKindOfClass:NSString.class]) jm = [rv caseInsensitiveCompare:@"true"] == NSOrderedSame || [rv isEqualToString:@"1"];
        else jm = NO;
    }
    NSString *modelKey = [profile[@"modelKey"] isKindOfClass:NSString.class] ? profile[@"modelKey"] : nil;
    BOOL jModel = modelKey.length && XHSModelArrayMatches(rep[modelKey], matchName);

    BOOL mm = YES;
    NSData *mv = mmkv[@"ios_liquid_glass_enable"];
    if ([mv isKindOfClass:NSData.class]) {
        if (mv.length >= 1) { const uint8_t *b = mv.bytes; mm = b[0] != 0; }
        else mm = NO;
    }
    NSArray *mmkvArr = modelKey.length ? XHSUnarchiveArray(mmkv[modelKey]) : nil;
    BOOL mModel = XHSModelArrayMatches(mmkvArr, matchName);

    if (jsonMaster) *jsonMaster = jm;
    if (jsonModel) *jsonModel = jModel;
    if (mmkvMaster) *mmkvMaster = mm;
    if (mmkvModel) *mmkvModel = mModel;
    return jm && mm && jModel && mModel;
}

#pragma mark - 最近运行版本 / 配置稳定性校验

/// 版本串校验：与 Red Glass 的最近运行版本核验保持一致（1–63 字节，仅数字和点，首尾为数字）。
static BOOL XHSIsValidVersionString(id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *s = (NSString *)value;
    if (s.length == 0 || s.length >= 64) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."];
    if ([s rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return NO;
    NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
    return [digits characterIsMember:[s characterAtIndex:0]] &&
           [digits characterIsMember:[s characterAtIndex:s.length - 1]];
}

/// 读取小红书的安装版本（CFBundleShortVersionString）。优先 LaunchServices 代理属性，失败时回退到 bundle Info.plist。
static NSString *XHSInstalledShortVersion(NSMutableString *log) {
    dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY | RTLD_LOCAL);
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!proxyClass || ![proxyClass respondsToSelector:sel]) {
        [log appendString:@"未能通过 LaunchServices 读取小红书安装版本\n"];
        return nil;
    }
    id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyClass, sel, kXHSBundle);
    if (!proxy) {
        [log appendString:@"未能通过 LaunchServices 定位小红书\n"];
        return nil;
    }
    SEL shortSel = NSSelectorFromString(@"shortVersionString");
    if ([proxy respondsToSelector:shortSel]) {
        id v = ((id (*)(id, SEL))objc_msgSend)(proxy, shortSel);
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v;
    }
    @try {
        id v = [proxy valueForKey:@"shortVersionString"];
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v;
    } @catch (__unused NSException *e) {}
    SEL bundleSel = NSSelectorFromString(@"bundleURL");
    if ([proxy respondsToSelector:bundleSel]) {
        id u = ((id (*)(id, SEL))objc_msgSend)(proxy, bundleSel);
        if ([u isKindOfClass:NSURL.class]) {
            NSString *infoPath = [[(NSURL *)u path] stringByAppendingPathComponent:@"Info.plist"];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
            id v = info[@"CFBundleShortVersionString"];
            if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v;
        }
    }
    [log appendString:@"未能读取小红书安装版本\n"];
    return nil;
}

/// 写入前核验“最近运行版本”：
/// com.xingin.discover.plist 中 NowVersionHasLaunchedOnce 与 com.xycanvas.lastAppLaunchVersion 必须是
/// 相同且有效的版本串，并与当前安装的 CFBundleShortVersionString 一致；否则说明小红书尚未完成当前版本
/// 的首次启动（或未完全退出），此时写入会在下次启动时被升级/同步流程覆盖。
static BOOL XHSVerifyRecentLaunchVersion(NSString *container, NSMutableString *log, NSString **errorOut) {
    NSString *prefsDir = [container stringByAppendingPathComponent:@"Library/Preferences"];
    [ZBBackend.shared grantAccess:prefsDir];
    NSData *prefsData = ZBReadData([prefsDir stringByAppendingPathComponent:@"com.xingin.discover.plist"], nil);
    id plist = prefsData ? [NSPropertyListSerialization propertyListWithData:prefsData options:0 format:NULL error:nil] : nil;
    if (![plist isKindOfClass:NSDictionary.class]) {
        // 为了不因个别签名/路由无法读取 Preferences 而阻断写入：无法核验时仅记录提示并继续，
        // 后面的配置读取与写入校验仍会拦截未安装/未启动的小红书。
        [log appendString:@"无法读取小红书偏好设置，跳过最近运行版本核验（请确保已打开过当前版本并完全退出）\n"];
        return YES;
    }
    NSDictionary *prefs = (NSDictionary *)plist;
    id a = prefs[@"NowVersionHasLaunchedOnce"];
    id b = prefs[@"com.xycanvas.lastAppLaunchVersion"];
    if (!XHSIsValidVersionString(a) || !XHSIsValidVersionString(b)) {
        [log appendFormat:@"最近运行版本记录无效：NowVersionHasLaunchedOnce=%@，com.xycanvas.lastAppLaunchVersion=%@\n",
            [a isKindOfClass:NSString.class] ? a : @"缺失", [b isKindOfClass:NSString.class] ? b : @"缺失"];
        if (errorOut) *errorOut = @"小红书最近运行版本记录无效，请先打开当前版本的小红书并完全退出后重试";
        return NO;
    }
    if (![(NSString *)a isEqualToString:(NSString *)b]) {
        [log appendFormat:@"最近运行版本两条记录不一致：NowVersionHasLaunchedOnce=%@，com.xycanvas.lastAppLaunchVersion=%@\n", a, b];
        if (errorOut) *errorOut = @"小红书最近运行版本两条记录不一致，请先打开当前版本的小红书并完全退出后重试";
        return NO;
    }
    NSString *installed = XHSInstalledShortVersion(log);
    if (installed.length) {
        if (![installed isEqualToString:(NSString *)a]) {
            [log appendFormat:@"安装版本 %@ 与最近运行记录 %@ 不一致\n", installed, a];
            if (errorOut) *errorOut = [NSString stringWithFormat:
                @"小红书安装版本 %@ 与最近运行记录 %@ 不一致，请先打开一次当前版本并完全退出后重试", installed, a];
            return NO;
        }
        [log appendFormat:@"最近运行版本核验通过：安装 %@ = 最近运行 %@\n", installed, a];
    } else {
        [log appendFormat:@"最近运行版本记录一致（%@），但未能读取安装版本，继续写入\n", a];
    }
    return YES;
}

/// 三份配置文件是否仍与读取时完全一致（检测小红书是否仍在运行并回写配置）。
static BOOL XHSConfigStillMatches(NSString *repPath, NSString *mmkvPath, NSString *crcPath,
                                  NSData *repRaw, NSData *mmkvRaw, NSData *crcRaw) {
    NSData *r = ZBReadData(repPath, nil);
    NSData *m = ZBReadData(mmkvPath, nil);
    NSData *c = ZBReadData(crcPath, nil);
    return r && m && c && [r isEqualToData:repRaw] && [m isEqualToData:mmkvRaw] && [c isEqualToData:crcRaw];
}

#pragma mark - 实现

@implementation ZBXHSStore

static NSString *XHSStatePath(void) {
    return [ZBBackupDir(@"XHS") stringByAppendingPathComponent:@"state.plist"];
}

/// 备份属于另一次安装（小红书被卸载重装或容器 UUID 变化）时，把过期备份改名留存，避免继续误用。
static void XHSArchiveStaleState(NSMutableString *log) {
    NSString *statePath = XHSStatePath();
    if (!ZBFileExists(statePath)) return;
    NSString *archived = [ZBBackupDir(@"XHS") stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"state.old-%@.plist", ZBTimestamp()]];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtPath:archived error:nil];
    NSError *err = nil;
    if ([fm moveItemAtPath:statePath toPath:archived error:&err]) {
        [log appendFormat:@"旧原始备份属于另一次安装，已归档为 %@\n", archived.lastPathComponent];
    } else {
        [log appendFormat:@"旧原始备份归档失败：%@\n", err.localizedDescription ?: @"未知错误"];
    }
}

/// 三份配置文件路径（representation JSON / MMKV 数据 / MMKV 校验）。
static void XHSConfigPaths(NSString *container, NSString **repOut, NSString **mmkvOut, NSString **crcOut) {
    NSString *rep = [container stringByAppendingPathComponent:kXHSRepRel];
    NSString *mmkv = [container stringByAppendingPathComponent:kXHSMMKVRel];
    NSString *crc = [mmkv stringByAppendingString:@".crc"];
    if (repOut) *repOut = rep;
    if (mmkvOut) *mmkvOut = mmkv;
    if (crcOut) *crcOut = crc;
}

/// 三份配置里是否有任意一份被锁定（兼容旧版本只冻结了部分文件的情况）。
static BOOL XHSAnyConfigLocked(NSString *repPath, NSString *mmkvPath, NSString *crcPath) {
    return ZBIsFrozen(repPath) || ZBIsFrozen(mmkvPath) || ZBIsFrozen(crcPath);
}

/// 三份配置是否全部锁定。
static BOOL XHSAllConfigLocked(NSString *repPath, NSString *mmkvPath, NSString *crcPath) {
    return ZBIsFrozen(repPath) && ZBIsFrozen(mmkvPath) && ZBIsFrozen(crcPath);
}

/// 解除旧版本遗留的 representation JSON / MMKV / 校验文件锁定（UF_IMMUTABLE + 去写位）。
/// 注意：不能把三份文件设为只读/不可变——小红书启动时需要用读写方式打开并 mmap MMKV，
/// 锁定会导致 MMKV 加载失败、玻璃效果反而不出现。当前版本只解除锁定，不再重新锁定。
static BOOL XHSSetConfigLocked(NSString *repPath, NSString *mmkvPath, NSString *crcPath,
                               BOOL locked, NSMutableString *log) {
    NSArray<NSString *> *paths = @[repPath ?: @"", mmkvPath ?: @"", crcPath ?: @""];
    BOOL ok = YES;
    BOOL changed = NO;
    for (NSString *p in paths) {
        if (!p.length || !ZBFileExists(p)) {
            if (locked) {
                ok = NO;
                [log appendFormat:@"锁定失败：%@ 不存在\n", p.lastPathComponent ?: @"配置文件"];
            }
            continue;
        }
        if (ZBIsFrozen(p) == locked) continue;
        if (!ZBSetFrozen(p, locked)) {
            ok = NO;
            [log appendFormat:@"%@失败：%@\n", locked ? @"锁定" : @"解锁", p.lastPathComponent];
        } else {
            changed = YES;
        }
    }
    if (ok && changed) {
        [log appendFormat:@"配置锁定：%@\n", locked ? @"已锁定（JSON / MMKV / 校验，防小红书回写）" : @"已解锁"];
    }
    return ok;
}

/// 定位小红书容器并预先对配置目录申请沙盒访问；找不到返回 nil。
static NSString *XHSContainerWithGrant(NSMutableString *log) {
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kXHSBundle log:log];
    if (!container) return nil;
    NSString *rep = nil, *mmkv = nil;
    XHSConfigPaths(container, &rep, &mmkv, NULL);
    [be grantAccess:rep.stringByDeletingLastPathComponent];
    [be grantAccess:mmkv.stringByDeletingLastPathComponent];
    return container;
}

/// 读取并解析三份配置。成功返回 YES；失败时 errorOut 给出可直接展示的原因。
static BOOL XHSLoadConfig(NSString *container, NSMutableString *log,
                          NSData **repRawOut, NSData **mmkvRawOut, NSData **crcRawOut,
                          NSMutableDictionary **repOut, NSMutableDictionary **mmkvOut,
                          NSString **errorOut) {
    NSString *repPath = nil, *mmkvPath = nil, *crcPath = nil;
    XHSConfigPaths(container, &repPath, &mmkvPath, &crcPath);
    NSData *repRaw = ZBReadData(repPath, nil);
    NSData *mmkvRaw = ZBReadData(mmkvPath, nil);
    NSData *crcRaw = ZBReadData(crcPath, nil);
    if (!repRaw || !mmkvRaw || !crcRaw) {
        *errorOut = @"小红书配置无法读取，请先打开小红书一次，再完全退出后重试";
        return NO;
    }
    id repObj = [NSJSONSerialization JSONObjectWithData:repRaw options:0 error:nil];
    if (![repObj isKindOfClass:NSDictionary.class]) {
        *errorOut = @"小红书配置 JSON 结构不符合已验证格式";
        return NO;
    }
    NSMutableDictionary *mmkv = nil;
    NSString *err = nil;
    if (!RGMMKVDecode(mmkvRaw, crcRaw, &mmkv, &err)) {
        [log appendFormat:@"MMKV 解析失败：%@\n", err ?: @"未知"];
        *errorOut = err ?: @"小红书 MMKV 配置无法解析";
        return NO;
    }
    *repRawOut = repRaw;
    *mmkvRawOut = mmkvRaw;
    *crcRawOut = crcRaw;
    *repOut = [(NSDictionary *)repObj mutableCopy];
    *mmkvOut = mmkv;
    return YES;
}

/// 把修改后的 JSON / MMKV 编码成落盘字节（MMKV 编码自带往返校验）。失败时 errorOut 为提示。
static BOOL XHSEncodeConfig(NSMutableDictionary *rep, NSDictionary<NSString *, NSData *> *mmkv,
                            NSData *mmkvRaw, NSData *crcRaw, NSMutableString *log,
                            NSData **newRepOut, NSData **newMmkvOut, NSData **newCrcOut,
                            NSString **errorOut) {
    NSError *jsonErr = nil;
    NSData *newRep = [NSJSONSerialization dataWithJSONObject:rep options:0 error:&jsonErr];
    if (!newRep) {
        [log appendFormat:@"JSON 编码失败：%@\n", ZBErrText(jsonErr)];
        *errorOut = @"小红书配置 JSON 无法编码，未进行修改";
        return NO;
    }
    NSData *newMmkv = nil, *newCrc = nil;
    NSString *err = nil;
    if (!RGMMKVEncode(mmkv, mmkvRaw, crcRaw, &newMmkv, &newCrc, &err)) {
        [log appendFormat:@"MMKV 编码失败：%@\n", err ?: @"未知"];
        *errorOut = err ?: @"小红书 MMKV 写入前往返校验失败";
        return NO;
    }
    *newRepOut = newRep;
    *newMmkvOut = newMmkv;
    *newCrcOut = newCrc;
    return YES;
}

static void XHSRestoreFiles(NSString *repPath, NSString *mmkvPath, NSString *crcPath,
                            NSData *repRaw, NSData *mmkvRaw, NSData *crcRaw) {
    ZBWritePreserve(repPath, repRaw, nil);
    ZBWritePreserve(mmkvPath, mmkvRaw, nil);
    ZBWritePreserve(crcPath, crcRaw, nil);
}

typedef NS_ENUM(NSInteger, XHSCommitStatus) {
    XHSCommitOK = 0,
    XHSCommitWriteFailed,   ///< 写入或回读字节校验失败（已回滚）
    XHSCommitNotEffective,  ///< 已写入但重新解析后玻璃未生效（已回滚）
};

/// 写入三份文件 → 回读字节校验 → 重新解析做语义校验（开关与折叠机型命中）；任一失败回滚到原始字节。
static XHSCommitStatus XHSCommitConfig(NSString *repPath, NSString *mmkvPath, NSString *crcPath,
                                       NSData *repRaw, NSData *mmkvRaw, NSData *crcRaw,
                                       NSData *newRep, NSData *newMmkv, NSData *newCrc,
                                       NSDictionary *profile, NSString *matchName,
                                       BOOL expectEnabled) {
    BOOL ok = ZBWritePreserve(repPath, newRep, nil)
           && ZBWritePreserve(mmkvPath, newMmkv, nil)
           && ZBWritePreserve(crcPath, newCrc, nil);
    BOOL verify = ok
        && [ZBReadData(repPath, nil) isEqualToData:newRep]
        && [ZBReadData(mmkvPath, nil) isEqualToData:newMmkv]
        && [ZBReadData(crcPath, nil) isEqualToData:newCrc];
    if (!verify) {
        XHSRestoreFiles(repPath, mmkvPath, crcPath, repRaw, mmkvRaw, crcRaw);
        return XHSCommitWriteFailed;
    }
    // 写入后语义校验：重新解析落盘内容，确认开启/关闭结果与预期一致。
    id writtenRep = [NSJSONSerialization JSONObjectWithData:newRep options:0 error:nil];
    NSMutableDictionary *writtenMmkv = nil;
    BOOL effective = NO;
    BOOL parsed = NO;
    if ([writtenRep isKindOfClass:NSDictionary.class] && RGMMKVDecode(newMmkv, newCrc, &writtenMmkv, nil)) {
        parsed = YES;
        effective = XHSEvaluateEnabled(writtenRep, writtenMmkv, profile, matchName, NULL, NULL, NULL, NULL);
    }
    BOOL semanticOK = parsed && (expectEnabled ? effective : !effective);
    if (!semanticOK) {
        XHSRestoreFiles(repPath, mmkvPath, crcPath, repRaw, mmkvRaw, crcRaw);
        return XHSCommitNotEffective;
    }
    return XHSCommitOK;
}

+ (nullable NSDictionary *)profileForMode:(NSInteger)mode {
    NSString *name = (mode == 1) ? @"XHS-phone-profile" : @"XHS-activation-profile";
    NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"json"];
    if (!path) return nil;
    NSData *d = [NSData dataWithContentsOfFile:path];
    id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

+ (void)unlockLegacyLocks {
    NSMutableString *log = [NSMutableString string];
    ZBBackend *be = [ZBBackend shared];
    // 只用快速通道，避免小红书未安装时启动触发 20 秒 inode 扫描。
    NSString *container = [be fastContainerForBundle:kXHSBundle log:log];
    if (!container) return;
    NSString *repPath = nil, *mmkvPath = nil, *crcPath = nil;
    XHSConfigPaths(container, &repPath, &mmkvPath, &crcPath);
    [be grantAccess:[repPath stringByDeletingLastPathComponent]];
    [be grantAccess:[mmkvPath stringByDeletingLastPathComponent]];
    if (!XHSAnyConfigLocked(repPath, mmkvPath, crcPath)) return;
    XHSSetConfigLocked(repPath, mmkvPath, crcPath, NO, log);
    [log appendString:@"已解除旧版本留下的小红书配置锁定\n"];
    ZBDebugLog(@"xhs legacy lock released: %@", log);
}

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    [log appendString:@"正在定位小红书数据目录…\n"];
    NSString *container = XHSContainerWithGrant(log);
    if (!container) return ZBRes(NO, @"未找到小红书，请先安装并打开一次，再刷新。", log, @{});
    NSString *repPath = nil, *mmkvPath = nil, *crcPath = nil;
    XHSConfigPaths(container, &repPath, &mmkvPath, &crcPath);
    if (XHSAnyConfigLocked(repPath, mmkvPath, crcPath)) {
        [log appendString:@"检测到旧版本留下的配置锁定，正在解除以恢复小红书读取…\n"];
        XHSSetConfigLocked(repPath, mmkvPath, crcPath, NO, log);
    }
    [log appendString:@"配置锁定：未锁定（保持可读写，确保小红书能正常加载 MMKV）\n"];
    [log appendFormat:@"配置 JSON：%@\n", ZBFileExists(repPath) ? @"存在" : @"缺失"];
    [log appendFormat:@"MMKV：%@ / 校验：%@\n", ZBFileExists(mmkvPath) ? @"存在" : @"缺失", ZBFileExists(crcPath) ? @"存在" : @"缺失"];
    NSDictionary *rep = nil;
    NSData *repData = ZBReadData(repPath, nil);
    if (repData) {
        id obj = [NSJSONSerialization JSONObjectWithData:repData options:0 error:nil];
        if ([obj isKindOfClass:NSDictionary.class]) rep = obj;
    }
    NSMutableDictionary *mmkv = nil;
    NSString *err = nil;
    NSData *md = ZBReadData(mmkvPath, nil), *cd = ZBReadData(crcPath, nil);
    BOOL decoded = md && cd && RGMMKVDecode(md, cd, &mmkv, &err);
    if (rep) [log appendFormat:@"JSON 条目：%lu\n", (unsigned long)rep.count];
    if (!rep) [log appendString:@"JSON 解析失败\n"];
    if (decoded) [log appendFormat:@"MMKV 条目：%lu\n", (unsigned long)mmkv.count];
    else [log appendFormat:@"MMKV 解析失败：%@\n", err ?: @"文件缺失"];
    BOOL hasBackup = ZBFileExists([ZBBackupDir(@"XHS") stringByAppendingPathComponent:@"state.plist"]);
    [log appendFormat:@"原始备份：%@\n", hasBackup ? @"存在" : @"无"];

    // 真实状态校验：实际读取 JSON / MMKV 来判断玻璃是否生效，而不是只看本工具保存的开关偏好。
    BOOL on = NO;
    BOOL expectedOn = [NSUserDefaults.standardUserDefaults boolForKey:@"ZBEnabled_xhs"];
    NSString *ident = XHSDeviceIdentifier();
    NSDictionary *profile = [self profileForMode:1] ?: [self profileForMode:0];
    if (rep && decoded && profile) {
        NSString *modelName = nil;
        NSString *matchName = XHSMatchName(profile, ident, &modelName);
        NSString *writePrefix = XHSFamilyPrefix(ident);
        BOOL jm = NO, jModel = NO, mm = NO, mModel = NO;
        on = XHSEvaluateEnabled(rep, mmkv, profile, matchName, &jm, &jModel, &mm, &mModel);
        [log appendFormat:@"当前机型：%@（标识 %@，折叠匹配名 %@，写入前缀 %@）\n",
            modelName ?: ident, ident, matchName, writePrefix];
        [log appendFormat:@"实际状态：JSON 主开关=%@ 机型命中=%@；MMKV 主开关=%@ 机型命中=%@\n",
            jm ? @"开" : @"关", jModel ? @"是" : @"否", mm ? @"开" : @"关", mModel ? @"是" : @"否"];
        [log appendFormat:@"结论：%@\n", on ? @"液态玻璃已生效" : @"液态玻璃未生效"];
        if (expectedOn && !on) {
            [log appendString:@"回写检测：本工具上次记录为已开启，但小红书当前配置未生效——配置可能已被小红书写回、或来自另一次安装\n"];
        }
    }
    NSMutableDictionary *info = [@{
        @"container": container,
        @"jsonReadable": @(rep != nil),
        @"mmkvReadable": @(decoded),
        @"canRestore": @(hasBackup),
        @"locked": @NO,
    } mutableCopy];
    if (profile && rep && decoded) {
        info[@"enabled"] = @(on);
        info[@"rewritten"] = @(expectedOn && !on);
    }
    NSString *message;
    if (!rep || !decoded) {
        if (!decoded && err.length) {
            message = [NSString stringWithFormat:@"小红书配置无法读取：%@", err];
        } else if (!rep) {
            message = @"小红书配置无法读取：JSON 解析失败";
        } else {
            message = @"小红书配置无法读取，请先打开小红书一次，再完全退出后重试";
        }
    } else if (on) {
        message = @"小红书液态玻璃已开启";
    } else {
        message = expectedOn ? @"小红书当前未开启：配置可能已被小红书写回，可重新开启" : @"小红书液态玻璃未开启";
    }
    return ZBRes((rep != nil) && decoded, message, log, info);
}

+ (ZBResult *)applyMode:(NSInteger)mode log:(NSMutableString *)log {
    [log appendFormat:@"正在写入小红书液态玻璃（%@）…\n", mode == 1 ? @"直板优化版" : @"全局版"];
    NSDictionary *profile = [self profileForMode:mode];
    if (!profile) return ZBRes(NO, @"小红书模式配置缺失，无法执行", log, @{});
    NSDictionary *booleans = [profile[@"booleans"] isKindOfClass:NSDictionary.class] ? profile[@"booleans"] : nil;
    NSString *modelKey = [profile[@"modelKey"] isKindOfClass:NSString.class] ? profile[@"modelKey"] : nil;
    NSString *cacheKey = [profile[@"cacheKey"] isKindOfClass:NSString.class] ? profile[@"cacheKey"] : nil;
    if (!booleans.count || !modelKey.length || !cacheKey.length) {
        return ZBRes(NO, @"小红书模式配置结构不符合已验证格式", log, @{});
    }

    NSString *container = XHSContainerWithGrant(log);
    if (!container) return ZBRes(NO, @"未找到小红书，请先安装并打开一次，再刷新。", log, @{});
    NSString *versionErr = nil;
    if (!XHSVerifyRecentLaunchVersion(container, log, &versionErr)) {
        return ZBRes(NO, versionErr ?: @"小红书最近运行版本核验未通过，尚未写入", log, @{});
    }
    NSString *repPath = nil, *mmkvPath = nil, *crcPath = nil;
    XHSConfigPaths(container, &repPath, &mmkvPath, &crcPath);
    NSData *repRaw = nil, *mmkvRaw = nil, *crcRaw = nil;
    NSMutableDictionary *rep = nil, *mmkv = nil;
    NSString *loadErr = nil;
    if (!XHSLoadConfig(container, log, &repRaw, &mmkvRaw, &crcRaw, &rep, &mmkv, &loadErr)) {
        return ZBRes(NO, loadErr, log, @{});
    }

    // 当前机型：ident 取 hw.machine（iPhone18,1）；matchName 对应小红书的 machineModelName。
    NSString *ident = XHSDeviceIdentifier();
    NSString *modelName = nil;
    NSString *matchName = XHSMatchName(profile, ident, &modelName);
    // 写入配置统一用家族通用前缀（iPhone / iPad / iPod），不写具体机型名，避免锁死机型：
    // 应用里 isFoldable 用 [XYDevice.machineModelName hasPrefix:数组项] 匹配，通用前缀对所有同家族设备生效。
    NSString *writePrefix = XHSFamilyPrefix(ident);
    [log appendFormat:@"机型 %@ → %@（折叠匹配名 %@，写入通用前缀 %@）\n",
        ident, modelName ?: @"未映射", matchName, writePrefix];

    // 1) 布尔开关（含缓存键）
    NSMutableDictionary *allBools = [booleans mutableCopy];
    allBools[cacheKey] = @YES;
    NSUInteger trueCount = 0;
    for (NSString *key in allBools) {
        NSNumber *num = [allBools[key] isKindOfClass:NSNumber.class] ? allBools[key] : @YES;
        BOOL on = num.boolValue;
        if (on) trueCount++;
        rep[key] = @(on);
        uint8_t b = on ? 1 : 0;
        mmkv[key] = [NSData dataWithBytes:&b length:1];
    }

    // 2) 机型数组：representation JSON 写原生字符串数组，MMKV 写 NSKeyedArchiver 归档。
    //    合并 JSON 与 MMKV 里已有的合法条目，再追加：家族通用前缀（iPhone / iPad / iPod）、
    //    profile 映射出的具体机型名（如 iPhone 17 Pro，与 Red Glass 一致，兼容可能存在的精确匹配）、
    //    以及设备标识（iPhone18,1，未映射机型的回退匹配项）。
    NSMutableArray<NSString *> *models = XHSFilteredModelList(rep[modelKey], nil);
    for (NSString *entry in XHSFilteredModelList(XHSUnarchiveArray(mmkv[modelKey]), nil)) {
        if (![models containsObject:entry]) [models addObject:entry];
    }
    NSArray<NSString *> *desiredModels = @[writePrefix ?: @"iPhone", matchName ?: @"", ident ?: @""];
    for (NSString *entry in desiredModels) {
        if (![entry isKindOfClass:NSString.class] || entry.length == 0 || entry.length >= kXHSMaxModelLength) continue;
        if ([models containsObject:entry]) continue;
        while (models.count >= 64) [models removeLastObject];
        [models addObject:entry];
    }
    if (models.count > 64) [models removeObjectsInRange:NSMakeRange(64, models.count - 64)];
    NSError *archErr = nil;
    NSData *arch = XHSArchiveObject(models, &archErr);
    if (!arch) {
        [log appendFormat:@"机型列表归档失败：%@\n", ZBErrText(archErr)];
        return ZBRes(NO, @"机型列表无法编码，未进行修改", log, @{});
    }
    rep[modelKey] = [models copy];
    mmkv[modelKey] = arch;
    [log appendFormat:@"机型数组（%@）：%@\n", modelKey, [models componentsJoinedByString:@", "]];

    // 3) 编码 JSON 与 MMKV（含往返校验）
    NSData *newRep = nil, *newMmkv = nil, *newCrc = nil;
    NSString *encErr = nil;
    if (!XHSEncodeConfig(rep, mmkv, mmkvRaw, crcRaw, log, &newRep, &newMmkv, &newCrc, &encErr)) {
        return ZBRes(NO, encErr, log, @{});
    }

    // 4) 首次备份原始三份文件；若备份来自另一次安装（容器 UUID 变化），归档旧备份并重新建立基线
    NSString *statePath = [ZBBackupDir(@"XHS") stringByAppendingPathComponent:@"state.plist"];
    if (ZBFileExists(statePath)) {
        NSDictionary *oldState = [NSDictionary dictionaryWithContentsOfFile:statePath];
        NSString *savedContainer = [oldState isKindOfClass:NSDictionary.class] ? oldState[@"container"] : nil;
        if (![savedContainer isKindOfClass:NSString.class] || ![savedContainer isEqualToString:container]) {
            XHSArchiveStaleState(log);
        }
    }
    if (!ZBFileExists(statePath)) {
        NSDictionary *state = @{
            @"container": container,
            @"created": ZBTimestamp(),
            @"mode": @(mode),
            @"representation": repRaw,
            @"mmkv": mmkvRaw,
            @"crc": crcRaw,
        };
        NSData *sd = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (!sd || ![sd writeToFile:statePath atomically:YES]) {
            return ZBRes(NO, @"无法保存小红书原始设置，已停止修改", log, @{});
        }
        [log appendString:@"已保存原始 JSON / MMKV / 校验文件备份\n"];
    } else {
        [log appendString:@"沿用首次保存的原始备份\n"];
    }

    // 5) 解除旧版本锁定（若有）→ 写入 + 回读字节校验 + 生效校验；不再锁定文件，
    //    否则小红书无法以读写方式打开 MMKV，会导致配置加载失败、玻璃效果消失。
    BOOL wasLocked = XHSAnyConfigLocked(repPath, mmkvPath, crcPath);
    if (wasLocked) [log appendString:@"检测到旧版本配置锁定，先解除锁定后写入\n"];
    XHSSetConfigLocked(repPath, mmkvPath, crcPath, NO, log);

    // 写入前确认三份配置自读取后没有被改动：若小红书仍在运行并回写 MMKV，直接中止，避免“写完就被覆盖”。
    if (!XHSConfigStillMatches(repPath, mmkvPath, crcPath, repRaw, mmkvRaw, crcRaw)) {
        [log appendString:@"配置在写入前发生变化，可能未完全退出小红书，已中止写入\n"];
        return ZBRes(NO, @"小红书配置正在变化，请彻底退出小红书（后台也划掉）后重试", log, @{});
    }

    XHSCommitStatus status = XHSCommitConfig(repPath, mmkvPath, crcPath,
                                             repRaw, mmkvRaw, crcRaw,
                                             newRep, newMmkv, newCrc,
                                             profile, matchName, YES);
    if (status != XHSCommitOK) {
        if (status == XHSCommitWriteFailed) {
            return ZBRes(NO, @"小红书写入失败，已回滚本次修改", log, @{});
        }
        return ZBRes(NO, @"小红书配置写入后未通过生效校验，已回滚本次修改", log, @{});
    }
    [log appendFormat:@"写入后校验：已生效（折叠匹配名 %@，写入通用前缀 %@）\n", matchName, writePrefix];
    [log appendString:@"配置保持可读写（不锁定文件，确保小红书能正常加载 MMKV）\n"];
    [log appendFormat:@"已写入 %lu 个布尔键（其中 %lu 个开启），机型数组 %@\n",
        (unsigned long)allBools.count, (unsigned long)trueCount, models];
    NSString *msg = mode == 1 ? @"已写入小红书直板优化配置，请完全退出小红书后重新打开" : @"已写入小红书全局配置，请完全退出小红书后重新打开";
    return ZBRes(YES, msg, log, @{
        @"container": container,
        @"mode": @(mode),
        @"trueCount": @(trueCount),
        @"model": modelName ?: ident,
        @"foldPrefix": writePrefix,
        @"enabled": @YES,
        @"locked": @NO,
    });
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    [log appendString:@"正在恢复小红书原始配置…\n"];
    NSString *container = XHSContainerWithGrant(log);
    if (!container) return ZBRes(NO, @"未找到小红书，请先安装并打开一次，再刷新。", log, @{});
    NSString *statePath = [ZBBackupDir(@"XHS") stringByAppendingPathComponent:@"state.plist"];
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:statePath];
    if (![state isKindOfClass:NSDictionary.class]) return ZBRes(NO, @"尚未保存小红书原始设置", log, @{});
    NSString *sc = state[@"container"];
    if (![sc isKindOfClass:NSString.class] || ![sc isEqualToString:container]) {
        // 备份属于旧安装：不能把旧安装的字节写进新容器。归档旧备份并视为“当前安装保持默认状态”，
        // 避免开关永远卡在开启、无法关闭。
        XHSArchiveStaleState(log);
        [log appendString:@"当前容器与原始备份不一致，已归档旧备份；不对当前安装写入旧数据\n"];
        return ZBRes(YES, @"检测到小红书已重新安装，旧备份已归档；当前安装保持现状", log, @{@"container": container});
    }
    NSData *repRaw = state[@"representation"], *mmkvRaw = state[@"mmkv"], *crcRaw = state[@"crc"];
    if (![repRaw isKindOfClass:NSData.class] || ![mmkvRaw isKindOfClass:NSData.class] || ![crcRaw isKindOfClass:NSData.class]) {
        return ZBRes(NO, @"小红书原始备份格式无效", log, @{});
    }
    NSString *repPath = nil, *mmkvPath = nil, *crcPath = nil;
    XHSConfigPaths(container, &repPath, &mmkvPath, &crcPath);
    BOOL wasLocked = XHSAnyConfigLocked(repPath, mmkvPath, crcPath);
    if (wasLocked) [log appendString:@"检测到旧版本配置锁定，先解除锁定还原\n"];
    XHSSetConfigLocked(repPath, mmkvPath, crcPath, NO, log);
    BOOL ok = ZBWritePreserve(repPath, repRaw, nil)
          && ZBWritePreserve(mmkvPath, mmkvRaw, nil)
          && ZBWritePreserve(crcPath, crcRaw, nil);
    BOOL verify = ok
        && [ZBReadData(repPath, nil) isEqualToData:repRaw]
        && [ZBReadData(mmkvPath, nil) isEqualToData:mmkvRaw]
        && [ZBReadData(crcPath, nil) isEqualToData:crcRaw];
    [log appendFormat:@"恢复三份文件：%@\n", verify ? @"成功" : @"失败"];
    if (!verify) {
        return ZBRes(NO, @"小红书原始设置恢复失败", log, @{});
    }
    return ZBRes(YES, @"已恢复小红书原始设置，请完全退出小红书后重新打开", log, @{@"container": container});
}

+ (ZBResult *)disableLog:(NSMutableString *)log {
    [log appendString:@"正在写入小红书关闭配置（无原始备份兜底）…\n"];
    NSString *container = XHSContainerWithGrant(log);
    if (!container) return ZBRes(NO, @"未找到小红书，请先安装并打开一次，再刷新。", log, @{});
    NSDictionary *profile = [self profileForMode:1] ?: [self profileForMode:0];
    if (!profile) return ZBRes(NO, @"小红书模式配置缺失，无法执行", log, @{});
    NSString *modelKey = [profile[@"modelKey"] isKindOfClass:NSString.class] ? profile[@"modelKey"] : nil;
    if (!modelKey.length) return ZBRes(NO, @"小红书模式配置结构不符合已验证格式", log, @{});

    NSString *repPath = nil, *mmkvPath = nil, *crcPath = nil;
    XHSConfigPaths(container, &repPath, &mmkvPath, &crcPath);
    NSData *repRaw = nil, *mmkvRaw = nil, *crcRaw = nil;
    NSMutableDictionary *rep = nil, *mmkv = nil;
    NSString *loadErr = nil;
    if (!XHSLoadConfig(container, log, &repRaw, &mmkvRaw, &crcRaw, &rep, &mmkv, &loadErr)) {
        return ZBRes(NO, loadErr, log, @{});
    }

    NSString *ident = XHSDeviceIdentifier();
    NSString *modelName = nil;
    NSString *matchName = XHSMatchName(profile, ident, &modelName);
    [log appendFormat:@"机型 %@ → %@（移除命中当前机型的折叠条目，按 %@ 匹配）\n", ident, modelName ?: @"未映射", matchName];

    // JSON 机型数组：移除会让当前机型命中折叠判定的条目（含 iPhone 等通用前缀），保留其它无关条目。
    rep[modelKey] = [XHSFilteredModelList(rep[modelKey], matchName) copy];

    // MMKV 机型数组：NSKeyedArchiver 归档，同样移除匹配条目。
    NSMutableArray<NSString *> *mmkvModels = XHSFilteredModelList(XHSUnarchiveArray(mmkv[modelKey]), matchName);
    NSError *archErr = nil;
    NSData *arch = XHSArchiveObject(mmkvModels, &archErr);
    if (!arch) {
        [log appendFormat:@"机型列表归档失败：%@\n", ZBErrText(archErr)];
        return ZBRes(NO, @"机型列表无法编码，未进行修改", log, @{});
    }
    mmkv[modelKey] = arch;

    // 主开关写关闭值，确保各页面玻璃一并关闭。
    rep[@"ios_liquid_glass_enable"] = @NO;
    uint8_t zero = 0;
    mmkv[@"ios_liquid_glass_enable"] = [NSData dataWithBytes:&zero length:1];

    NSData *newRep = nil, *newMmkv = nil, *newCrc = nil;
    NSString *encErr = nil;
    if (!XHSEncodeConfig(rep, mmkv, mmkvRaw, crcRaw, log, &newRep, &newMmkv, &newCrc, &encErr)) {
        return ZBRes(NO, encErr, log, @{});
    }

    BOOL wasLocked = XHSAnyConfigLocked(repPath, mmkvPath, crcPath);
    if (wasLocked) [log appendString:@"检测到旧版本配置锁定，先解除锁定后写入关闭配置\n"];
    XHSSetConfigLocked(repPath, mmkvPath, crcPath, NO, log);

    XHSCommitStatus status = XHSCommitConfig(repPath, mmkvPath, crcPath,
                                             repRaw, mmkvRaw, crcRaw,
                                             newRep, newMmkv, newCrc,
                                             profile, matchName, NO);
    [log appendFormat:@"写入并校验关闭状态：%@\n", status == XHSCommitOK ? @"成功" : @"失败"];
    if (status != XHSCommitOK) {
        return ZBRes(NO, @"小红书关闭配置写入失败，已回滚本次修改", log, @{});
    }
    return ZBRes(YES, @"已写入小红书关闭配置（未找到原始备份）", log, @{
        @"container": container,
        @"enabled": @NO,
    });
}

@end
