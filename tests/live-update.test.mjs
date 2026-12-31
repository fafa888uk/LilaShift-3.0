// SPDX-License-Identifier: GPL-3.0-only
import test from "node:test";
import assert from "node:assert/strict";
import {generateKeyPairSync} from "node:crypto";
import {readFile} from "node:fs/promises";
import {prepare, schema} from "../scripts/live-release.mjs";
import {health, inspect, verify, hash, bytes, publicKey} from "../docs/admin/live-contract.mjs";

const keys=generateKeyPairSync("ed25519");
const pk=keys.publicKey.export({type:"spki",format:"der"}).subarray(-32).toString("base64");
const draft=()=>({
  release:{channel:"beta",action:"publish",sequence:5,rollout:10,minApp:"6.2.0",maxApp:"6.2.99",
           minOS:"26.0.0",maxOS:"27.4.0",device:"phone",variant:"full",notes:"Fixture"},
  document:{schema:1,ui:{radius:26,spacing:18,quickMS:150,pageMS:250,preset:"soft",material:"native"},
            copy:[{key:"walletIntro",locale:"zh-Hans",value:"卡面"}],
            items:[{id:"intro",kind:"tutorial",title:"Introduction",detail:"Read only"}]}
});
const sign=(d,prior,history)=>prepare(d,prior,keys.privateKey,pk,history);
const valid=await sign(draft());
test("publisher, browser and Swift trust the same key, ephemeral test key never accepted in production",async()=>{
  const swift=await readFile("LilaShift/OTA/OTAModels.swift","utf8");
  assert.ok(swift.includes(publicKey));
  await assert.rejects(prepare(draft(),null,keys.privateKey));
  await assert.rejects(verify(schema,valid.envelope,"beta"));
});
test("exact signed bytes bind the whole data object",async()=>{
  assert.deepEqual(await health(schema,valid.envelope,"beta",valid.payload,pk),draft());
  const bad=Buffer.from(valid.payload); bad[4]^=1;
  await assert.rejects(health(schema,valid.envelope,"beta",bad,pk));
  await assert.rejects(health(schema,valid.envelope,"beta",bad.slice(0,5),pk));
});
test("tampered signature, channel mismatch and manifest edits fail",async()=>{
  await assert.rejects(verify(schema,{...valid.envelope,signature:Buffer.alloc(64).toString("base64")},"beta",pk));
  await assert.rejects(verify(schema,valid.envelope,"nightly",pk));
  const modified={...valid.manifest,rollout:100};
  await assert.rejects(verify(schema,{...valid.envelope,manifest:Buffer.from(bytes(modified)).toString("base64")},"beta",pk));
});
test("equal, older, zero, fractional and overflowing sequence rejected",async()=>{
  for(const n of [5,4,0,1.3,2147483648]) {
    const d=draft(); d.release.sequence=n; await assert.rejects(sign(d,valid.envelope));
  }
});
test("rollback only with higher sequence and historical signed digest",async()=>{
  const d=draft(); Object.assign(d.release,{action:"rollback",sequence:6});
  await assert.rejects(sign(d,valid.envelope,[]));
  assert.equal((await sign(d,valid.envelope,[valid.envelope])).manifest.sha256,valid.manifest.sha256);
  d.document.ui.radius=23;
  await assert.rejects(sign(d,valid.envelope,[valid.envelope]));
});
test("every UI range and enum boundary",async()=>{
  const props=schema.$defs.document.properties.ui.properties;
  for(const [key,property] of Object.entries(props)) {
    for(const value of property.enum??[property.minimum,property.maximum]){
      const d=draft(); d.document.ui[key]=value; await inspect(schema,d);
    }
    for(const v of property.enum?["invalid",true,null]:[property.minimum-1,property.maximum+1,"26",false,null]) {
      const d=draft(); d.document.ui[key]=v; await assert.rejects(inspect(schema,d));
    }
  }
});
test("reject routes, permissions, arbitrary paths, unknown fields and scripts",async()=>{
  for(const name of ["route","order","featureFlags","permissions","path","command","script","dylib","backup"]) {
    for(const target of ["ui","item","root"]) {
      const d=draft(); (target==="ui"?d.document.ui:target==="item"?d.document.items[0]:d)[name]="unused";
      await assert.rejects(inspect(schema,d));
    }
  }
  for(const id of ["../x","/tmp/a","..\\a","a%2f../","C:","x\n","a.zip","a.js","X"]) {
    const d=draft(); d.document.items[0].id=id; await assert.rejects(inspect(schema,d));
  }
});
test("release bounds, incompatible client, invalid schema and wrong device",async()=>{
  for(const change of [{minApp:"6.1.8"},{maxOS:"25.0.0"},{minOS:"25.9.9"},{variant:"enterprise"},{device:"tv"},{channel:"dev"}]){
    const d=draft(); Object.assign(d.release,change); await assert.rejects(sign(d));
  }
  const d=draft(); d.document.schema=2; await assert.rejects(sign(d));
});
test("rollout allowlist and channel-wide emergency actions",async()=>{
  for(const pct of [5,10,25,50,100]) {
    const d=draft(); d.release.rollout=pct; assert.equal((await sign(d)).manifest.rollout,pct);
  }
  for(const pct of [-1,0,1,55,101]) {
    const d=draft(); d.release.rollout=pct; await assert.rejects(sign(d));
  }
  for(const action of ["pause","withdraw"]) {
    const d=draft(); d.release.action=action; await assert.rejects(sign(d));
    Object.assign(d.release,{rollout:100,device:"any",variant:"any"});await sign(d);
  }
});
test("duplicate IDs, unapproved text keys, languages and control characters",async()=>{
  for(const edit of [d=>d.items.push(d.items[0]),d=>d.copy.push(d.copy[0]),d=>d.copy[0].key="buy",
    d=>d.copy[0].locale="unknown", d=>d.copy[0].value="\u202eabc", d=>d.copy[0].value="字".repeat(81)]) {
    const d=draft(); edit(d.document); await assert.rejects(sign(d));
  }
});
test("ZIP and executable content cannot masquerade as supported images",async()=>{
  for(const magic of ["PK\u0003\u0004","MZ","#!/bin/sh"]) {
    const b=Buffer.alloc(1024); b.write(magic);
    const d=draft(); Object.assign(d.document.items[0],{kind:"wallet",format:"jpg",file:b.toString("base64"),sha256:await hash(b)});
    await assert.rejects(sign(d));
  }
});
test("valid PNG can be staged, oversized dimensions and wrong per-item hash fail",async()=>{
  const d=draft();
  const png=Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=","base64");
  const v=d.document.items[0];
  Object.assign(v,{kind:"wallpaper",format:"png",file:png.toString("base64"),sha256:await hash(png)});
  await sign(d);
  v.sha256="0".repeat(64); await assert.rejects(sign(d));
  png.writeUInt32BE(99999,16); v.file=png.toString("base64");v.sha256=await hash(png);
  await assert.rejects(sign(d));
});
test("published baseline v1 resources still match their indexed sizes and hashes",async()=>{
  const index=JSON.parse(await readFile("ota/resources/index.json","utf8"));
  for(const v of index.resources) {
    const data=await readFile("ota/resources/"+v.id+".json");
    assert.equal(data.length,v.fileSize,v.id);
    assert.equal(await hash(data),v.sha256,v.id);
    assert.equal(v.url,"https://fafa888uk.github.io/LilaShift-3.0/ota/resources/"+v.id+".json");
  }
});
