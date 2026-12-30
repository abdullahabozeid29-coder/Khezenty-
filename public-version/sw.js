// Network-only navigation: no cached financial screens or sessions.
self.addEventListener('install',()=>self.skipWaiting());
self.addEventListener('activate',event=>event.waitUntil(self.clients.claim()));
self.addEventListener('fetch',event=>{
  if(event.request.method==='GET'&&event.request.mode==='navigate'&&event.request.url.startsWith(self.registration.scope)){
    event.respondWith(fetch(event.request,{cache:'no-store'}));
  }
});
