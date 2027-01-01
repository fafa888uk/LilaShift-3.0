#import "ZBJDStore.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <TargetConditionals.h>

#define GLText(x) (x)

static NSArray<NSString *> *JDFiles(void) {
    return @[@"Library/Caches/JDUCTheme/JDThemeAssistant_currentCustomThemeInfo.plist",
             @"Library/Caches/JDMobileConfig/JDMobileConfigFile.plist",
             @"Library/Preferences/com.360buy.jdmobile.plist"];
}
static NSArray<NSArray<NSArray<NSString *> *> *> *JDTargets(void) {
    return @[@[@[@"result",@"navType"],@[@"result",@"navStyle"],@[@"result",@"nextNavType"],@[@"result",@"nextNavStyle"]],
             @[@[@"GlassEffectAdapter",@"Switch",@"enable"],@[@"JDTabBar",@"AINavStartVersion",@"value"]],
             @[@[@"JDTabBar_theme_nextNavType",@"nextNavType"],@[@"JDTabBar_theme_nextNavType",@"nextNavStyle"]]];
}
static NSDictionary *JDFailure(NSString *message) { return @{@"ok":@NO,@"message":message?:GLText(@"京东操作失败")}; }
static NSString *JDIdentity(NSString *root) { return [root hasPrefix:@"/private/var/"]?[root substringFromIndex:8]:root; }
static NSString *JDNormalize(NSString *root) {
    if(!root.length)return nil;
    if([root hasSuffix:@"/"])root=[root substringToIndex:root.length-1];
#if JD_GLASS_TESTING
    if([root isEqual:NSProcessInfo.processInfo.environment[@"JD_GLASS_FIXTURE"]])return root;
#endif
    for(NSString *prefix in @[@"/private/var/mobile/Containers/Data/Application/",@"/var/mobile/Containers/Data/Application/"]) {
        if(![root hasPrefix:prefix])continue;
        NSString *uuid=[root substringFromIndex:prefix.length];
        if(uuid.length==36 && [[NSUUID alloc] initWithUUIDString:uuid])return root;
    }
    return nil;
}
static BOOL JDSafePath(NSString *root,NSString *path) {
    if(![path hasPrefix:[root stringByAppendingString:@"/"]])return NO;
    NSString *cursor=root;struct stat st;
    if(lstat(root.fileSystemRepresentation,&st)||!S_ISDIR(st.st_mode))return NO;
    for(NSString *part in [[path substringFromIndex:root.length+1] pathComponents]) {
        cursor=[cursor stringByAppendingPathComponent:part];
        if(lstat(cursor.fileSystemRepresentation,&st)||S_ISLNK(st.st_mode))return NO;
    }
    return YES;
}
static NSData *JDRead(NSString *root,NSString *relative) {
    NSString *path=[root stringByAppendingPathComponent:relative];struct stat st;
    if(!JDSafePath(root,path)||lstat(path.fileSystemRepresentation,&st)||!S_ISREG(st.st_mode)||st.st_size<0||st.st_size>16*1024*1024)return nil;
    return [NSData dataWithContentsOfFile:path];
}
static NSMutableDictionary *JDDecode(NSData *data,NSPropertyListFormat *format) {
    id value=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers format:format error:NULL]:nil;
    return [value isKindOfClass:NSMutableDictionary.class]?value:nil;
}
static id JDGet(NSDictionary *root,NSArray<NSString *> *path) {
    id cursor=root;for(NSString *key in path){if(![cursor isKindOfClass:NSDictionary.class])return nil;cursor=cursor[key];}return cursor;
}
static BOOL JDSet(NSMutableDictionary *root,NSArray<NSString *> *path,id value,NSDictionary *original) {
    NSMutableDictionary *cursor=root;NSMutableArray *parents=[NSMutableArray arrayWithObject:root];
    id old=original;
    for(NSUInteger i=0;i+1<path.count;i++) {
        NSString *key=path[i];id next=cursor[key];
        if(next&&![next isKindOfClass:NSMutableDictionary.class])return NO;
        if(!next){next=[NSMutableDictionary dictionary];cursor[key]=next;}
        cursor=next;[parents addObject:cursor];
    }
    NSString *leaf=path.lastObject;if(value)cursor[leaf]=value;else [cursor removeObjectForKey:leaf];
    // 恢复时只清理本工具创建且仍为空的父节点，保留后续新增配置。
    if(!value&&original)for(NSInteger i=(NSInteger)path.count-2;i>=0;i--) {
        NSArray *prefix=[path subarrayWithRange:NSMakeRange(0,(NSUInteger)i+1)];
        if(!JDGet(old,prefix)&&[parents[(NSUInteger)i+1] count]==0)[parents[(NSUInteger)i] removeObjectForKey:path[(NSUInteger)i]];
    }
    return YES;
}
static NSString *JDVersion(NSDictionary *prefs) {
    for(NSString *key in @[@"com.jd.kll.appVersion",@"JDFireHistoryVersionKey",@"JMAclientVersion_JMA",@"reactlastappversion"]) {
        id value=prefs[key];if(![value isKindOfClass:NSString.class])continue;
        NSString *version=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        // 版本来自京东用户分区偏好，只接受可参与原生版本比较的数字分段。
        if(!version.length||version.length>64)continue;
        NSArray<NSString *> *parts=[version componentsSeparatedByString:@"."];
        if(parts.count<2||parts.count>4)continue;
        BOOL valid=YES;
        NSCharacterSet *invalid=[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet;
        for(NSString *part in parts)if(!part.length||[part rangeOfCharacterFromSet:invalid].location!=NSNotFound){valid=NO;break;}
        if(valid)return version;
    }
    return nil;
}
NSString *ZBJDBackupRoot(void) {
#if JD_GLASS_TESTING
    NSString *fixture=NSProcessInfo.processInfo.environment[@"JD_GLASS_BACKUP_ROOT"];if(fixture.length)return fixture;
#endif
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"Backups/JD"];
}
static NSString *JDBaseline(NSString *root) {
    NSData *data=[JDIdentity(root) dataUsingEncoding:NSUTF8StringEncoding];unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);NSMutableString *name=[NSMutableString string];
    for(NSUInteger i=0;i<sizeof(hash);i++)[name appendFormat:@"%02x",hash[i]];
    return [[ZBJDBackupRoot() stringByAppendingPathComponent:@"OriginalSettings"] stringByAppendingPathComponent:[name stringByAppendingString:@".plist"]];
}
static BOOL JDSave(NSDictionary *record,NSString *path) {
    if(![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL])return NO;
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    return data&&[data writeToFile:path options:NSDataWritingAtomic error:NULL];
}
static NSDictionary *JDWithRoot(NSString *container,NSDictionary *(^operation)(NSString *)) {
    NSString *root=JDNormalize(container);if(!root)return JDFailure(GLText(@"京东数据容器路径无效"));
    NSString *method=nil;int64_t token=[ZBBackend.shared grantAccess:root];
    if(token<0)return JDFailure([NSString stringWithFormat:GLText(@"未取得京东文件访问权限。请检查连接设置里的 App Groups 或设备文件访问通道。%@"),method.length?[@"\n" stringByAppendingString:method]:@""]);
    @try{return operation(root);}@finally{[ZBBackend.shared releaseAccess:token];}
}
NSDictionary *ZBJDDiscover(void) {
    NSMutableString *diag=[NSMutableString string];NSString *root=[ZBBackend.shared containerForBundle:@"com.360buy.jdmobile" log:diag];NSString *diagnostic=diag;
    return @{@"ok":@(root.length>0),@"container":root?:@"",@"diagnostic":diagnostic?:@""};
}
NSDictionary *ZBJDInspect(NSString *container) {
    return JDWithRoot(container,^NSDictionary *(NSString *root){
        NSMutableArray *files=[NSMutableArray array];
        for(NSString *relative in JDFiles()) {
            NSDictionary *file=JDDecode(JDRead(root,relative),NULL);
            if(!file)return JDFailure(GLText(@"京东配置无法读取，请先打开京东首页一次，再完全退出后刷新"));
            [files addObject:file];
        }
        if(![files[0][@"result"] isKindOfClass:NSDictionary.class]||![files[1][@"JDTabBar"] isKindOfClass:NSDictionary.class])return JDFailure(GLText(@"京东主题或灰度结构不兼容，未进行修改"));
        NSString *version=JDVersion(files[2]);
        BOOL glass=[JDGet(files[1],@[@"GlassEffectAdapter",@"Switch",@"enable"]) isEqual:@"1"];
        BOOL startup=version&&[JDGet(files[1],@[@"JDTabBar",@"AINavStartVersion",@"value"]) isEqual:version];
        return @{@"ok":@YES,@"container":root,@"version":version?:GLText(@"未知"),@"versionReadable":@(version!=nil),@"enabled":@(glass&&startup),@"glassGate":@(glass),@"startupOverride":@(startup),
                 @"canRestore":@([NSFileManager.defaultManager fileExistsAtPath:JDBaseline(root)])};
    });
}
static BOOL JDSetImmutable(NSString *path,BOOL locked) {
    struct stat st;if(lstat(path.fileSystemRepresentation,&st)||S_ISLNK(st.st_mode))return NO;
    u_int flags=locked?(st.st_flags|UF_IMMUTABLE):(st.st_flags&~UF_IMMUTABLE);
    return flags==st.st_flags||chflags(path.fileSystemRepresentation,flags)==0;
}
static BOOL JDUnlockConfig(NSString *path) {
    return JDSetImmutable(path.stringByDeletingLastPathComponent,NO)&&JDSetImmutable(path,NO);
}
static BOOL JDWrite(NSData *data,NSString *root,NSString *relative,BOOL rollback) {
    NSString *path=[root stringByAppendingPathComponent:relative];if(!JDSafePath(root,path))return NO;
    if([relative isEqual:JDFiles()[1]]&&!JDUnlockConfig(path))return NO;
#if JD_GLASS_TESTING
    NSString *fail=NSProcessInfo.processInfo.environment[@"JD_GLASS_FAIL_WRITE_SUFFIX"];
    if(!rollback&&fail.length&&[relative hasSuffix:fail])return NO;
#endif
    NSDictionary *attributes=[NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
    if(!attributes||![data writeToFile:path options:NSDataWritingAtomic error:NULL])return NO;
    NSMutableDictionary *kept=[NSMutableDictionary dictionary];
    if(attributes[NSFilePosixPermissions])kept[NSFilePosixPermissions]=attributes[NSFilePosixPermissions];
#if TARGET_OS_IPHONE
    if(attributes[NSFileProtectionKey])kept[NSFileProtectionKey]=attributes[NSFileProtectionKey];
#endif
    return [NSFileManager.defaultManager setAttributes:kept ofItemAtPath:path error:NULL]&&[JDRead(root,relative) isEqual:data];
}
static NSDictionary *JDChange(NSString *container,BOOL enabled,BOOL restore) {
    return JDWithRoot(container,^NSDictionary *(NSString *root){
        NSArray *paths=JDFiles();NSMutableArray *raw=[NSMutableArray array],*files=[NSMutableArray array],*formats=[NSMutableArray array];
        for(NSString *relative in paths) {
            NSData *data=JDRead(root,relative);NSPropertyListFormat format=NSPropertyListBinaryFormat_v1_0;
            NSMutableDictionary *file=JDDecode(data,&format);
            if(!file)return JDFailure(GLText(@"京东配置无法解析，未进行修改"));
            [raw addObject:data];[files addObject:file];[formats addObject:@(format)];
        }
        NSString *version=JDVersion(files[2]);
        if(enabled&&!restore&&!version)return JDFailure(GLText(@"无法从京东数据目录读取有效版本号，请先打开京东一次并完全退出后重试"));
        if(![files[0][@"result"] isKindOfClass:NSDictionary.class]||![files[1][@"JDTabBar"] isKindOfClass:NSDictionary.class])return JDFailure(GLText(@"京东主题或灰度结构不兼容"));
        NSString *baseline=JDBaseline(root);NSDictionary *original=[NSDictionary dictionaryWithContentsOfFile:baseline];
        if(!original&&[NSFileManager.defaultManager fileExistsAtPath:baseline])return JDFailure(GLText(@"京东原始备份已损坏，未进行修改"));
        if(restore&&!original)return JDFailure(GLText(@"尚未保存京东原始设置"));
        if(!original) {
            original=@{@"container":JDIdentity(root),@"files":raw};
            if(!JDSave(original,baseline))return JDFailure(GLText(@"无法保存京东原始设置，已停止修改"));
        }
        NSArray *saved=original[@"files"];
        if(![original[@"container"] isEqual:JDIdentity(root)]||![saved isKindOfClass:NSArray.class]||saved.count!=3)return JDFailure(GLText(@"京东原始备份无效"));
        NSNumber *navType=enabled?@1:@0;
        NSArray *values=@[@[navType,@0,navType,@0],@[(enabled?@"1":@"0"),(enabled?version:@"0.0.0")],@[navType,@0]];
        NSMutableArray *output=[NSMutableArray array];
        for(NSUInteger i=0;i<paths.count;i++) {
            if(![saved[i] isKindOfClass:NSData.class])return JDFailure(GLText(@"京东原始备份格式无效"));
            NSDictionary *old=JDDecode(saved[i],NULL);if(!old)return JDFailure(GLText(@"京东原始备份无法解析"));
            NSArray *targets=JDTargets()[i];
            for(NSUInteger j=0;j<targets.count;j++) {
                id value=restore?JDGet(old,targets[j]):values[i][j];
                if(!JDSet(files[i],targets[j],value,restore?old:nil))return JDFailure(GLText(@"京东目标配置类型不兼容，未进行修改"));
            }
            NSData *data=[NSPropertyListSerialization dataWithPropertyList:files[i] format:[formats[i] integerValue] options:0 error:NULL];
            if(!data)return JDFailure(GLText(@"京东配置无法编码，未进行修改"));[output addObject:data];
        }
        NSString *history=[[ZBJDBackupRoot() stringByAppendingPathComponent:@"History"] stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".plist"]];
        if(!JDSave(@{@"container":JDIdentity(root),@"files":raw},history))return JDFailure(GLText(@"京东操作备份失败"));
        for(NSUInteger i=0;i<paths.count;i++)if(![JDRead(root,paths[i]) isEqual:raw[i]])return JDFailure(GLText(@"京东正在更新文件，请完全退出后重试"));
        for(NSUInteger i=0;i<paths.count;i++) {
            if([output[i] isEqual:raw[i]])continue;
            if(!JDWrite(output[i],root,paths[i],NO)) {
                BOOL recovered=YES;for(NSUInteger j=0;j<=i;j++)if(!JDWrite(raw[j],root,paths[j],YES))recovered=NO;
                return JDFailure(recovered?GLText(@"京东写入失败，已回滚本次修改"):GLText(@"京东写入失败，请从操作备份恢复文件"));
            }
        }
        NSString *config=[root stringByAppendingPathComponent:paths[1]];
        if(enabled&&!restore) {
            if(!JDSetImmutable(config,YES)||!JDSetImmutable(config.stringByDeletingLastPathComponent,YES)) {
                JDUnlockConfig(config);
                BOOL recovered=YES;for(NSUInteger j=0;j<paths.count;j++)if(![JDRead(root,paths[j]) isEqual:raw[j]]&&!JDWrite(raw[j],root,paths[j],YES))recovered=NO;
                return JDFailure(recovered?GLText(@"灰度文件无法锁定，已回滚本次修改"):GLText(@"灰度文件无法锁定，请从操作备份恢复文件"));
            }
        } else if(!JDUnlockConfig(config)) return JDFailure(GLText(@"无法解除灰度文件锁定，请完全退出京东后重试"));
        return @{@"ok":@YES,@"message":restore?GLText(@"已恢复京东原始设置"):enabled?GLText(@"已锁定京东灰度文件，请重新打开京东"):GLText(@"已关闭京东液态玻璃，请重新打开京东")};
    });
}
NSDictionary *ZBJDSetEnabled(NSString *container,BOOL enabled) {return JDChange(container,enabled,NO);}
NSDictionary *ZBJDRestoreOriginal(NSString *container) {return JDChange(container,NO,YES);}
