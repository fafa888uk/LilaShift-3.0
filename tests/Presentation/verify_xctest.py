#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Require a successful, nonempty XCTest run, without relying on Swift Testing's second summary."""
from pathlib import Path
import re
import sys


def check(text, minimum):
    counts = re.findall(r"Executed (\d+) tests?, with 0 failures", text)
    if (not counts or int(counts[-1]) < minimum or "Test Suite 'All tests' passed" not in text
            or re.search(r"with [1-9]\d* tests? skipped|with [1-9]\d* failures?", text)):
        raise ValueError(f"Expected at least {minimum} XCTest cases with no failures or skips")
    print("XCTest coverage:", counts[-1])


if __name__ == "__main__":
    check(Path(sys.argv[1]).read_text(encoding="utf-8"), int(sys.argv[2]))
