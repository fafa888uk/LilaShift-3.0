// SPDX-License-Identifier: GPL-3.0-only
import {check, bytes, hash, inspect, verify, health} from "./live-contract.mjs";

const el = name => document.getElementById(name);
const value = name => el(name).value;
const show = text => { el("live-result").textContent=text; };
const schema = await (await fetch("./live.schema.json")).json();
const lane = () => value("lane");
const base = "../ota/live/";
let history=[];
for(const k of schema.$defs.document.properties.items.items.properties.kind.enum)
  el("kind").add(new Option(k,k));

function action(id, work) {
  el(id).onclick=async()=>{
    el(id).disabled=true;
    try { await work(); }
    catch(error) { show("未通过 · "+error.message); }
    finally { el(id).disabled=false; }
  };
}

function draft() {
  const release={channel:lane()};
  for(const key of schema.properties.release.required.filter(k=>k!=="channel"))
    release[key]=["sequence","rollout"].includes(key) ? Number(value(key)) : value(key);
  return {release,document:{schema:1,ui:JSON.parse(value("ui")),copy:JSON.parse(value("copy")),items:JSON.parse(value("items"))}};
}

action("append",async()=>{
  const item={id:value("resource-id"),title:value("resource-title"),detail:value("detail"),kind:value("kind")};
  const file=el("asset").files[0];
  if(file) {
    check(file.size<=3145728,"文件超过 3 MiB");
    item.format=file.name.split(".").pop().toLowerCase().replace(/^jpeg$/,"jpg");
    const buffer=new Uint8Array(await file.arrayBuffer());
    item.sha256=await hash(buffer);
    let binary="";
    for(let i=0;i<buffer.length;i+=16384) binary+=String.fromCharCode(...buffer.subarray(i,i+16384));
    item.file=btoa(binary);
  }
  const next=draft();
  next.document.items.push(item);
  await inspect(schema,next);
  el("items").value=JSON.stringify(next.document.items,null,2);
  el("asset").value="";
  show("已加入 "+item.id);
});

function preview(doc) {
  const pane=el("live-preview");
  pane.replaceChildren();
  for(const item of doc.items) {
    const fig=document.createElement("figure");
    const caption=document.createElement("figcaption");
    caption.textContent=item.title+" · "+item.kind+" · "+item.detail;
    fig.append(caption);
    if(item.file) {
      const audio=item.format==="wav";
      const media=document.createElement(audio?"audio":"img");
      if(audio) { media.controls=true; media.preload="none"; }
      else { media.loading="lazy"; media.alt=item.title; }
      media.src="data:"+({png:"image/png",jpg:"image/jpeg",wav:"audio/wav"})[item.format]+";base64,"+item.file;
      fig.append(media);
    }
    pane.append(fig);
  }
}

async function checkDraft(save) {
  const d=draft();
  const {payload,sha256}=await inspect(schema,d);
  const r=d.release;
  if(history.length) check(r.sequence>history[0].doc.sequence,"序号必须高于当前通道");
  preview(d.document);
  show(r.action+" · "+r.notes+"\n"+payload.length+" B · "+r.rollout+"%\n审批输入 "+r.channel+"-"+r.sequence+"-"+sha256);
  if(save) {
    const a=document.createElement("a");
    a.href=URL.createObjectURL(new Blob([bytes(d)],{type:"application/json"}));
    a.download="LiveDraft.json"; a.click();
    setTimeout(()=>URL.revokeObjectURL(a.href),1000);
  }
}
action("check-live",()=>checkDraft(false));
action("save-live",()=>checkDraft(true));

async function get(path,max) {
  const response=await fetch(base+path,{redirect:"error",cache:"no-store",credentials:"omit"});
  check(response.ok && response.body, "HTTP "+response.status);
  const reader=response.body.getReader();
  const chunks=[];let size=0;
  for(;;) {
    const {value,done}=await reader.read();
    if(done) break;
    size+=value.length;
    if(size>max){ await reader.cancel();throw Error("响应过大"); }
    chunks.push(value);
  }
  return new Uint8Array(await new Blob(chunks).arrayBuffer());
}
async function read(path,max) { return JSON.parse(new TextDecoder().decode(await get(path,max))); }
async function retrieve(entry,channel) {
  const data=await get("objects/"+entry.doc.sha256+".json",entry.doc.bytes);
  return health(schema,entry.envelope,channel,data);
}
el("lane").onchange=()=>{history=[];el("past").replaceChildren();show("");};
action("health",async()=>{
  const channel=lane();
  const head=await read(channel+".json",16384);
  const doc=await verify(schema,head,channel);
  const current=await retrieve({doc,envelope:head},channel);
  const records=await read(channel+"-history.json",4194304);
  check(Array.isArray(records)&&records.length<=2000&&records[0]?.manifest===head.manifest,"历史与当前清单不一致");
  const results=[];
  for(const envelope of records) {
    const old=await verify(schema,envelope,channel);
    check(!results.length || old.sequence<results.at(-1).doc.sequence,"历史序号异常");
    results.push({doc:old,envelope});
  }
  check(channel===lane(),"通道已切换");
  history=results;
  el("past").replaceChildren();
  results.forEach(({doc},index)=>{
    if(["publish","rollback"].includes(doc.action)) el("past").add(new Option("R."+doc.sequence+" · "+doc.notes,index));
  });
  preview(current.document);
  show("验签与资源校验通过 · R."+doc.sequence+" · "+doc.action+" · "+doc.publishedAt);
});
action("restore-live",async()=>{
  const channel=lane();
  const entry=history[Number(value("past"))];
  check(value("past") && entry,"请先检查通道并选择历史版本");
  const {document:doc,release:r}=await retrieve(entry,channel);
  check(channel===lane(),"通道已切换");
  for(const key of ["ui","items","copy"]) el(key).value=JSON.stringify(doc[key],null,2);
  for(const k of ["minApp","maxApp","minOS","maxOS","device","variant","rollout"]) el(k).value=r[k];
  el("action").value="rollback";
  el("sequence").value=history[0].doc.sequence+1;
  el("notes").value="恢复 R."+r.sequence+" 资源";
  await checkDraft(false);
});
