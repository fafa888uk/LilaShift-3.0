// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSData * _Nullable LSVerifiedProfile(NSData *raw);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable LSCertificate(NSData *archive, NSString *password);
/// Parses a bare X.509 certificate (DER or PEM) for display:
/// @{@"subject", @"issuer", @"end", @"der"}. No private key
/// is involved and none is returned.
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable LSCertificateInfo(NSData *certificate);
/// Signs a bundle with one asset per component. `bundleIDs`
/// is parallel to `profiles`/`entitlements` and names the
/// component each asset signs: the bridge expands the asset's
/// match key to team + "." + that identifier, so the vendored
/// matcher's exact comparison also hits for wildcard assets
/// (whose issued application identifier is "TEAM.*") and for
/// assets reused across components in single-profile mode.
FOUNDATION_EXPORT BOOL LSSignBundle(NSString *directory, NSString *identity, NSString *password,
                                    NSArray<NSString *> *profiles, NSArray<NSString *> *entitlements,
                                    NSArray<NSString *> *bundleIDs);
/// Big-integer modular exponentiation over big-endian byte strings, for the
/// GrandSlam SRP-6a exchange. Returns the minimal big-endian result.
FOUNDATION_EXPORT NSData * _Nullable LSModPow(NSData *base, NSData *exponent, NSData *modulus);
/// SRP client shared secret S = (B - k*v)^(a + u*x) mod N, all big-endian.
FOUNDATION_EXPORT NSData * _Nullable LSSRPSharedSecret(NSData *serverPublic, NSData *multiplier,
                                                       NSData *verifier, NSData *privateEphemeral,
                                                       NSData *scrambling, NSData *privateKey,
                                                       NSData *modulus);
/// Generates an RSA-2048 key and a certificate signing request for it.
/// Returns @{@"csr": PEM data, @"key": PEM data}; the key never leaves the
/// device except inside the encrypted signing-material store.
FOUNDATION_EXPORT NSDictionary<NSString *, NSData *> * _Nullable LSGenerateCSR(NSString *commonName);
/// Packs an Apple-issued certificate (DER) and its private key (PEM) into a
/// PKCS#12 archive protected by the given password.
FOUNDATION_EXPORT NSData * _Nullable LSCreatePKCS12(NSData *certificateDER, NSData *privateKeyPEM,
                                                    NSString *password);
/// AES-256-CBC decryption with PKCS#7 unpadding, for GrandSlam session data.
FOUNDATION_EXPORT NSData * _Nullable LSAES256CBCDecrypt(NSData *ciphertext, NSData *key, NSData *iv);
/// AES-256-GCM with an arbitrary-length IV (Apple's GrandSlam `et` blob
/// uses a 16-byte IV, which CryptoKit's 12-byte nonce cannot express).
FOUNDATION_EXPORT NSData * _Nullable LSAES256GCMDecrypt(NSData *ciphertext, NSData *key,
                                                        NSData *iv, NSData *aad, NSData *tag);
NS_ASSUME_NONNULL_END
