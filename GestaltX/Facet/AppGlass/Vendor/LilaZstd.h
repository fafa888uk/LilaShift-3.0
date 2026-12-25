// SPDX-License-Identifier: BSD-3-Clause
//
//  LilaZstd.h
//  Declarations for the vendored single-file Zstandard library
//  (Copyright (c) Meta Platforms, Inc. and affiliates; BSD-style
//  license selected from its dual BSD/GPLv2 offer — see
//  THIRD_PARTY_NOTICES.md). Only the decompression entry points
//  the Douyin AWEStorage reader needs are declared here. Since
//  the 2026-12-26 upstream port, the implementation is the full
//  zstd 1.5.7 single-file library at
//  Facet/AppGlass/Upstream/Vendor/Zstd/zstd.c (the ported Aweme
//  writer also needs the compression side); the decode-only
//  zstddeclib.c it replaces was removed to avoid duplicate
//  symbols.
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

#ifdef __cplusplus
}
#endif

#endif /* LILA_ZSTD_H */
