#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Materialize only the pinned ZSign library sources, without its CLI or ZIP code."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

REV = "9299685bab7ef99827e06e5dfda93af747386590"
BASE = Path(__file__).resolve().parent
TARGET = BASE / "Sources/ZSignBridge/upstream"
MODULES = ("archo", "bundle", "macho", "openssl", "signing",
           "common/fs", "common/json", "common/log", "common/sha", "common/timer", "common/util")


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Unexpected ZSign revision or layout")
    return text.replace(old, new)


def adapt(name, source):
    # Match the Apple XCFramework spelling even on case-sensitive builds.
    source = source.replace("#include <openssl/", "#include <OpenSSL/")
    if name == "signing.cpp":
        # Only the optional desktop pretty printer launches /usr/bin/csreq.
        start = source.index('#ifndef _WIN32\n\tif (ZFile::IsFileExists("/usr/bin/csreq"))')
        end = source.index("#endif", start) + len("#endif")
        source = source[:start] + "// No csreq subprocess on iOS." + source[end:]
    if name == "openssl.h":
        source = once(source, "ZSignAsset();", """ZSignAsset();
    ~ZSignAsset();
    ZSignAsset(const ZSignAsset&) = delete;
    ZSignAsset& operator=(const ZSignAsset&) = delete;""")
    if name == "openssl.cpp":
        source = once(source, "ERR_print_errors_fp(stdout);", "ERR_clear_error();")
        source = source.replace('OSSL_PROVIDER_load(NULL, "legacy");', '/* initialized once by bridge */')
        source += """
ZSignAsset::~ZSignAsset() {
    EVP_PKEY_free(static_cast<EVP_PKEY *>(m_evpPKey));
    X509_free(static_cast<X509 *>(m_x509Cert));
    sk_X509_pop_free(static_cast<STACK_OF(X509) *>(m_caCerts), X509_free);
}
"""
    if name == "bundle.cpp":
        # Match the entire application ID after its prefix. Dotted suffixes alone
        # are ambiguous when one bundle name ends with another bundle's ID.
        source = once(source, "if (endsWith(m_pSignAsset->m_strApplicationId, strBundleId))",
                      'if (m_pSignAsset->m_strApplicationId == m_pSignAsset->m_strTeamId + "." + strBundleId)')
    return source


def prepare():
    with tempfile.TemporaryDirectory() as temp:
        repo = Path(temp) / "source"
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        git = ["git", "-C", str(repo)]
        subprocess.run(git + ["fetch", "--quiet", "--depth=1", "https://github.com/zhlynn/zsign.git", REV], check=True)
        if subprocess.check_output(git + ["rev-parse", "FETCH_HEAD"], text=True).strip() != REV:
            raise ValueError("Unexpected ZSign commit")
        def read(name):
            return subprocess.check_output(git + ["show", REV + ":" + name])
        if read("LICENSE") != (BASE.parent / "LilaShift/Licenses/ZSign-MIT.txt").read_bytes():
            raise ValueError("Bundled license differs from ZSign")
        files = [m + ext for m in MODULES for ext in (".cpp", ".h")] + ["common/mach-o.h", "common/common.h"]
        stage = Path(temp) / "library"
        for name in files:
            target = stage / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(adapt(name, read("src/" + name).decode("utf-8").replace("\r\n", "\n")), encoding="utf-8")
        if TARGET.is_symlink():
            raise ValueError("Invalid staging directory")
        if TARGET.exists():
            shutil.rmtree(TARGET)
        shutil.copytree(stage, TARGET)
        print("Prepared ZSign", REV, "sources", len(files))


if __name__ == "__main__":
    prepare()
