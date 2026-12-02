#!/usr/bin/env bash
# 一键安装（版本化）：把调度中心安装到独立目录，保留版本目录以便回滚。
# 隔离原则（coconut）：专用系统用户 lilashift-ci、独立目录 /opt/lilashift-ci、
# 独立配置 /etc/lilashift-ci、独立数据 /var/lib/lilashift-ci、独立 systemd unit；
# 不修改 sing-box / WireGuard / 其他服务的任何文件与配置。
# 本地沙箱测试：设置 ORCH_PREFIX 指向临时目录、ORCH_NO_SYSTEMD=1 即可无 root 运行。
set -euo pipefail

VERSION="${1:-1.0.0}"
PREFIX="${ORCH_PREFIX:-/opt/lilashift-ci}"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RELEASE_DIR="$PREFIX/releases/$VERSION"

if [[ -e "$RELEASE_DIR" ]]; then
  echo "version $VERSION already installed at $RELEASE_DIR" >&2
  exit 1
fi
mkdir -p "$RELEASE_DIR" "$PREFIX"
cp -R "$SRC_DIR/orchestrator.py" "$SRC_DIR/verify_release.py" "$SRC_DIR/config.json" "$RELEASE_DIR/"
[[ -d "$SRC_DIR/tests" ]] && cp -R "$SRC_DIR/tests" "$RELEASE_DIR/" || true
printf '%s\n' "$VERSION" > "$RELEASE_DIR/VERSION"

# 原子切换 current 指针（升级/回滚共用同一机制）
ln -sfn "$RELEASE_DIR" "$PREFIX/current.tmp"
mv -Tf "$PREFIX/current.tmp" "$PREFIX/current"

if [[ "${ORCH_NO_SYSTEMD:-0}" != "1" ]]; then
  id lilashift-ci >/dev/null 2>&1 || useradd --system --home-dir /var/lib/lilashift-ci --shell /usr/sbin/nologin lilashift-ci
  install -d -o lilashift-ci -g lilashift-ci /var/lib/lilashift-ci /etc/lilashift-ci
  [[ -f /etc/lilashift-ci/orchestrator.env ]] || install -m 600 -o lilashift-ci -g lilashift-ci /dev/null /etc/lilashift-ci/orchestrator.env
  install -m 644 "$SRC_DIR/install/lilashift-ci.service" /etc/systemd/system/lilashift-ci.service
  systemctl daemon-reload
  systemctl enable --now lilashift-ci.service
fi
echo "installed orchestrator $VERSION -> $RELEASE_DIR (current -> $VERSION)"
