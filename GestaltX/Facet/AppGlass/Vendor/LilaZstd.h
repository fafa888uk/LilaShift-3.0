// SPDX-License-Identifier: BSD-3-Clause
//
//  LilaZstd.h
//  Declarations for the vendored single-file Zstandard library
//  (Copyright (c) Meta Platforms, Inc. and affiliates; BSD-style
//  license selected from its dual BSD/GPLv2 offer — see
//  THIRD_PARTY_NOTICES.md). The decompression entry points serve
//  the Douyin AWEStorage reader; the compression entry points
//  serve the native TikTok writer's ttzip re-wrap. Since
//  the 2026-12-26 upstream port, the implementation is the full
//  zstd 1.5.7 single-file library at
//  Facet/AppGlass/Upstream/Vendor/Zstd/zstd.c (LICENSE included
//  alongside it, BSD); the decode-only zstddeclib.c it replaces
//  was removed to avoid duplicate symbols.
//

#ifndef LILA_ZSTD_H
#define LILA_ZSTD_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

size_t ZSTD_decompress(void *dst, size_t dstCapacity,
                       const void *src, size_t srcSize);
unsigned long long ZSTD_getFrameContentSize(const void *src, size_t srcSize);
unsigned ZSTD_isError(size_t code);
const char *ZSTD_getErrorName(size_t code);
size_t ZSTD_compress(void *dst, size_t dstCapacity,
                     const void *src, size_t srcSize,
                     int compressionLevel);
size_t ZSTD_compressBound(size_t srcSize);

#ifdef __cplusplus
}
#endif

#endif /* LILA_ZSTD_H */
