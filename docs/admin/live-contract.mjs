// SPDX-License-Identifier: GPL-3.0-only
export const utf8 = text => new TextEncoder().encode(text);
export const bytes = value => utf8(JSON.stringify(value));
export const hash = async body => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", body)))
  .map(b => b.toString(16).padStart(2, "0")).join("");
export const decode = value => Uint8Array.from(atob(value), c => c.charCodeAt(0));
export const keyID = "ota-2026-01";
export const publicKey = "r3APiSouABrWWxJoFm/8iaspEdbgn7HQ/+pEEF94fWI=";
export const check = (pass, reason) => { if (!pass) throw new Error(reason); };

// Only this repository's fixed schema vocabulary is supported. The text limits
// are additionally enforced in UTF-8 bytes so Swift and the authoring UI agree.
export function validate(schema, value, path = "$", root = schema) {
  if (schema.$ref) {
    check(schema.$ref === "#/$defs/document", path);
    return validate(root.$defs.document, value, path, root);
  }
  if ("const" in schema) return check(schema.const === value, path);
  if (schema.enum) check(schema.enum.includes(value), path);
  switch (schema.type) {
  case "integer":
    check(Number.isSafeInteger(value) && value >= (schema.minimum ?? 0) &&
          value <= (schema.maximum ?? Number.MAX_SAFE_INTEGER), path);
    break;
  case "string":
    check(typeof value === "string" && value.trim() &&
          !/[\p{Cc}\u202a-\u202e\u2066-\u2069]/u.test(value) &&
          (!schema.maxLength || utf8(value).length <= schema.maxLength) &&
          (!schema.pattern || new RegExp(schema.pattern).test(value)), path);
    break;
  case "array":
    check(Array.isArray(value) && value.length <= schema.maxItems, path);
    value.forEach((v,i) => validate(schema.items, v, path+"["+i+"]", root));
    break;
  case "object":
    check(value && typeof value === "object" && !Array.isArray(value), path);
    for (const field of schema.required) check(Object.hasOwn(value, field), path+"."+field);
    for (const [field, item] of Object.entries(value)) {
      check(Object.hasOwn(schema.properties, field), path+"."+field);
      validate(schema.properties[field], item, path+"."+field, root);
    }
    break;
  default: throw new Error("Unknown schema node");
  }
}

export function compare(a,b) {
  const left = a.split(".").map(Number), right = b.split(".").map(Number);
  for (let i=0; i<3; ++i) if (left[i] !== right[i]) return left[i]-right[i];
  return 0;
}

function media(data, format) {
  const view = new DataView(data.buffer, data.byteOffset, data.length);
  const u16 = (i) => view.getUint16(i, true), u32 = (i) => view.getUint32(i, true);
  const ascii = (i,n) => String.fromCharCode(...data.subarray(i,i+n));
  check(data.length >= 44 && data.length <= 3145728, "Media size");
  if (format === "wav") {
    const ch = u16(22), rate = u32(24);
    check(ascii(0,4)==="RIFF" && u32(4)===data.length-8 && ascii(8,8)==="WAVEfmt " &&
      u32(16)===16 && u16(20)===1 && [1,2].includes(ch) && rate>=8000 && rate<=48000 &&
      u32(28)===rate*ch*2 && u16(32)===ch*2 && u16(34)===16 && ascii(36,4)==="data" &&
      u32(40)===data.length-44 && u32(40)>0 && u32(40)%(ch*2)===0 && u32(40)<=rate*ch*80,"PCM16 WAV");
    return;
  }
  let w=0, h=0;
  if (format === "png") {
    check(view.getUint32(0)===0x89504e47 && view.getUint32(4)===0x0d0a1a0a &&
      ascii(12,4)==="IHDR" && ascii(data.length-8,4)==="IEND", "PNG");
    w=view.getUint32(16); h=view.getUint32(20);
    for (let i=8; i<data.length;) {
      const len=view.getUint32(i);
      check(ascii(i+4,4)!=="acTL" && i+len+12<=data.length, "PNG chunk");
      i+=len+12;
    }
  } else {
    check(view.getUint16(0)===0xffd8 && view.getUint16(data.length-2)===0xffd9, "JPEG");
    for (let i=2; i+9<data.length;) {
      check(data[i]===255, "JPEG marker");
      const tag=data[i+1], len=view.getUint16(i+2);
      check(len>=2 && i+len+2<=data.length,"JPEG length");
      if ([192,193,194].includes(tag)) { h=view.getUint16(i+5); w=view.getUint16(i+7); break; }
      i+=len+2;
    }
  }
  check(w>0 && h>0 && w<=8192 && h<=8192 && w*h<=16000000, "Image dimensions");
}

export async function inspect(schema, draft) {
  validate(schema,draft);
  const {release:r,document:d}=draft;
  check(compare(r.minApp,"6.2.0")>=0 && compare(r.minOS,"26.0.0")>=0 &&
        compare(r.maxApp,r.minApp)>=0 && compare(r.maxOS,r.minOS)>=0, "Client range");
  if (["withdraw","pause"].includes(r.action)) check(r.rollout===100 && r.device==="any" &&
    r.variant==="any", "Channel-wide action only");
  check(new Set(d.copy.map(v=>v.key+"/"+v.locale)).size===d.copy.length,"Duplicate translation");
  check(new Set(d.items.map(v=>v.id)).size===d.items.length,"Duplicate resource ID");
  const payload=bytes(d);
  check(payload.length<=8388608,"8 MiB");
  for (const v of d.items) {
    if (["wallpaper","icon","wallet","ringtone","dialer","lock","artwork"].includes(v.kind)) {
      check(v.file && v.sha256 && v.format && (v.format==="wav")===(v.kind==="ringtone"),v.id);
      const data=decode(v.file);
      check(await hash(data)===v.sha256,v.id+" SHA256");
      media(data,v.format);
    } else check(!v.file && !v.format && !v.sha256,v.id);
  }
  return {payload,sha256:await hash(payload)};
}

export async function verify(schema, envelope, channel, key=publicKey) {
  const body=decode(envelope.manifest);
  const pk=await crypto.subtle.importKey("raw",decode(key),"Ed25519",false,["verify"]);
  check(body.length<=8192 && await crypto.subtle.verify("Ed25519",pk,decode(envelope.signature),body),"Ed25519");
  const doc=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(body));
  validate(schema.$defs.manifest,doc);
  check(doc.channel===channel && Number.isFinite(Date.parse(doc.publishedAt)), "Channel/date");
  return doc;
}

export async function health(schema, envelope, channel, payload, key=publicKey) {
  const doc=await verify(schema,envelope,channel,key);
  check(payload.length===doc.bytes && await hash(payload)===doc.sha256,"Object integrity");
  const release=Object.fromEntries(schema.properties.release.required.map(k=>[k,doc[k]]));
  const document=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(payload));
  await inspect(schema,{release,document});
  return {release,document};
}
