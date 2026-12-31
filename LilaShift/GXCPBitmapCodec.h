// SPDX-License-Identifier: GPL-3.0-only
//
//  GXCPBitmapCodec.h
//  系统 CPBitmap 编解码：动态解析 UIImage 私有类目，ABI 校验后调用。
//
//  真机 CarPlay 壁纸缓存多为系统压缩格式，裸像素模板解析（format<=1）
//  识别不了；必须走系统自己的读写器。思路致谢 CarCanvas
//  （LinkPass888，GPL-3.0-or-later），本文件为独立实现。

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 系统 CPBitmap 写入器是否可用（选择器存在且签名符合预期）。
BOOL GXCPBitmapWriterIsAvailable(void);

/// 把 CGImage 写成 CPBitmap 文件。成功返回 YES。
BOOL GXCPBitmapWriteImage(CGImageRef image, NSURL *path,
                          NSError * _Nullable * _Nullable error);

/// 系统 CPBitmap 读取器，解码任意系统格式（含压缩）。调用方持有返回图。
CGImageRef _Nullable GXCPBitmapCopyImage(NSURL *path,
                                         NSError * _Nullable * _Nullable error)
    CF_RETURNS_RETAINED;

NS_ASSUME_NONNULL_END
