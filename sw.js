/* Afrahna SW v5: network-first, timeout, self-healing. review.html and admin.html are never intercepted or cached. */
const CACHE="afrahna-store-v6-emailgate1";
const CORE=["./","index.html","manifest.webmanifest","assets/icon-192.png","assets/icon-512.png","assets/envelope-ivory.webp"];
self.addEventListener("install",e=>{e.waitUntil((async()=>{const c=await caches.open(CACHE);await Promise.allSettled(CORE.map(u=>c.add(u)));await self.skipWaiting();})());});
self.addEventListener("activate",e=>{e.waitUntil((async()=>{const keys=await caches.keys();await Promise.all(keys.filter(k=>k!==CACHE).map(k=>caches.delete(k)));await self.clients.claim();})());});
async function networkFirst(req){
 const ctl=new AbortController();const timer=setTimeout(()=>ctl.abort(),4500);
 try{const res=await fetch(req,{signal:ctl.signal,cache:"no-store"});clearTimeout(timer);
  if(res&&res.ok&&res.type==="basic"){const copy=res.clone();caches.open(CACHE).then(c=>c.put(req,copy)).catch(()=>{});}
  return res;
 }catch(err){clearTimeout(timer);
  const cached=await caches.match(req,{ignoreSearch:true});if(cached)return cached;
  if(req.mode==="navigate"){const url=new URL(req.url);const fallback=await caches.match("index.html",{ignoreSearch:true});if(fallback)return fallback;}
  throw err;
 }
}
self.addEventListener("fetch",e=>{if(e.request.method!=="GET")return;const u=new URL(e.request.url);if(u.origin!==self.location.origin)return;if(u.pathname.endsWith("/review.html")||u.pathname.endsWith("/admin.html"))return;e.respondWith(networkFirst(e.request));});
