#!/usr/bin/env bash
# 一键升级：安装新版本并切换 current；旧版本目录保留，可用 rollback.sh 立即回退。
set -euo pipefail
NEW_VERSION="${1:?usage: upgrade.sh <new-version>}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${ORCH_PREFIX:-/opt/lilashift-ci}"
CURRENT="$(cat "$PREFIX/current/VERSION" 2>/dev/null || echo none)"
echo "upgrading: $CURRENT -> $NEW_VERSION"
bash "$SCRIPT_DIR/install.sh" "$NEW_VERSION"
if [[ "${ORCH_NO_SYSTEMD:-0}" != "1" ]]; then
  systemctl restart lilashift-ci.service
  systemctl is-active --quiet lilashift-ci.service || {
    echo "new version failed health check; rolling back to $CURRENT" >&2
    bash "$SCRIPT_DIR/rollback.sh" "$CURRENT"
    exit 1
  }
fi
echo "upgraded to $NEW_VERSION (previous $CURRENT kept for rollback)"
