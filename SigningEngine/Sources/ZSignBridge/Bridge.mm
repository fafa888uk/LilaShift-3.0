// SPDX-License-Identifier: GPL-3.0-only
#import "ZSignBridge.h"
#include "bundle.h"
#include <OpenSSL/cms.h>
#include <OpenSSL/pem.h>
#include <OpenSSL/pkcs12.h>
#include <OpenSSL/provider.h>
#include <OpenSSL/x509v3.h>
#include <OpenSSL/err.h>

namespace {
std::mutex serial;
void prepareCrypto() {
    static std::once_flag once;
    std::call_once(once, [] {
        OSSL_PROVIDER_load(nullptr, "default");
        OSSL_PROVIDER_load(nullptr, "legacy");
        ZLog::SetLogLever(ZLog::E_NONE);
    });
    ERR_clear_error();
}
}

// CMS verification is deliberately separate from parsing the plist. Use
// Apple's roots bundled in the pinned signer, never an imported trust anchor.
NSData *LSVerifiedProfile(NSData *raw) {
    if (!raw.length || raw.length > (4 << 20)) return nil;
    prepareCrypto();
    const unsigned char *start = (const unsigned char *)raw.bytes;
    const unsigned char *cursor = start;
    CMS_ContentInfo *cms = d2i_CMS_ContentInfo(nullptr, &cursor, (long)raw.length);
    X509_STORE *roots = X509_STORE_new();
    BIO *out = BIO_new(BIO_s_mem());
    NSData *result = nil;
    if (roots && cms && out && cursor == start + raw.length) {
        for (auto pem : {ZSignAsset::s_szAppleRootCACert, ZSignAsset::s_szAppleRootCACertG3}) {
            BIO *input = BIO_new_mem_buf(pem, -1);
            X509 *root = input ? PEM_read_bio_X509(input, nullptr, nullptr, nullptr) : nullptr;
            if (root) X509_STORE_add_cert(roots, root);
            X509_free(root);
            BIO_free(input);
        }
        X509_STORE_set_purpose(roots, X509_PURPOSE_ANY);
        if (CMS_verify(cms, nullptr, roots, nullptr, out, CMS_BINARY) == 1) {
            char *bytes = nullptr;
            long length = BIO_get_mem_data(out, &bytes);
            if (length > 0) result = [NSData dataWithBytes:bytes length:(NSUInteger)length];
        }
    }
    CMS_ContentInfo_free(cms);
    X509_STORE_free(roots);
    BIO_free(out);
    return result;
}

NSDictionary<NSString *, id> *LSCertificate(NSData *archive, NSString *password) {
    if (!archive.length || archive.length > (4 << 20) || !password.UTF8String) return nil;
    prepareCrypto();
    const unsigned char *cursor = (const unsigned char *)archive.bytes;
    PKCS12 *p12 = d2i_PKCS12(nullptr, &cursor, (long)archive.length);
    if (!p12) return nil;
    EVP_PKEY *key = nullptr;
    X509 *cert = nullptr;
    NSDictionary *result = nil;
    if (PKCS12_parse(p12, password.UTF8String, &key, &cert, nullptr) && key && cert &&
        X509_check_private_key(cert, key) == 1 && X509_cmp_current_time(X509_get0_notBefore(cert)) < 0 &&
        X509_cmp_current_time(X509_get0_notAfter(cert)) > 0) {
        unsigned char *der = nullptr;
        int count = i2d_X509(cert, &der);
        struct tm end = {};
        if (count > 0 && ASN1_TIME_to_tm(X509_get0_notAfter(cert), &end) == 1) {
            result = @{@"der": [NSData dataWithBytes:der length:(NSUInteger)count],
                       @"end": [NSDate dateWithTimeIntervalSince1970:timegm(&end)]};
        }
        OPENSSL_free(der);
    }
    EVP_PKEY_free(key);
    X509_free(cert);
    PKCS12_free(p12);
    return result;
}

BOOL LSSignBundle(NSString *directory, NSString *identity, NSString *password,
                  NSArray<NSString *> *profiles, NSArray<NSString *> *rights) {
    if (profiles.count == 0 || profiles.count != rights.count || !password.UTF8String) return NO;
    std::lock_guard<std::mutex> lock(serial);
    prepareCrypto();
    try {
        std::list<ZSignAsset> assets;
        for (NSUInteger i = 0; i < profiles.count; ++i) {
            assets.emplace_back();
            if (!assets.back().Init("", identity.fileSystemRepresentation, profiles[i].fileSystemRepresentation,
                                    rights[i].fileSystemRepresentation, password.UTF8String, false, false, false)) return NO;
        }
        ZBundle signer;
        return signer.SignFolder(&assets, directory.fileSystemRepresentation, "", "", "", {}, {}, true, false, false, false);
    } catch (...) {
        return NO;
    }
}
