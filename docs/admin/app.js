"use strict";
/* LilaShift Admin Center
 * 纯前端静态页：只读取同站 ota/ 数据做展示；所有管理操作都跳转到
 * GitHub Actions 工作流页面执行，本页不执行、不伪造任何发布动作。
 * 本文件不包含任何 Token，也不使用 localStorage / Cookie。 */

var REPO = "fafa888uk/LilaShift-3.0";
var ACTIONS = "https://github.com/" + REPO + "/actions/workflows/";
var FALLBACK_BASE = "https://fafa888uk.github.io/LilaShift-3.0/ota/";
var CANDIDATE_BASES = ["../../ota/", FALLBACK_BASE];
var activeBase = null;

/* 临时 Token 只保存在这个内存变量中，绝不持久化。 */
var memoryToken = null;

function el(id) { return document.getElementById(id); }
function esc(s) {
  return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
    return {"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c];
  });
}

function fetchJSON(base, path) {
  return fetch(base + path, { credentials: "omit" }).then(function (r) {
    if (!r.ok) throw new Error(path + " HTTP " + r.status);
    return r.json();
  });
}

function detectBase() {
  if (location.protocol === "file:") {
    el("fileHint").classList.remove("hidden");
    el("connBadge").textContent = "本地文件模式";
    el("connBadge").className = "badge badge-err";
  }
  /* 依次尝试候选基址，用 manifest.json 探活 */
  var chain = Promise.reject(new Error("start"));
  CANDIDATE_BASES.forEach(function (base) {
    chain = chain.catch(function () {
      return fetchJSON(base, "manifest.json").then(function () { activeBase = base; });
    });
  });
  return chain;
}

function channelSummary(ch) {
  if (!ch) return "读取失败";
  return "版本 " + esc(ch.version) + " · Build " + esc(ch.buildNumber) +
    "<br>状态 " + esc(ch.status || "—") + " · 灰度 " + esc(ch.rolloutPercentage) + "%" +
    (ch.revoked ? "<br><strong>已撤回</strong>" : "");
}

function loadOverview() {
  var base = activeBase;
  el("baseInfo").textContent = "数据基址：" + base;
  el("connBadge").textContent = "已连接：" + base;
  el("connBadge").className = "badge badge-ok";

  fetchJSON(base, "manifest.json").then(function (m) {
    el("statManifest").innerHTML =
      "序号 sequence " + esc(m.sequence) + "<br>状态 " + esc(m.status || "—") +
      "<br>签名 " + esc(m.signing ? m.signing.algorithm : "—") + " · " + esc(m.signing ? m.signing.keyID : "—");
  }).catch(function (e) { el("statManifest").textContent = "读取失败：" + e.message; });

  [["channels/stable.json", "statStable"], ["channels/beta.json", "statBeta"], ["channels/nightly.json", "statNightly"]]
    .forEach(function (pair) {
      fetchJSON(base, pair[0]).then(function (ch) {
        el(pair[1]).innerHTML = channelSummary(ch);
      }).catch(function (e) { el(pair[1]).textContent = "读取失败：" + e.message; });
    });

  fetchJSON(base, "resources/index.json").then(function (idx) {
    var lines = (idx.resources || []).map(function (r) {
      return esc(r.id) + " v" + esc(r.version);
    });
    el("statResources").innerHTML = "共 " + lines.length + " 项 · 索引序号 " + esc(idx.sequence) +
      "<br>" + lines.join(" · ");
  }).catch(function (e) { el("statResources").textContent = "读取失败：" + e.message; });

  fetchJSON(base, "announcements/index.json").then(function (a) {
    var list = a.announcements || [];
    var enabled = list.filter(function (x) { return x.enabled; }).length;
    el("statAnnouncements").innerHTML = "共 " + list.length + " 条 · 已启用 " + enabled + " 条" +
      (list.length ? "<br>" + list.map(function (x) { return esc(x.id); }).join(" · ") : "");
  }).catch(function (e) { el("statAnnouncements").textContent = "读取失败：" + e.message; });

  fetchJSON(base, "features/flags.json").then(function (f) {
    var list = f.flags || [];
    el("statFlags").innerHTML = list.map(function (x) {
      return esc(x.key) + "：" + (x.enabled ? "开" : "关");
    }).join("<br>") || "无";
  }).catch(function (e) { el("statFlags").textContent = "读取失败：" + e.message; });

  fetchJSON(base, "security/revoked-versions.json").then(function (r) {
    var list = r.revoked || [];
    el("statRevoked").innerHTML = list.length ? list.map(esc).join("、") : "无（当前没有已撤回版本）";
  }).catch(function (e) { el("statRevoked").textContent = "读取失败：" + e.message; });

  fetchJSON(base, "history/releases.json").then(function (h) {
    var rows = (h.releases || []).map(function (r) {
      return "<tr><td>" + esc(r.version) + "</td><td>" + esc(r.buildNumber) + "</td><td>" +
        esc(r.channel) + "</td><td>" + esc(r.releaseDate) + "</td><td>" + esc(r.fileSize) +
        "</td><td class='mono'>" + esc(String(r.sha256 || "").slice(0, 12)) + "…</td></tr>";
    }).join("");
    el("history").innerHTML = rows
      ? "<table><thead><tr><th>版本</th><th>Build</th><th>通道</th><th>发布时间</th><th>大小(字节)</th><th>SHA256</th></tr></thead><tbody>" + rows + "</tbody></table>"
      : "暂无历史记录";
  }).catch(function (e) { el("history").textContent = "读取失败：" + e.message; });
}

