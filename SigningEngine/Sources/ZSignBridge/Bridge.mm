// SPDX-License-Identifier: GPL-3.0-only
#import "ZSignBridge.h"
#include "bundle.h"
#include <OpenSSL/bn.h>
#include <OpenSSL/cms.h>
#include <OpenSSL/evp.h>
#include <OpenSSL/pem.h>
#include <OpenSSL/pkcs12.h>
#include <OpenSSL/provider.h>
#include <OpenSSL/x509v3.h>
#include <OpenSSL/err.h>
#include <cstring>

namespace {
std::mutex serial;

// Match the production subject/issuer and chain shape of Apple's
// SecPolicyCreateiPhoneProvisioningProfileSigning. A developer leaf that
// happens to chain to the same root is not a profile-issuing identity.
bool hasCommonName(X509_NAME *name, const char *expected) {
    int index = X509_NAME_get_index_by_NID(name, NID_commonName, -1);
    if (index < 0 || X509_NAME_get_index_by_NID(name, NID_commonName, index) >= 0) return false;
    ASN1_STRING *value = X509_NAME_ENTRY_get_data(X509_NAME_get_entry(name, index));
    unsigned char *utf8 = nullptr;
    int count = ASN1_STRING_to_UTF8(&utf8, value);
    bool matches = count > 0 && (size_t)count == std::strlen(expected) &&
                   std::memcmp(utf8, expected, (size_t)count) == 0;
    OPENSSL_free(utf8);
    return matches;
}

bool profileSigner(CMS_ContentInfo *cms, X509_STORE *roots) {
    STACK_OF(X509) *signers = CMS_get0_signers(cms);
    X509 *leaf = sk_X509_num(signers) == 1 ? sk_X509_value(signers, 0) : nullptr;
    STACK_OF(X509) *certificates = CMS_get1_certs(cms);
    X509_STORE_CTX *context = X509_STORE_CTX_new();
    bool trusted = context && leaf && certificates &&
        hasCommonName(X509_get_subject_name(leaf), "Apple iPhone OS Provisioning Profile Signing") &&
        hasCommonName(X509_get_issuer_name(leaf), "Apple iPhone Certification Authority") &&
        X509_STORE_CTX_init(context, roots, leaf, certificates) == 1 &&
        X509_verify_cert(context) == 1 &&
        sk_X509_num(X509_STORE_CTX_get0_chain(context)) == 3;
    X509_STORE_CTX_free(context);
    sk_X509_pop_free(certificates, X509_free);
    sk_X509_free(signers);
    return trusted;
}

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
        if (CMS_verify(cms, nullptr, roots, nullptr, out, CMS_BINARY) == 1 && profileSigner(cms, roots)) {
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
    if (!p12 || cursor != (const unsigned char *)archive.bytes + archive.length) {
        PKCS12_free(p12);
        return nil;
    }
    if (PKCS12_mac_present(p12) &&
        PKCS12_verify_mac(p12, password.UTF8String, -1) != 1 &&
        !(password.length == 0 && PKCS12_verify_mac(p12, nullptr, 0) == 1)) {
        PKCS12_free(p12);
        ERR_clear_error();
        return @{@"failure": @"password"};
    }
    EVP_PKEY *key = nullptr;
    X509 *cert = nullptr;
    NSDictionary *result = nil;
    if (!PKCS12_parse(p12, password.UTF8String, &key, &cert, nullptr)) {
        result = @{@"failure": @"parse"};
    } else if (!key || !cert || X509_check_private_key(cert, key) != 1) {
        result = @{@"failure": @"key"};
    } else if (X509_cmp_current_time(X509_get0_notBefore(cert)) >= 0) {
        result = @{@"failure": @"start"};
    } else {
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

NSDictionary<NSString *, id> *LSCertificateInfo(NSData *certificate) {
    if (!certificate.length || certificate.length > (1 << 20)) return nil;
    prepareCrypto();
    const unsigned char *cursor = (const unsigned char *)certificate.bytes;
    X509 *cert = d2i_X509(nullptr, &cursor, (long)certificate.length);
    if (!cert || cursor != (const unsigned char *)certificate.bytes + certificate.length) {
        X509_free(cert);
        BIO *input = BIO_new_mem_buf(certificate.bytes, (int)certificate.length);
        cert = input ? PEM_read_bio_X509(input, nullptr, nullptr, nullptr) : nullptr;
        BIO_free(input);
    }
    if (!cert) return nil;
    NSDictionary *result = nil;
    char subject[512] = {};
    char issuer[512] = {};
    unsigned char *der = nullptr;
    int count = i2d_X509(cert, &der);
    struct tm end = {};
    if (X509_NAME_oneline(X509_get_subject_name(cert), subject, sizeof(subject)) &&
        X509_NAME_oneline(X509_get_issuer_name(cert), issuer, sizeof(issuer)) &&
        count > 0 && ASN1_TIME_to_tm(X509_get0_notAfter(cert), &end) == 1) {
        result = @{@"subject": [NSString stringWithUTF8String:subject],
                   @"issuer": [NSString stringWithUTF8String:issuer],
                   @"end": [NSDate dateWithTimeIntervalSince1970:timegm(&end)],
                   @"der": [NSData dataWithBytes:der length:(NSUInteger)count]};
    }
    OPENSSL_free(der);
    X509_free(cert);
    ERR_clear_error();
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
            // The signed profile may have a wildcard or a legacy App ID prefix.
            // Bind this asset to the concrete ID preflighted by SigningPolicy.
            NSDictionary *values = [NSDictionary dictionaryWithContentsOfFile:rights[i]];
            NSString *appID = values[@"application-identifier"];
            if (![appID isKindOfClass:NSString.class]) return NO;
            NSRange dot = [appID rangeOfString:@"."];
            if (dot.location == NSNotFound || NSMaxRange(dot) >= appID.length) return NO;
            NSString *bundleID = [appID substringFromIndex:NSMaxRange(dot)];
            assets.emplace_back();
            if (!assets.back().Init("", identity.fileSystemRepresentation, profiles[i].fileSystemRepresentation,
                                    rights[i].fileSystemRepresentation, password.UTF8String, false, false, false)) return NO;
            assets.back().m_strApplicationId = assets.back().m_strTeamId + "." + bundleID.UTF8String;
        }
        ZBundle signer;
        return signer.SignFolder(&assets, directory.fileSystemRepresentation, "", "", "", {}, {}, true, false, false, false);
    } catch (...) {
        return NO;
    }
}

namespace {
BIGNUM *bnFrom(NSData *data) {
    if (!data.length || data.length > 1024) return nullptr;
    return BN_bin2bn((const unsigned char *)data.bytes, (int)data.length, nullptr);
}
NSData *dataFrom(BIGNUM *value) {
    int count = BN_num_bytes(value);
    if (count <= 0) return [NSData data];
    NSMutableData *result = [NSMutableData dataWithLength:(NSUInteger)count];
    BN_bn2bin(value, (unsigned char *)result.mutableBytes);
    return result;
}
NSData *bioData(BIO *bio) {
    char *bytes = nullptr;
    long length = BIO_get_mem_data(bio, &bytes);
    return length > 0 ? [NSData dataWithBytes:bytes length:(NSUInteger)length] : nil;
}
} // namespace

NSData *LSModPow(NSData *base, NSData *exponent, NSData *modulus) {
    prepareCrypto();
    BIGNUM *b = bnFrom(base), *e = bnFrom(exponent), *m = bnFrom(modulus), *r = BN_new();
    BN_CTX *ctx = BN_CTX_new();
    NSData *result = nil;
    if (b && e && m && r && ctx && !BN_is_zero(m) && BN_mod_exp(r, b, e, m, ctx) == 1) result = dataFrom(r);
    BN_free(b); BN_free(e); BN_free(m); BN_free(r); BN_CTX_free(ctx);
    ERR_clear_error();
    return result;
}

NSDictionary<NSString *, NSData *> *LSGenerateCSR(NSString *commonName) {
    if (!commonName.length || commonName.length > 64) return nil;
    prepareCrypto();
    EVP_PKEY *key = EVP_RSA_gen(2048);
    X509_REQ *request = X509_REQ_new();
    BIO *csrOut = BIO_new(BIO_s_mem()), *keyOut = BIO_new(BIO_s_mem());
    NSDictionary *result = nil;
    if (key && request && csrOut && keyOut && X509_REQ_set_version(request, 0) == 1 &&
        X509_REQ_set_pubkey(request, key) == 1) {
        X509_NAME *name = X509_REQ_get_subject_name(request);
        const char *cn = commonName.UTF8String;
        if (name && cn && X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_UTF8,
                                                     (const unsigned char *)cn, -1, -1, 0) == 1 &&
            X509_REQ_sign(request, key, EVP_sha256()) > 0 &&
            PEM_write_bio_X509_REQ(csrOut, request) == 1 &&
            PEM_write_bio_PrivateKey(keyOut, key, nullptr, nullptr, 0, nullptr, nullptr) == 1) {
            NSData *csr = bioData(csrOut), *pem = bioData(keyOut);
            if (csr && pem) result = @{@"csr": csr, @"key": pem};
        }
    }
    EVP_PKEY_free(key); X509_REQ_free(request); BIO_free(csrOut); BIO_free(keyOut);
    ERR_clear_error();
    return result;
}

