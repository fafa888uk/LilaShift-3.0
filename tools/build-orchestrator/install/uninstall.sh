#!/usr/bin/env bash
# 一键卸载：停止并移除本服务的 unit、版本目录与专用用户（可选保留数据）。
# 只删除本服务自己的路径，绝不触碰 sing-box / WireGuard / 其他服务。
set -euo pipefail
PREFIX="${ORCH_PREFIX:-/opt/lilashift-ci}"
if [[ "${ORCH_NO_SYSTEMD:-0}" != "1" ]]; then
  systemctl disable --now lilashift-ci.service 2>/dev/null || true
  rm -f /etc/systemd/system/lilashift-ci.service
  systemctl daemon-reload || true
fi
rm -rf "$PREFIX"
if [[ "${ORCH_PURGE:-0}" == "1" && "${ORCH_NO_SYSTEMD:-0}" != "1" ]]; then
  rm -rf /var/lib/lilashift-ci /etc/lilashift-ci
  userdel lilashift-ci 2>/dev/null || true
fi
echo "uninstalled orchestrator (data kept unless ORCH_PURGE=1)"