/* 管理操作卡片：只生成工作流链接与填写说明，不在本页执行。 */
var OPS = [
  { title: "发布新版本清单", wf: "ota-release.yml", label: "OTA Release 工作流",
    desc: "构建、测试、打包 IPA、生成 SHA256、签名清单并创建 Release、更新通道清单。发布前请确认版本号递增、更新日志双语齐全；测试或验签失败时工作流会中止，不会发布。" },
  { title: "更新通道指针", wf: "ota-release.yml", label: "OTA Release 工作流",
    desc: "通道清单（stable/beta/nightly）由发布工作流在发布成功后统一更新，不手工改 JSON，避免序号与签名不一致。只改某通道时在工作流输入中选择该通道。" },
  { title: "发布公告", wf: "ota-admin.yml", label: "OTA Admin 工作流",
    desc: "Run workflow 时 action 选择 publish-announcement，announcement_json 填单个公告对象（id/type/severity/双语 title 与 body/publishedAt/expiresAt/enabled）。同 id 公告会被替换。" },
  { title: "下线公告", wf: "ota-admin.yml", label: "OTA Admin 工作流",
    desc: "用 publish-announcement 重新提交同 id 公告并把 enabled 设为 false，或把 expiresAt 设为过去时间。客户端下次拉取后即不再展示（已读记录保留在本机）。" },
  { title: "撤回版本", wf: "ota-admin.yml", label: "OTA Admin 工作流",
    desc: "action 选择 revoke-version，version 填要撤回的版本号。工作流会把版本写入 security/revoked-versions.json 并标记对应通道清单，客户端会显示撤回警告。撤回是严肃操作，执行前请再次核对版本号。" },
  { title: "暂停版本分发", wf: "ota-admin.yml", label: "OTA Admin 工作流",
    desc: "action 选择 pause-channel，version 填目标版本。暂停后该版本不再向新设备分发；恢复需再次运行工作流或提交恢复提交，操作都会留在审计记录中。" },
  { title: "调整灰度百分比", wf: "ota-admin.yml", label: "OTA Admin 工作流",
    desc: "action 选择 set-rollout，version 填目标版本，rollout 填 0–100 的整数。灰度按匿名本地分组稳定分桶，同一设备结果一致；改为 0 等于暂停分发。" },
  { title: "更新功能开关", wf: null, label: "通过 Pull Request 修改",
    desc: "目前没有专用工作流动作。请直接编辑 ota/features/flags.json 并走 PR 合并（flags 含 key/enabled/minimumIOS/minimumClientVersion/rolloutPercentage），合并记录即审计记录。文件直达：github.com/" + REPO + "/blob/main/ota/features/flags.json" },
  { title: "回滚资源版本", wf: null, label: "通过 Git 回滚 + PR",
    desc: "资源文件都在 ota/resources/ 下由 Git 管理。回滚 = 对目标资源的坏提交做 revert 并走 PR 合并；客户端侧资源引擎本身也保留上一版本，可在 App 内回滚。不要直接改 index.json 的哈希而不改文件本体。" }
];

function renderOps() {
  el("ops").innerHTML = OPS.map(function (op, i) {
    var link = op.wf
      ? '<a class="btn" target="_blank" rel="noopener" href="' + ACTIONS + op.wf + '">打开 ' + esc(op.label) + "</a>"
      : '<span class="btn btn-disabled">' + esc(op.label) + "</span>";
    return '<div class="stat op"><h3>' + esc(op.title) + "</h3><p>" + esc(op.desc) + "</p>" + link + "</div>";
  }).join("");
}

/* 临时 Token：仅内存保存，用于一次 GET /user 身份核对。 */
function setupToken() {
  el("tokenCheck").addEventListener("click", function () {
    var v = el("tokenInput").value.trim();
    if (!v) { el("tokenResult").textContent = "请先粘贴 Token。"; return; }
    memoryToken = v;
    el("tokenInput").value = "";
    el("tokenResult").textContent = "正在核对…";
    fetch("https://api.github.com/user", {
      headers: { "Authorization": "Bearer " + memoryToken, "Accept": "application/vnd.github+json" }
    }).then(function (r) {
      if (!r.ok) throw new Error("HTTP " + r.status);
      return r.json();
    }).then(function (u) {
      el("tokenResult").textContent = "核对成功：当前 Token 对应 GitHub 账号 " + u.login + "。Token 仍只保存在本页内存中，关闭页面即消失。";
    }).catch(function (e) {
      el("tokenResult").textContent = "核对失败：" + e.message + "（Token 无效或网络问题）。已保留在内存中的副本可点「清除」删除。";
    });
  });
  el("tokenClear").addEventListener("click", function () {
    memoryToken = null;
    el("tokenInput").value = "";
    el("tokenResult").textContent = "已清除内存中的 Token。";
  });
}

renderOps();
setupToken();
detectBase().then(loadOverview).catch(function () {
  el("baseInfo").textContent = "无法读取 OTA 数据：候选基址（../../ota/ 与官方 Pages 地址）均不可达。请确认 GitHub Pages 已启用且 ota/ 已部署。";
  el("connBadge").textContent = "连接失败";
  el("connBadge").className = "badge badge-err";
});