NSData *LSCreatePKCS12(NSData *certificateDER, NSData *privateKeyPEM, NSString *password) {
    if (!certificateDER.length || certificateDER.length > (1 << 20) || !privateKeyPEM.length ||
        privateKeyPEM.length > (1 << 20) || !password.UTF8String) return nil;
    prepareCrypto();
    const unsigned char *cursor = (const unsigned char *)certificateDER.bytes;
    X509 *cert = d2i_X509(nullptr, &cursor, (long)certificateDER.length);
    BIO *input = BIO_new_mem_buf(privateKeyPEM.bytes, (int)privateKeyPEM.length);
    EVP_PKEY *key = input ? PEM_read_bio_PrivateKey(input, nullptr, nullptr, nullptr) : nullptr;
    BIO *out = BIO_new(BIO_s_mem());
    NSData *result = nil;
    if (cert && key && out && X509_check_private_key(cert, key) == 1) {
        PKCS12 *archive = PKCS12_create(password.UTF8String, "LilaShift", key, cert, nullptr,
                                        0, 0, 0, 0, 0);
        if (archive) {
            if (i2d_PKCS12_bio(out, archive) == 1) result = bioData(out);
            PKCS12_free(archive);
        }
    }
    X509_free(cert); EVP_PKEY_free(key); BIO_free(input); BIO_free(out);
    ERR_clear_error();
    return result;
}

