#!/usr/bin/env bash
# 故障回滚：把 current 指针切回指定已安装版本（默认上一版本），并重启服务。
set -euo pipefail
PREFIX="${ORCH_PREFIX:-/opt/lilashift-ci}"
TARGET="${1:-}"
if [[ -z "$TARGET" ]]; then
  CURRENT="$(cat "$PREFIX/current/VERSION")"
  TARGET="$(ls -1 "$PREFIX/releases" | grep -v "^$CURRENT$" | sort -V | tail -1)"
fi
[[ -d "$PREFIX/releases/$TARGET" ]] || { echo "version $TARGET not installed" >&2; exit 1; }
ln -sfn "$PREFIX/releases/$TARGET" "$PREFIX/current.tmp"
mv -Tf "$PREFIX/current.tmp" "$PREFIX/current"
if [[ "${ORCH_NO_SYSTEMD:-0}" != "1" ]]; then
  systemctl restart lilashift-ci.service
fi
echo "rolled back to $TARGET"
