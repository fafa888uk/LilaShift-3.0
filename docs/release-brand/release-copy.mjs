import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const readJson = async (file) => JSON.parse((await readFile(file, 'utf8')).replace(/^\uFEFF/, ''));
export const brands = await readJson(new URL('brands.json', import.meta.url));
const highlights = await readJson(new URL('release-highlights.json', import.meta.url));
const flagship = await readFile(new URL('flagship.md', import.meta.url), 'utf8');
const owner = 'fafa888uk';
const fafaCommit = '19b9d38e0704f995cefb3b7397125deddff4cca8';
const fafaPath = 'releases/v1.0.0/FAFA-Control-Center-v1.0.0.zip';
const fafaSha = '253ff41fc7b81c3e7d625a786c67e23d7face96398f32b554f5d47d9a82410f8';
const oldLila = (repo, tag) => repo === 'LilaShift' || (repo === 'LilaShift-3.0' && !tag.startsWith('v5.'));
const scalar = (value, pattern, field) => {
  if (typeof value !== 'string' || !pattern.test(value)) throw Error('Invalid ' + field);
  return value;
};
const tagName = (tag) => scalar(tag, /^v[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$/, 'tag');
const revision = (sha) => scalar(sha, /^[0-9a-f]{40}$/, 'Git commit');
const repoName = (name) => {
  if (typeof name !== 'string' || !Object.hasOwn(brands, name)) throw Error('Project not allowlisted');
  return name;
};
const array = (value) => value == null ? [] : Array.isArray(value) ? value : [value];
const normalize = (text) => (text ?? '').replace(/\r\n/g, '\n');
const exact = (text) => createHash('sha256').update(text).digest('hex');
const esc = (s) => s.replace(/[&<>"']/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'})[c]);
const mono = (s) => '\x60' + s + '\x60';

export function cover(repo) {
  const [name, , tagline, a, b, mark] = brands[repoName(repo)];
  const title = esc(name.split(' · ')[0]);
  return '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630" role="img" aria-labelledby="title desc">\n' +
    '<title id="title">' + title + '</title><desc id="desc">' + esc(tagline) + '</desc>\n' +
    '<defs><linearGradient id="b" x2="1" y2="1" gradientUnits="objectBoundingBox"><stop stop-color="#101329"/><stop offset="1" stop-color="' + a + '"/></linearGradient><radialGradient id="g"><stop stop-color="' + b + '" stop-opacity=".42"/><stop offset="1" stop-color="' + b + '" stop-opacity="0"/></radialGradient><linearGradient id="card" x2="1" y2="1" gradientUnits="objectBoundingBox"><stop stop-color="#fff" stop-opacity=".40"/><stop offset="1" stop-color="#fff" stop-opacity=".05"/></linearGradient></defs>\n' +
    '<rect width="1200" height="630" rx="32" fill="url(#b)"/><circle cx="988" cy="173" r="420" fill="url(#g)"/><circle cx="978" cy="296" r="220" fill="none" stroke="' + b + '" stroke-opacity=".2"/><circle cx="978" cy="296" r="177" fill="none" stroke="' + b + '" stroke-opacity=".27"/>\n' +
    '<g transform="translate(978 296) rotate(-12)"><rect x="-94" y="-94" width="188" height="188" rx="47" fill="url(#card)" stroke="#fff" stroke-opacity=".58"/><text y="38" text-anchor="middle" fill="#fff" font-family="system-ui,sans-serif" font-size="107" font-weight="680">' + mark + '</text></g>\n' +
    '<g fill="#fff" font-family="system-ui,sans-serif"><text x="78" y="109" font-size="18" font-weight="650" letter-spacing="6">FAFA SOFTWARE</text><text x="74" y="322" font-size="' + (title.length > 17 ? 57 : 73) + '" font-weight="680" letter-spacing="-2">' + title + '</text><text x="78" y="383" font-size="23" fill="#f5f4ff">' + esc(tagline) + '</text><text x="78" y="557" font-size="16" fill="#e9e6ff" letter-spacing="4">RELEASE COLLECTION</text></g>\n' +
    '<rect x="34" y="34" width="1132" height="562" rx="23" fill="none" stroke="#fff" stroke-opacity=".15"/>\n</svg>\n';
}

function coverLink(repo, coverSha) {
  if (!coverSha) return '';
  return '![Release cover / 发布封面 — ' + brands[repo][0] + '](https://raw.githubusercontent.com/' + owner + '/LilaShift-3.0/' + revision(coverSha) + '/docs/release-brand/covers/' + repo + '.svg)\n\n';
}

function assetLine(repo, tag, a) {
  const filename = scalar(a.name, /^[A-Za-z0-9][A-Za-z0-9_. +()-]{0,199}$/, 'asset name');
  const expected = 'https://github.com/' + owner + '/' + repo + '/releases/download/' + encodeURIComponent(tag) + '/' + encodeURIComponent(filename);
  if (a.browser_download_url !== expected || !Number.isSafeInteger(a.size) || a.size < 0) throw Error('Asset metadata does not match the release');
  const digest = a.digest ? scalar(a.digest, /^sha256:[0-9a-f]{64}$/, 'asset digest').slice(7) : '';
  return '- [' + filename.replaceAll(']', '\\]') + '](' + expected + ') · ' + a.size.toLocaleString('en-US') + ' bytes' +
    (digest ? ' · SHA-256 ' + mono(digest) : ' · SHA-256 not provided by GitHub / GitHub 未提供摘要');
}
function existingTechnicalNotes(repo, tag, raw) {
  if (repo === 'LilaShift-3.0' && tag === 'v5.0.0-merge') {
    return raw.replace(
      /IPA 未签名，安装前须使用合适的证书签名，不能直接安装；iOS \/ iPadOS 17\.0\+，arm64。/,
      'IPA 不含嵌入安装描述文件；安装前须具备适用的签名和安装配置，不能直接安装；iOS / iPadOS 26.0+，arm64。'
    );
  }
  if (repo === 'fafa' && tag === 'v1.0.0') {
    return raw.replace('仓库保持私有。', '当前仓库公开。')
      .replace('附件 \x60FAFA-Control-Center-v1.0.0.zip\x60', '仓库备份 \x60FAFA-Control-Center-v1.0.0.zip\x60')
      .replace('请在 iPhone Safari 登录拥有仓库访问权限的 GitHub 账户后下载并保存到“文件”。', '可从下方固定提交下载。')
      .replaceAll('https://github.com/fafa920q-hue/fafa/', 'https://github.com/fafa888uk/fafa/');
  }
  return raw;
}

export function renderExisting(repo, r, coverSha) {
  const label = repoName(repo), tag = tagName(r.tag_name);
  if (r.draft) throw Error('Draft releases are not in scope');
  const [brand, zh, en] = brands[label];
  const source = normalize(r.body).trim();
  const previous = existingTechnicalNotes(label, tag, source);
  const preserved = previous ? '\n<details>\n<summary>Technical notes, provenance &amp; credits / 技术说明、来源及署名</summary>\n\n' + previous + '\n\n</details>\n' : '';
  if (label === 'LilaShift-3.0' && tag === 'v5.0.0-merge') {
    const a = array(r.assets).find((v) => v.name === 'LilaShift_5.0.0.ipa');
    if (!a || a.size !== 8145597 || !flagship.includes(a.digest?.slice(7) ?? 'missing digest') || !r.prerelease) throw Error('Flagship release facts changed');
    assetLine(label, tag, a);
    return { name: 'LilaShift 5.0.0 · 紫序 | Merge Preview', body: coverLink(label, coverSha) + flagship.trimEnd() + '\n' + preserved };
  }
  const h = highlights[label + ':' + tag];
  if (!h) throw Error('No verified release summary for ' + label + ':' + tag);
  const assets = array(r.assets);
  let download = oldLila(label, tag)
    ? '历史发行附件保留在页面底部。 / Original archival assets remain below.'
    : assets.length ? assets.map((a) => assetLine(label, tag, a)).join('\n')
      : '当前没有 Release 附件。 / No Release assets are currently attached.';
  if (label === 'fafa' && !assets.length) download += '\n\n[部署源码 ZIP / Deployment source ZIP](https://raw.githubusercontent.com/' + owner + '/fafa/' + fafaCommit + '/' + fafaPath + ') · 135,442 bytes · SHA-256 ' + mono(fafaSha) + '.\n\n这是源码交付包，不是 Windows 安装器。 / This is a source archive, not a Windows installer.';
  let compatibility = '兼容性及测试见下方原始记录；未提供的测试不视为通过。 / See the original record for compatibility and testing; missing results are not passes.';
  if (label === 'Personal-AI-Gateway') compatibility = assets.length
    ? 'iOS 文件标为未签名。现有附件不等于设备安装或功能验收。 / The iOS package is marked unsigned. Artifacts are not evidence of device installation or feature validation.'
    : '未发现可核验的安装附件；不声明已在真实设备验收。 / No installer is available to verify; device acceptance is not claimed.';
  const channel = r.prerelease ? '预发布 / Pre-release' : '已发布历史记录 / Published release record';
  const variant = label === 'LilaShift-3.0' && tag === 'v5.0.0' ? ' · Apple API Preview'
    : tag.endsWith('-readonly') ? ' · Read-only Preview' : '';
  const name = brand + ' ' + tag + variant;
  const heading = tag === 'v4.1.0' || tag === 'v0.1.5' ? '新增 / New' : '亮点与优化 / Highlights and refinements';
  const body = coverLink(label, coverSha) + '# ' + name + '\n\n**' + zh + '**  \n**' + en + '**\n\n> ' + channel + ' · ' + mono(tag) +
    '\n\n## ' + heading + '\n\n- ' + h.join('\n- ') + '\n\n## 兼容性与测试 / Compatibility & testing\n\n' + compatibility +
    '\n\n## 下载与校验 / Downloads & checksums\n\n' + download + '\n' + preserved;
  return { name, body };
}

const text = (s, field) => scalar(s, /^[^\r\n<>]{1,450}$/, field);
const pair = (value, field) => {
  if (!Array.isArray(value) || value.length !== 2) throw Error('Chinese and English are required for ' + field);
  return value.map((v) => text(v, field));
};
const sections = [['highlights','版本亮点','Highlights'],['added','新增功能','What’s new'],['refinements','优化内容','Refinements'],['compatibility','兼容性与签名','Compatibility & signing'],['tests','测试结果','Verification']];
export function renderFuture(f) {
  const repo = repoName(f.repo), tag = tagName(f.tag), sha = revision(f.commit), [brand, zh, en] = brands[repo];
  if (!['prerelease', 'stable'].includes(f.channel)) throw Error('Channel must be explicit');
  if (f.channel === 'stable' && f.acceptance !== 'device-verified') throw Error('Stable copy requires device-verified acceptance');
  if (!['device-verified', 'not-run'].includes(f.acceptance)) throw Error('Acceptance must be explicit');
  const version = scalar(f.version, /^[0-9]+\.[0-9]+\.[0-9]+$/, 'app version');
  if (tag.slice(1).split('-')[0] !== version) throw Error('App version and tag do not agree');
  const build = f.build == null ? '' : scalar(f.build, /^[0-9][0-9.]{0,31}$/, 'build number');
  const channel = f.channel === 'prerelease' ? ['预发布','Pre-release'] : ['正式发布','Stable'];
  const rows = sections.map(([key, cn, english]) => {
    if (!Array.isArray(f[key]) || f[key].length === 0) throw Error('Required section: ' + key);
    return {cn, english, notes: f[key].map((item) => pair(item, key))};
  });
  const assets = array(f.assets).map((a) => {
    if (!a.digest) throw Error('SHA-256 is required for future downloads');
    return assetLine(repo, tag, a);
  });
  const body = coverLink(repo, f.coverCommit) + '# ' + brand + ' ' + version + '\n\n**' + zh + '**  \n**' + en + '**\n\n> ' + channel.join(' / ') + ' · ' + mono(tag) +
    (build ? ' · Build ' + mono(build) : '') + '\n\n' + rows.map(({cn, english, notes}) =>
      '## ' + cn + ' / ' + english + '\n\n' + notes.map(([a,b]) => '- ' + a + '\n  - ' + b).join('\n')).join('\n\n') +
    '\n\n**真机 / Real devices:** ' + (f.acceptance === 'not-run' ? '待验证 / Not yet tested' : '已验证，证据见测试部分 / Verified; see test evidence') +
    '\n\n**源码 / Source:** [' + mono(sha) + '](https://github.com/' + owner + '/' + repo + '/commit/' + sha + ')' +
    '\n\n## 下载与校验 / Downloads & checksums\n\n' + (assets.join('\n') || '无附件 / No assets') +
    '\n\n## 许可与安全 / Licensing & safety\n\n' + pair(f.notices, 'notices').join('  \n') + '\n';
  return {name: brand + ' ' + tag, body};
}

const immutable = (r) => JSON.stringify({id:r.id, tag:r.tag_name, draft:r.draft, prerelease:r.prerelease, target:r.target_commitish, published:r.published_at,
  assets: array(r.assets).map((a)=>[a.id,a.name,a.size,a.digest,a.browser_download_url]).sort((a,b)=>Number(a[0])-Number(b[0]))});
export function validateLive(baseline, live, next) {
  if (immutable(live) !== immutable(baseline)) throw Error('Release channel, tag or attachments changed since snapshot. Refusing to edit.');
  if (live.name === next.name && normalize(live.body) === normalize(next.body)) return 'unchanged';
  if (live.name !== baseline.name || normalize(live.body) !== normalize(baseline.body)) throw Error('Release prose changed since snapshot. Refusing to overwrite it.');
  return 'edit';
}
export async function patchRelease(request, repo, baseline, next) {
  const url = '/repos/' + owner + '/' + repoName(repo) + '/releases/' + baseline.id;
  const live = await request(url);
  if (validateLive(baseline, live, next) === 'unchanged') return 'unchanged';
  const update = { name: next.name, body: next.body };
  await request(url, { method:'PATCH', body:JSON.stringify(update) });
  const check = await request(url);
  if (validateLive(baseline, check, next) !== 'unchanged') throw Error('Release re-read did not match the intended copy');
  return 'updated';
}
async function generate(baseline, out, coverSha) {
  await mkdir(resolve(out, 'covers'), {recursive:true});
  await mkdir(resolve(out, 'notes'), {recursive:true});
  for (const repo of Object.keys(brands)) await writeFile(resolve(out, 'covers', repo + '.svg'), cover(repo));
  const results = [];
  for (const {name, releases} of baseline) {
    for (const r of array(releases)) {
      const note = renderExisting(name, r, coverSha);
      const file = resolve(out, 'notes', name + '--' + tagName(r.tag_name) + '.md');
      await writeFile(file, note.body);
      results.push({repo:name,tag:r.tag_name,release:r.html_url,title:note.name,body_sha256:exact(note.body),previous_body_sha256:exact(r.body ?? ''),prerelease:r.prerelease});
    }
  }
  await writeFile(resolve(out, 'revision-index.json'), JSON.stringify(results, null, 2) + '\n');
  console.log('Generated ' + results.length + ' release notes and ' + Object.keys(brands).length + ' covers.');
}
async function main() {
  const [command, ...args] = process.argv.slice(2);
  if (command === 'generate' && (args.length === 2 || args.length === 3)) return generate(await readJson(args[0]), args[1], args[2]);
  if (command === 'future' && args.length === 2) {
    const note = renderFuture(await readJson(args[0]));
    await writeFile(args[1], note.body);
    console.log(note.name);
    return;
  }
  if (command === 'apply' && (args.length === 3 || args.length === 4)) {
    const [snapshot, repo, tag, coverSha] = args;
    const project = (await readJson(snapshot)).find((r) => r.name === repoName(repo));
    const base = array(project?.releases).find((r) => r.tag_name === tagName(tag));
    if (!base) throw Error('This release is not in the baseline');
    const next = renderExisting(repo, base, coverSha);
    const token = process.env.GH_TOKEN || process.env.GITHUB_TOKEN ||
      spawnSync('gh', ['auth','token','--hostname','github.com'], {encoding:'utf8'}).stdout?.trim();
    if (!token) throw Error('No authorized GitHub CLI session. No GitHub request was sent.');
    const request = async (url, options={}) => {
      const response = await fetch('https://api.github.com' + url, {...options, redirect:'error',
        signal:AbortSignal.timeout(15000), headers:{Authorization:'Bearer ' + token,
          Accept:'application/vnd.github+json', 'Content-Type':'application/json', 'User-Agent':'FAFA-release-copy',
          'X-GitHub-Api-Version':'2026-03-10'}});
      if (!response.ok) throw Error('GitHub returned HTTP ' + response.status + ' for ' + (options.method ?? 'GET'));
      return response.json();
    };
    const state = await patchRelease(request, repo, base, next);
    console.log(state + ' ' + base.html_url + ' (title/body only; channel and assets checked)');
    return;
  }
  throw Error('Usage: release-copy.mjs generate BASELINE OUT [COVER_COMMIT] | future FACTS OUT.md | apply BASELINE REPO TAG [COVER_COMMIT]');
}
if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  main().catch((error) => { console.error(error.message); process.exitCode = 1; });
}