NSData *LSAES256CBCDecrypt(NSData *ciphertext, NSData *key, NSData *iv) {
    if (!ciphertext.length || ciphertext.length % 16 != 0 || ciphertext.length > (1 << 20) ||
        key.length != 32 || iv.length != 16) return nil;
    prepareCrypto();
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    NSMutableData *plain = [NSMutableData dataWithLength:ciphertext.length + 16];
    NSData *result = nil;
    int written = 0, tail = 0;
    if (ctx && EVP_DecryptInit_ex(ctx, EVP_aes_256_cbc(), nullptr,
                                  (const unsigned char *)key.bytes,
                                  (const unsigned char *)iv.bytes) == 1 &&
        EVP_DecryptUpdate(ctx, (unsigned char *)plain.mutableBytes, &written,
                          (const unsigned char *)ciphertext.bytes, (int)ciphertext.length) == 1 &&
        EVP_DecryptFinal_ex(ctx, (unsigned char *)plain.mutableBytes + written, &tail) == 1) {
        result = [plain subdataWithRange:NSMakeRange(0, (NSUInteger)(written + tail))];
    }
    EVP_CIPHER_CTX_free(ctx);
    ERR_clear_error();
    return result;
}

NSData *LSSRPSharedSecret(NSData *serverPublic, NSData *multiplier, NSData *verifier,
                          NSData *privateEphemeral, NSData *scrambling, NSData *privateKey,
                          NSData *modulus) {
    prepareCrypto();
    BIGNUM *B = bnFrom(serverPublic), *k = bnFrom(multiplier), *v = bnFrom(verifier);
    BIGNUM *a = bnFrom(privateEphemeral), *u = bnFrom(scrambling), *x = bnFrom(privateKey);
    BIGNUM *n = bnFrom(modulus), *kv = BN_new(), *base = BN_new(), *ux = BN_new();
    BIGNUM *exponent = BN_new(), *secret = BN_new();
    BN_CTX *ctx = BN_CTX_new();
    NSData *result = nil;
    if (B && k && v && a && u && x && n && kv && base && ux && exponent && secret && ctx &&
        !BN_is_zero(n) && BN_mod_mul(kv, k, v, n, ctx) == 1 &&
        BN_mod_sub(base, B, kv, n, ctx) == 1 && BN_mul(ux, u, x, ctx) == 1 &&
        BN_add(exponent, a, ux) == 1 && BN_mod_exp(secret, base, exponent, n, ctx) == 1) {
        result = dataFrom(secret);
    }
    BN_free(B); BN_free(k); BN_free(v); BN_free(a); BN_free(u); BN_free(x); BN_free(n);
    BN_free(kv); BN_free(base); BN_free(ux); BN_free(exponent); BN_free(secret);
    BN_CTX_free(ctx);
    ERR_clear_error();
    return result;
}

NSData *LSAES256GCMDecrypt(NSData *ciphertext, NSData *key, NSData *iv, NSData *aad, NSData *tag) {
    if (!ciphertext.length || ciphertext.length > (1 << 20) || key.length != 32 ||
        !iv.length || iv.length > 64 || tag.length != 16) return nil;
    prepareCrypto();
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    NSMutableData *plain = [NSMutableData dataWithLength:ciphertext.length + 16];
    NSData *result = nil;
    int written = 0, tail = 0, aadWritten = 0;
    if (ctx && EVP_DecryptInit_ex(ctx, EVP_aes_256_gcm(), nullptr, nullptr, nullptr) == 1 &&
        EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, (int)iv.length, nullptr) == 1 &&
        EVP_DecryptInit_ex(ctx, nullptr, nullptr, (const unsigned char *)key.bytes,
                           (const unsigned char *)iv.bytes) == 1 &&
        (!aad.length || EVP_DecryptUpdate(ctx, nullptr, &aadWritten,
                                          (const unsigned char *)aad.bytes,
                                          (int)aad.length) == 1) &&
        EVP_DecryptUpdate(ctx, (unsigned char *)plain.mutableBytes, &written,
                          (const unsigned char *)ciphertext.bytes,
                          (int)ciphertext.length) == 1 &&
        EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, 16,
                            (void *)tag.bytes) == 1 &&
        EVP_DecryptFinal_ex(ctx, (unsigned char *)plain.mutableBytes + written, &tail) == 1) {
        result = [plain subdataWithRange:NSMakeRange(0, (NSUInteger)(written + tail))];
    }
    EVP_CIPHER_CTX_free(ctx);
    ERR_clear_error();
    return result;
}
