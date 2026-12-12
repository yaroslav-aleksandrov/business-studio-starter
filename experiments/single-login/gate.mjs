// Loopback-only test harness. Not a deployment configuration.
import http from "node:http";
import {createHmac,randomBytes,timingSafeEqual} from "node:crypto";
import {isIP} from "node:net";

const origin="https://127.0.0.1:3444", api="http://127.0.0.1:4101";
const secret=randomBytes(32), prefix="__Host-studio-session=";
const ttl=8*3600, attempts=new Map();
let busy=0;
const mac=(s)=>createHmac("sha256",secret).update(s).digest();
function hasCookie(value="") {
  const match=value.split(";").map(x=>x.trim()).filter(x=>x.startsWith(prefix));
  if(match.length!==1)return false;
  const [exp,nonce,sig]=match[0].slice(prefix.length).split(".");
  if(!/^\d{10}$/.test(exp??"")||! /^[a-f0-9]{32}$/.test(nonce??"")||! /^[a-f0-9]{64}$/.test(sig??""))return false;
  return +exp>Math.floor(Date.now()/1000)&&timingSafeEqual(mac(exp+"."+nonce),Buffer.from(sig,"hex"));
}
function cookie(res,token,age){
  res.setHeader("Set-Cookie",prefix+token+"; Secure; HttpOnly; SameSite=Lax; Path=/; Max-Age="+age);
}
const reqUpstream=(path,options={})=>fetch(api+path,{...options,redirect:"error",signal:AbortSignal.timeout(5000)});
const authPattern=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const server=http.createServer({maxHeaderSize:16000,requestTimeout:7000},async(q,s)=>{
  const reply=(n,body)=>{s.statusCode=n;s.setHeader("Cache-Control","no-store");if(body!==undefined)s.setHeader("Content-Type","application/json");s.end(body===undefined?undefined:JSON.stringify(body));};
  try {
    if(q.method==="GET"&&q.url==="/api/auth/status")return reply(200,{needsSetup:false,isAuthenticated:false});
    if(q.method==="GET"&&new URL(q.url,origin).pathname==="/__studio/check"){
      if(!hasCookie(q.headers.cookie))return reply(401);
      const u=new URL(q.headers["x-forwarded-uri"]??"/",origin);
      const auth=q.headers.authorization??(u.searchParams.get("token")?"Bearer "+u.searchParams.get("token"):"");
      if(auth.length>4096||!authPattern.test(auth))return reply(401);
      const p=await reqUpstream("/api/auth/user",{headers:{Authorization:auth}});
      if(!p.ok){await p.body?.cancel();return reply(401);}
      const result=await p.json();
      return result.user?.username?reply(204):reply(401);
    }
    if(q.method!=="POST"||q.url!=="/api/auth/login")return reply(404);
    if(q.headers.origin!==origin||q.headers["sec-fetch-site"]!=="same-origin")return reply(403);
    if(q.headers["content-type"]?.split(";")[0]!=="application/json")return reply(415);
    const ip=q.headers["x-real-ip"];
    if(!isIP(ip??""))return reply(400);
    let len=0; const b=[];
    for await(const part of q){len+=part.length;if(len>2048)return reply(413);b.push(part);}
    let form;try{form=JSON.parse(Buffer.concat(b).toString());}catch{return reply(400);}
    const {username,password}=form??{};
    if(typeof username!=="string"||typeof password!=="string"||Buffer.byteLength(username)>128||Buffer.byteLength(password)>256)return reply(400);
    const now=Date.now();
    for(const [k,v] of attempts)if(v.until<=now)attempts.delete(k);
    const v=attempts.get(ip)??{n:0,until:now+600000};
    if(v.n>=8||busy>=4||(!attempts.has(ip)&&attempts.size>=4096))return reply(429);
    v.n++;attempts.set(ip,v);busy++;
    let p,result;
    try{
      p=await reqUpstream("/api/auth/login",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({username,password})});
      result=await p.json();
    } finally {busy--;}
    if(p.status===401||p.status===400)return reply(p.status,result);
    if(!p.ok||!result.user?.username||typeof result.token!=="string"||result.token.length>4096||!authPattern.test("Bearer "+result.token))return reply(502);
    attempts.delete(ip);
    const session=Math.floor(Date.now()/1000+ttl)+"."+randomBytes(16).toString("hex");
    cookie(s,session+"."+mac(session).toString("hex"),ttl);
    return reply(200,result);
  }catch{return reply(502);}
});
server.maxConnections=128;server.setTimeout(8000);
server.listen(4102,"127.0.0.1");
