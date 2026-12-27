// SPDX-License-Identifier: GPL-3.0-only
import {readFile, writeFile, rename, mkdir, lstat} from "node:fs/promises";
import {createPrivateKey, createPublicKey, sign} from "node:crypto";
import {resolve, dirname} from "node:path";
import {pathToFileURL} from "node:url";
import {bytes, check, publicKey, keyID, inspect, verify, health, validate} from "../docs/admin/live-contract.mjs";

const read = async path => JSON.parse(await readFile(path,"utf8"));
export const schema = await read(new URL("../docs/admin/live.schema.json",import.meta.url));
const b64 = value => Buffer.from(value).toString("base64");

export async function prepare(draft, previous, privateKey, expected=publicKey, history=[]) {
  const {payload,sha256}=await inspect(schema,draft);
  const r=draft.release;
  if (previous) {
    const old=await verify(schema,previous,r.channel,expected);
    check(r.sequence>old.sequence,"Sequence must increase");
  }
  if (r.action==="rollback") {
    let found=false;
    for (const envelope of history) {
      const old=await verify(schema,envelope,r.channel,expected);
      if (old.sequence<r.sequence && old.sha256===sha256 && ["publish","rollback"].includes(old.action)) found=true;
    }
    check(found,"Rollback requires historical signed content");
  }
  check(createPublicKey(privateKey).export({type:"spki",format:"der"}).subarray(-32).toString("base64")===expected &&
        privateKey.asymmetricKeyType==="ed25519","Unexpected key");
  const manifest={...r,product:"LilaShift.live",keyID,schema:1,
    publishedAt:new Date().toISOString().replace(/\.\d{3}Z$/,"Z"),bytes:payload.length,sha256};
  validate(schema.$defs.manifest,manifest);
  const canonical=bytes(manifest);
  const envelope={manifest:b64(canonical),signature:b64(sign(null,canonical,privateKey))};
  await health(schema,envelope,r.channel,payload,expected);
  return {envelope,payload,manifest};
}

async function optional(path) {
  try { return await read(path); }
  catch(e) { if(e.code==="ENOENT") return null; throw e; }
}
async function write(path,content) {
  await mkdir(dirname(path),{recursive:true});
  await writeFile(path+".new",content,{flag:"wx"});
  await rename(path+".new",path);
}

async function main() {
  const [file,action]=process.argv.slice(2);
  const stat=await lstat(file);
  check(stat.isFile() && stat.size<=9000000,"Invalid draft");
  const draft=await read(file);
  const {sha256,payload}=await inspect(schema,draft);
  const r=draft.release;
  const base="ota/live", path=base+"/"+r.channel+".json", historyPath=base+"/"+r.channel+"-history.json";
  const previous=await optional(path), history=(await optional(historyPath))??[];
  check(Array.isArray(history) && (previous ? JSON.stringify(previous)===JSON.stringify(history[0]) : !history.length),"Inconsistent history");
  if(previous) check((await verify(schema,previous,r.channel)).sequence<r.sequence,"Stale sequence");
  console.log(JSON.stringify({channel:r.channel,sequence:r.sequence,action:r.action,sha256,bytes:payload.length}));
  if (!action) return;
  check(action==="--sign" && process.env.GITHUB_ACTIONS==="true" && process.env.GITHUB_REF==="refs/heads/main" &&
        process.env.LIVE_CONFIRM===r.channel+"-"+r.sequence+"-"+sha256,"Missing approval");
  check(!(await read("ota/security/revoked-versions.json")).revokedKeyIDs.includes(keyID),"Revoked key");
  const key=createPrivateKey(process.env.LIVE_KEY_PEM);
  const {envelope}=await prepare(draft,previous,key,publicKey,history);
  const object=base+"/objects/"+sha256+".json";
  await write(object,payload);
  await health(schema,envelope,r.channel,await readFile(object));
  await write(historyPath,bytes([envelope,...history]));
  await write(path,bytes(envelope));
}

if(process.argv[1] && import.meta.url===pathToFileURL(resolve(process.argv[1])).href) {
  main().catch(()=>{ console.error("Live release validation failed. No credentials or resource contents logged."); process.exitCode=1; });
}
